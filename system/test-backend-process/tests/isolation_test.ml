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
let run_path () = Unix.realpath ".."
let contents_path () = run_path () / "in/contents"
let context_path () = Sys.getcwd () / "backend"
let environment_root count = context_path () / "environments" / string_of_int count

let open_backend hidden =
  check "the backend runner must be process 2 of its namespace" (Unix.getpid () = 2);
  let directory = context_path () in
  Unix.mkdir directory 0o755;
  ok (backend.open_ {
    run = run_path (); directory;
    contents = (function "sample" -> Some (contents_path ()) | _ -> None);
    hidden = List.sort String.compare hidden;
  })

let outcome = function
  | Ok _ -> "Ok"
  | Error (Lost diagnostic) -> "Lost " ^ diagnostic
  | Error (Refused (Not_started message)) -> "Refused Not_started " ^ message
  | Error (Refused _) -> "Refused other"
  | Error Expired -> "Expired"

let get = function Ok value -> value | Error error -> failwith (outcome (Error error))
let start ?(directories = []) opened = get (opened.start ~name:"sample" ~directories ~until:(until ()))
let stop environment = get (environment.stop ~until:(until ()))

let invoke ?(variables = []) environment arguments =
  let command = { arguments; directory = "."; environment = variables; input = "" } in
  let append stream =
    Unix.openfile (run_path () / "out" / ("environment-sample." ^ stream))
      [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_APPEND; Unix.O_CLOEXEC] 0o644
  in
  let stdout = append "stdout" in
  Fun.protect ~finally:(fun () -> Unix.close stdout) (fun () ->
    let stderr = append "stderr" in
    Fun.protect ~finally:(fun () -> Unix.close stderr) (fun () ->
      environment.run command ~stdout ~stderr ~until:(until ())))

let output ?variables environment arguments =
  let stream name = run_path () / "out" / ("environment-sample." ^ name) in
  let out = stream "stdout" and err = stream "stderr" in
  let length path = try (Unix.stat path).st_size with Unix.Unix_error (Unix.ENOENT, _, _) -> 0 in
  let from offset path =
    let bytes = read path in
    String.sub bytes offset (String.length bytes - offset)
  in
  let out_offset = length out and err_offset = length err in
  let status = invoke ?variables environment arguments in
  let errors = from err_offset err in
  check ("expected exit 0; stderr: " ^ errors) (get status = Exited 0);
  text "" errors;
  from out_offset out

let command environment args = output environment ("./helper" :: args)

let cases body =
  let failures = ref 0 in
  let case name run =
    match run () with
    | () -> Printf.printf "PASS %s\n%!" name
    | exception error ->
        incr failures;
        Printf.printf "FAIL %s: %s\n%!" name (Printexc.to_string error)
  in
  body case;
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
  let pids = List.filter (fun name -> int_of_string_opt name <> None) (names "/proc") in
  check "proc lists something other than PID 1 and PID 2" (pids = ["1"; "2"]);
  check "a command could remount or unmount proc" (mount_permissions ());
  print_endline "uid gid pid proc and capabilities checked"

let process_checks root =
  let run = run_path () in
  let work = Filename.dirname run in
  let hidden = work :: host_file root :: absent_path root :: fixture_directories root in
  let opened = open_backend hidden in
  let first = start opened in
  let second = start opened in
  let read_file environment path = get (environment.read path ~max:4096 ~until:(until ())) in
  let report = run / "out/report" in
  write report "test-report 1\n";
  let passed = cases (fun case ->
    case "process.hidden-directories-file-and-absent" (fun () ->
      List.iter (fun path ->
        text "" (command first ["list"; path]);
        text "absent\n" (command first ["observe"; path / "marker"]);
        text "Read-only file system\n" (command first ["create"; path / "unexpected"]))
        (fixture_directories root);
      text "" (command first ["read"; host_file root]);
      text "Read-only file system\n" (command first ["probe-write-existing"; host_file root]);
      text "absent\n" (command first ["observe"; absent_path root]);
      text "Read-only file system\n" (command first ["create"; absent_path root]);
      text "single file\n" (read (host_file root)));
    case "process.hidden-work-chain" (fun () ->
      List.iter (fun (path, entry) ->
        text (entry ^ "\n") (command first ["list"; path]);
        text "Read-only file system\n" (command first ["create"; path / "unexpected"]))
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
          text "Read-only file system\n" (command first ["create"; path])))
        ["/tmp"; Unix.getenv "CHECK_HOME"; "/dev/shm"];
      text "No such file or directory\n" (command first ["create"; environment_root 2 / "foreign"]);
      text "created\n" (command first ["create"; "./private"]);
      text "" (command first ["write"; "./private"; "environment only"]);
      text "environment only" (read_file first "private");
      text "" (command first ["write"; "/dev/null"; "device accepts writes"]));
    case "process.command-identity-capabilities-proc" (fun () ->
      text "uid gid pid proc and capabilities checked\n"
        (command first ["probe-identity"; string_of_int (Unix.getuid ()); string_of_int (Unix.getgid ())]);
      text "A=\nZ=exact\n"
        (output ~variables:["A", ""; "Z", "exact"] first ["./helper"; "environment"]));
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
      stop receiver));
  in
  stop second;
  stop first;
  passed

let executable_inputs =
  ["program", true; "contents/helper", true; "contents/change", false;
   "contents/remove", false; "contents/replace", false]

let prepare work extra_inputs =
  let locked = ok (Test_work.acquire work) in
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
  let work = root / "test-work" in
  Unix.mkdir work 0o700;
  write (work / "marker") "outside the run\n";
  List.iter (fun role -> drive work [role; root] [] false)
    ["runner-control"; "runner-conformance"; "runner-process"];
  remove root

let park () = while true do Unix.sleep 60 done

let driver operation variant root =
  let opened = open_backend [root / "hidden-directory"; root / "hidden-file"] in
  write (Sys.getcwd () / "driver.pid") (Unix.readlink "/proc/self" ^ "\n");
  let staged = Sys.getcwd () / "staged" in
  let destination = Sys.getcwd () / "exported" in
  let result =
    match operation with
    | "start" ->
        Unix.mkdir staged 0o755;
        write (staged / "marker") "staged\n";
        print_endline "begin start"; flush stdout;
        let path = if variant = "exists" then "change" else "incoming/staged" in
        Result.map (fun _ -> ()) (opened.start ~name:"sample" ~directories:[path, staged] ~until:(until ()))
    | "run" ->
        let environment = start opened in
        print_endline "begin run"; flush stdout;
        let args = match variant with
          | "hold" -> ["./helper"; "probe-hold"; root / "outside" / "write"]
          | "missing" -> ["./missing"]
          | _ -> ["./helper"; "status"; "0"]
        in
        Result.map (fun ending -> check "expected the command to exit 0" (ending = Exited 0))
          (invoke environment args)
    | "read" ->
        let environment = start opened in
        print_endline "begin read"; flush stdout;
        Result.map (text "change\n") (environment.read "change" ~max:4096 ~until:(until ()))
    | "export" ->
        let environment = start opened in
        let source = environment_root 1 / "tree" in
        Unix.mkdir source 0o755;
        write (source / "file") "export bytes\n";
        Unix.symlink "file" (source / "link");
        if variant = "fifo" then Unix.mkfifo (source / "pipe") 0o644;
        print_endline "begin export"; flush stdout;
        environment.export "tree" ~into:destination ~until:(until ())
    | _ -> failwith ("unknown operation " ^ operation)
  in
  Printf.printf "result %s\n%!" (outcome result);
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
      let hidden = List.map (fun path -> path, "marker") (fixture_directories root) in
      if Conformance.run backend ~run_directory:(run_path ())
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
  | [_; "probe-write-existing"; path] ->
      (match Unix.openfile path [Unix.O_WRONLY] 0 with
       | descriptor -> Unix.close descriptor; print_endline "opened for writing"
       | exception Unix.Unix_error (error, _, _) -> print_endline (Unix.error_message error))
  | [_; "probe-hold"; outside] ->
      (match Unix.openfile outside [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL] 0o600 with
       | fd -> Unix.close fd; failwith "command wrote outside the run"
       | exception Unix.Unix_error ((Unix.EROFS | Unix.ENOENT), _, _) -> ());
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
