let ( / ) = Filename.concat
let below path directory = String.starts_with ~prefix:(directory ^ "/") path

let failed ~evidence ~expected seen = Suite.fail ~expected ~seen ~evidence

(* Text and files. *)

let read path = In_channel.with_open_bin path In_channel.input_all
let write path bytes = Out_channel.with_open_bin path (fun out -> output_string out bytes)

let append path bytes =
  Out_channel.with_open_gen [Open_wronly; Open_append; Open_binary] 0o600 path (fun out ->
    output_string out bytes)

let text lines = String.concat "" (List.map (fun line -> line ^ "\n") lines)

let lines text =
  match Format_text.lines text with
  | Some lines -> lines
  | None -> failwith (Printf.sprintf "the last line has no LF: %S" text)

(* The places of [part] in [whole], from the left, none within another. *)
let places part whole =
  let size = String.length part in
  let rec from at =
    if at + size > String.length whole then []
    else if String.sub whole at size = part then at :: from (at + size)
    else from (at + 1)
  in
  from 0

let edit path ~from ~into =
  let whole = read path in
  match places from whole with
  | [at] ->
      let after = at + String.length from in
      write path
        (String.sub whole 0 at ^ into ^ String.sub whole after (String.length whole - after))
  | found ->
      failed ~evidence:path ~expected:(Printf.sprintf "%S once" from)
        (Printf.sprintf "%d of them" (List.length found))

let site path part =
  let found =
    List.concat (List.mapi (fun i line ->
      match places part line with
      | [] -> []
      | at :: _ -> [Printf.sprintf "%s:%d:%d" path (i + 1) (at + 1)])
      (String.split_on_char '\n' (read path)))
  in
  match found with
  | [site] -> site
  | _ ->
      failed ~evidence:path ~expected:(Printf.sprintf "one line with %S" part)
        (Printf.sprintf "%d" (List.length found))

let kind_letter : Host_files.kind -> string = function
  | File -> "f"
  | Directory -> "d"
  | Link _ -> "l"
  | Fifo -> "p"
  | Socket -> "s"
  | Device -> "b"

let exists path = match Unix.lstat path with
  | _ -> true
  | exception Unix.Unix_error ((ENOENT | ENOTDIR), _, _) -> false

let entry_line (entry : Host_files.entry) =
  Printf.sprintf "%s %o %s" (kind_letter entry.kind) entry.mode entry.path

let root_line path =
  let stats = Unix.lstat path in
  let kind = if stats.st_kind = S_DIR then "d" else "not-a-directory" in
  Printf.sprintf "%s %o ." kind stats.st_perm

(* Everything under a directory and itself, a line each; nothing when nothing is there. *)
let listing path =
  if path = "" || not (exists path) then []
  else if (Unix.lstat path).st_kind <> S_DIR then [root_line path]
  else root_line path :: List.map entry_line (Host_files.list path)

(* The same, of its own entries only. *)
let names path =
  if path = "" || not (exists path) || (Unix.lstat path).st_kind <> S_DIR then []
  else
    root_line path
    :: List.map (fun name ->
         let stats = Unix.lstat (path / name) in
         let kind =
           match stats.st_kind with
           | S_DIR -> "d" | S_REG -> "f" | S_LNK -> "l" | S_FIFO -> "p" | S_SOCK -> "s"
           | S_CHR | S_BLK -> "b"
         in
         Printf.sprintf "%s %o %s" kind stats.st_perm name)
         (List.sort String.compare (Suite.entries path))

let tree path =
  root_line path
  :: List.map (fun (entry : Host_files.entry) ->
       entry_line entry
       ^ match entry.kind with
         | File -> " " ^ Digest.to_hex (Digest.file (path / entry.path))
         | Link target -> " -> " ^ target
         | _ -> "")
       (Host_files.list path)

(* Expectations. *)

let same what ~expected seen ~evidence =
  if seen <> expected then
    failed ~evidence ~expected:(Printf.sprintf "%s %S" what expected) (Printf.sprintf "%S" seen)

let same_lines what ~expected seen ~evidence =
  if seen <> expected then begin
    let { Host_files.missing; extra } = Host_files.difference ~expected ~seen in
    let quoted list = String.concat ", " (List.map (Printf.sprintf "%S") list) in
    failed ~evidence
      ~expected:(Printf.sprintf "%s: %s" what (if expected = [] then "none" else quoted expected))
      (if missing = [] && extra = [] then "the same in another order: " ^ quoted seen
       else Printf.sprintf "missing [%s], extra [%s]" (quoted missing) (quoted extra))
  end

let same_file ~expected path =
  if read path <> expected then
    failed ~evidence:path ~expected:(Printf.sprintf "%d bytes that the case knows"
      (String.length expected)) (Printf.sprintf "%d bytes that differ" (String.length (read path)))

let absent path =
  if exists path then failed ~evidence:path ~expected:("nothing at " ^ path) "an entry"

let present path =
  if not (exists path && (Unix.lstat path).st_kind = S_REG) then
    failed ~evidence:path ~expected:("a file at " ^ path) "none"

(* The case. *)

type inputs = {
  hlab_build : string;
  hlab_package : string;
  test_command : string;
  toolchains : string;
  cas_test_tool : string;
  tracer : string;
  source : string;
}

let inputs = function
  | [hlab_build; hlab_package; test_command; toolchains; cas_test_tool; tracer; source] ->
      { hlab_build; hlab_package; test_command; toolchains; cas_test_tool; tracer; source }
  | _ -> invalid_arg "Frame.inputs"

type ledger = (string, string list) Hashtbl.t

type case = {
  inputs : inputs;
  directory : string;
  evidence : string;
  project : string;
  valid_settings : string;
  ledger : ledger;
  workspace : string;
  settings : string;
  configuration : string;
  build_config : string;
  package_config : string;
  builder : string;
  packager : string;
  store : string;
  index : string;
  scratch : string;
  passes : string;
  work : string;
  replaced : (string * string) list;
  omitted : string list;
  traced : bool;
  ignored : int list;
  closed_output : bool;
}

type finished = {
  tag : string;
  status : int;
  out : string;
  err : string;
  out_file : string;
  err_file : string;
}

let status_number = function
  | Unix.WEXITED status -> status
  | WSIGNALED signal | WSTOPPED signal ->
      (* The number of the kernel: the signals of the suite are all in this list. *)
      128 + (match List.assoc_opt signal
                     [ Sys.sighup, 1; Sys.sigint, 2; Sys.sigquit, 3; Sys.sigill, 4;
                       Sys.sigabrt, 6; Sys.sigbus, 7; Sys.sigfpe, 8; Sys.sigkill, 9;
                       Sys.sigsegv, 11; Sys.sigpipe, 13; Sys.sigalrm, 14; Sys.sigterm, 15 ]
             with Some number -> number | None -> signal)

(* A cold build of the engine takes a minute. The bound is the harness's own, no assertion. *)
let patience_ms = 400_000
let grace_ms = 10_000

let with_files closed files f =
  let opened = ref [] in
  let keep fd = opened := fd :: !opened; fd in
  Fun.protect ~finally:(fun () -> List.iter Unix.close !opened) (fun () ->
    let stdin, out, err = files in
    let create path = keep (Unix.openfile path [O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC] 0o600) in
    let input = keep (Unix.openfile stdin [O_RDONLY; O_CLOEXEC] 0) in
    let output = create out in
    let output =
      if not closed then output
      else begin
        let reader, writer = Unix.pipe ~cloexec:true () in
        Unix.close reader;
        keep writer
      end
    in
    f input output (create err))

let execute c tag ~program ~stdin arguments =
  let out_file = c.evidence / (tag ^ ".out") and err_file = c.evidence / (tag ^ ".err") in
  let status =
    with_files false (stdin, out_file, err_file) (fun stdin stdout stderr ->
      let command =
        { Host_reaper.program; arguments; environment = []; directory = c.directory;
          stdin; stdout; stderr; ignored = [] } in
      Host_reaper.run command ~grace_ms (fun reaper ->
        match Host_reaper.wait reaper ~until:(Host_clock.after (Host_clock.now ()) patience_ms) with
        | Some ending -> status_number ending.status
        | None -> failed ~evidence:err_file ~expected:(tag ^ " to end") "it still runs"))
  in
  { tag; status; out = read out_file; err = read err_file; out_file; err_file }

let succeed c tag ~program ~stdin arguments =
  let finished = execute c tag ~program ~stdin arguments in
  if finished.status <> 0 || finished.err <> "" then
    failed ~evidence:finished.err_file ~expected:(tag ^ " to succeed in silence")
      (Printf.sprintf "status %d, %S" finished.status finished.err);
  finished

(* The routine tools that the scripts of the toolchains call by name, as
   bootstrap/tests/restrict-path.sh gives them: no compiler of the host is among them. *)
let build_tools =
  [ "sh"; "dirname"; "realpath"; "mkdir"; "mktemp"; "curl"; "sha256sum"; "mv"; "rm"; "cp"; "cat";
    "chmod"; "tar"; "xz"; "env"; "uname" ]

let restricted_path directory =
  Unix.mkdir directory 0o700;
  let host = String.split_on_char ':' (Sys.getenv "PATH") in
  List.iter (fun tool ->
    let usable place = place <> "" && not (Filename.is_relative place) && exists (place / tool) in
    match List.find_opt usable host with
    | Some place -> Unix.symlink (place / tool) (directory / tool)
    | None -> failwith (tool ^ " is not on the PATH of the host: the builds need it"))
    build_tools

let setup inputs directory =
  let directory = Unix.realpath directory in
  List.iter (fun kept ->
    let kept = Unix.realpath kept in
    if directory = kept || below directory kept then
      failwith (directory ^ " is inside " ^ kept ^ ", which the suite only reads"))
    [inputs.source; inputs.toolchains];
  let workspace = directory / "workspace" in
  let project = workspace / "system/corpus-systemtest" in
  let evidence = directory / "evidence" in
  let work = directory / "work" in
  Host_workspace.copy ~source:(Unix.realpath inputs.source) ~destination:workspace;
  Host_workspace.copy
    ~source:(inputs.source / "system/test-cli/tests/acceptance/fixtures/corpus-systemtest")
    ~destination:project;
  List.iter (fun name -> Sys.rename (project / (name ^ ".fixture")) (project / (name ^ ".sexp")))
    ["build"; "test"; "package"];
  List.iter (fun name -> Unix.mkdir (directory / name) 0o700)
    ["evidence"; "work"; "traces"; "scratch"];
  restricted_path (directory / "build-path");
  let limits =
    [ "eval-time-limit-ms 60000"; "eval-memory-limit-bytes 1073741824"; "eval-depth-limit 10000";
      "language-library foundation/sexp-lang" ] in
  let toolchains = Unix.realpath inputs.toolchains in
  let config = directory / "config" in
  Unix.mkdir config 0o700;
  write (config / "build-config")
    (text (("build-engine-config 3" :: limits)
           @ List.map (fun name -> Printf.sprintf "toolchain-root %s %s" name toolchains)
               ["c"; "ocaml"; "rust"]
           @ ["environment PATH " ^ (directory / "build-path"); "environment LC_ALL C"]));
  write (config / "package-config") (text ("package-manager-config 1" :: limits));
  let valid_settings =
    text (("test-config 2" :: limits)
          @ ["capability unprivileged-namespaces present"; "hidden-path " ^ toolchains]) in
  write (config / "settings") valid_settings;
  let c =
    { inputs; directory; evidence; project; valid_settings; ledger = Hashtbl.create 4;
      workspace; settings = config / "settings"; configuration = config / "test-config";
      build_config = config / "build-config"; package_config = config / "package-config";
      builder = inputs.hlab_build; packager = inputs.hlab_package; store = directory / "store";
      index = directory / "index"; scratch = directory / "scratch"; passes = directory / "passes";
      work; replaced = []; omitted = []; traced = false; ignored = [];
      closed_output = false } in
  ignore (succeed c "store-create" ~program:inputs.cas_test_tool ~stdin:"/dev/null"
            ["create"; c.store; "1"; "b3"; "none"]);
  c

let show_toolchains c =
  write c.settings
    (text (List.filter (fun line -> not (String.starts_with ~prefix:"hidden-path " line))
             (lines c.valid_settings)))

(* The nine lines, and those that hide the files of the configuration and the two programs. *)
let configuration_text (c : case) =
  let nine =
    [ "hlab-build", c.builder; "build-config", c.build_config; "hlab-package", c.packager;
      "package-config", c.package_config; "store", c.store; "index", c.index; "passes", c.passes;
      "scratch", c.scratch; "work", c.work ] in
  let named = [c.configuration; c.build_config; c.package_config; c.builder; c.packager] in
  read c.settings
  ^ text
      (List.filter_map (fun (keyword, value) ->
         if List.mem keyword c.omitted then None
         else
           Some (keyword ^ " " ^ Option.value ~default:value (List.assoc_opt keyword c.replaced)))
         nine
       @ List.map (( ^ ) "hidden-path ")
           (List.sort_uniq String.compare (List.map Filename.dirname named)))

let build c tag targets =
  let out = c.directory / (tag ^ ".build") in
  ignore (succeed c tag ~program:c.inputs.hlab_build ~stdin:"/dev/null"
            (["build"; "--config"; c.build_config; "--workspace"; c.workspace; "--store"; c.store;
              "--index"; c.index; "--scratch"; c.scratch; "--trace"; c.directory / "traces" / tag;
              "--out"; out]
             @ targets));
  out

let digests = ref 0

let digest c path =
  incr digests;
  let finished = succeed c (Printf.sprintf "digest-%d" !digests) ~program:c.inputs.cas_test_tool
                   ~stdin:path ["hash-blob"] in
  match lines finished.out with
  | [digest] when String.length digest = 67 && String.starts_with ~prefix:"b3:" digest -> digest
  | _ -> failed ~evidence:finished.out_file ~expected:"b3: and 64 digits" finished.out

let reference c path = Printf.sprintf "blob,%d,%s" (String.length (read path)) (digest c path)

let object_of c path =
  let digest = digest c path in
  c.store / "objects/blob" / String.sub digest 3 2 / digest

(* A request. *)

type result = {
  finished : finished;
  arguments : string list;
  output : string;
  trace : string;
  planned : int option;
  runs : Format_command.output list;
  events : Reader.event list;
  elapsed_ms : int;
}

(* Where a path leads, whether its last components exist or not; for a link that leads nowhere, where
   something would be made through it. *)
let rec resolve path =
  match Unix.realpath path with
  | resolved -> resolved
  | exception Unix.Unix_error ((ENOENT | ENOTDIR), _, _) ->
      let name = Filename.basename path in
      if name = ".." || name = "." then failwith (path ^ ": not resolved");
      if exists path then
        let target = Unix.readlink path in
        resolve (if Filename.is_relative target then Filename.dirname path / target else target)
      else resolve (Filename.dirname path) / name

let writable = ["work"; "passes"; "store"; "index"; "scratch"]

(* The value of an option of a command line that may be wrong. *)
let rec value option = function
  | word :: value :: _ when word = "--" ^ option && not (String.starts_with ~prefix:"--" value) ->
      Some value
  | _ :: rest -> value option rest
  | [] -> None

(* Where each line that names a directory of the request leads, in the configuration that a command
   line names, which may be wrong. Every one is below the directory of the case. *)
let directories c arguments =
  let bytes =
    match value "config" arguments with
    | Some path when not (Filename.is_relative path) && exists path
                     && (Unix.lstat path).st_kind = S_REG -> read path
    | _ -> "" in
  List.filter_map (fun line ->
    match Format_text.cut ' ' line with
    | Some (keyword, path) when List.mem keyword writable && not (Filename.is_relative path) ->
        let resolved = resolve path in
        if not (below resolved c.directory) then
          failed ~evidence:c.directory
            ~expected:(Printf.sprintf "a line %s below the case's directory" keyword) path;
        Some (keyword, resolved)
    | _ -> None)
    (String.split_on_char '\n' bytes)

(* The directories of a request, resolved, "" for one that no line names; the names that the
   request may add to the case's directory. *)
type places = {
  work_ : string;
  passes_ : string;
  parent : string;
  out_ : string;
  store_ : string;
  made : string list;
}

let places_of c arguments =
  let named = directories c arguments in
  let path keyword = Option.value ~default:"" (List.assoc_opt keyword named) in
  let passes_ = path "passes" and work_ = path "work" in
  let made =
    List.filter_map (fun path ->
      if Filename.dirname path = c.directory then Some (Filename.basename path) else None)
      [passes_; path "index"; path "scratch"]
  in
  { work_; passes_; made; store_ = path "store";
    out_ = (if work_ = "" then "" else work_ / "out");
    parent = (if passes_ = "" then "" else Filename.dirname passes_) }

type state = {
  mounts : Host_mounts.t list;
  case_names : string list;
  parent_names : string list;
  work_files : string list;
  pass_files : string list;
  out_files : string list;
  out_made : (int * float) option;  (* which directory it is, and when its last entry was made *)
}

let state c places =
  let mounts = Host_mounts.all () in
  let suite = Host_mounts.under (Filename.dirname c.directory) mounts in
  { mounts = suite @ Host_mounts.namespaces mounts;
    case_names = names c.directory;
    parent_names = names places.parent;
    work_files = listing places.work_;
    pass_files = listing places.passes_;
    out_files = listing places.out_;
    out_made =
      (if places.out_ <> "" && exists places.out_ then
         let found = Unix.lstat places.out_ in Some (found.st_ino, found.st_ctime)
       else None) }

let write_state path state =
  let part title lines = text (("== " ^ title) :: lines) in
  write path
    (part "mounts" (List.map (fun (mount : Host_mounts.t) -> mount.line) state.mounts)
     ^ part "case" state.case_names ^ part "parent of passes" state.parent_names
     ^ part "work" state.work_files ^ part "passes" state.pass_files
     ^ part "out" state.out_files)

let verb_word : Format_command.verb -> string = function
  | Hit -> "hit"
  | Pass -> "pass"
  | Failure -> "failure"
  | Infrastructure_error -> "infrastructure-error"
  | Timeout -> "timeout"

(* The N of the line `planned N`, and the lines of the runs, which are all that follows it. *)
let runs_of arguments finished =
  let evidence = finished.out_file in
  let labels = List.filter Format_text.is_label arguments in
  let node text =
    match String.split_on_char ',' text with
    | ["node"; size; digest] ->
        Format_text.is_decimal size && String.length digest = 67
        && String.starts_with ~prefix:"b3:" digest
    | _ -> false
  in
  let of_a_program line =
    match String.split_on_char ' ' line with
    | [("executed" | "failed"); label; action; key] ->
        Format_text.is_label label && Format_text.is_name action && String.length key = 64
    | ("rejected" | "skipped") :: label :: _ -> Format_text.is_label label
    | ["package"; label; reference] -> Format_text.is_label label && node reference
    | ["candidate"; reference] -> node reference
    | _ -> false
  in
  let by_name line =
    match String.split_on_char ' ' line with
    | ["by-name"; label] -> labels = [] && Format_text.is_label label
    | _ -> false
  in
  let asked = function
    | Format_command.Run { label; _ } | Unavailable { label; _ } ->
        labels = [] || List.mem label labels
    | Other _ -> false
  in
  let hit line = match Format_command.output (line ^ "\n") with
    | Ok [Run { verb = Hit; _ }] -> true
    | _ -> false
  in
  match Format_command.request ~status:finished.status finished.out with
  | Error reason -> failed ~evidence ~expected:"the standard output of a request" reason
  | Ok { programs; planned; runs; unended = _ } ->
      if not (List.for_all (fun line -> hit line || of_a_program line || by_name line) programs)
      then failed ~evidence ~expected:"the lines of the two programs before planned" "another line";
      if not (List.for_all asked runs) then
        failed ~evidence ~expected:"the lines of the runs asked after planned" "another line";
      planned, runs

(* The environments that a run has streams for: those that its report starts, and those that the
   scenario declares and does not start in this test. *)
let environments label report =
  let started =
    if not (exists report) then []
    else
      List.filter_map (fun line ->
        match String.split_on_char ' ' line with
        | [_; "operation"; _; "start"; name] when String.length name > 2 ->
            Some (String.sub name 1 (String.length name - 2))
        | _ -> None)
        (String.split_on_char '\n' (read report))
  in
  let declared =
    match label with
    | "build-systemtest:distribution" -> ["moved"; "incomplete"; "builds"]
    | "build-systemtest:inspector" -> ["probe"]
    | _ -> []
  in
  List.sort_uniq String.compare (started @ declared)

let run_place label test =
  match String.split_on_char ':' label with
  | [project; scenario] -> [project; project / scenario; project / scenario / test]
  | _ -> invalid_arg label

(* "The listing after a request": its files. *)
let check_files c tag ~killed ~status arguments runs places before after ~evidence =
  let exactly what expected seen =
    same_lines (tag ^ ": " ^ what) ~expected:(List.sort_uniq String.compare expected)
      (List.sort String.compare seen) ~evidence in
  (match Host_mounts.difference ~before:before.mounts ~after:after.mounts with
   | { added = []; removed = [] } -> ()
   | { added; removed } ->
       failed ~evidence ~expected:"the mounts of before"
         (Printf.sprintf "%d added, %d removed" (List.length added) (List.length removed)));
  let own line = List.exists (fun name -> String.ends_with ~suffix:(" " ^ name) line) places.made in
  let others = List.filter (fun line -> not (own line)) in
  exactly "the case's directory" (others before.case_names) (others after.case_names);
  exactly "the parent of passes" (others before.parent_names) (others after.parent_names);
  if status <> 0 && after.out_made = before.out_made then begin
    (* Refused before anything was removed: nothing at all has changed. *)
    exactly "work, untouched" before.work_files after.work_files;
    exactly "passes, untouched" before.pass_files after.pass_files;
    exactly "the output, untouched" before.out_files after.out_files;
    false
  end else begin
    let asked = List.filter Format_text.is_label arguments in
    let labels =
      if asked <> [] then asked
      else
        List.filter_map (function
          | Format_command.Run { label; _ } | Unavailable { label; _ } -> Some label
          | Other _ -> None) runs in
    let expected_reports =
      List.concat_map (fun label ->
        match String.split_on_char ':' label with
        | [project; scenario] -> [project; project ^ "." ^ scenario]
        | _ -> [])
        labels in
    List.iter (fun line ->
      let path = List.nth (String.split_on_char ' ' line) 2 in
      let expected =
        List.mem path ["."; "requests"; "package"; "out"]
        || below path "out" || path = "trace" && String.starts_with ~prefix:"f " line
        || below path "requests" && List.mem line before.work_files
        || List.exists (fun name -> path = "requests" / (name ^ ".report")) expected_reports
        || killed && (path = "run" || below path "run")
      in
      if not expected then
        failed ~evidence
          ~expected:"in work: requests, their reports, an empty package, out and trace" line)
      after.work_files;
    let passed = List.filter_map (function
      | Format_command.Run { verb = Pass; key; _ } when key <> "by-name" -> Some key
      | _ -> None) runs in
    if after.pass_files = [] then begin
      if passed <> [] || List.exists (function
           | Format_command.Run { verb = Hit; _ } -> true | _ -> false) runs
      then failed ~evidence ~expected:"an index of passes" "none"
    end else begin
      let known =
        if before.pass_files = [] then []
        else Option.value ~default:[] (Hashtbl.find_opt c.ledger places.passes_) in
      let keys = List.sort_uniq String.compare (known @ passed) in
      let entry key = "f 600 entries" / String.sub key 0 2 / key in
      exactly "the index of passes"
        (["d 700 ."; "d 700 entries"; "d 700 tmp"; "f 600 format"]
         @ List.concat_map (fun key -> ["d 700 entries" / String.sub key 0 2; entry key]) keys)
        after.pass_files;
      same "the format of the index" ~expected:Format_pass_entry.format
        (read (places.passes_ / "format")) ~evidence;
      Hashtbl.replace c.ledger places.passes_ keys
    end;
    let run_files (label, test, available, stated) =
      let directories = run_place label test in
      let directory = List.nth directories 2 in
      let files =
        if not available then []
        else
          ["stdout"; "stderr"; "report"]
          @ (if stated || exists (places.out_ / directory / "statement") then ["statement"] else [])
          @ List.concat_map (fun name ->
              ["environment-" ^ name ^ ".stdout"; "environment-" ^ name ^ ".stderr"])
              (environments label (places.out_ / directory / "report")) in
      List.map (( ^ ) "d 700 ") directories
      @ List.map (fun name -> "f 644 " ^ (directory / name)) files
    in
    exactly "the output"
      ("d 700 ."
       :: List.concat_map run_files
            (List.filter_map (function
                 | Format_command.Run { verb; label; test; _ } ->
                     Some (label, test, true, List.mem verb [Hit; Pass; Failure])
                 | Unavailable { label; test; _ } -> Some (label, test, false, false)
                 | Other _ -> None)
                 runs))
      after.out_files;
    true
  end

(* The trace of a request. *)

let creating = ["clone"; "clone3"; "fork"; "vfork"]
let opening = ["open"; "openat"; "openat2"; "creat"]

let naming =
  ["mkdir"; "mkdirat"; "symlink"; "symlinkat"; "link"; "linkat"; "mknod"; "mknodat"; "rename";
   "renameat"; "renameat2"]

let recorded_calls = creating @ opening @ naming @ ["chdir"; "fchdir"; "flock"]

let normal path =
  let rec go kept = function
    | [] -> "/" ^ String.concat "/" (List.rev kept)
    | ("" | ".") :: rest -> go kept rest
    | ".." :: rest -> go (match kept with [] -> [] | _ :: kept -> kept) rest
    | name :: rest -> go (name :: kept) rest
  in
  go [] (String.split_on_char '/' path)

(* The paths that a call names, each from the descriptor before it or from the directory. *)
let paths directory (call : Reader.call) =
  let rec go from = function
    | Reader.Descriptor (_, target) :: rest -> go (Option.value ~default:directory target) rest
    | Text path :: rest ->
        normal (if Filename.is_relative path then from / path else path) :: go directory rest
    | _ :: rest -> go directory rest
    | [] -> []
  in
  go directory call.arguments

let succeeded (call : Reader.call) =
  match call.returned with Some (Value _ | Opened _) -> true | Some (Failed _) | None -> false

(* The calls of a process, each with the working directory that it is made in. *)
let located directory calls =
  let step (directory, before) (call : Reader.call) =
    let next =
      match call.name, call.arguments with
      | "chdir", _ when succeeded call -> List.hd (paths directory call)
      | "fchdir", Descriptor (_, Some target) :: _ when succeeded call -> target
      | _ -> directory
    in
    (next, (directory, call) :: before)
  in
  List.rev (snd (List.fold_left step (directory, []) calls))

let program_of events place =
  List.find_map (function
    | Reader.Exec found when found.place = place -> Some found.path
    | _ -> None)
    events

(* The processes that one created, in the order in which it did. *)
let created events place =
  List.filter_map (fun (call : Reader.call) ->
    match call.returned with
    | Some (Value pid) when List.mem call.name creating && Int64.compare pid 0L > 0 ->
        List.find_map (function
          | Reader.Process found
            when Int64.of_int found.pid = pid && Filename.remove_extension found.place = place ->
              Some (call.index, found.place)
          | _ -> None)
          events
    | _ -> None)
    (Reader.calls events place)

let o_creat = 0o100L
let o_excl = 0o200L

(* Whether a call that opens has one of these flags: its flags are its first number, before the
   mode. *)
let flag bits (call : Reader.call) =
  match List.find_map (function Reader.Number flags -> Some flags | _ -> None) call.arguments with
  | Some flags -> Int64.logand flags bits <> 0L
  | None -> false

(* Whether an openat2 may create or write. One whose flags the tracer could not read may. *)
let may_write (call : Reader.call) =
  let o_accmode = 0o3L and o_trunc = 0o1000L in
  let writing = Int64.logor o_accmode (Int64.logor o_creat o_trunc) in
  match List.find_map (function Reader.Open_how { flags; _ } -> Some flags | _ -> None)
          call.arguments with
  | Some flags -> Int64.logand flags writing <> 0L
  | None -> true

(* "files elsewhere": what the command, the holder and the supervisor create. *)
let check_creations c events places ~evidence =
  let store = places.store_ in
  let allowed = List.filter (( <> ) "") [places.work_; places.passes_; places.parent] in
  (* The store's library publishes the files of a pass in the process of the command: a new file
     of its temporary directory, the shard, and the object by a link. *)
  let published (call : Reader.call) path =
    let name = Filename.basename path and directory = Filename.dirname path in
    let blobs = store / "objects/blob" in
    store <> ""
    && match call.name with
       | "openat" -> directory = store / "tmp" && flag o_excl call
       | "mkdir" -> directory = blobs && String.length name = 2
       | "linkat" ->
           String.length name = 67 && String.starts_with ~prefix:"b3:" name
           && directory = blobs / String.sub name 3 2
       | _ -> false
  in
  let rec check level directory place =
    List.iter (fun (directory, (call : Reader.call)) ->
      let creates =
        List.mem call.name naming
        || call.name = "creat"
        || (if call.name = "openat2" then may_write call
            else List.mem call.name opening && flag o_creat call) in
      if creates && succeeded call then begin
        let path =
          match call.returned, List.rev (paths directory call) with
          | Some (Opened (_, Some target)), _ -> target
          | _, last :: _ -> last
          | _ -> failed ~evidence ~expected:"the path of a creation" call.name
        in
        if not (List.exists (fun allowed -> path = allowed || below path allowed) allowed
                || level = 0 && published call path) then
          failed ~evidence ~expected:"nothing created outside the directories of the request"
            (Printf.sprintf "%s by %s: %s" path place call.name)
      end)
      (located directory (Reader.calls events place));
    if level < 2 then
      List.iter (fun (_, child) ->
        if program_of events child = None then check (level + 1) directory child)
        (created events place)
  in
  check 0 c.workspace "0"

(* A live request. *)

type live = {
  case : case;
  tag_ : string;
  command_ : Host_process.identity;
  limit_ : Host_clock.instant;
  syscalls : string;
  beside_ : unit -> Host_process.t list;
}

let command live = live.command_
let limit live = live.limit_
let beside live = live.beside_ ()
let run_directory live = Unix.realpath live.case.work / "run"

(* The tracer holds the command for this time before it starts, so that the harness, which looks
   every 20 ms, has its identity before it can end. *)
let start_delay_ms = 250

let start_command c tag arguments ~killed f =
  let syscalls = c.evidence / (tag ^ ".syscalls") in
  let out_file = c.evidence / (tag ^ ".out") and err_file = c.evidence / (tag ^ ".err") in
  let program, arguments =
    if not c.traced then (c.inputs.test_command, arguments)
    else
      ( c.inputs.tracer,
        ["--output"; syscalls; "--calls"; String.concat "," recorded_calls; "--rule";
         Printf.sprintf "0:execve:1:delay=%d" start_delay_ms; "--"; c.inputs.test_command]
        @ arguments )
  in
  let status, elapsed_ms, given =
    with_files c.closed_output ("/dev/null", out_file, err_file) (fun stdin stdout stderr ->
      let began = Host_clock.now () in
      let limit_ = Host_clock.after began patience_ms in
      Host_reaper.run
        { program; arguments; environment = []; directory = c.workspace; stdin; stdout; stderr;
          ignored = c.ignored } ~grace_ms (fun reaper ->
        let command_ =
          if not c.traced then Host_reaper.started reaper
          else
            match Host_reaper.traced reaper ~until:(Host_clock.after began grace_ms) with
            | Some command -> command
            | None ->
                failed ~evidence:err_file ~expected:"the command under the tracer" "no process"
        in
        let beside_ () =
          if c.traced then Host_reaper.others reaper else Host_reaper.descendants reaper in
        let given = f { case = c; tag_ = tag; command_; limit_; syscalls; beside_ } in
        let ended =
          match Host_process.wait_end command_ ~until:limit_ with
          | Some seen -> seen.seen
          | None -> failed ~evidence:err_file ~expected:(tag ^ " to end") "it still runs"
        in
        (* At the end of the command, not of the tracer, which waits for what was left. *)
        let left = beside_ () in
        write (c.evidence / (tag ^ ".left")) (text (List.map Host_process.describe left));
        if left <> [] && not killed then
          failed ~evidence:(c.evidence / (tag ^ ".left"))
            ~expected:"no process left when the command ended"
            (String.concat "; " (List.map Host_process.describe left));
        match Host_reaper.wait reaper ~until:(Host_clock.after ended grace_ms) with
        | Some ending ->
            (status_number ending.status,
             Int.div ((ended :> int) - (began :> int)) 1_000_000, given)
        | None -> failed ~evidence:syscalls ~expected:"the tracer to end after the command"
                    "it still waits"))
  in
  let events = if c.traced then Reader.read syscalls else [] in
  ({ tag; status; out = read out_file; err = read err_file; out_file; err_file }, events,
   elapsed_ms, given)

let perform c tag arguments ~killed f =
  let places = places_of c arguments in
  let before = state c places in
  write_state (c.evidence / (tag ^ ".before")) before;
  write (c.evidence / (tag ^ ".arguments")) (text arguments);
  let finished, events, elapsed_ms, given = start_command c tag arguments ~killed f in
  let after = state c places in
  let evidence = c.evidence / (tag ^ ".after") in
  write_state evidence after;
  let planned, runs = runs_of arguments finished in
  let taken =
    check_files c tag ~killed ~status:finished.status arguments runs places before after
      ~evidence in
  if c.traced then
    check_creations c events places ~evidence:(c.evidence / (tag ^ ".syscalls"));
  (* The next request on this work directory removes both: what a case reads is a copy. *)
  let output = c.evidence / (tag ^ ".output") and trace = c.evidence / (tag ^ ".trace") in
  if taken then begin
    Host_workspace.copy ~source:places.out_ ~destination:output;
    let source = places.work_ / "trace" in
    if exists source then write trace (read source)
  end;
  ({ finished; arguments; output; trace; planned; runs; events; elapsed_ms }, given)

let raw c tag arguments = fst (perform c tag arguments ~killed:false (fun _ -> ()))

let command_line (c : case) labels =
  write c.configuration (configuration_text c);
  "run" :: "--config" :: c.configuration :: labels

let request c tag labels = raw c tag (command_line c labels)
let during c tag labels ~killed f = perform c tag (command_line c labels) ~killed f

(* What a result must be. *)

let expect_status r status =
  if r.finished.status <> status then
    failed ~evidence:r.finished.err_file
      ~expected:(Printf.sprintf "%s to exit with %d" r.finished.tag status)
      (Printf.sprintf "%d, %S" r.finished.status r.finished.err)

let diagnostics r expected =
  same (r.finished.tag ^ ": standard error") ~expected:(text expected) r.finished.err
    ~evidence:r.finished.err_file

let runs r expected =
  let line = function
    | Format_command.Run { verb; label; test; _ } ->
        String.concat " " [verb_word verb; label; test]
    | Unavailable { label; test; capability; _ } ->
        String.concat " " ["unavailable"; label; test; capability]
    | Other line -> line
  in
  same_lines (r.finished.tag ^ ": runs") ~expected (List.map line r.runs)
    ~evidence:r.finished.out_file

let keys r =
  List.filter_map (function
    | Format_command.Run { key; _ } | Unavailable { key; _ } -> Some key
    | Other _ -> None) r.runs

let directory_of_run r ~label ~test = r.output / List.nth (run_place label test) 2

let result_files directory expected =
  same_lines "the files of the run" ~expected:(List.sort String.compare expected)
    (List.sort String.compare (Suite.entries directory)) ~evidence:directory

let statement directory ~class_ ~reason =
  let path = directory / "statement" in
  same "the statement"
    ~expected:(text (["test-statement 1"; "class " ^ class_]
                     @ match reason with Some reason -> ["reason " ^ reason] | None -> []))
    (read path) ~evidence:path

let report directory =
  let path = directory / "report" in
  match Format_report.read (read path) with
  | Ok report -> report
  | Error reason -> failed ~evidence:path ~expected:"a report" reason

let logged directory message =
  let holds (event : Format_report.event) = event.body = Log message in
  if not (List.exists holds (report directory).events) then
    failed ~evidence:(directory / "report") ~expected:(Printf.sprintf "the log %S" message) "none"

let no_output r =
  same (r.finished.tag ^ ": standard output") ~expected:"" r.finished.out
    ~evidence:r.finished.out_file

(* The lock, in /proc/locks: MAJOR:MINOR:INODE, the device in hexadecimal and as mountinfo has it,
   which is not always that of stat. *)
let locked directory =
  let directory = Unix.realpath directory in
  let holds (mount : Host_mounts.t) =
    mount.point = "/" || mount.point = directory || below directory mount.point in
  let device =
    List.fold_left (fun (point, device) (mount : Host_mounts.t) ->
      if holds mount && String.length mount.point >= String.length point
      then (mount.point, mount.device) else (point, device))
      ("", "") (Host_mounts.all ())
    |> snd in
  let place =
    match List.map int_of_string (String.split_on_char ':' device) with
    | [major; minor] -> Printf.sprintf "%02x:%02x:%d" major minor (Unix.stat directory).st_ino
    | _ -> failwith (directory ^ ": in no mount")
  in
  List.exists (fun line ->
    let fields = String.split_on_char ' ' line in
    List.mem "FLOCK" fields && List.mem place fields)
    (String.split_on_char '\n' (read "/proc/locks"))

let nothing_left (c : case) =
  let work = Unix.realpath c.work in
  if locked work then
    failed ~evidence:"/proc/locks" ~expected:"the work directory unlocked" "a lock";
  absent (work / "run");
  if exists (work / "package") then
    same_lines "WORK/package" ~expected:[] (Suite.entries (work / "package"))
      ~evidence:(work / "package");
  match Host_mounts.under work (Host_mounts.all ()) with
  | [] -> ()
  | mount :: _ -> failed ~evidence:work ~expected:"nothing mounted there" mount.line

let refused c r diagnostic =
  expect_status r 2;
  diagnostics r ["error " ^ diagnostic];
  no_output r;
  (* [request] compared an output that was there with what it was. *)
  absent r.output;
  absent r.trace;
  nothing_left c

let nothing_planned c r =
  runs r [];
  nothing_left c;
  absent c.passes;
  same_lines "the output" ~expected:[] (Suite.entries r.output) ~evidence:r.output

let no_actions r =
  if exists r.trace then
    List.iter (fun line ->
      if List.exists (fun prefix -> String.starts_with ~prefix line) ["request "; "result "] then
        failed ~evidence:r.trace ~expected:"no build action" line)
      (String.split_on_char '\n' (read r.trace));
  List.iter (fun line ->
    match String.split_on_char ' ' line with
    | ("executed" | "failed" | "skipped" | "rejected") :: _ ->
        failed ~evidence:r.finished.out_file ~expected:"no build action" line
    | _ -> ())
    (String.split_on_char '\n' r.finished.out)

type step = Child of string | Made_run_directory | Executed_runner

let step_name = function
  | Child name -> "child " ^ name
  | Made_run_directory -> "made run directory"
  | Executed_runner -> "executed runner"

let steps c r expected =
  let evidence = c.evidence / (r.finished.tag ^ ".syscalls") in
  if r.events = [] then invalid_arg "Frame.steps: the request was not traced";
  let work = resolve c.work in
  let forbidden = [resolve c.index; resolve c.scratch; work / "trace"] in
  let run = work / "run" in
  let children = created r.events "0" in
  let of_command =
    List.concat_map (fun (directory, (call : Reader.call)) ->
      if List.mem call.name opening then
        List.iter (fun path ->
          if List.exists (fun place -> path = place || below path place) forbidden then
            failed ~evidence ~expected:"nothing of the engine opened by the command" path)
          (paths directory call
           @ match call.returned with Some (Opened (_, Some target)) -> [target] | _ -> []);
      match List.assoc_opt call.index children with
      | Some child ->
          [Child (match program_of r.events child with
             | None -> "holder"
             | Some path when path = c.builder -> "build"
             | Some path when path = c.packager -> "package"
             | Some path -> path)]
      | None when (call.name = "mkdir" || call.name = "mkdirat") && paths directory call = [run] ->
          [Made_run_directory]
      | None -> [])
      (located c.workspace (Reader.calls r.events "0")) in
  let runners =
    List.filter_map (function
      | Reader.Exec { path; _ } when String.starts_with ~prefix:"../in/runner/" path ->
          Some Executed_runner
      | _ -> None) r.events in
  same_lines (r.finished.tag ^ ": what was started") ~expected:(List.map step_name expected)
    (List.map step_name (of_command @ runners)) ~evidence

(* A live run. *)

type role = Cli | Holder | Supervisor | Runner | Helper | First | Command | Background

type snapshot = {
  processes : (role * Host_process.identity) list;
  record : string;
  namespaces : string list;
  held : Unix.file_descr list;
}

let process snapshot role =
  match List.assoc_opt role snapshot.processes with
  | Some identity -> identity
  | None -> invalid_arg "Frame.process: the snapshot has no such process"

let kill snapshot role =
  let at = Host_clock.now () in
  match Host_process.signal (process snapshot role) Sys.sigkill with
  | Sent -> at
  | Ended | Another _ -> failwith "the process to kill had ended"

let gone snapshot =
  List.iter (fun (_, identity) ->
    match Host_process.find identity with
    | Some found when not found.ended ->
        failed ~evidence:"/proc" ~expected:"no process of the run" (Host_process.describe found)
    | _ -> ())
    snapshot.processes;
  match Host_namespaces.members snapshot.namespaces with
  | [] -> List.iter Unix.close snapshot.held
  | (found, _) :: _ ->
      failed ~evidence:"/proc" ~expected:"no process in a namespace of the run"
        (Host_process.describe found)

let optional path =
  match read path with
  | bytes -> bytes
  | exception Sys_error _ when not (exists path) -> ""

(* Look until [ready], while the command lives. *)
let await live what ready =
  let look () =
    if ready () then Some true
    else if not (Host_process.lives live.command_) then Some false
    else None
  in
  match Host_clock.look ~every_ms:20 ~until:live.limit_ look with
  | Some { value = true; _ } -> ()
  | Some _ | None ->
      failed ~evidence:(live.case.evidence / (live.tag_ ^ ".err")) ~expected:what
        "the command ended, or the time did"

let only_child what identity =
  match Host_process.children identity with
  | [child] -> child.identity
  | children ->
      failed ~evidence:"/proc" ~expected:("one child: " ^ what)
        (Printf.sprintf "%d" (List.length children))

(* The place in the trace of a process that lives. *)
let place_of live (identity : Host_process.identity) =
  let written = read live.syscalls in
  let whole = String.sub written 0 (String.rindex written '\n') in
  List.find_map (fun line ->
    if not (String.starts_with ~prefix:"process " line) then None
    else match Reader.event_of_line line with
      | Process { place; pid } when pid = identity.pid -> Some place
      | _ -> None)
    (List.rev (String.split_on_char '\n' whole))

let snapshot live ~whole =
  let evidence = run_directory live / "supervision" in
  let refuse expected = failed ~evidence ~expected in
  let bytes = read evidence in
  let record =
    match Format_supervision.read bytes with
    | Record record -> record
    | Other_version _ | No_record -> refuse "a supervision record" (Printf.sprintf "%S" bytes) in
  same "the boot of the record" ~expected:(read "/proc/sys/kernel/random/boot_id")
    (record.boot ^ "\n") ~evidence;
  let living pid =
    match Host_process.read pid with
    | Some found when not found.ended -> found
    | _ -> refuse "the live processes of the record" (Printf.sprintf "%d has ended" pid) in
  let supervisor = living record.supervisor and holder = living record.holder in
  if string_of_int supervisor.identity.start <> record.start
     || supervisor.parent <> record.holder || holder.parent <> live.command_.pid then
    refuse "the supervisor under the holder, under the command" (Host_process.describe supervisor);
  let runner = only_child "the runner" supervisor.identity in
  let run = [Cli, live.command_; Holder, holder.identity; Supervisor, supervisor.identity;
             Runner, runner] in
  let processes =
    if not whole then run
    else begin
      let helper = only_child "the helper" runner in
      let first = only_child "the first process" helper in
      let command = only_child "the command of the environment" first in
      let background = only_child "the shell that it left behind" command in
      run @ [Helper, helper; First, first; Command, command; Background, background]
    end in
  (* The tracer saw each created by the one before it. *)
  if live.case.traced then
    ignore (List.fold_left (fun parent (_, identity) ->
      match place_of live identity with
      | Some place when parent = "" || Filename.remove_extension place = parent -> place
      | Some place -> refuse ("a process created by " ^ parent) place
      | None -> refuse "a process that the tracer saw" (string_of_int identity.pid))
      "" processes);
  let namespaces_of identity =
    match Host_namespaces.read identity with
    | Namespaces found -> found
    | Ended | Refused -> refuse "the namespaces of a live process" (string_of_int identity.pid) in
  let seen = namespaces_of supervisor.identity in
  same "the namespaces of the record"
    ~expected:(Printf.sprintf "pid:[%s] user:[%s] ipc:[%s]" record.pid_namespace
                 record.user_namespace record.ipc_namespace)
    (String.concat " " [seen.pid; seen.user; seen.ipc]) ~evidence;
  if List.length (List.filter (fun name -> name <> seen.mnt) (Host_namespaces.foreign seen)) <> 3
  then refuse "namespaces that are not the host's" "one of the host";
  if whole && (namespaces_of (List.assoc Command processes)).mnt = (Host_namespaces.own ()).mnt then
    refuse "a mount namespace of the command" "that of the host";
  (* A descriptor of each namespace keeps the kernel from giving its number again. *)
  let hold (names, held) (_, (identity : Host_process.identity)) =
    let foreign = Host_namespaces.foreign (namespaces_of identity) in
    List.fold_left (fun (names, held) name ->
      if List.mem name names then (names, held)
      else
        let kind = String.sub name 0 (String.index name ':') in
        let fd = Unix.openfile (Printf.sprintf "/proc/%d/ns/%s" identity.pid kind)
                   [O_RDONLY; O_CLOEXEC] 0 in
        (name :: names, fd :: held))
      (names, held) foreign
  in
  let namespaces, held = List.fold_left hold ([], []) processes in
  List.iter (fun (_, identity) ->
    if not (Host_process.lives identity) then
      refuse "the processes of the run alive" (Printf.sprintf "%d ended" identity.pid))
    processes;
  { processes; record = bytes; namespaces; held }

let at_runner live =
  let run = run_directory live in
  await live "the runner to call the procedure of the test" (fun () ->
    optional (run / "supervision") <> ""
    && List.exists (String.ends_with ~suffix:" called")
         (String.split_on_char '\n' (optional (run / "out/report"))));
  snapshot live ~whole:false

let gate live = run_directory live / "work/backend/environments/1"

let at_gate live ~after =
  let run = run_directory live in
  let stream name = run / "out" / ("environment-box." ^ name) in
  await live "the command of the fixture to wait" (fun () ->
    let record = optional (run / "supervision") in
    record <> "" && Some record <> after && exists (gate live / "ready")
    && optional (stream "stdout") <> "" && optional (stream "stderr") <> "");
  same_file ~expected:"gate stdout\n" (stream "stdout");
  same_file ~expected:"gate stderr\n" (stream "stderr");
  if not (locked live.case.work) then
    failed ~evidence:"/proc/locks" ~expected:"the lock of the work directory during a run" "none";
  (* Both shells of the fixture loop until their pipe is there, then block on it. *)
  List.iter (fun name -> Unix.mkfifo (gate live / name) 0o600) ["release"; "child-gate"];
  snapshot live ~whole:true

let release_gate live =
  let path = gate live / "release" in
  let opened () =
    match Unix.openfile path [O_WRONLY; O_NONBLOCK; O_CLOEXEC] 0 with
    | fd -> Some fd
    | exception Unix.Unix_error (ENXIO, _, _) -> None  (* nobody reads it yet *)
  in
  match Host_clock.look ~every_ms:20 ~until:(Host_clock.after (Host_clock.now ()) 5_000) opened with
  | Some { value = fd; _ } ->
      ignore (Unix.write_substring fd "resume\n" 0 7);
      Unix.close fd
  | None -> failed ~evidence:path ~expected:"the command of the fixture at its pipe" "no reader"

(* The program between the command and the engine. *)

type change =
  | Quiet
  | Trace of string
  | Refuse of string
  | Replace_source of { file : string; from : string; into : string }
  | Remove_object of string
  | Corrupt_object of string
  | Replace_artifact of { label : string; artifact : string; reference : string }

type proxy = { place : string; engine : string }

let proxy_name = "hlab-build-proxy"
let program proxy = proxy.place / proxy_name

let proxy (c : case) name =
  let own = Filename.dirname (Unix.realpath Sys.argv.(0)) in
  let place = c.directory / name in
  Unix.mkdir place 0o700;
  List.iter (fun (from, into) ->
    write (place / into) (read (own / from));
    Unix.chmod (place / into) (Unix.stat (own / from)).st_perm)
    [ "checks", proxy_name; "checks-real", "checks-real"; "libc.so.6", "libc.so.6";
      "libm.so.6", "libm.so.6"; "ld-linux-x86-64.so.2", "ld-linux-x86-64.so.2" ];
  { place; engine = c.inputs.hlab_build }

let change_line = function
  | Quiet -> "quiet"
  | Trace path -> Printf.sprintf "trace %S" path
  | Refuse line -> Printf.sprintf "refuse %S" line
  | Replace_source { file; from; into } -> Printf.sprintf "replace-source %S %S %S" file from into
  | Remove_object path -> Printf.sprintf "remove-object %S" path
  | Corrupt_object path -> Printf.sprintf "corrupt-object %S" path
  | Replace_artifact { label; artifact; reference } ->
      Printf.sprintf "replace-artifact %S %S %S" label artifact reference

let change_of_line line =
  let word, rest = Option.value ~default:(line, "") (Format_text.cut ' ' line) in
  let one make = Scanf.sscanf rest "%S%!" make in
  let three make = Scanf.sscanf rest "%S %S %S%!" make in
  match word with
  | "quiet" -> Quiet
  | "trace" -> one (fun path -> Trace path)
  | "refuse" -> one (fun line -> Refuse line)
  | "replace-source" -> three (fun file from into -> Replace_source { file; from; into })
  | "remove-object" -> one (fun path -> Remove_object path)
  | "corrupt-object" -> one (fun path -> Corrupt_object path)
  | "replace-artifact" ->
      three (fun label artifact reference -> Replace_artifact { label; artifact; reference })
  | _ -> failwith ("proxy.plan: unknown line: " ^ line)

let record_of proxy = proxy.place / "record"

let plan proxy changes =
  write (record_of proxy) "";
  write (proxy.place / "proxy.plan")
    (text (("engine " ^ proxy.engine) :: ("record " ^ record_of proxy)
           :: List.map change_line changes))

let recorded proxy = lines (read (record_of proxy))

let recorded_of_nothing c proxy arguments =
  plan proxy [Refuse "only recorded"];
  let finished =
    (* Where the command starts the engine: the shell of the launcher adds PWD. *)
    execute { c with directory = c.workspace } (Filename.basename proxy.place ^ "-given-nothing") ~program:(program proxy)
      ~stdin:"/dev/null" arguments in
  if finished.status <> 1 || finished.err <> "only recorded\n" then
    failed ~evidence:finished.err_file ~expected:"the proxy to record and refuse"
      (Printf.sprintf "%d, %S" finished.status finished.err);
  recorded proxy

(* The artifact report (build-engine/docs/formats.md, "Artifact report"): the reference of one blob
   is replaced, and every other byte kept. *)
let replace_artifact path ~label ~artifact ~reference =
  let bytes = Bytes.of_string (read path) in
  let at = ref 0 in
  let take count =
    if count < 0 || count > Bytes.length bytes - !at then failwith (path ^ ": truncated");
    at := !at + count;
    !at - count
  in
  let u8 () = Bytes.get_uint8 bytes (take 1) in
  let u32 () = Int32.to_int (Bytes.get_int32_le bytes (take 4)) land 0xffff_ffff in
  let str () = let size = u32 () in Bytes.sub_string bytes (take size) size in
  let skip () = ignore (str ()) in
  let tag what accepted =
    let tag = u8 () in
    if List.mem tag accepted then tag else failwith (Printf.sprintf "%s: %s %d" path what tag) in
  let each f = for _ = 1 to u32 () do f () done in
  let size, digest =
    match String.split_on_char ',' reference with
    | ["blob"; size; digest] when String.starts_with ~prefix:"b3:" digest -> (
        match int_of_string_opt size, Format_text.of_hex (String.sub digest 3 64) with
        | Some size, Some digest -> (size, digest)
        | _ -> failwith reference)
    | _ -> failwith reference in
  let replaced = ref 0 in
  if Bytes.sub_string bytes (take 6) 6 <> "HBLD\007\001" then failwith (path ^ ": wrong header");
  skip ();
  each (fun () ->
    let target = str () in
    if tag "producer" [0; 1] = 1 then (skip (); skip ());
    each (fun () ->
      let name = str () in
      if tag "kind" [1; 2; 3; 4] = 4 then (skip (); skip ());
      skip ();
      if tag "abi" [0; 1] = 1 then skip ();
      ignore (u8 ());
      let place = take 42 in
      if target = label && name = artifact then begin
        if Bytes.get_uint8 bytes place <> 1 || Bytes.get_uint8 bytes (place + 9) <> 1 then
          failwith (path ^ ": the artifact is not a BLAKE3 blob");
        Bytes.set_int64_le bytes (place + 1) (Int64.of_int size);
        Bytes.blit_string digest 0 bytes (place + 10) 32;
        incr replaced
      end;
      each (fun () -> if tag "requirement" [1; 2] = 2 then skip (); skip ())));
  if !replaced <> 1 || !at <> Bytes.length bytes then
    failwith (path ^ ": expected the artifact once and nothing after the report");
  write path (Bytes.to_string bytes)

let existing_object path =
  if (Unix.lstat path).st_kind <> S_REG then failwith (path ^ ": not an object of the store")

let amend arguments = function
  | Quiet | Trace _ | Refuse _ -> ()
  | Replace_source { file; from; into } -> edit file ~from ~into
  | Remove_object path -> existing_object path; Unix.unlink path
  | Corrupt_object path ->
      existing_object path;
      Unix.chmod path 0o600;
      write path "not an object\n"
  | Replace_artifact { label; artifact; reference } -> (
      match value "emit" arguments with
      | Some path -> replace_artifact path ~label ~artifact ~reference
      | None -> failwith "the engine was given no --emit")

let run_proxy arguments =
  let place = Filename.dirname Sys.argv.(0) in
  let engine, record, changes =
    match lines (read (place / "proxy.plan")) with
    | engine :: record :: changes
      when String.starts_with ~prefix:"engine " engine
           && String.starts_with ~prefix:"record " record ->
        let path line = String.sub line 7 (String.length line - 7) in
        (path engine, path record, List.map change_of_line changes)
    | _ -> failwith "proxy.plan: no engine, then record" in
  let environment = List.sort String.compare (Array.to_list (Unix.environment ())) in
  append record
    (text (List.map (Printf.sprintf "argument %S") arguments
           @ List.map (Printf.sprintf "environment %S") environment
           @ [Printf.sprintf "stdin %S" (Unix.readlink "/proc/self/fd/0")]));
  match List.find_map (function Refuse line -> Some line | _ -> None) changes with
  | Some line -> prerr_endline line; 1
  | None ->
      let rec given = function
        | "--trace" :: path :: rest ->
            let own = List.find_map (function Trace path -> Some path | _ -> None) changes in
            "--trace" :: Option.value ~default:path own :: rest
        | word :: rest -> word :: given rest
        | [] -> [] in
      let output =
        if List.mem Quiet changes then
          Unix.openfile (place / "engine-output") [O_WRONLY; O_CREAT; O_TRUNC; O_CLOEXEC] 0o600
        else Unix.stdout in
      let pid =
        Unix.create_process engine (Array.of_list (engine :: given arguments)) Unix.stdin output
          Unix.stderr in
      match snd (Unix.waitpid [] pid) with
      | WEXITED 0 -> List.iter (amend arguments) changes; 0
      | WEXITED status -> status
      | WSIGNALED _ | WSTOPPED _ -> failwith (engine ^ " was ended by a signal")

let proxy_main arguments =
  try run_proxy arguments
  with exception_ ->
    prerr_endline (proxy_name ^ ": " ^ Printexc.to_string exception_);
    1
