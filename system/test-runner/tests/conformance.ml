open Test_backend

let ( / ) = Filename.concat
let now = Test_linux.monotonic_time
let deadline () = now () +. 20.
let write path bytes =
  Out_channel.with_open_bin path (fun channel -> output_string channel bytes)
let read path = In_channel.with_open_bin path In_channel.input_all
let check message condition = if not condition then failwith message
let text expected actual =
  if expected <> actual then
    failwith (Printf.sprintf "expected %S, got %S" expected actual)

let names path =
  let descriptor = Test_linux.open_directory path in
  Fun.protect ~finally:(fun () -> Unix.close descriptor) (fun () ->
    List.sort String.compare (Test_linux.names descriptor))

let absent path =
  match Unix.lstat path with
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> true
  | _ -> false

let try_create path =
  match Unix.openfile path [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL] 0o666 with
  | descriptor ->
      Unix.close descriptor;
      Unix.unlink path;
      print_endline "created"
  | exception Unix.Unix_error (error, _, _) -> print_endline (Unix.error_message error)

let running_helper marker =
  let matches pid =
    match read ("/proc" / pid / "cmdline") with
    | bytes ->
        (match String.split_on_char '\000' bytes with
         | "./helper" :: "children" :: candidate :: _ -> candidate = marker
         | _ -> false)
    | exception (Sys_error _ | Unix.Unix_error _) ->
        (* /proc may lose a process between the listing and the read. *)
        false
  in
  List.exists matches (List.filter (fun name -> int_of_string_opt name <> None) (names "/proc"))

let observation path =
  match Unix.lstat path with
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> "absent"
  | { Unix.st_kind = Unix.S_REG; _ } -> "file:" ^ read path
  | { Unix.st_kind = Unix.S_DIR; _ } -> "directory:" ^ String.concat "," (names path)
  | _ -> failwith ("unexpected kind: " ^ path)

let wait_forever () = while true do Unix.sleep 60 done

let leave_children marker delay stay =
  let spawn kind =
    let reader, writer = Unix.pipe ~cloexec:true () in
    match Unix.fork () with
    | 0 ->
        Unix.close reader;
        if kind = "session" then ignore (Unix.setsid ());
        if kind = "ignored" then begin
          for number = 1 to 64 do
            (* KILL and STOP are uncatchable; glibc reserves 32 and 33. *)
            if not (List.mem number [9; 19; 32; 33]) then
              Sys.set_signal number Sys.Signal_ignore
          done
        end;
        ignore (Unix.write_substring writer "!" 0 1);
        Unix.close writer;
        Unix.sleepf delay;
        write (marker ^ "-" ^ kind) "survived\n";
        Unix._exit 0
    | pid ->
        Unix.close writer;
        let ready = Bytes.create 1 in
        let length = Unix.read reader ready 0 1 in
        Unix.close reader;
        check ("child did not start: " ^ kind) (length = 1);
        Printf.printf "%s %d\n%!" kind pid
  in
  List.iter spawn ["background"; "session"; "ignored"];
  if stay then wait_forever ()

(* Unix.file_descr is a POSIX descriptor number on the supported Linux hosts.
   Probe it without opening /proc: other backends need not provide procfs. *)
let descriptor_open number =
  match Unix.fstat (Obj.magic number : Unix.file_descr) with
  | _ -> true
  | exception Unix.Unix_error (Unix.EBADF, _, _) -> false

let helper argv =
  let main = function
    | "arguments" :: arguments -> List.iter (Printf.printf "%S\n") (argv.(0) :: arguments)
    | ["environment"] -> Array.iter print_endline (Unix.environment ())
    | ["cwd"] -> print_endline (Sys.getcwd ())
    | ["list"; path] -> List.iter print_endline (names path)
    | ["read"; path] -> print_string (read path)
    | ["observe"; path] -> print_endline (observation path)
    | ["input"] -> print_string (In_channel.input_all stdin)
    | ["status"; status] -> exit (int_of_string status)
    | ["signal-ignored"] -> Unix.kill (Unix.getpid ()) Sys.sigusr1
    | ["signal-blocked"] -> Unix.kill (Unix.getpid ()) Sys.sigusr2
    | ["streams"; size] ->
        let count = int_of_string size in
        output_string stdout (String.make count 'O');
        output_string stderr (String.make count 'E')
    | ["binary-streams"] ->
        output_string stdout "\000\255\013O";
        output_string stderr "\254\000E\010"
    | ["descriptors"; inherited] ->
        for number = 0 to 63 do
          if descriptor_open number then Printf.printf "%d\n" number
        done;
        let number = int_of_string inherited in
        if number > 63 && descriptor_open number then Printf.printf "%d\n" number
    | ["terminal"] ->
        List.iter (fun descriptor -> check "stream is a terminal" (not (Unix.isatty descriptor)))
          [Unix.stdin; Unix.stdout; Unix.stderr];
        (match Unix.openfile "/dev/tty" [Unix.O_RDONLY] 0 with
         | descriptor -> Unix.close descriptor; failwith "controlling terminal"
         | exception Unix.Unix_error ((Unix.ENXIO | Unix.ENOENT | Unix.ENODEV), _, _) -> ())
    | ["mutate"] ->
        write "new" "new bytes\n";
        write "change" "changed\n";
        Unix.unlink "remove";
        Unix.unlink "replace";
        Unix.symlink "change" "replace"
    | ["tree"] ->
        Unix.mkdir "tree" 0o755;
        Unix.mkdir "tree/sub" 0o755;
        write "tree/sub/item" "exported\n";
        Unix.chmod "tree/sub/item" 0o755;
        Unix.symlink "../change" "tree/link";
        Unix.symlink "change" "file-link";
        Unix.symlink "tree" "dir-link"
    | ["fifo"] -> Unix.mkfifo "tree/pipe" 0o644
    | ["write"; path; bytes] -> write path bytes
    | ["create"; path] -> try_create path
    | ["children"; marker; delay; mode] ->
        leave_children marker (float_of_string delay) (mode = "stay")
    | ["hold"] -> print_endline "ready"; flush stdout; wait_forever ()
    | arguments -> failwith ("unknown helper role: " ^ String.concat " " arguments)
  in
  try
    main (List.tl (Array.to_list argv));
    exit 0
  with error ->
    Printf.eprintf "helper: %s\n%!" (Printexc.to_string error);
    exit 125

let refusal = function
  | Exists path -> "Exists " ^ path
  | No_directory -> "No_directory"
  | Not_copied path -> "Not_copied " ^ path
  | Not_started diagnostic -> "Not_started " ^ diagnostic
  | No_file -> "No_file"
  | Not_a_file -> "Not_a_file"
  | Too_large size -> Printf.sprintf "Too_large %d" size

let failure = function
  | Refused value -> refusal value
  | Expired -> "Expired"
  | Lost diagnostic -> "Lost " ^ diagnostic

let ok = function Ok result -> result | Error error -> failwith (failure error)
let expect_error expected = function
  | Error actual when actual = expected -> ()
  | Error actual -> failwith (Printf.sprintf "expected %s, got %s" (failure expected) (failure actual))
  | Ok _ -> failwith ("expected " ^ failure expected ^ ", got success")

let expect_not_started = function
  | Error (Refused (Not_started message)) -> check "empty Not_started diagnostic" (message <> "")
  | Error error -> failwith ("expected Not_started, got " ^ failure error)
  | Ok _ -> failwith "expected Not_started, got success"

let run backend ~run_directory ~helper_executable ~hidden =
  let work = run_directory / "work" in
  let fixture = work / "conformance" in
  let directory = fixture / "backend" in
  let contents = fixture / "contents" in
  let report = run_directory / "out/report" in
  List.iter (fun path -> Unix.mkdir path 0o755) [fixture; directory; contents; contents / "sub"];
  let helper_bytes = read helper_executable in
  write (contents / "helper") helper_bytes;
  Unix.chmod (contents / "helper") 0o755;
  let originals =
    ["change", "original change\n"; "remove", "original remove\n";
     "replace", "original replace\n"; "empty", ""; "sub/data", "abc"]
  in
  List.iter (fun (path, bytes) -> write (contents / path) bytes) originals;
  write report "test-report 1\n";
  check "the fixture needs a hidden directory" (hidden <> []);
  List.iter (fun (path, entry) ->
    check ("host fixture missing: " ^ path / entry) ((Unix.stat (path / entry)).st_kind = Unix.S_REG);
    check ("host listing misses " ^ entry) (List.mem entry (names path))) hidden;
  let context = {
    run = run_directory; directory;
    contents = (function "sample" -> Some contents | _ -> None);
    hidden = List.map fst hidden;
  } in
  let opened = match backend.open_ context with
    | Ok value -> value
    | Error message -> failwith ("open_: " ^ message)
  in
  let start ?(name = "sample") ?(directories = []) () =
    ok (opened.start ~name ~directories ~until:(deadline ()))
  in
  let stop environment = ok (environment.stop ~until:(deadline ())) in
  let read_file ?(max = 4096) environment path = environment.read path ~max ~until:(deadline ()) in
  let export environment path into = environment.export path ~into ~until:(deadline ()) in
  let invoke ?(program = "./helper") ?(cwd = ".") ?(variables = []) ?(input = "")
      ?(prefix = "") ?until environment arguments =
    let command = { arguments = program :: arguments; directory = cwd; environment = variables; input } in
    let out = fixture / "stdout" and err = fixture / "stderr" in
    write out prefix;
    write err prefix;
    let append path = Unix.openfile path [Unix.O_WRONLY; Unix.O_APPEND; Unix.O_CLOEXEC] 0 in
    let status =
      let stdout = append out in
      Fun.protect ~finally:(fun () -> Unix.close stdout) (fun () ->
        let stderr = append err in
        Fun.protect ~finally:(fun () -> Unix.close stderr) (fun () ->
          let until = match until with Some value -> value | None -> deadline () in
          environment.run command ~stdout ~stderr ~until))
    in
    status, read out, read err
  in
  let output (status, out, err) =
    check ("command did not exit 0; stderr: " ^ err) (ok status = Exited 0);
    text "" err;
    out
  in
  let command environment arguments = output (invoke environment arguments) in
  let failures = ref 0 in
  let test name body =
    match body () with
    | () -> Printf.printf "PASS %s\n%!" name
    | exception error ->
        incr failures;
        Printf.printf "FAIL %s: %s\n%!" name (Printexc.to_string error)
  in
  let with_environment body =
    let environment = start () in
    body environment;
    stop environment
  in
  let unchanged environment =
    List.iter (fun (path, bytes) -> text bytes (ok (read_file environment path))) originals;
    expect_error (Refused No_file) (read_file environment "new")
  in
  test "start.contents-and-empty-root" (fun () ->
    with_environment (fun environment ->
      unchanged environment;
      text "change\nempty\nhelper\nremove\nreplace\nsub\n" (command environment ["list"; "."]);
      text "data\n" (command environment ["list"; "sub"]);
      let copy = fixture / "initial" in
      ok (export environment "." copy);
      text helper_bytes (read (copy / "helper"));
      check "helper lost its execute bit" ((Unix.stat (copy / "helper")).st_perm land 0o100 <> 0);
      check "data gained an execute bit" ((Unix.stat (copy / "sub/data")).st_perm land 0o100 = 0));
    let empty = start ~name:"empty" () in
    let copy = fixture / "empty-root" in
    ok (export empty "." copy);
    check "root without contents is not empty" (names copy = []);
    stop empty);
  test "start.independent-copies" (fun () ->
    with_environment (fun first ->
      with_environment (fun second ->
        ignore (command first ["mutate"]);
        text "new bytes\n" (ok (read_file first "new"));
        text "changed\n" (ok (read_file first "change"));
        expect_error (Refused No_file) (read_file first "remove");
        unchanged second;
        with_environment unchanged)));
  test "start.contents-unchanged" (fun () ->
    with_environment (fun environment ->
      ignore (command environment ["mutate"]);
      expect_error (Refused Not_a_file) (read_file environment "replace");
      List.iter (fun (path, bytes) -> text bytes (read (contents / path))) originals;
      text helper_bytes (read (contents / "helper"));
      check "original contents acquired an entry"
        (names contents = ["change"; "empty"; "helper"; "remove"; "replace"; "sub"]
         && names (contents / "sub") = ["data"])));
  test "start.staged-tree" (fun () ->
    with_environment (fun source ->
      ignore (command source ["tree"]);
      let stage = fixture / "stage" in
      ok (export source "tree" stage);
      ignore (command source ["write"; "tree/sub/item"; "changed later"]);
      let target = start ~directories:["received/tree", stage] () in
      text "link\nsub\n" (command target ["list"; "received/tree"]);
      text "exported\n" (ok (read_file target "received/tree/sub/item"));
      let copy = fixture / "staged-copy" in
      ok (export target "received/tree" copy);
      text "../change" (Unix.readlink (copy / "link"));
      check "staged file lost its execute bit" ((Unix.stat (copy / "sub/item")).st_perm land 0o100 <> 0);
      stop target));
  test "start.staged-conflict" (fun () ->
    List.iter (fun path ->
      let stage = fixture / ("conflict-" ^ path) in
      Unix.mkdir stage 0o755;
      write (stage / "marker") "staged";
      expect_error (Refused (Exists path))
        (opened.start ~name:"sample" ~directories:[path, stage] ~until:(deadline ())))
      ["change"; "sub"];
    with_environment unchanged);
  test "run.arguments" (fun () ->
    with_environment (fun environment ->
      text "\"./helper\"\n\"\"\n\"two words\"\n\"a\\nb\"\n\"-flag\"\n"
        (command environment ["arguments"; ""; "two words"; "a\nb"; "-flag"])));
  test "run.environment" (fun () ->
    with_environment (fun environment ->
      let name = "CONFORMANCE_PARENT_ONLY" in
      let previous = Option.value ~default:"" (Sys.getenv_opt name) in
      Unix.putenv name "must not leak";
      Fun.protect ~finally:(fun () -> Unix.putenv name previous) (fun () ->
        text "" (command environment ["environment"]);
        text "A=\nZ=one\ntwo=three\n"
          (output (invoke ~variables:["A", ""; "Z", "one\ntwo=three"] environment ["environment"])))));
  test "run.working-directory" (fun () ->
    with_environment (fun environment ->
      let root = String.trim (command environment ["cwd"]) in
      check "cwd is not absolute" (not (Filename.is_relative root));
      text (root / "sub" ^ "\n")
        (output (invoke ~program:"../helper" ~cwd:"sub" environment ["cwd"]));
      text "abc" (output (invoke ~program:"../helper" ~cwd:"sub" environment ["read"; "data"]))));
  test "run.input-and-eof" (fun () ->
    with_environment (fun environment ->
      let bytes = "\000\255input\n" ^ String.make 65_537 '\x81' in
      text bytes (output (invoke ~input:bytes environment ["input"]));
      text "" (command environment ["input"])));
  test "run.status-and-signal" (fun () ->
    with_environment (fun environment ->
      for status = 0 to 255 do
        let ended, out, err = invoke environment ["status"; string_of_int status] in
        check (Printf.sprintf "expected exit %d" status) (ok ended = Exited status);
        text "" out;
        text "" err
      done;
      let ended, _, _ = invoke environment ["signal-ignored"] in
      check "expected SIGUSR1" (ok ended = Signaled 10)));
  test "run.streams" (fun () ->
    with_environment (fun environment ->
      let ended, out, err = invoke ~prefix:"previous\n" environment ["streams"; "4194304"] in
      check "large-stream command status" (ok ended = Exited 0);
      check "standard output is not whole and separate" (out = "previous\n" ^ String.make 4_194_304 'O');
      check "standard error is not whole and separate" (err = "previous\n" ^ String.make 4_194_304 'E');
      let ended, out, err = invoke environment ["binary-streams"] in
      check "binary-stream command status" (ok ended = Exited 0);
      text "\000\255\013O" out;
      text "\254\000E\010" err));
  test "run.descriptors-terminal-and-signals" (fun () ->
    with_environment (fun environment ->
      let inherited = Unix.openfile report [Unix.O_RDONLY] 0 in
      let action = Sys.signal Sys.sigusr1 Sys.Signal_ignore in
      let mask = Unix.sigprocmask Unix.SIG_BLOCK [Sys.sigusr2] in
      Fun.protect ~finally:(fun () ->
        Unix.close inherited;
        Sys.set_signal Sys.sigusr1 action;
        ignore (Unix.sigprocmask Unix.SIG_SETMASK mask)) (fun () ->
        text "0\n1\n2\n" (command environment ["descriptors"; string_of_int (Obj.magic inherited : int)]);
        text "" (command environment ["terminal"]);
        let ignored, _, _ = invoke environment ["signal-ignored"] in
        let blocked, _, _ = invoke environment ["signal-blocked"] in
        check "inherited ignored SIGUSR1" (ok ignored = Signaled 10);
        check "inherited blocked SIGUSR2" (ok blocked = Signaled 12))));
  let children_started out =
    let lines = String.split_on_char '\n' out in
    let kinds = List.filter_map (fun line ->
      match String.split_on_char ' ' line with
      | [kind; pid] when int_of_string pid > 0 -> Some kind
      | _ -> None) lines
    in
    check ("children did not start: " ^ out) (kinds = ["background"; "session"; "ignored"])
  in
  let children_gone environment marker delay =
    check ("live command or child after run: " ^ marker) (not (running_helper marker));
    text "" (command environment ["status"; "0"]);
    Unix.sleepf delay;
    List.iter (fun kind -> expect_error (Refused No_file) (read_file environment (marker ^ "-" ^ kind)))
      ["background"; "session"; "ignored"];
    text "" (command environment ["status"; "0"])
  in
  test "run.background-children" (fun () ->
    with_environment (fun environment ->
      let marker = Printf.sprintf "normal-%d" (Unix.getpid ()) in
      children_started (command environment ["children"; marker; "4"; "return"]);
      children_gone environment marker 5.));
  test "run.not-started" (fun () ->
    with_environment (fun environment ->
      List.iter (fun (program, cwd) ->
        let status, out, err = invoke ~program ~cwd environment ["status"; "0"] in
        expect_not_started status;
        text "" out;
        text "" err)
        ["./missing", "."; "./change", "."; "./helper", "missing"];
      let status, out, err = invoke ~program:"helper" ~cwd:"sub" ~variables:["PATH", ".."]
        environment ["status"; "0"] in
      expect_not_started status;
      text "" out;
      text "" err));
  test "run.deadline-and-reuse" (fun () ->
    with_environment (fun environment ->
      let until = now () +. 4. in
      let marker = Printf.sprintf "expired-%d" (Unix.getpid ()) in
      let status, out, err = invoke ~until environment ["children"; marker; "9"; "stay"] in
      (* Allow five seconds for reaping and scheduling on a loaded host. *)
      let returned = now () in
      check "returned before until" (returned >= until);
      check "returned too late after until" (returned <= until +. 5.);
      expect_error Expired status;
      text "" err;
      children_started out;
      children_gone environment marker 10.));
  test "read.bounds" (fun () ->
    with_environment (fun environment ->
      text "abc" (ok (read_file environment "sub/data"));
      text "" (ok (read_file ~max:0 environment "empty"));
      text "abc" (ok (read_file ~max:3 environment "sub/data"));
      expect_error (Refused (Too_large 3)) (read_file ~max:2 environment "sub/data")));
  test "read.refusals" (fun () ->
    with_environment (fun environment ->
      ignore (command environment ["tree"]);
      expect_error (Refused No_file) (read_file environment "absent");
      List.iter (fun path -> expect_error (Refused Not_a_file) (read_file environment path))
        ["sub"; "file-link"; "dir-link/sub/item"]));
  test "export.tree-and-refusals" (fun () ->
    with_environment (fun environment ->
      ignore (command environment ["tree"]);
      let copy = fixture / "exported" in
      ok (export environment "tree" copy);
      check "exported entries differ" (names copy = ["link"; "sub"] && names (copy / "sub") = ["item"]);
      text "exported\n" (read (copy / "sub/item"));
      check "exported file lost its execute bit" ((Unix.stat (copy / "sub/item")).st_perm land 0o100 <> 0);
      text "../change" (Unix.readlink (copy / "link"));
      text "original change\n" (ok (read_file environment "change"));
      ignore (command environment ["fifo"]);
      expect_error (Refused (Not_copied "pipe")) (export environment "tree" (fixture / "bad-export"));
      List.iter (fun path ->
        expect_error (Refused No_directory) (export environment path (fixture / "no-directory")))
        ["missing"; "change"; "dir-link/sub"]));
  test "isolation.run-directory" (fun () ->
    with_environment (fun first ->
      with_environment (fun second ->
        let other = String.trim (command first ["cwd"]) in
        List.iter (fun path -> text "absent\n" (command second ["observe"; path]))
          [contents / "change"; report; other / "change"];
        let cwd = String.trim (command second ["cwd"]) in
        let expected =
          if String.starts_with ~prefix:(directory ^ "/") cwd then
            let relative = String.sub cwd (String.length directory + 1)
              (String.length cwd - String.length directory - 1) in
            "directory:" ^ List.hd (String.split_on_char '/' relative) ^ "\n"
          else "absent\n"
        in
        text expected (command second ["observe"; directory]))));
  test "isolation.hidden-host-paths" (fun () ->
    with_environment (fun environment ->
      List.iter (fun (path, entry) ->
        text "absent\n" (command environment ["observe"; path / entry]);
        let listing = command environment ["observe"; path] in
        check ("hidden path still has a listing: " ^ listing)
          (listing = "absent\n" || listing = "directory:\n");
        check ("write to hidden path succeeded: " ^ path)
          (command environment ["create"; path / "conformance-write"] <> "created\n")) hidden));
  test "isolation.stop" (fun () ->
    let environment = start () in
    let marker = Printf.sprintf "stopped-%d" (Unix.getpid ()) in
    children_started (command environment ["children"; marker; "4"; "return"]);
    stop environment;
    check "live command or child after stop" (not (running_helper marker)));
  test "time.past-until" (fun () ->
    let until = now () -. 1. in
    let stage = fixture / "past-stage" in
    Unix.mkdir stage 0o755;
    write (stage / "marker") "unconsumed";
    expect_error Expired (opened.start ~name:"sample" ~directories:["never", stage] ~until);
    text "unconsumed" (read (stage / "marker"));
    with_environment (fun environment ->
      let status, out, err =
        invoke ~prefix:"unchanged" ~until environment ["write"; "never"; "unexpected"]
      in
      expect_error Expired status;
      text "unchanged" out;
      text "unchanged" err;
      expect_error Expired (environment.read "change" ~max:4096 ~until);
      let into = fixture / "past-export" in
      expect_error Expired (environment.export "." ~into ~until);
      check "expired export created its destination" (absent into);
      expect_error Expired (environment.stop ~until);
      expect_error (Refused No_file) (read_file environment "never");
      unchanged environment));
  !failures
