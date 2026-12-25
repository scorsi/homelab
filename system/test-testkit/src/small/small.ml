(* The suite `small` (docs/checks.md): the small traced checks of `test-engine`, on the modes of
   its test executables. *)

open Runner_tools

external unshare : unit -> unit = "hlab_small_unshare"
external mount_private : unit -> unit = "hlab_small_mount_private"
external bind : string -> string -> unit = "hlab_small_bind"

let rec make_directory path =
  if not (Sys.file_exists path) then (
    make_directory (Filename.dirname path);
    Unix.mkdir path 0o700)

let put path bytes =
  make_directory (Filename.dirname path);
  write path bytes

(* The workspace of the project and mount cases: a lexicon and one project of its own. *)
let lexicon root =
  put (root / "foundation/lexicon/build.sexp")
    "(ns build {:project \"lexicon\" :product \"sexp-lang\"})\n";
  put (root / "foundation/lexicon/modules/core.sexp") "(ns sexp-lang.core {:sexp-lang/core false})\n"

(* The reading of the workspace. *)

type observed = Entry of string | Directory_open of string | First_batch of string
  | Batch of string | Read of string

type action = Fail of string | Delay of int

let io_calls =
  [ "read"; "pread64"; "newfstatat"; "getdents64"; "open"; "openat"; "openat2" ]

let o_directory = 0o200000

(* The call of the baseline, by name and occurrence, that the observation names. *)
let site ~evidence events observed =
  let on path (_, call) = descriptor_path call = Some path in
  let found =
    match observed with
    | Entry path ->
      List.filter_map (fun (n, (call : Reader.call)) ->
        match call.arguments with
        | _ :: Text name :: _ when name <> "" && named_paths ~cwd:"/" call = [ path ] ->
          Some ("newfstatat", n)
        | _ -> None)
        (occurrences events "newfstatat")
    | Directory_open path ->
      List.concat_map (fun name ->
        List.filter_map (fun (n, (call : Reader.call)) ->
          let flags =
            match call.name, call.arguments with
            | "open", _ :: Number flags :: _ | "openat", _ :: _ :: Number flags :: _ ->
              Int64.to_int flags
            | _ -> 0
          in
          if flags land o_directory <> 0 && named_paths ~cwd:"/" call = [ path ] then Some (name, n)
          else None)
          (occurrences events name))
        [ "open"; "openat" ]
    | First_batch path ->
      List.filter_map (fun ((n, _) as found) ->
        if on path found then Some ("getdents64", n) else None)
        (occurrences events "getdents64")
    | Batch path ->
      (* The call that follows the first batch with entries: the late fault must discard a
         build.sexp that the kernel has listed. The fixtures' entries fit one batch. *)
      let rec after = function
        | (_, (call : Reader.call)) :: rest ->
          (match call.returned with
           | Some (Value length) when length > 0L ->
             List.map (fun (n, _) -> "getdents64", n) rest
           | _ -> after rest)
        | [] -> []
      in
      after (List.filter (on path) (occurrences events "getdents64"))
    | Read path ->
      List.concat_map (fun name ->
        List.filter_map (fun ((n, _) as found) ->
          if on path found then Some (name, n) else None)
          (occurrences events name))
        [ "read"; "pread64" ]
  in
  match found with
  | first :: _ -> first
  | [] -> Suite.fail ~expected:"the site in the baseline" ~seen:"no such call" ~evidence

(* A rule at entry that was applied, at a call that the observation names. *)
let landed ~evidence events observed action =
  match applied events with
  | [ _, call ] ->
    let path =
      match observed with
      | Entry path | Directory_open path -> named_paths ~cwd:"/" call = [ path ]
      | First_batch path | Batch path | Read path -> descriptor_path call = Some path
    in
    let effect_ =
      match action with
      | Fail errno -> call.returned = Some (Failed errno)
      | Delay _ -> true
    in
    check ~evidence "the rule at the site of the case" (path && effect_) "another call"
  | found ->
    Suite.fail ~expected:"one call that the rule was applied to"
      ~seen:(string_of_int (List.length found)) ~evidence

(* [observed] and [expected] are of the root of the workspace. *)
let project_io ~tracer ~projects ~subject ~observed ~action ~expected directory =
  let root = directory / "workspace" in
  let kit = root / "system/kit" in
  lexicon root;
  put (kit / "build.sexp") "(ns build {:project \"kit\" :product \"kit\"})\n";
  put (kit / "test.sexp") "(ns test)\n";
  put (kit / "listed-entry") "";
  let observed = observed root kit and expected = expected root kit in
  let trace name rules =
    let stdout = directory / (name ^ ".stdout") in
    let ended, events =
      traced ~tracer ~trace:(directory / (name ^ ".trace")) ~calls:io_calls ~bytes:0 ~rules
        ~program:projects ~arguments:[ "--trace-workspace"; subject; root ] ~directory ~stdout
        ~stderr:(directory / (name ^ ".stderr")) ~timeout_ms:30_000
    in
    status ~evidence:(directory / (name ^ ".stderr")) (WEXITED 0) ended;
    stdout, events
  in
  let stdout, events = trace "baseline" [] in
  let control =
    if subject = "index" then "index accepted: lexicon, kit\n" else "test file accepted\n"
  in
  text ~evidence:stdout control (read stdout);
  let call, occurrence = site ~evidence:(directory / "baseline.trace") events observed in
  let applied : Reader.action =
    match action with
    | Fail errno -> Error errno
    | Delay milliseconds -> Delay milliseconds
  in
  let stdout, events = trace "injected" [ rule call occurrence applied ] in
  landed ~evidence:(directory / "injected.trace") events observed action;
  text ~evidence:stdout (expected ^ "\n") (read stdout)

let project_io_cases ~tracer ~projects =
  let case name subject observed action expected =
    { Suite.name;
      run = (fun ~shared:_ directory ->
        project_io ~tracer ~projects ~subject ~observed ~action ~expected
          (Unix.realpath directory)) }
  in
  let enoent = Fail "ENOENT" in
  let accepted line _ _ = line in
  [ case "listed-entry-disappears" "index" (fun _ kit -> Entry (kit / "listed-entry")) enoent
      (accepted "index accepted: lexicon, kit");
    case "listed-build-file-disappears" "index" (fun _ kit -> Entry (kit / "build.sexp")) enoent
      (fun _ kit -> "error index " ^ kit / "build.sexp" ^ ": No such file or directory");
    case "directory-disappears-before-open" "index" (fun _ kit -> Directory_open kit) enoent
      (accepted "index accepted: lexicon");
    case "root-disappears-before-lookup" "index" (fun root _ -> Entry root) enoent
      (fun root _ -> "error index " ^ root ^ " is not a directory");
    case "directory-disappears-on-first-read" "index" (fun _ kit -> First_batch kit) enoent
      (accepted "index accepted: lexicon");
    case "directory-disappears-after-batch" "index" (fun _ kit -> Batch kit) enoent
      (accepted "index accepted: lexicon");
    case "root-disappears-during-read" "index" (fun root _ -> First_batch root) enoent
      (fun root _ -> "error index " ^ root ^ ": No such file or directory");
    case "directory-read-error-after-batch" "index" (fun _ kit -> Batch kit) (Fail "EIO")
      (fun _ kit -> "error index " ^ kit ^ ": Input/output error");
    (* The control shows that 500 ms of evaluation are enough without the delay, which makes
       the read alone exceed them. *)
    case "test-file-read-counts-toward-time-limit" "test-file"
      (fun _ kit -> Read (kit / "test.sexp")) (Delay 1500)
      (fun _ kit ->
        "error evaluation-time-limit " ^ kit / "test.sexp"
        ^ ": evaluation exceeded its time limit") ]

(* A mount in the workspace. *)

(* A child in namespaces of its own: the bind mounts, then the test program. Its end removes
   them. Returns how it ended. *)
let in_mounts ~binds ~program ~arguments ~directory ~stdout ~stderr =
  let uid = Unix.getuid () and gid = Unix.getgid () in
  let create path = Unix.openfile path [ O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC ] 0o600 in
  let output = create stdout and error = create stderr in
  let pid =
    match Unix.fork () with
    | 0 ->
      (try
         Unix.dup2 ~cloexec:false output Unix.stdout;
         Unix.dup2 ~cloexec:false error Unix.stderr;
         unshare ();
         write "/proc/self/setgroups" "deny";
         write "/proc/self/uid_map" (Printf.sprintf "0 %d 1\n" uid);
         write "/proc/self/gid_map" (Printf.sprintf "0 %d 1\n" gid);
         mount_private ();
         List.iter (fun (source, target) -> bind source target) binds;
         Unix.chdir directory;
         Unix.execv program (Array.of_list (program :: arguments))
       with exception_ ->
         prerr_endline ("child setup: " ^ Printexc.to_string exception_);
         Unix._exit 125)
    | pid -> pid
  in
  Unix.close output;
  Unix.close error;
  let identity = Option.map (fun (p : Host_process.t) -> p.identity) (Host_process.read pid) in
  let ended = ref None in
  let look () =
    match Unix.waitpid [ WNOHANG ] pid with
    | 0, _ -> None
    | _, status ->
      ended := Some status;
      Some status
  in
  let until = Host_clock.after (Host_clock.now ()) 30_000 in
  match Host_clock.look ~every_ms:10 ~until look with
  | Some { value; _ } -> value
  | None ->
    Option.iter (fun identity -> ignore (Host_process.signal identity Sys.sigkill)) identity;
    ignore (Unix.waitpid [] pid);
    Suite.fail ~expected:"an end within 30 s" ~seen:"a process that still ran" ~evidence:stderr

let project_mount ~projects ~shared:_ directory =
  let directory = Unix.realpath directory in
  let workspace = directory / "workspace" in
  let kit = workspace / "system/kit" in
  lexicon workspace;
  put (kit / "test.sexp") "(ns test)\n";
  put (kit / "build.sexp") ")\n";
  put (kit / "modules/probe.sexp") ")\n";
  put (directory / "build.sexp") "(ns build {:project \"kit\" :product \"kit\"})\n";
  put (directory / "modules/probe.sexp") "(ns kit.probe)\n";
  let stdout = directory / "stdout" and stderr = directory / "stderr" in
  let ended =
    in_mounts
      ~binds:[ directory / "build.sexp", kit / "build.sexp"; directory / "modules", kit / "modules" ]
      ~program:projects ~arguments:[ "--mounted-workspace"; workspace ] ~directory ~stdout ~stderr
  in
  status ~evidence:stderr (WEXITED 0) ended;
  text ~evidence:stdout
    "PASS index and resolver can read across workspace mount points\n1 passed, 0 failed\n"
    (read stdout)

(* A request. *)

(* The modes of the request test read these fixtures from their working directory. *)
let runtime ~sources directory =
  let runtime = directory / "runtime" in
  List.iter (fun path -> put (runtime / path) (read (sources / path)))
    [ "tests/fixtures/sexp-lang/core.sexp"; "tests/fixtures/sexp-lang/test.sexp";
      "tests/fixtures/request/runner.sh"; "modules/core.sexp" ];
  runtime

(* A mode of the request test under the tracer; it judges itself and exits with 0 when it
   passed. *)
let request_mode ~tracer ~request ~runtime directory name ~calls ~rules mode =
  let trace = directory / (name ^ ".trace") in
  let stderr = directory / (name ^ ".stderr") in
  let ended, events =
    traced ~tracer ~trace ~calls ~bytes:0 ~rules ~program:request ~arguments:[ mode ]
      ~directory:runtime ~stdout:(directory / (name ^ ".stdout")) ~stderr ~timeout_ms:60_000
  in
  status ~evidence:stderr (WEXITED 0) ended;
  trace, events

let first_of ~evidence events name wanted =
  match List.find_opt (fun (_, call) -> wanted call) (occurrences events name) with
  | Some (occurrence, _) -> occurrence
  | None -> Suite.fail ~expected:("a " ^ name ^ " at the site") ~seen:"none" ~evidence

(* Exactly [count] calls had the rule, each at the site and each with the error. *)
let injected ~evidence events wanted count =
  let found = applied events in
  check ~evidence
    (Printf.sprintf "%d failed calls at the site" count)
    (List.length found = count
     && List.for_all (fun (_, (call : Reader.call)) ->
          wanted call && call.returned = Some (Failed "EIO")) found)
    (string_of_int (List.length found) ^ " calls with a rule, or one elsewhere")

let is_hex text = text <> "" && String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) text

(* [.../passes/entries/XX], and with [~entry] [.../passes/entries/XX/HEX]. *)
let in_shard ~entry (call : Reader.call) =
  match descriptor_path call with
  | None -> false
  | Some path ->
    match List.rev (String.split_on_char '/' path) with
    | name :: shard :: "entries" :: "passes" :: _ when entry ->
      is_hex name && String.length shard = 2 && is_hex shard
    | shard :: "entries" :: "passes" :: _ when not entry ->
      String.length shard = 2 && is_hex shard
    | _ -> false

let run_input (call : Reader.call) =
  match call.name, call.arguments with
  | "mkdirat", Descriptor (_, Some path) :: Text "in" :: _ ->
    String.ends_with ~suffix:"/work/run" path
  | _ -> false

let at_removedir = 0x200L

let run_directory (call : Reader.call) =
  match call.name, call.arguments with
  | "unlinkat", Descriptor (_, Some path) :: Text "run" :: Number flags :: _ ->
    String.ends_with ~suffix:"/work" path && Int64.logand flags at_removedir <> 0L
  | _ -> false

(* The names of the modes, then of the call and of the site of the fault. *)
let one_fault ~tracer ~request ~runtime directory ~calls ~baseline ~fault ~call wanted =
  let mode = request_mode ~tracer ~request ~runtime directory ~calls in
  let trace, events = mode "baseline" ~rules:[] baseline in
  let occurrence = first_of ~evidence:trace events call wanted in
  let trace, events = mode "fault" ~rules:[ rule call occurrence (Error "EIO") ] fault in
  injected ~evidence:trace events wanted 1

let publication ~tracer ~request ~runtime directory =
  one_fault ~tracer ~request ~runtime directory ~calls:[ "execve"; "fsync"; "renameat2" ]
    ~baseline:"--publication-baseline" ~fault:"--publication-fsync-error" ~call:"fsync"
    (in_shard ~entry:false)

let lookup ~tracer ~request ~runtime directory =
  one_fault ~tracer ~request ~runtime directory ~calls:[ "execve"; "close"; "openat2" ]
    ~baseline:"--lookup-close-baseline" ~fault:"--lookup-close-error" ~call:"close"
    (in_shard ~entry:true)

let materialization ~tracer ~request ~runtime directory =
  one_fault ~tracer ~request ~runtime directory ~calls:[ "execve"; "unlinkat" ]
    ~baseline:"--materialization-cleanup-baseline" ~fault:"--materialization-cleanup-error"
    ~call:"unlinkat" run_directory

let prepare ~tracer ~request ~runtime directory =
  let mode =
    request_mode ~tracer ~request ~runtime directory ~calls:[ "execve"; "mkdirat"; "unlinkat" ]
  in
  let trace, events = mode "baseline" ~rules:[] "--prepare-cleanup-baseline" in
  let setup = first_of ~evidence:trace events "mkdirat" run_input in
  let fail_setup = rule "mkdirat" setup (Error "EIO") in
  let trace, events = mode "error" ~rules:[ fail_setup ] "--prepare-error" in
  injected ~evidence:trace events run_input 1;
  let removal = first_of ~evidence:trace events "unlinkat" run_directory in
  (* Every removal from that one on fails: the shell's "when=N+". Sixteen are far past the two
     that are expected, and a third would be counted. *)
  let removals = List.init 16 (fun i -> rule "unlinkat" (removal + i) (Error "EIO")) in
  let trace, events = mode "fault" ~rules:(fail_setup :: removals) "--prepare-cleanup-error" in
  let found = applied events in
  let count wanted =
    List.length
      (List.filter (fun (_, (call : Reader.call)) ->
         wanted call && call.returned = Some (Failed "EIO")) found)
  in
  check ~evidence:trace "one failed mkdirat of WORK/run/in and two failed removals of WORK/run"
    (List.length found = 3 && count run_input = 1 && count run_directory = 2)
    (Printf.sprintf "%d rules applied, %d and %d at the sites" (List.length found)
       (count run_input) (count run_directory))

(* The calls that the guarded child must not make: locks, new processes, and mutation of
   pathnames and metadata. *)
let denied =
  [ "flock"; "clone"; "clone3"; "fork"; "vfork"; "open"; "openat2"; "creat"; "mkdir"; "mkdirat";
    "rmdir"; "unlink"; "unlinkat"; "rename"; "renameat"; "renameat2"; "link"; "linkat"; "symlink";
    "symlinkat"; "mknod"; "mknodat"; "chmod"; "fchmod"; "fchmodat"; "fchmodat2"; "chown"; "lchown";
    "fchown"; "fchownat"; "truncate"; "ftruncate"; "mount"; "umount2" ]

(* The dynamic loader opens its libraries first; from the 256th on, each openat fails. The child
   opens a harmless file until that happens, and requires the refusals, before it asks. *)
let guard_rules =
  List.concat_map (fun call -> List.init 32 (fun i -> rule call (i + 1) (Error "EPERM"))) denied
  @ List.init 768 (fun i -> rule "openat" (256 + i) (Error "EPERM"))

type place = Safe | Root | Link

let root_variants =
  [ "M1a: --work is root", (Root, Safe, Safe, "work");
    "M1a: --work resolves to root", (Link, Safe, Safe, "work");
    "M1a: --passes resolves to root", (Safe, Link, Safe, "passes");
    "M1a: --out resolves to root", (Safe, Safe, Link, "out");
    "M1a: --work precedes --passes and --out", (Link, Link, Link, "work");
    "M1a: --passes precedes --out", (Safe, Link, Link, "passes") ]

let root_variant ~tracer ~request ~runtime directory number (name, (work, passes, out, first)) =
  let fixture = directory / ("variant-" ^ string_of_int number) in
  List.iter (fun path -> make_directory (fixture / path)) [ "workspace"; "tools"; "work" ];
  List.iter (fun tool -> Unix.symlink request (fixture / "tools" / tool))
    [ "hlab-build"; "hlab-package" ];
  write (fixture / "tools/calls") "";
  let path option place safe =
    match place with
    | Safe -> safe
    | Root -> "/"
    | Link ->
      let link = fixture / (option ^ "-root-link") in
      Unix.symlink "/" link;
      link
  in
  let safe_out = fixture / "out" in
  let work = path "work" work (fixture / "work") in
  let passes = path "passes" passes (fixture / "passes") in
  let out = path "out" out safe_out in
  let stdout = fixture / "stdout" and stderr = fixture / "stderr" in
  let trace = fixture / "trace" in
  let ended, events =
    traced ~tracer ~trace ~calls:[ "flock"; "mkdir"; "openat" ] ~bytes:0 ~rules:guard_rules
      ~program:request ~arguments:[ "--root-guard-child"; fixture; work; passes; out ]
      ~directory:runtime ~stdout ~stderr ~timeout_ms:60_000
  in
  let expected = List.assoc first [ "work", work; "passes", passes; "out", out ] in
  text ~evidence:stdout "" (read stdout);
  text ~evidence:stderr ("error usage --" ^ first ^ " " ^ expected ^ " leads to /\n") (read stderr);
  status ~evidence:stderr (WEXITED 2) ended;
  check ~evidence:trace (name ^ ": no flock before the refusal")
    (occurrences events "flock" = []) "a flock";
  List.iter (fun path ->
    check ~evidence:path (name ^ ": " ^ Filename.basename path ^ " not created")
      (match Unix.lstat path with
       | _ -> false
       | exception Unix.Unix_error (Unix.ENOENT, _, _) -> true)
      "it exists")
    [ safe_out; fixture / "passes" ];
  check ~evidence:(fixture / "work") (name ^ ": an empty work directory")
    (Suite.entries (fixture / "work") = []) "entries";
  text ~evidence:(fixture / "tools/calls") "" (read (fixture / "tools/calls"))

let roots ~tracer ~request ~runtime directory =
  List.iteri (root_variant ~tracer ~request ~runtime directory) root_variants

let request_cases ~tracer ~request ~sources =
  let case name run =
    { Suite.name;
      run = (fun ~shared:_ directory ->
        let directory = Unix.realpath directory in
        run ~tracer ~request ~runtime:(runtime ~sources directory) directory) }
  in
  [ case "post-commit publication error stops request; retry hits" publication;
    case "failed close of a lookup is pass-index" lookup;
    case "partial prepare retries removal and retains the work lock" prepare;
    case "materialization error is followed by the cleanup diagnostic" materialization;
    case "root paths are refused under the guarded tracer" roots ]

(* Planning. *)

let candidate_marker = "candidate read failure marker\n"

(* The number, in the calls of the root, of the read that follows the one that took the marker
   from the candidate's pipe: the child has written its line and can exit with its status without
   writing again. *)
let candidate_site ~evidence events =
  let pipe =
    List.find_map (function
      | Reader.Enter { place; name = "write"; arguments =
            Descriptor (_, Some pipe) :: Buffer (bytes, _) :: _; _ }
        when place <> "0" && bytes = candidate_marker && String.starts_with ~prefix:"pipe:" pipe ->
        Some pipe
      | _ -> None)
      events
  in
  match pipe with
  | None -> Suite.fail ~expected:"a child that writes the marker to a pipe" ~seen:"none" ~evidence
  | Some pipe ->
    let length = Int64.of_int (String.length candidate_marker) in
    let reads =
      List.filter (fun (_, call) -> descriptor_path call = Some pipe) (occurrences events "read")
    in
    let rec next = function
      | (_, (call : Reader.call)) :: rest when call.returned = Some (Value length) ->
        (match rest with
         | (occurrence, _) :: _ -> occurrence, pipe
         | [] -> Suite.fail ~expected:"a read after the marker" ~seen:"none" ~evidence)
      | _ :: rest -> next rest
      | [] -> Suite.fail ~expected:"a read that takes the marker" ~seen:"none" ~evidence
    in
    next reads

(* A process that ended with the status, and that the root collected. *)
let collected events status =
  let pid place =
    List.find_map (function
      | Reader.Process process when process.place = place -> Some process.pid
      | _ -> None)
      events
  in
  let waits = occurrences events "wait4" in
  List.exists (function
    | Reader.End { place; ending = Exited code } when place <> "0" && code = status ->
      (match pid place with
       | Some pid ->
         List.exists (fun (_, (call : Reader.call)) ->
           call.returned = Some (Value (Int64.of_int pid))) waits
       | None -> false)
    | _ -> false)
    events

(* The modes of the plan test read the fixtures of their project from their working directory. *)
let plan_fixtures ~sources directory =
  make_directory (directory / "tests");
  Unix.symlink (sources / "modules") (directory / "modules");
  Unix.symlink (sources / "tests/fixtures") (directory / "tests/fixtures")

let candidate_read ~tracer ~plan ~sources ~shared:_ directory =
  let directory = Unix.realpath directory in
  plan_fixtures ~sources directory;
  let trace name ~rules mode =
    let trace = directory / (name ^ ".trace") in
    let stdout = directory / (name ^ ".stdout") and stderr = directory / (name ^ ".stderr") in
    let ended, events =
      traced ~tracer ~trace ~calls:[ "read"; "wait4"; "write" ] ~bytes:64 ~rules ~program:plan
        ~arguments:[ mode ] ~directory ~stdout ~stderr ~timeout_ms:60_000
    in
    status ~evidence:stderr (WEXITED 0) ended;
    check ~evidence:stdout "the pass line of the mode"
      (contains (read stdout) "PASS P6 candidate read error precedes nonzero exit\n") (read stdout);
    trace, events
  in
  let baseline, events = trace "baseline" ~rules:[] "--candidate-read-baseline" in
  let occurrence, _ = candidate_site ~evidence:baseline events in
  let injected, events =
    trace "injected" ~rules:[ rule "read" occurrence (Error "EIO") ] "--candidate-read-error"
  in
  (match applied events with
   | [ _, call ]
     when call.returned = Some (Failed "EIO")
          && Option.fold ~none:false ~some:(String.starts_with ~prefix:"pipe:")
               (descriptor_path call) -> ()
   | _ ->
     Suite.fail ~expected:"one failed read of a pipe" ~seen:"another call, or none"
       ~evidence:injected);
  check ~evidence:injected "a child of status 12 that the program collected" (collected events 12)
    "none"

(* planning.md, "The workspace": a file that is read to be copied and cannot be is
   `error system PATH: MESSAGE`. The read that fails comes after the open of the file. *)
let workspace_read ~tracer ~plan ~sources ~shared:_ directory =
  let directory = Unix.realpath directory in
  plan_fixtures ~sources directory;
  let trace name ~rules =
    let fixture = directory / name in
    Unix.mkdir fixture 0o700;
    let trace = directory / (name ^ ".trace") in
    let stdout = directory / (name ^ ".stdout") and stderr = directory / (name ^ ".stderr") in
    let ended, events =
      traced ~tracer ~trace ~calls:[ "read" ] ~bytes:0 ~rules ~program:plan
        ~arguments:[ "--workspace-read"; fixture ] ~directory ~stdout ~stderr ~timeout_ms:60_000
    in
    let file = fixture / "workspace/000-readable" in
    let of_file (_, call) = descriptor_path call = Some file in
    let reads = List.filter of_file (occurrences events "read") in
    ended, events, reads, file, trace, stdout, stderr
  in
  let ended, _, reads, _, baseline, _, stderr = trace "baseline" ~rules:[] in
  status ~evidence:stderr (WEXITED 0) ended;
  text ~evidence:stderr "" (read stderr);
  let occurrence =
    match reads with
    | (occurrence, _) :: _ -> occurrence
    | [] ->
      Suite.fail ~expected:"a read of the workspace file" ~seen:"none" ~evidence:baseline
  in
  let ended, events, _, file, injected, stdout, stderr =
    trace "injected" ~rules:[ rule "read" occurrence (Error "EIO") ]
  in
  (match applied events with
   | [ _, call ]
     when call.returned = Some (Failed "EIO") && descriptor_path call = Some file -> ()
   | _ ->
     Suite.fail ~expected:"one failed read of the workspace file" ~seen:"another call, or none"
       ~evidence:injected);
  text ~evidence:stderr ("error system " ^ file ^ ": Input/output error\n") (read stderr);
  text ~evidence:stdout "" (read stdout);
  status ~evidence:stderr (WEXITED 1) ended

let suite : Suite.t =
  { name = "small";
    arguments = [ "TRACER"; "PROJECTS-TEST"; "REQUEST-TEST"; "PLAN-TEST"; "SOURCES" ];
    cases =
      (function
        | [ tracer; projects; request; plan; sources ] ->
          project_io_cases ~tracer ~projects
          @ [ { Suite.name = "a mount under a modules directory is not looked at";
                run = project_mount ~projects } ]
          @ request_cases ~tracer ~request ~sources
          @ [ { Suite.name = "P6 candidate read error precedes nonzero exit";
                run = candidate_read ~tracer ~plan ~sources };
              { Suite.name = "a workspace file that cannot be read is error system PATH";
                run = workspace_read ~tracer ~plan ~sources } ]
        | _ -> invalid_arg "small takes five arguments") }
