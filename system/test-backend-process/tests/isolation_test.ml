open Test_backend

let ( / ) = Filename.concat
let backend = Test_backend_process.backend
let read path = In_channel.with_open_bin path In_channel.input_all
let write path bytes = Out_channel.with_open_bin path (fun channel -> output_string channel bytes)
let check message condition = if not condition then failwith message
let text expected actual = if actual <> expected then
    failwith (Printf.sprintf "expected %S, got %S" expected actual)
let ok = function Ok value -> value | Error message -> failwith message
let until () = Test_linux.monotonic_time () +. 20.

let names path =
  let descriptor = Test_linux.open_directory path in
  Fun.protect ~finally:(fun () -> Unix.close descriptor) (fun () ->
    List.sort String.compare (Test_linux.names descriptor))

let remove_file path =
  try Unix.unlink path with Unix.Unix_error (Unix.ENOENT, _, _) -> ()

let rec remove path =
  match (Unix.lstat path).st_kind with
  | Unix.S_DIR -> List.iter (fun name -> remove (path / name)) (names path); Unix.rmdir path
  | _ -> Unix.unlink path

let copy source destination executable =
  write destination (read source);
  Unix.chmod destination (if executable then 0o755 else 0o644)

let fixture_directories root = List.map (Filename.concat root) ["checkout"; "store"; "toolchain"]
let host_file root = root / "single-file"
let absent_path root = root / "absent"
let file_link root = root / "file-link"
let directory_link root = root / "directory-link"
let blocked root = root / "blocked"
let run_path () = Unix.realpath ".."
let contents_path () = run_path () / "in/contents"
let context_path () = Sys.getcwd () / "backend"
let environment_root count = context_path () / "environments" / string_of_int count

let backend_context directory hidden =
  { run = run_path (); directory;
    contents = (function "sample" -> Some (contents_path ()) | _ -> None);
    hidden = List.sort String.compare hidden }

let open_backend hidden =
  check "the backend runner must be process 2 of its namespace" (Unix.getpid () = 2);
  let directory = context_path () in
  Unix.mkdir directory 0o755;
  ok (backend.open_ (backend_context directory hidden))

let outcome = function
  | Ok _ -> "Ok"
  | Error (Lost diagnostic) -> "Lost " ^ diagnostic
  | Error (Refused (Not_started message)) -> "Refused Not_started " ^ message
  | Error (Refused (No_access path)) -> "Refused No_access " ^ path
  | Error (Refused _) -> "Refused other"
  | Error Expired -> "Expired"

let get = function Ok value -> value | Error error -> failwith (outcome (Error error))
let start ?(directories = []) opened = get (opened.start ~name:"sample" ~directories ~until:(until ()))
let stop environment = get (environment.stop ~until:(until ()))

let phase operation work =
  let mark text =
    let bytes = text ^ " " ^ operation ^ "\n" in
    check "short write of trace marker"
      (Unix.write_substring Unix.stdout bytes 0 (String.length bytes) = String.length bytes)
  in
  mark "begin";
  let result = work () in
  mark "end";
  result

let invoke ?(variables = []) ?(input = "") ?(directory = ".") ?(timeout = 20.)
    ?(instrument = false) environment arguments =
  let command = { arguments; directory; environment = variables; input } in
  let append stream =
    Unix.openfile (run_path () / "out" / ("environment-sample." ^ stream))
      [Unix.O_RDWR; Unix.O_CREAT; Unix.O_APPEND; Unix.O_CLOEXEC] 0o644
  in
  let stdout = append "stdout" in
  Fun.protect ~finally:(fun () -> Unix.close stdout) (fun () ->
    let stderr = append "stderr" in
    Fun.protect ~finally:(fun () -> Unix.close stderr) (fun () ->
      let until = Test_linux.monotonic_time () +. timeout in
      let work () = environment.run command ~stdout ~stderr ~until in
      if instrument then phase "run" work else work ()))

let output ?variables ?input environment arguments =
  let stream name = run_path () / "out" / ("environment-sample." ^ name) in
  let out = stream "stdout" and err = stream "stderr" in
  let length path = try (Unix.stat path).st_size with Unix.Unix_error (Unix.ENOENT, _, _) -> 0 in
  let from offset path =
    let bytes = read path in
    String.sub bytes offset (String.length bytes - offset)
  in
  let out_offset = length out and err_offset = length err in
  let status = invoke ?variables ?input environment arguments in
  let errors = from err_offset err in
  check ("expected exit 0; stderr: " ^ errors) (get status = Exited 0);
  text "" errors;
  from out_offset out

let command environment args = output environment ("./helper" :: args)

let cases body =
  let failures = ref 0 in
  let passes = ref 0 in
  let case name run =
    match run () with
    | () -> incr passes; Printf.printf "PASS %s\n%!" name
    | exception error ->
        incr failures;
        Printf.printf "FAIL %s: %s\n%!" name (Printexc.to_string error)
  in
  body case;
  Printf.printf "process: %d passed, %d failed\n%!" !passes !failures;
  !failures = 0

let control root =
  let opened = open_backend [] in
  let environment = start opened in
  let passed = cases (fun case ->
    case "process.visible-host-fixtures-control" (fun () ->
      List.iter (fun path ->
        text "visible fixture\n" (read (path / "marker"));
        text "marker\n" (command environment ["list"; path]);
        text "visible fixture\n" (command environment ["read"; path / "marker"]))
        (fixture_directories root);
      text "single file\n" (read (host_file root));
      text "single file\n" (command environment ["read"; host_file root]);
      text "file link target\n" (command environment ["read"; file_link root]);
      text "file link target\n" (command environment ["read"; root / "link-target-file"]);
      text "directory link target\n" (command environment ["read"; directory_link root / "marker"]);
      text "marker\n" (command environment ["list"; directory_link root / "."]);
      text "marker\n" (command environment ["list"; root / "link-target-directory"]);
      text "outside the run\n" (command environment ["read"; Filename.dirname (run_path ()) / "marker"]);
      text "absent\n" (command environment ["observe"; absent_path root]));
    case "process.read-only-probe-fixtures-control" (fun () ->
      List.iter (fun base ->
        let target = base / Filename.basename root in
        let fd = Unix.openfile target [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL] 0o600 in
        Unix.close fd;
        Unix.unlink target) ["/tmp"; Unix.getenv "CHECK_HOME"; "/dev/shm"]));
  in
  stop environment;
  passed

external mount_permissions : unit -> bool = "isolation_probe_mount_permissions"

let status_field key =
  let line = List.find (String.starts_with ~prefix:(key ^ ":\t"))
    (String.split_on_char '\n' (read "/proc/self/status")) in
  String.sub line (String.length key + 2) (String.length line - String.length key - 2)

let identity_probe uid gid =
  check "wrong real or effective user" (Unix.getuid () = uid && Unix.geteuid () = uid);
  check "wrong real or effective group" (Unix.getgid () = gid && Unix.getegid () = gid);
  check "command is not PID 2" (Unix.getpid () = 2 && Unix.getppid () = 1);
  text "2" (Filename.basename (Unix.readlink "/proc/self"));
  List.iter (fun field -> text "0000000000000000" (status_field field))
    ["CapEff"; "CapPrm"; "CapInh"; "CapAmb"];
  text "1" (status_field "NoNewPrivs");
  let pids = List.filter (fun name -> int_of_string_opt name <> None) (names "/proc") in
  check "proc lists something other than PID 1 and PID 2" (pids = ["1"; "2"]);
  check "a command could remount or unmount proc" (mount_permissions ());
  print_endline "uid gid pid proc and capabilities checked"

let process_checks root =
  let run = run_path () in
  let work = Filename.dirname run in
  let hidden = [work; host_file root; absent_path root; file_link root; directory_link root;
    root / "dangling"; blocked root / "marker"] @ fixture_directories root in
  let opened = open_backend hidden in
  let first = start opened in
  let second = start opened in
  let read_file environment path = get (environment.read path ~max:4096 ~until:(until ())) in
  let report = run / "out/report" in
  write report "test-report 1\n";
  let cannot_create environment path =
    check ("created a file outside the environment: " ^ path)
      (command environment ["create"; path] <> "created\n")
  in
  let passed = cases (fun case ->
    case "process.hidden-directories-file-and-absent" (fun () ->
      List.iter (fun path ->
        text "" (command first ["list"; path]);
        text "absent\n" (command first ["observe"; path / "marker"]);
        cannot_create first (path / "unexpected"))
        (fixture_directories root);
      text "" (command first ["read"; host_file root]);
      text "" (command first ["write-existing"; host_file root]);
      text "absent\n" (command first ["observe"; absent_path root]);
      cannot_create first (absent_path root);
      text "single file\n" (read (host_file root)));
    case "process.hidden-links-and-unreachable-target" (fun () ->
      text "link-target-file\n" (command first ["probe-readlink"; file_link root]);
      text "link-target-directory\n" (command first ["probe-readlink"; directory_link root]);
      text "nowhere\n" (command first ["probe-readlink"; root / "dangling"]);
      List.iter (fun path ->
        text "" (command first ["read"; path]);
        text "" (command first ["write-existing"; path]))
        [file_link root; root / "link-target-file"];
      List.iter (fun path ->
        (* The binding refuses a final link; "." makes it an ancestor. *)
        text "" (command first ["list"; path / "."]);
        text "absent\n" (command first ["observe"; path / "marker"]);
        cannot_create first (path / "unexpected"))
        [directory_link root; root / "link-target-directory"];
      text "absent\n" (command first ["observe"; root / "nowhere"]);
      text "inaccessible\n" (command first ["probe-inaccessible"; blocked root / "marker"]));
    let hidden_targets = ["/", " leads to /"; "/proc", " is under /proc";
      "/proc/self/status", " is under /proc"] in
    case "process.refuses-hidden-targets-at-open" (fun () ->
      List.iteri (fun index (target, suffix) ->
        let link = root / Printf.sprintf "open-link-%d" index in
        Unix.symlink target link;
        List.iteri (fun kind path ->
          let directory = run / "work" / Printf.sprintf "open-probe-%d-%d" index kind in
          Unix.mkdir directory 0o755;
          match backend.open_ (backend_context directory [path]) with
          | Error message -> text ("hidden path " ^ path ^ suffix) message
          | Ok _ -> failwith ("open_ accepted " ^ path)) [target; link])
        hidden_targets);
    case "process.rechecks-turned-hidden-links" (fun () ->
      List.iteri (fun index (target, suffix) ->
        let link = root / Printf.sprintf "turned-link-%d" index in
        Unix.symlink "nonexistent" link;
        let directory = run / "work" / Printf.sprintf "turned-probe-%d" index in
        Unix.mkdir directory 0o755;
        let opened = ok (backend.open_ (backend_context directory [link])) in
        let environment = start opened in
        text "" (command environment ["write"; "probe"; "visible\n"]);
        text "visible\n" (command environment ["read"; "probe"]);
        Unix.unlink link;
        Unix.symlink target link;
        text ("Lost hidden path " ^ link ^ suffix)
          (outcome (invoke environment ["./helper"; "status"; "0"])))
        hidden_targets);
    case "process.hidden-work-chain" (fun () ->
      List.iter (fun (path, entry) ->
        text (entry ^ "\n") (command first ["list"; path]);
        cannot_create first (path / "unexpected"))
        [work, "run"; run, "work"; run / "work", "backend";
         context_path (), "environments"; context_path () / "environments", "1"];
      List.iter (fun path -> text "absent\n" (command first ["observe"; path]))
        [work / "marker"; run / "in/program"; contents_path () / "change";
         environment_root 2 / "change"; report];
      text (environment_root 1 ^ "\n") (command first ["cwd"]));
    case "process.read-only-host" (fun () ->
      List.iter (fun base ->
        let path = base / Filename.basename root in
      Fun.protect ~finally:(fun () -> remove_file path) (fun () ->
          cannot_create first path))
        ["/tmp"; Unix.getenv "CHECK_HOME"; "/dev/shm"];
      cannot_create first (environment_root 2 / "foreign");
      text "created\n" (command first ["create"; "./private"]);
      text "" (command first ["write"; "./private"; "environment only"]);
      text "environment only" (read_file first "private");
      text "" (command first ["write"; "/dev/null"; "device accepts writes"]));
    case "process.command-identity-capabilities-proc" (fun () ->
      text "uid gid pid proc and capabilities checked\n"
        (command first ["probe-identity"; string_of_int (Unix.getuid ()); string_of_int (Unix.getgid ())]);
      text "A=\nZ=exact\n"
        (output ~variables:["A", ""; "Z", "exact"] first ["./helper"; "environment"]));
    case "process.command-cannot-reopen-input-or-reach-first" (fun () ->
      text "declared input\n"
        (output ~input:"declared input\n" first ["./helper"; "probe-process-files"]));
    case "process.command-signals-itself" (fun () ->
      check "the command's own signal was not its ending"
        (invoke first ["./helper"; "probe-self-kill"] = Ok (Signaled 9)));
    case "process.command-memory" (fun () ->
      (* The supervised program has a 64 MiB soft limit. The command must
         be able to allocate and touch one object larger than that. *)
      text "104857600\n" (command first ["probe-memory"]));
    case "process.copies-and-explicit-transfer" (fun () ->
      let snapshot () =
        List.map (fun path -> path, read (contents_path () / path),
          (Unix.stat (contents_path () / path)).st_perm) (names (contents_path ()))
      in
      let before = snapshot () in
      ignore (command first ["mutate"]);
      text "new bytes\n" (read_file first "new");
      text "changed\n" (read_file first "change");
      check "removed file is still present" (first.read "remove" ~max:4096 ~until:(until ()) = Error (Refused No_file));
      check "second environment sees a new file" (second.read "new" ~max:4096 ~until:(until ()) = Error (Refused No_file));
      text "change\n" (read_file second "change");
      text "remove\n" (read_file second "remove");
      check "contents changed" (before = snapshot ());
      ignore (command first ["tree"]);
      let staged = run / "work/passed" in
      get (first.export "tree" ~into:staged ~until:(until ()));
      let receiver = start ~directories:["received", staged] opened in
      text "link\nsub\n" (command receiver ["list"; "received"]);
      text "exported\n" (read_file receiver "received/sub/item");
      stop receiver);
    case "process.closed-modes-survive-refusals" (fun () ->
      let environment = start opened in
      let cwd = String.trim (command environment ["cwd"]) in
      ignore (command environment ["chmod"; "change"; "."]);
      check "read did not refuse the closed root"
        (environment.read "change" ~max:4096 ~until:(until ()) = Error (Refused (No_access "change")));
      check "export did not refuse the closed root"
        (environment.export "." ~into:(run / "work/no-access") ~until:(until ()) = Error (Refused (No_access ".")));
      check "run did not refuse the closed root"
        (invoke environment ["./helper"; "status"; "0"] = Error (Refused (Not_started "Permission denied")));
      check "backend changed the root mode" ((Unix.stat cwd).st_perm = 0);
      stop environment);
    case "process.export-reports-entry-under-unsearchable-directory" (fun () ->
      let environment = start opened in
      let cwd = String.trim (command environment ["cwd"]) in
      let folder = cwd / "folder" and nested = cwd / "folder/nested" in
      Unix.mkdir folder 0o700;
      Unix.mkdir nested 0o700;
      write (nested / "first") "first entry\n";
      write (nested / "second") "second entry\n";
      let export path name expected =
        text ("Refused No_access " ^ expected)
          (outcome (environment.export path ~into:(run / "work" / name) ~until:(until ())))
      in
      Unix.chmod nested 0o600;
      export "folder/nested" "closed-asked" "first";
      export "folder" "closed-deeper" "nested/first";
      text "Refused No_access folder/nested/first"
        (outcome (environment.read "folder/nested/first" ~max:4096 ~until:(until ())));
      Unix.chmod nested 0o700;
      Unix.chmod cwd 0o600;
      (* Opening the requested "." can itself fail before any entry is named. *)
      export "." "closed-root" ".";
      stop environment));
  in
  stop second;
  stop first;
  passed

let executable_inputs =
  ["program", true; "contents/helper", true; "contents/change", false;
   "contents/remove", false; "contents/replace", false]

let prepare work extra_inputs =
  let locked = ok (Result.map_error snd (Test_work.acquire ~check:(fun _ _ -> Ok ()) work)) in
  let run = ok (Test_work.prepare locked) in
  let inputs = Test_work.inputs run in
  Unix.mkdir (inputs / "contents") 0o755;
  List.iter (fun path -> copy Sys.executable_name (inputs / path) true) ["program"; "contents/helper"];
  List.iter (fun path -> write (inputs / "contents" / path) (path ^ "\n")) ["change"; "remove"; "replace"];
  List.iter (fun (name, source, executable) -> copy source (inputs / "contents" / name) executable) extra_inputs;
  locked, run

let run_program locked run ~keep ~arguments ~extra_inputs =
  let inputs = executable_inputs @ List.map (fun (name, _, executable) -> "contents/" ^ name, executable) extra_inputs in
  let run_spec = ok (Test_run.make {
    program = "program"; arguments;
    inputs = List.map (fun (path, executable) -> { Test_run.path; executable }) inputs;
    environment = ["CHECK_HOME", (Unix.getpwuid (Unix.getuid ())).pw_dir; "LC_ALL", "C"];
    deadline_ms = 150_000;
    memory_bytes = (match arguments with "runner-process" :: _ -> 64 | _ -> 256) * 1024 * 1024;
    states_class = keep; result_files = [];
  }) in
  flush_all ();
  let result = Test_run.run run run_spec in
  Option.iter (fun path -> print_string (read path)) result.stdout;
  Option.iter (fun path -> prerr_string (read path)) result.stderr;
  Printf.printf "supervised outcome: %s\n%!"
    (match result.ending with
     | Test_run.Exited status -> Printf.sprintf "exited %d" status
     | Signaled signal -> Printf.sprintf "signaled %d" signal
     | Deadline -> "deadline"
     | Refused message | Lost message | Failed message | Not_started message -> message);
  Printf.printf "supervised class: %s\n%!"
    (match result.class_ with
     | Test_run.Pass -> "pass" | Failure -> "failure"
     | Infrastructure_error -> "infrastructure-error" | Timeout -> "timeout");
  if result.class_ <> Test_run.Pass && not keep then
    failwith (Printf.sprintf "%s: %s" (Test_work.run_path run)
      (Option.value ~default:"run failed" result.reason));
  if not keep then begin
    ok (Test_work.remove locked);
    Test_work.release locked
  end

let drive work arguments extra_inputs keep =
  let locked, run = prepare work extra_inputs in
  run_program locked run ~keep ~arguments ~extra_inputs

let in_build () =
  let root = Filename.temp_file ~temp_dir:(Sys.getcwd ()) "process-test-" ".work" in
  Unix.unlink root;
  Unix.mkdir root 0o700;
  List.iter (fun path -> Unix.mkdir path 0o755; write (path / "marker") "visible fixture\n")
    (fixture_directories root);
  write (host_file root) "single file\n";
  write (root / "link-target-file") "file link target\n";
  Unix.mkdir (root / "link-target-directory") 0o755;
  write (root / "link-target-directory/marker") "directory link target\n";
  Unix.symlink "link-target-file" (file_link root);
  Unix.symlink "link-target-directory" (directory_link root);
  Unix.symlink "nowhere" (root / "dangling");
  Unix.mkdir (blocked root) 0o700;
  write (blocked root / "marker") "unreachable target\n";
  Unix.chmod (blocked root) 0;
  let failures = ref 0 in
  List.iter (fun role ->
    let work = root / role in
    Unix.mkdir work 0o700;
    write (work / "marker") "outside the run\n";
    match drive work [role; root] [] false with
    | () -> ()
    | exception error ->
        incr failures;
        Printf.eprintf "FAIL %s: %s\n%!" role (Printexc.to_string error))
    ["runner-control"; "runner-conformance"; "runner-process"];
  Unix.chmod (blocked root) 0o700;
  text "unreachable target\n" (read (blocked root / "marker"));
  check ("failed supervised runs left in " ^ root) (!failures = 0);
  remove root

let park () = while true do Unix.sleep 60 done

let driver operation variant root =
  write (Sys.getcwd () / "driver.pid") (Unix.readlink "/proc/self" ^ "\n");
  let directory = context_path () in
  Unix.mkdir directory 0o755;
  if operation = "start" && variant = "setgid" then Unix.chmod directory 0o2755;
  let hidden = [root / "absent"; root / "hidden-directory"; root / "hidden-file"] in
  let context = backend_context directory hidden in
  let contents = Sys.getcwd () / "matrix-contents" in
  let small_tree path =
    Unix.mkdir path 0o755;
    write (path / "file") "file bytes\n";
    Unix.mkdir (path / "sub") 0o755;
    write (path / "sub/item") "nested bytes\n"
  in
  let deep_component = String.make 255 'd' in
  let deep_leaf path visit leaf =
    let rec descend fd remaining =
      if remaining = 0 then leaf fd
      else begin
        visit fd;
        let next = Test_linux.open_directory_at fd deep_component in
        Fun.protect ~finally:(fun () -> Unix.close next) (fun () -> descend next (remaining - 1))
      end
    in
    let fd = Test_linux.open_directory path in
    Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> descend fd 17)
  in
  let context =
    if operation <> "start" then context else begin
      if variant = "late" then Unix.mkdir contents 0o755 else small_tree contents;
      { context with contents = (fun _ -> Some contents) }
    end
  in
  let opened = phase "open" (fun () -> backend.open_ context) in
  let staged = Sys.getcwd () / "staged" in
  let destination =
    if operation = "export" && variant = "setgid" then begin
      let parent = Sys.getcwd () / "setgid" in
      Unix.mkdir parent 0o755;
      Unix.chmod parent 0o2755;
      parent / "exported"
    end else Sys.getcwd () / "exported"
  in
  let call_until () =
    if variant = "late" then Test_linux.monotonic_time () +. 1.5 else until ()
  in
  let result =
    match opened, operation with
    | Error message, "open" -> "Open_error " ^ message
    | Ok _, "open" -> "Ok"
    | Error message, _ -> failwith ("open_: " ^ message)
    | Ok opened, operation -> outcome (match operation with
    | "start" when variant = "after-expired" ->
        let past = Test_linux.monotonic_time () -. 1. in
        text "Expired" (outcome (opened.start ~name:"sample" ~directories:[] ~until:past));
        Result.map (fun _ -> ())
          (phase "start" (fun () -> opened.start ~name:"sample" ~directories:[] ~until:(until ())))
    | "start" ->
        let path = if variant = "exists" then "file" else "incoming/staged" in
        let directories =
          if variant = "late" then [] else begin
            Unix.mkdir staged 0o755;
            write (staged / "marker") "staged\n";
            [path, staged]
          end
        in
        Result.map (fun _ -> ()) (phase "start" (fun () ->
          opened.start ~name:"sample" ~directories ~until:(call_until ())))
    | "run" ->
        let environment = start opened in
        Unix.mkdir (environment_root 1 / "sub") 0o755;
        let args = match variant with
          | "hold" -> ["./helper"; "probe-hold"; root / "outside" / "write"]
          | "missing" | "late-missing" -> ["./missing"]
          | "timeout" | "unkillable" | "unkillable-timeout" -> ["../helper"; "hold"]
          | "drain" | "late" -> ["../helper"; "binary-streams"]
          | _ -> ["../helper"; "streams"; "131072"]
        in
        let cwd = match variant with
          | "hold" | "missing" | "late-missing" -> "."
          | _ -> "sub"
        in
        let input = if variant = "empty" then "" else "input bytes\n" in
        let timeout = match variant with
          | "timeout" | "unkillable-timeout" | "late" | "late-missing" -> 1.5
          | _ -> 20.
        in
        let expected = if variant = "missing-report" then Exited 127 else Exited 0 in
        let result = invoke ~instrument:true ~input ~directory:cwd ~timeout environment args in
        (match variant with
         | "unkillable" | "unkillable-timeout" -> ()
         | _ ->
             match Unix.waitpid [Unix.WNOHANG] (-1) with
             | exception Unix.Unix_error (Unix.ECHILD, _, _) -> ()
             | 0, _ -> write "child-left-after-run" "a child is still running\n"
             | pid, _ -> write "child-left-after-run" (Printf.sprintf "unreaped child: %d\n" pid));
        Result.map (fun ending -> check "unexpected command ending" (ending = expected)) result
    | "read" ->
        let environment = start opened in
        let file, expected =
          if variant = "empty" then (write (environment_root 1 / "empty") ""; "empty", "")
          else "change", "change\n"
        in
        Result.map (text expected)
          (phase "read" (fun () -> environment.read file ~max:4096 ~until:(call_until ())))
    | "export" ->
        let environment = start opened in
        let source = environment_root 1 / "tree" in
        let path = if variant = "closed-root" then "." else "tree" in
        if variant = "closed-root" then Unix.chmod (environment_root 1) 0o600
        else if variant = "late" then Unix.mkdir source 0o755
        else if variant = "deep" then begin
          Unix.mkdir source 0o755;
          deep_leaf source (fun fd -> Test_linux.make_directory_at fd deep_component 0o755)
            (fun fd ->
              let file = Test_linux.create_at fd "leaf" 0o644 in
              Fun.protect ~finally:(fun () -> Unix.close file) (fun () ->
                check "short fixture write" (Unix.write_substring file "leaf\n" 0 5 = 5)))
        end else begin
          small_tree source;
          Unix.symlink "file" (source / "link");
          if variant = "fifo" then Unix.mkfifo (source / "pipe") 0o644
        end;
        let result =
          phase "export" (fun () -> environment.export path ~into:destination ~until:(call_until ()))
        in
        if variant = "closed-root" then begin
          let root = environment_root 1 in
          check "export changed the unsearchable root mode" ((Unix.stat root).st_perm = 0o600);
          Unix.chmod root 0o700
        end;
        if variant = "deep" && result = Ok () then
          deep_leaf destination (fun _ -> ()) (fun fd ->
            let file = Test_linux.open_beneath fd "leaf" ~read:true in
            Fun.protect ~finally:(fun () -> Unix.close file) (fun () ->
              text "leaf\n" (Test_linux.read_at file ~offset:0 ~length:6)));
        result
    | _ -> failwith ("unknown operation " ^ operation))
  in
  Printf.printf "result %s\n%!" result;
  if variant = "hold" then begin
    let acknowledgement = Sys.getcwd () / "acknowledged" in
    let deadline = until () in
    while not (Sys.file_exists acknowledgement) && Test_linux.monotonic_time () < deadline do
      Unix.sleepf 0.05
    done;
    check "host did not acknowledge the result" (Sys.file_exists acknowledgement)
  end;
  write (run_path () / "out/statement") "test-statement 1\nclass pass\n"

let relocatable_files =
  ["relocatable-probe", true; "relocatable-probe-real", false;
   "ld-linux-x86-64.so.2", true; "libc.so.6", false; "libm.so.6", false]

let relocation ~hidden fixtures =
  let executable = contents_path () / "helper" in
  Unix.access "/bin/sh" [Unix.X_OK];
  let opened = open_backend (if hidden then List.map fst fixtures else []) in
  let environment = start opened in
  if hidden then begin
    (* The ordinary helper is linked to the hidden runtime. Its refusal is
       the negative control for the relocatable executable's own launcher. *)
    (match invoke environment ["./helper"; "status"; "0"] with
     | Error (Refused (Not_started "No such file or directory")) -> ()
     | _ -> failwith ("expected Not_started for toolchain-bound " ^ executable));
    List.iter (fun (path, entry) ->
      text "empty and absent by name\n" (output environment ["./relocatable-probe"; "hidden"; path; entry]))
      fixtures
  end else
    List.iter (fun (path, entry) ->
      check ("host entry is missing: " ^ path / entry) (List.mem entry (names path));
      check ("control command could not list: " ^ path / entry)
        (List.mem entry (String.split_on_char '\n' (command environment ["list"; path]))))
      fixtures;
  text "relocatable OCaml command ran\n" (output environment ["./relocatable-probe"]);
  stop environment;
  Printf.printf "PASS process.relocatable-%s\n%!" (if hidden then "with-hidden-toolchain" else "visibility-control")

let main () =
  match Array.to_list Sys.argv with
  | [_] -> in_build ()
  | [_; "runner-control"; root] -> if not (control root) then exit 1
  | [_; "runner-conformance"; root] ->
      check "the conformance runner must be process 2 of its namespace" (Unix.getpid () = 2);
      let open Conformance in
      let hidden = File (host_file root) :: Link_to_file (file_link root) ::
        List.map (fun path -> Directory (path, "marker")) (fixture_directories root) in
      if Conformance.run backend ~groups:[Start; Run; Read_and_export; Isolation; Time_and_loss] ~run_directory:(run_path ())
           ~helper_executable:(Unix.realpath Sys.executable_name) ~hidden <> 0 then exit 1
  | [_; "runner-process"; root] -> if not (process_checks root) then exit 1
  | [_; "runner-fault"; operation; variant; root] -> driver operation variant root
  | [_; "runner-relocation"; mode; toolchain; checkout; store] ->
      relocation ~hidden:(mode = "hidden") [toolchain, "ocaml"; checkout, "AGENTS.md"; store, "objects"]
  | [_; "--drive"; work; operation; variant; root] ->
      drive work ["runner-fault"; operation; variant; root] [] true
  | [_; "--relocate"; work; distribution; toolchain; checkout; store] ->
      let extra = List.map (fun (name, executable) -> name, distribution / name, executable) relocatable_files in
      List.iter (fun mode ->
        drive work ["runner-relocation"; mode; toolchain; checkout; store] extra false)
        ["visible"; "hidden"]
  | [_; "probe-identity"; uid; gid] -> identity_probe (int_of_string uid) (int_of_string gid)
  | [_; "probe-memory"] ->
      let bytes = Bytes.make 104_857_600 '\xA5' in
      Printf.printf "%d\n" (Bytes.length bytes)
  | [_; "probe-readlink"; path] -> print_endline (Unix.readlink path)
  | [_; "probe-inaccessible"; path] ->
      (match Unix.stat path with
       | _ -> failwith "fixture is reachable"
       | exception Unix.Unix_error (Unix.EACCES, _, _) -> print_endline "inaccessible")
  | [_; "probe-process-files"] ->
      let refused path flags =
        match Unix.openfile path flags 0 with
        | fd -> Unix.close fd; failwith ("opened " ^ path)
        | exception Unix.Unix_error _ -> ()
      in
      List.iter (fun descriptor ->
        check "standard stream is not a pipe" ((Unix.fstat descriptor).st_kind = Unix.S_FIFO))
        [Unix.stdout; Unix.stderr];
      refused "/proc/self/fd/0" [Unix.O_WRONLY];
      List.iter (fun path -> refused path [Unix.O_RDONLY; Unix.O_NONBLOCK])
        ["/proc/1/fd/0"; "/proc/1/fd/1"; "/proc/1/fd/2"; "/proc/1/cwd"; "/proc/1/root"];
      print_string (In_channel.input_all stdin)
  | [_; "probe-self-kill"] ->
      check "command is not in its own PID namespace"
        (Unix.getpid () = 2 && Unix.getppid () = 1 && Unix.readlink "/proc/self" = "2");
      (try Unix.kill 1 Sys.sigkill with Unix.Unix_error (Unix.EPERM, _, _) -> ());
      Unix.kill (Unix.getpid ()) Sys.sigkill
  | [_; "probe-hold"; outside] ->
      (match Unix.openfile outside [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL] 0o600 with
       | fd -> Unix.close fd; failwith "command wrote outside the run"
       | exception Unix.Unix_error _ -> ());
      let reader, writer = Unix.pipe ~cloexec:true () in
      (match Unix.fork () with
       | 0 ->
           Unix.close reader;
           ignore (Unix.setsid ());
           Sys.set_signal Sys.sigterm Sys.Signal_ignore;
           ignore (Unix.write_substring writer "!" 0 1);
           Unix.close writer;
           park ()
       | _ ->
           Unix.close writer;
           check "detached child did not start" (Unix.read reader (Bytes.create 1) 0 1 = 1);
           Unix.close reader;
           print_endline "ready"; flush stdout; park ())
  | _ -> Conformance.helper Sys.argv

let () =
  try main () with error ->
    Printf.eprintf "FAIL %s\n%!" (Printexc.to_string error);
    exit 1
