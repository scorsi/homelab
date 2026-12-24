open Test_run
open Test_support

let statement class_name reason =
  let why = match reason with None -> "" | Some value -> "reason " ^ value ^ "\n" in
  write "../out/statement" ("test-statement 1\nclass " ^ class_name ^ "\n" ^ why)

let child_identity () =
  let bytes = read "/proc/self/stat" in
  let pid = String.sub bytes 0 (String.index bytes ' ') in
  pid ^ " " ^ start_time bytes ^ "\n"

let leave_child () =
  let ready, notify = Unix.pipe ~cloexec:true () in
  flush_all ();
  match Unix.fork () with
  | 0 ->
    Unix.close ready;
    ignore (Unix.setsid ());
    write "child" (child_identity ());
    send notify;
    Unix.close notify;
    (* A broken supervisor must be able to return eventually even if it never kills. *)
    Unix.sleep 16;
    Unix._exit 0
  | _ ->
    Unix.close notify;
    receive ready;
    Unix.close ready

let status_fields () =
  String.split_on_char '\n' (read "/proc/self/status")
  |> List.filter_map (fun line ->
    match String.index_opt line ':' with
    | None -> None
    | Some colon ->
      Some (String.sub line 0 colon, String.trim (String.sub line (colon + 1) (String.length line - colon - 1))))

let open_descriptors () =
  let fd_names = directory_names "/proc/self/fd" in
  (* Exactly one entry vanishes when the directory reader closes its own descriptor. *)
  let descriptors = List.sort String.compare fd_names |> List.filter_map (fun name ->
    match Unix.readlink ("/proc/self/fd" / name) with
    | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None
    | path -> Some (name ^ " " ^ path))
  in
  check "expected exactly one transient directory descriptor"
    (List.length fd_names = List.length descriptors + 1);
  descriptors

let extra_run_descriptors ~max_extra before =
  let after = open_descriptors () in
  let extra = List.filter (fun entry -> not (List.mem entry before)) after in
  check "the exception path closed a descriptor the command already owned"
    (List.for_all (fun entry -> List.mem entry after) before);
  check ("too many descriptors survived the exception: " ^ String.concat ", " extra)
    (List.length extra <= max_extra);
  List.map (fun entry ->
    let split = String.index entry ' ' in
    let number = String.sub entry 0 split in
    let info = read ("/proc/self/fdinfo" / number) in
    let flags = List.find (String.starts_with ~prefix:"flags:") (String.split_on_char '\n' info) in
    let value = String.trim (String.sub flags 6 (String.length flags - 6)) in
    check ("escaped descriptor is not close-on-exec: " ^ entry)
      (int_of_string ("0o" ^ value) land 0o2000000 <> 0);
    String.sub entry (split + 1) (String.length entry - split - 1)) extra

let report_inheritance () =
  let status = status_fields () in
  let get key = List.assoc key status in
  let descriptors = open_descriptors () in
  let current = Sys.getcwd () in
  check "program working directory is not empty" (directory_names "." = []);
  let stat = stat_fields (read "/proc/self/stat") in
  let mask = Unix.umask 0o022 in
  (match input_char stdin with
   | exception End_of_file -> ()
   | _ -> failwith "standard input was not empty");
  let report name value = Printf.printf "%s %s\n" name value in
  report "cwd" current;
  report "argv" (String.concat " " (Array.to_list (Array.map (Printf.sprintf "%S") Sys.argv)));
  report "environment" (String.concat " " (Array.to_list (Array.map (Printf.sprintf "%S") (Unix.environment ()))));
  List.iter (report "fd") descriptors;
  report "signal-mask" (get "SigBlk");
  (* OCaml installs some handlers before main; SIGUSR1 is not one of them. *)
  let ignores = Int64.of_string ("0x" ^ get "SigIgn") in
  let catches = Int64.of_string ("0x" ^ get "SigCgt") in
  let usr1 = Int64.shift_left 1L 9 in
  report "usr1-default" (string_of_bool (Int64.logand (Int64.logor ignores catches) usr1 = 0L));
  (* SIGTERM is also the command's installed OCaml handler in this fixture. *)
  Unix.kill 1 Sys.sigterm;
  report "umask" (Printf.sprintf "%03o" mask);
  report "pid" (string_of_int (Unix.getpid ()));
  report "parent" (string_of_int (Unix.getppid ()));
  report "session" (List.nth stat (6 - 3));
  report "terminal" (List.nth stat (7 - 3));
  report "uid" (Printf.sprintf "%d %d" (Unix.getuid ()) (Unix.geteuid ()));
  report "gid" (Printf.sprintf "%d %d" (Unix.getgid ()) (Unix.getegid ()));
  List.iter (fun key -> report key (get key)) ["CapInh"; "CapPrm"; "CapEff"; "CapAmb"];
  prerr_endline "stderr witness"

let allocate kind =
  let count = 72 * 1024 * 1024 in
  let fill () =
    match kind with
    | "large" -> ignore (Sys.opaque_identity (Bytes.make count 'a'))
    | "small" ->
      (* Objects smaller than one minor heap block, retained throughout the loop. *)
      let held = ref [] in
      for _ = 1 to Int.div count 1024 do
        held := Bytes.make 1024 'a' :: !held
      done;
      ignore (Sys.opaque_identity !held)
    | _ -> failwith "unknown allocation fixture"
  in
  (* This witness is written before the allocation: a limit on RLIMIT_AS that
     prevents OCaml's startup cannot masquerade as the requested exhaustion. *)
  List.iter (fun line ->
    if String.starts_with ~prefix:"Max data size" line then print_endline line)
    (String.split_on_char '\n' (read "/proc/self/limits"));
  flush stdout;
  match fill () with
  | () -> statement "pass" None; exit 0
  | exception Out_of_memory -> prerr_endline "allocation raised Out_of_memory"; exit 2

let as_program = function
  | ["exit"; status] -> exit (int_of_string status)
  | ["signal"] -> Unix.kill (Unix.getpid ()) Sys.sigterm; failwith "SIGTERM did not end the program"
  | "large-argv" :: _ -> exit 0
  | ["late-exit"] -> Unix.sleepf 2.25; exit 0
  | ["statement-boundary"; extra] ->
    let prefix = "test-statement 1\nclass failure\nreason " in
    let reason = String.make (4096 - String.length prefix - 1) 'a' in
    write "../out/statement" (prefix ^ reason ^ "\n" ^ extra);
    exit 1
  | ["state"; class_name; status] ->
    statement class_name (if class_name = "failure" then Some "wrong answer" else None);
    exit (int_of_string status)
  | ["state-and-signal"] ->
    statement "pass" None;
    Unix.kill (Unix.getpid ()) Sys.sigterm;
    failwith "SIGTERM did not end the program"
  | ["truncated"] -> write "../out/statement" "test-statement 1\nclass pas"; exit 0
  | ["statement-link"] ->
    write "../out/target" "test-statement 1\nclass pass\n";
    Unix.symlink "target" "../out/statement";
    exit 0
  | ["result-link"] ->
    write "../out/target" "ordinary bytes";
    Unix.symlink "target" "../out/z";
    exit 0
  | ["result-file"] ->
    write "../out/z" "file bytes"; write "../out/extra" "not declared";
    print_endline "output"; prerr_endline "error"; exit 0
  | ["replace"; entry; kind] ->
    let path = "../" ^ entry in
    (match entry with
     | "out" -> Unix.rmdir path
     | "stdout" | "supervision" -> Unix.unlink path
     | _ -> ());
    (match kind with
     | "directory" -> Unix.mkdir path 0o700
     | "file" -> write path "replacement inode"
     | "link" ->
       let target =
         if entry = "out" then "../outside-dir"
         else if entry = "supervision" then "../outside-record"
         else if String.starts_with ~prefix:"out/" entry then "../../outside-file"
         else "../outside-file"
       in
       Unix.symlink target path
     | _ -> failwith "unknown replacement kind");
    if List.mem entry ["stdout"; "supervision"] then write "../out/z" "result";
    if List.mem entry ["out/z"; "stdout"; "supervision"] then statement "pass" None;
    exit 0
  | ["record"; kind; bytes] ->
    let path = "../supervision" in
    (match kind with
     | "missing" -> Unix.unlink path
     | "directory" -> Unix.unlink path; Unix.mkdir path 0o700
     | "link" -> Unix.unlink path; Unix.symlink "../outside-record" path
     | "pipe" -> Unix.unlink path; Unix.mkfifo path 0o600
     | "file" -> write path bytes
     | "closed" -> write path bytes; Unix.chmod path 0
     | _ -> failwith "unknown supervision record fixture");
    exit 0
  | ["permissions"; entry] ->
    write "../out/z" "file bytes";
    print_endline "stdout witness";
    prerr_endline "stderr witness";
    List.iter (fun path -> Unix.chmod ("../" ^ path) 0)
      (if entry = "streams" then ["stdout"; "stderr"] else [entry]);
    exit 0
  | ["report"; _; _] -> report_inheritance (); exit 0
  | ["leave-child"] -> leave_child (); exit 0
  | ["sleep-ignoring-signals"] ->
    (* SIGKILL and SIGSTOP cannot be caught. Glibc reserves Linux signals 32 and 33. *)
    for signal = 1 to 64 do
      if not (List.mem signal [9; 19; 32; 33]) then Sys.set_signal signal Sys.Signal_ignore
    done;
    leave_child ();
    Unix.sleep 16;
    exit 0
  | ["state-and-sleep"] -> statement "pass" None; Unix.sleep 16; exit 0
  | ["allocate"; kind] -> allocate kind
  | ["matrix"] ->
    leave_child ();
    (* Keep the program alive through pidfd_open/select in the routine trace. *)
    Unix.sleepf 0.25;
    write "../out/z" "matrix";
    statement "pass" None;
    exit 0
  | ["live"] ->
    leave_child ();
    Unix.kill 1 Sys.sigterm;
    write "program" (child_identity ());
    (* The shell can release this program through a fixture file. A finite
       fallback bounds a broken run even if the command is killed. *)
    let finish = Unix.gettimeofday () +. 45. in
    while absent "finish" && Unix.gettimeofday () < finish do Unix.sleepf 0.02 done;
    exit 0
  | _ -> failwith "unknown as-program arguments"

let copy_probe directory path =
  let destination = directory / path in
  write destination (read Sys.executable_name);
  Unix.chmod destination 0o700

let run_case ?(place = fun directory -> copy_probe directory "probe")
    ?(supervise = fun _ run -> run ()) ?(after_remove = ignore) fields verify =
  let specification = ok (make fields) in
  temporary "supervise" (fun work ->
    let handle = ok (Test_work.acquire work) in
    let run = ok (Test_work.prepare handle) in
    let path = Test_work.run_path run in
    Fun.protect ~finally:(fun () ->
      ok (Test_work.remove handle);
      Test_work.release handle;
      check "WORK/run survived successful remove" (absent path);
      after_remove work) (fun () ->
      place (Test_work.inputs run);
      flush_all ();
      let start = Unix.gettimeofday () in
      let result = supervise path (fun () -> Test_run.run run specification) in
      verify path result (Unix.gettimeofday () -. start);
      invalid_argument (fun () -> Test_run.run run specification)))

let role args = fields ("as-program" :: args)

let statement_read_boundary () =
  test "run refuses a valid 4096-byte statement with a 4097th byte" (fun () ->
    run_case { (role ["statement-boundary"; "x"]) with states_class = true } (fun path result _ ->
      check "statement fixture did not write 4097 bytes"
        ((Unix.stat (path / "out" / "statement")).st_size = 4097);
      check "program did not exit with status 1" (result.ending = Exited 1);
      outcome Infrastructure_error
        (Some "the program exited with status 1 with a malformed statement: longer than 4096 bytes") result;
      check "the statement reader missed the 4097th byte"
        (result.statement = Malformed "longer than 4096 bytes")))

let run_classes () =
  let cases = [
    "plain exit 0", false, ["exit"; "0"], Exited 0, Pass, None;
    "plain exit 3", false, ["exit"; "3"], Exited 3, Failure, Some "the program exited with status 3";
    "plain signal", false, ["signal"], Signaled 15, Failure, Some "the program was killed by signal 15";
    "a plain run ignores a statement", false, ["state"; "failure"; "0"], Exited 0, Pass, None;
    "missing statement", true, ["exit"; "0"], Exited 0, Infrastructure_error,
      Some "the program exited with status 0 without a statement";
    "truncated statement", true, ["truncated"], Exited 0, Infrastructure_error,
      Some "the program exited with status 0 with a malformed statement: truncated";
    "stated pass", true, ["state"; "pass"; "0"], Exited 0, Pass, None;
    "stated failure", true, ["state"; "failure"; "1"], Exited 1, Failure, Some "wrong answer";
    "stated timeout", true, ["state"; "timeout"; "1"], Exited 1, Timeout, None;
    "stated infrastructure error", true, ["state"; "infrastructure-error"; "1"],
      Exited 1, Infrastructure_error, None;
    "pass with status 1", true, ["state"; "pass"; "1"], Exited 1, Infrastructure_error,
      Some "the program stated pass and exited with status 1";
    "failure with status 0", true, ["state"; "failure"; "0"], Exited 0, Infrastructure_error,
      Some "the program stated failure and exited with status 0";
    "failure with status 2", true, ["state"; "failure"; "2"], Exited 2, Infrastructure_error,
      Some "the program stated failure and exited with status 2";
    "statement and signal", true, ["state-and-signal"], Signaled 15, Infrastructure_error,
      Some "the program stated pass and was killed by signal 15";
  ] in
  List.iter (fun (name, states_class, args, ending, class_, reason) ->
    test ("run: " ^ name) (fun () ->
      run_case { (role args) with states_class } (fun path result _ ->
        outcome class_ reason result;
        check "wrong ending" (result.ending = ending);
        if not states_class then check "undeclared statement was read" (result.statement = Not_read);
        let expected = match ending with
          | Exited status -> Printf.sprintf "exited %d" status
          | Signaled signal -> Printf.sprintf "signaled %d" signal
          | _ -> assert false
        in
        text ("test-outcome 1\n" ^ expected ^ "\n") (read (path / "outcome"))))) cases;
  test "run: a symlink is an unreadable statement, even with readable valid bytes at its target"
    (fun () -> run_case { (role ["statement-link"]) with states_class = true } (fun path result _ ->
       let reason = "command: openat2 " ^ path / "out" / "statement" ^ ": not a regular file" in
      outcome Infrastructure_error (Some reason) result;
      check "symlink statement was not recorded as unreadable" (result.statement = Unreadable reason)));
  List.iter (fun (name, args, expected_reason, expected_file) ->
    test ("run: " ^ name) (fun () ->
      run_case { (role args) with result_files = ["z"; "a"] } (fun _ result _ ->
        outcome Infrastructure_error (Some expected_reason) result;
        check "wrong result entries" (result.result_files = ["z", expected_file; "a", Absent]))))
    ["missing declared file", ["exit"; "0"], "result file z is missing", Absent;
     "symbolic link result", ["result-link"], "result file z is not a regular file", Not_regular];
  test "run: streams and declared result paths hold the original bytes" (fun () ->
    run_case { (role ["result-file"]) with result_files = ["z"] } (fun path result _ ->
      outcome Pass None result;
      check "incorrect stdout path" (result.stdout = Some (path / "stdout"));
      check "incorrect stderr path" (result.stderr = Some (path / "stderr"));
      check "declared file is missing, replaced, or has extra entries"
        (result.result_files = ["z", Present (path / "out" / "z")]);
      List.iter (fun name ->
        let stat = Unix.lstat (path / name) in
        check ("wrong kind or permissions for " ^ name)
          (stat.st_kind = Unix.S_REG && stat.st_perm = 0o600))
        ["supervision"; "outcome"; "stdout"; "stderr"];
      text "output\n" (read (path / "stdout"));
      text "error\n" (read (path / "stderr"));
      text "file bytes" (read (path / "out" / "z"))))

let outside_files work =
  let valid_pass = "test-statement 1\nclass pass\n" in
  write (work / "outside-file") valid_pass;
  write (work / "outside-record") "test-supervision 2\n";
  Unix.mkdir (work / "outside-dir") 0o700;
  write (work / "outside-dir" / "statement") valid_pass;
  write (work / "outside-dir" / "z") "outside result"

let record_removal () =
  let boot = boot_id () and pid = Unix.getpid () in
  let start = start_time (proc_stat pid) in
  (* These records deliberately do not match a live identity. The host suite
     covers a matching identity with a separately owned subject. *)
  let reused_pid = supervision_record ~boot ~pid
    ~start:Int64.(to_string (succ (of_string start))) in
  let another_boot = (if boot.[0] = '0' then "1" else "0") ^
    String.sub boot 1 (String.length boot - 1) in
  let wrong_boot = supervision_record ~boot:another_boot ~pid ~start in
  let check_again work =
    let handle = ok (Test_work.acquire work) in
    Test_work.release handle;
    check "acquire found a leftover run" (absent (work / "run"));
    text "test-supervision 2\n" (read (work / "outside-record"))
  in
  List.iter (fun (name, kind, bytes) ->
    test ("remove after a program leaves " ^ name) (fun () ->
      let place directory =
        copy_probe directory "probe";
        write (Filename.dirname (Filename.dirname directory) / "outside-record") "test-supervision 2\n"
      in
      run_case ~place ~after_remove:check_again (role ["record"; kind; bytes]) (fun path result _ ->
        outcome Pass None result;
        let record = path / "supervision" in
        match kind with
        | "missing" -> check "program left a record" (absent record)
        | "file" -> text bytes (read record)
        | "closed" ->
          (match Unix.openfile record [Unix.O_RDONLY] 0 with
           | exception Unix.Unix_error (Unix.EACCES, _, _) -> ()
           | fd -> Unix.close fd; failwith "program did not close the record by permissions")
        | "link" -> text "../outside-record" (Unix.readlink record)
        | "directory" -> check "record is not a directory" ((Unix.lstat record).st_kind = Unix.S_DIR)
        | "pipe" -> check "record is not a pipe" ((Unix.lstat record).st_kind = Unix.S_FIFO)
        | _ -> assert false)))
    ["no record", "missing", ""; "an empty record", "file", "";
     "a cut record", "file", "test-supervision 1\nboot ";
     "an altered record", "file", "not a supervision record\n";
     "another version", "file", "test-supervision 2\n";
     "another boot", "file", wrong_boot; "a reused PID", "file", reused_pid;
     "a directory", "directory", ""; "a symlink", "link", ""; "a pipe", "pipe", "";
     "a closed record", "closed", reused_pid]

let permissions () =
  List.iter (fun entry ->
    test ("result permissions: " ^ entry) (fun () ->
      run_case { (role ["permissions"; entry]) with result_files = ["z"] } (fun path result _ ->
        match entry with
        | "streams" ->
          outcome Pass None result;
          List.iter (fun (name, returned, contents) ->
            let file = path / name in
            check "stream path was lost" (returned = Some file);
            check "stream mode not restored to 0600" ((Unix.stat file).st_perm = 0o600);
            text contents (read file))
            ["stdout", result.stdout, "stdout witness\n"; "stderr", result.stderr, "stderr witness\n"]
        | _ ->
          let reason = "command: openat2 " ^ path / "out" / "z" ^ ": Permission denied" in
          outcome Infrastructure_error (Some reason) result;
          check "unreadable result was handed back" (result.result_files = ["z", Unreadable reason]))))
    ["out"; "out/z"; "streams"]

(* Seed the pinned native runtime's noted-signal table, independently of
   Test_linux. Both signals remain blocked until the test explicitly unmasks them. *)
external note_signal : (int [@untagged]) -> unit =
  "caml_record_signal" "caml_record_signal" [@@noalloc]

exception Noted_handler_raised
exception Waiting_handler_raised
exception Opening_handler_raised

let check_raising_handler ~mark path run specification =
  let blocked = [Sys.sigusr1; Sys.sigusr2] in
  let calls = ref [] in
  let raised_mask = ref [] in
  let first = Sys.signal Sys.sigusr1 (Sys.Signal_handle (fun signal ->
    calls := signal :: !calls;
    raised_mask := Unix.sigprocmask Unix.SIG_BLOCK [];
    raise Noted_handler_raised)) in
  let second = Sys.signal Sys.sigusr2 (Sys.Signal_handle (fun signal -> calls := signal :: !calls)) in
  let original_mask = Unix.sigprocmask Unix.SIG_SETMASK blocked in
  Fun.protect ~finally:(fun () ->
    Sys.set_signal Sys.sigusr1 first;
    Sys.set_signal Sys.sigusr2 second;
    ignore (Unix.sigprocmask Unix.SIG_SETMASK original_mask)) (fun () ->
    let descriptors = open_descriptors () in
    mark "run";
    (* Linux numbers: enqueue USR2 first to check dispatch by signal number. *)
    note_signal 12;
    note_signal 10;
    check "handler ran before Test_run.run" (!calls = []);
    (match Test_run.run run specification with
     | exception Noted_handler_raised -> ()
     | _ -> failwith "the C6 handler exception did not escape Test_run.run");
    mark "returned";
    ignore (extra_run_descriptors ~max_extra:1 descriptors);
    check "a later handler ran before the exception escaped" (!calls = [Sys.sigusr1]);
    check "handler did not run with the fork mask"
      (List.for_all (fun signal -> List.mem signal !raised_mask) (Sys.sigterm :: blocked));
    check "C6 did not restore the entry mask"
      (List.sort compare (Unix.sigprocmask Unix.SIG_BLOCK []) = List.sort compare blocked);
    check "run directory differs from the C2 layout"
      (List.sort String.compare (directory_names path) =
        ["in"; "out"; "outcome"; "stderr"; "stdout"; "supervision"; "work"]);
    List.iter (fun name ->
      check (name ^ " is not a regular file") ((Unix.lstat (path / name)).st_kind = Unix.S_REG);
      text "" (read (path / name))) ["outcome"; "stderr"; "stdout"; "supervision"];
    List.iter (fun name -> check (name ^ " is not empty") (directory_names (path / name) = []))
      ["out"; "work"];
    ignore (Unix.sigprocmask Unix.SIG_UNBLOCK blocked);
    Gc.minor ();
    check "the runtime did not retain exactly the later handler" (!calls = [Sys.sigusr2; Sys.sigusr1]))

let raising_handler () =
  test "a noted handler can raise at C6 without starting a holder" (fun () ->
    temporary "raising-handler" (fun work ->
      let handle = ok (Test_work.acquire work) in
      let run = ok (Test_work.prepare handle) in
      let path = Test_work.run_path run in
      copy_probe (Test_work.inputs run) "probe";
      let specification = ok (make (role ["exit"; "0"])) in
      Fun.protect ~finally:(fun () ->
        ok (Test_work.remove handle);
        Test_work.release handle;
        check "WORK/run survived removal after C6" (absent path)) (fun () ->
        check_raising_handler ~mark:ignore path run specification)))

let signals_during_forks () =
  test "a signal every few milliseconds only runs the command handler in the command" (fun () ->
    temporary "signal-forks" (fun fixture ->
      let owner = Unix.getpid () in
      let leaked = fixture / "leaked" in
      let received = ref 0 in
      (* Linux SIGWINCH has an ignored default. The sender is reaped before
         restoring the action, even if a fixture run fails. *)
      let signal = 28 in
      let previous = Sys.signal signal (Sys.Signal_handle (fun _ ->
        let pid = Unix.getpid () in
        if pid = owner then incr received else write leaked (string_of_int pid))) in
      Fun.protect ~finally:(fun () -> Sys.set_signal signal previous) (fun () ->
        flush_all ();
        match Unix.fork () with
        | 0 ->
          let until = Unix.gettimeofday () +. 10. in
          (try
             while Unix.gettimeofday () < until do
               Unix.kill owner signal;
               Unix.sleepf 0.003
             done
           with Unix.Unix_error (Unix.ESRCH, _, _) -> ());
          Unix._exit 0
        | sender ->
          Fun.protect ~finally:(fun () -> stop sender) (fun () ->
            let during_run = ref 0 in
            let supervise _ run =
              let before = !received in
              let result = run () in
              during_run := !during_run + (!received - before);
              result
            in
            for _ = 1 to 64 do
              run_case ~supervise (role ["exit"; "0"]) (fun _ result _ -> outcome Pass None result)
            done;
            check "no handled signal arrived during a run" (!during_run > 0);
            check "a tracee ran the command's signal handler" (absent leaked)))))

let replaced_entries () =
  let place directory =
    copy_probe directory "probe";
    outside_files (Filename.dirname (Filename.dirname directory))
  in
  List.iter (fun (entry, kind, states_class, result_files, verify) ->
    test ("replace " ^ entry ^ " with " ^ kind) (fun () ->
      run_case ~place { (role ["replace"; entry; kind]) with states_class; result_files }
        (fun path result _ ->
          let parent = Filename.dirname path in
          text "test-statement 1\nclass pass\n" (read (parent / "outside-file"));
          text "test-supervision 2\n" (read (parent / "outside-record"));
          text "outside result" (read (parent / "outside-dir" / "z"));
          verify path result)))
    (List.concat_map (fun kind -> [
      "out/statement", kind, true, [], (fun path result ->
        let reason = "command: openat2 " ^ path / "out" / "statement" ^ ": not a regular file" in
        outcome Infrastructure_error (Some reason) result;
        check "replacement was not unreadable" (result.statement = Unreadable reason));
      "out/z", kind, false, ["z"], (fun _ result ->
        outcome Infrastructure_error (Some "result file z is not a regular file") result;
        check "wrong result entries" (result.result_files = ["z", Not_regular]));
      "stdout", kind, false, [], (fun path result ->
        let reason = path / "stdout" ^ " is no longer the file that was created" in
        outcome Infrastructure_error (Some reason) result;
        check "replaced stream was returned" (result.stdout = None && result.stderr = Some (path / "stderr")));
      "supervision", kind, false, [], (fun _ result ->
        outcome Pass None result;
        check "replaced on-disk supervision changed the ending" (result.ending = Exited 0));
    ]) ["link"; "directory"] @ [
      "stdout", "file", false, [], (fun path result ->
        let reason = path / "stdout" ^ " is no longer the file that was created" in
        outcome Infrastructure_error (Some reason) result;
        check "replaced regular stream was returned" (result.stdout = None));
      "out", "link", true, ["z"], (fun path result ->
        let reason = "command: openat2 " ^ path / "out" / "statement" ^ ": not a regular file" in
        outcome Infrastructure_error (Some reason) result;
        check "linked out was followed for statement or result"
          (result.statement = Unreadable reason && result.result_files = ["z", Not_regular]));
    ])

let input_checks () =
  List.iter (fun (name, place, reason) ->
    test ("preflight: " ^ name) (fun () ->
      run_case ~place (role ["exit"; "0"]) (fun path result _ ->
        outcome Infrastructure_error (Some reason) result;
        check "wrong preflight ending" (result.ending = Refused reason);
        check "preflight created run records or streams"
          (List.sort String.compare (directory_names path) = ["in"; "out"; "work"] &&
           result.stdout = None && result.stderr = None))))
    ["missing file", ignore, {|input "probe" is missing|};
     "wrong execute bit", (fun dir -> write (dir / "probe") "not executable"),
       {|input "probe" is not executable|};
     "unexpected entry", (fun dir -> copy_probe dir "probe"; write (dir / "x") "extra"),
       {|input directory holds "x", which no input names|};
     "symbolic link", (fun dir -> Unix.symlink "/dev/null" (dir / "probe")),
       {|input "probe" is not a regular file|}];
  test "exec failure keeps the diagnostic and reports Not_started" (fun () ->
    run_case ~place:(fun dir -> let path = dir / "probe" in
      write path "not an executable image"; Unix.chmod path 0o700)
      (role ["exit"; "0"]) (fun path result _ ->
        let reason = "program: execve ../in/probe: Exec format error" in
        outcome Infrastructure_error (Some reason) result;
        check "invalid executable started" (result.ending = Not_started reason);
        text ("test-outcome 1\nnot-started " ^ reason ^ "\n") (read (path / "outcome"));
        text "" (read (path / "stdout"));
        text "" (read (path / "stderr"))));
  test "an exec diagnostic preserves a line feed in the input path" (fun () ->
    let program = "bad\nprobe" in
    run_case ~place:(fun dir -> let path = dir / program in
      write path "not an executable image"; Unix.chmod path 0o700)
      { (role ["exit"; "0"]) with program; inputs = [{path = program; executable = true}] }
      (fun path result _ ->
        let reason = "program: execve ../in/bad\nprobe: Exec format error" in
        outcome Infrastructure_error (Some reason) result;
        check "multiline diagnostic lost its ending" (result.ending = Not_started reason);
        text ("test-outcome 1\nnot-started " ^ reason ^ "\n") (read (path / "outcome"))));
  test "input validation walks bytewise and depth first before reporting absence" (fun () ->
    run_case
      ~place:(fun directory ->
        write (directory / "z-extra") "unexpected";
        Unix.mkdir (directory / "a") 0o700;
        write (directory / "a" / "extra") "first unexpected entry")
      { (role ["exit"; "0"]) with inputs = [
          {path = "probe"; executable = true}; {path = "a/data"; executable = false};
        ] }
      (fun _ result _ ->
        let reason = {|input directory holds "a/extra", which no input names|} in
        outcome Infrastructure_error (Some reason) result;
        check "input walk did not refuse at the first unexpected entry" (result.ending = Refused reason)))

let inheritance () =
  test "program receives only the specified arguments, environment, paths, descriptors and process state"
    (fun () ->
      let saved_mask = Unix.umask 0o077 in
      let saved_signal = Sys.signal Sys.sigusr1 Sys.Signal_ignore in
      let saved_blocked = Unix.sigprocmask Unix.SIG_BLOCK [Sys.sigusr2] in
      let one = Unix.openfile "/dev/null" [Unix.O_RDONLY] 0 in
      let two = Unix.dup ~cloexec:false one in
      Fun.protect ~finally:(fun () ->
        Unix.close one; Unix.close two;
        ignore (Unix.umask saved_mask);
        Sys.set_signal Sys.sigusr1 saved_signal;
        ignore (Unix.sigprocmask Unix.SIG_SETMASK saved_blocked)) (fun () ->
         let environment = ["Z", "one=two"; "A", "line\nbreak"] in
         let supervise path run =
           let witness = path / "work" / "handler" in
           let previous = Sys.signal Sys.sigterm (Sys.Signal_handle (fun _ -> write witness "handled")) in
           Fun.protect ~finally:(fun () -> Sys.set_signal Sys.sigterm previous) (fun () ->
             let result = run () in
             check "the command's handler ran in a tracee" (absent witness);
             Unix.kill (Unix.getpid ()) Sys.sigterm;
             text "handled" (read witness);
             result)
         in
         run_case ~supervise { (role ["report"; ""; "a b"]) with environment } (fun path result _ ->
          outcome Pass None result;
          let session = List.nth (stat_fields (read "/proc/self/stat")) (6 - 3) in
          let report = String.split_on_char '\n' (read (path / "stdout")) in
          let got_session, report = List.partition (String.starts_with ~prefix:"session ") report in
          check "program still has the command's session, or no session was reported"
            (match got_session with [value] -> value <> "session " ^ session | _ -> false);
          let expected = [
            "cwd " ^ path / "work";
            {|argv "../in/probe" "as-program" "report" "" "a b"|};
            {|environment "Z=one=two" "A=line\nbreak"|};
            "fd 0 /dev/null"; "fd 1 " ^ path / "stdout"; "fd 2 " ^ path / "stderr";
            "signal-mask 0000000000000000"; "usr1-default true"; "umask 022";
            "pid 2"; "parent 1"; "terminal 0";
             Printf.sprintf "uid %d %d" (Unix.geteuid ()) (Unix.geteuid ());
             Printf.sprintf "gid %d %d" (Unix.getegid ()) (Unix.getegid ());
           ] in
           let caps, report = List.partition (String.starts_with ~prefix:"Cap") report in
           text (String.concat "\n" (expected @ [""])) (String.concat "\n" report);
           if Unix.geteuid () <> 0 then
             check "program inherited capabilities" (caps = List.map (fun key -> key ^ " 0000000000000000")
               ["CapInh"; "CapPrm"; "CapEff"; "CapAmb"]);
           text "stderr witness\n" (read (path / "stderr")))));
  test "a command ignoring SIGCHLD gets the wait4 infrastructure error" (fun () ->
    let supervise _ run =
      let previous = Sys.signal Sys.sigchld Sys.Signal_ignore in
      Fun.protect ~finally:(fun () -> Sys.set_signal Sys.sigchld previous) run
    in
    run_case ~supervise (role ["exit"; "0"]) (fun _ result _ ->
      outcome Infrastructure_error (Some "command: wait4: No child processes") result))

let child_gone path =
  let pid, started =
    match words (read (path / "work" / "child")) with
    | [pid; started] -> int_of_string pid, started
    | _ -> failwith "missing detached-child identity"
  in
  match proc_stat pid with
  | exception Sys_error _ when absent (Printf.sprintf "/proc/%d/stat" pid) -> ()
  | current -> check "detached child (including a zombie) still exists" (start_time current <> started)

let deadlines () =
  let deadline_ms = 1500 in
  let timeout result elapsed =
    outcome Timeout (Some "the program had not ended after 1500 ms") result;
    check "incorrect timeout ending" (result.ending = Deadline && result.statement = Not_read);
    (* The document fixes the deadline, not a return-time maximum. Allow five seconds
       for process setup, scheduling and teardown, well below the 16-second witness. *)
    check (Printf.sprintf "deadline returned at %.3f seconds" elapsed)
      (elapsed >= 1.5 && elapsed <= 6.5)
  in
  test "deadline kills an ignoring program and its detached child" (fun () ->
    run_case { (role ["sleep-ignoring-signals"]) with deadline_ms } (fun path result elapsed ->
      timeout result elapsed;
      text "test-outcome 1\ndeadline\n" (read (path / "outcome"));
      child_gone path));
  test "a pass statement does not override the deadline" (fun () ->
    run_case { (role ["state-and-sleep"]) with states_class = true; deadline_ms }
      (fun path result elapsed ->
        timeout result elapsed;
        text "test-statement 1\nclass pass\n" (read (path / "out" / "statement"))));
  test "a program that exits before the deadline passes and its detached child is gone" (fun () ->
    run_case (role ["leave-child"]) (fun path result _ ->
      outcome Pass None result;
      check "early exit has the wrong ending" (result.ending = Exited 0);
      child_gone path))

let memory_bound () =
  let data_limits path =
    let line = String.split_on_char '\n' (read path)
      |> List.find (String.starts_with ~prefix:"Max data size") in
    match words line with
    | ["Max"; "data"; "size"; soft; hard; "bytes"] -> soft, hard
    | _ -> failwith ("bad RLIMIT_DATA witness: " ^ line)
  in
  let check_limit expected path =
    let soft, hard = data_limits (path / "stdout") in
    text expected soft;
    text (snd (data_limits "/proc/self/limits")) hard
  in
  List.iter (fun kind ->
    test ("memory: " ^ kind ^ " allocations exhaust a 32 MiB RLIMIT_DATA") (fun () ->
      run_case { (role ["allocate"; kind]) with memory_bytes = 32 * 1024 * 1024; states_class = true }
        (fun path result _ ->
          check_limit "33554432" path;
          (match result.ending with
           | Exited 2 ->
             outcome Infrastructure_error (Some "the program exited with status 2 without a statement") result;
             text "allocation raised Out_of_memory\n" (read (path / "stderr"))
           | Signaled 6 when kind = "small" ->
             outcome Infrastructure_error (Some "the program was killed by signal 6 without a statement") result;
             check "missing minor-GC failure message"
               (String.starts_with ~prefix:"Fatal error: allocation failure during minor GC"
                 (read (path / "stderr")))
           | _ -> failwith "memory exhaustion did not end as documented");
          check "memory exhaustion unexpectedly wrote a statement" (result.statement = Missing)));
    test ("memory: " ^ kind ^ " allocations fit a 128 MiB RLIMIT_DATA") (fun () ->
      run_case { (role ["allocate"; kind]) with states_class = true } (fun path result _ ->
        check_limit "134217728" path;
        outcome Pass None result;
        check "under-limit program did not exit normally" (result.ending = Exited 0))))
    ["large"; "small"];
  List.iter (fun states_class ->
    test (Printf.sprintf "memory: even startup exceeds the data limit (states class: %b)" states_class) (fun () ->
      run_case { (role ["exit"; "0"]) with memory_bytes = 1; states_class } (fun path result _ ->
        match result.ending with
        | Signaled signal ->
          let reason = Printf.sprintf "the program was killed by signal %d%s" signal
              (if states_class then " without a statement" else "") in
          outcome (if states_class then Infrastructure_error else Failure) (Some reason) result;
          text (Printf.sprintf "test-outcome 1\nsignaled %d\n" signal) (read (path / "outcome"))
        | _ -> failwith "the runtime did not end by a signal after execve")))
    [false; true]

let drive = function
  | "run" :: work :: kind :: replacements ->
    if kind = "group-live" then ignore (Unix.setsid ());
    let handle = ok (Test_work.acquire work) in
    let run = ok (Test_work.prepare handle) in
    let directory = Test_work.inputs run in
    Unix.mkdir (directory / "bin") 0o700;
    copy_probe directory ("bin" / "probe");
    let args, states_class, result_files, deadline_ms =
      match kind, replacements with
      | "matrix", [] -> ["matrix"], true, ["z"], 5000
      | "raising-handler", [] -> ["exit"; "0"], false, [], 5000
      | "raising-c2", [] -> ["exit"; "0"], false, [], 5000
      | "preflight", [] -> ["matrix"], true, ["z"; "a"], 5000
      | "plain", [] -> ["matrix"], false, [], 1500
      | "late-exit", [] -> ["late-exit"], false, [], 1500
      | "deadline-sleep", [] -> ["state-and-sleep"], false, [], 1500
      | "closed-stdout", [] -> ["permissions"; "stdout"], false, [], 5000
      | "large-argv", [] -> "large-argv" :: List.init 10 (fun _ -> String.make 100_000 'a'), false, [], 5000
      | ("live" | "clean-live" | "group-live" | "raising-c10"), [] -> ["live"], false, [], 30000
      | "remove-record", [form; file] ->
        let bytes = read file in
        let kind, bytes =
          match form with
          | "matching" -> "file", bytes
          | "closed" -> "closed", bytes
          | "version" ->
            let header = String.length "test-supervision 1" in
            "file", "test-supervision 2" ^ String.sub bytes header (String.length bytes - header)
          | _ -> failwith "unknown removal record form"
        in
        ["record"; kind; bytes], false, [], 5000
      | "replace", [entry; replacement] ->
        outside_files work;
        ["replace"; entry; replacement], true, ["z"], 5000
      | _ -> failwith "unknown drive run fixture"
    in
    let specification = ok (make {
      (role args) with program = "bin/probe";
      inputs = [{ path = "bin/probe"; executable = true }];
      states_class; result_files; deadline_ms;
      memory_bytes = (if kind = "large-argv" then 1 else (role args).memory_bytes);
    }) in
    if kind = "raising-handler" then (
      let path = Test_work.run_path run in
      check_raising_handler ~mark:(fun name -> Printf.printf "phase\t%s\n%!" name) path run specification;
      ok (Test_work.remove handle);
      Test_work.release handle;
      check "WORK/run survived removal after C6" (absent path);
      exit 0);
    if kind = "raising-c2" then (
      let path = Test_work.run_path run in
      let previous = Sys.signal Sys.sigterm (Sys.Signal_handle (fun _ -> raise Opening_handler_raised)) in
      let previous_mask = Unix.sigprocmask Unix.SIG_UNBLOCK [Sys.sigterm] in
      Fun.protect ~finally:(fun () ->
        Sys.set_signal Sys.sigterm previous;
        ignore (Unix.sigprocmask Unix.SIG_SETMASK previous_mask)) (fun () ->
        let entry_mask = Unix.sigprocmask Unix.SIG_BLOCK [] in
        let descriptors = open_descriptors () in
        Printf.printf "phase\trun\n%!";
        (match Test_run.run run specification with
         | exception Opening_handler_raised -> Printf.printf "phase\treturned\n%!"
         | _ -> failwith "the C2 handler exception did not escape Test_run.run");
        let extra = extra_run_descriptors ~max_extra:1 descriptors in
        check "a descriptor other than the interrupted stdout open survived"
          (extra = [] || extra = [path / "stdout"]);
        check "the exception path did not restore the entry mask"
          (Unix.sigprocmask Unix.SIG_BLOCK [] = entry_mask);
        check "the signal was not handled during the stdout open of C2"
          (List.sort String.compare (directory_names path) =
            ["in"; "out"; "outcome"; "stdout"; "supervision"; "work"]);
        invalid_argument (fun () -> Test_run.run run specification);
        Printf.printf "caught\tC2\n%!");
      ok (Test_work.remove handle);
      Test_work.release handle;
      exit 0);
    let previous = Sys.signal Sys.sigterm (Sys.Signal_handle (fun _ ->
      write (work / "handler") (Printf.sprintf "%d\n" (Unix.getpid ()));
      if kind = "raising-c10" then raise Waiting_handler_raised)) in
    let previous_ignore = Sys.signal Sys.sigusr1 Sys.Signal_ignore in
    let previous_mask = Unix.sigprocmask Unix.SIG_BLOCK [Sys.sigusr2] in
    if kind = "raising-c10" then (
      let descriptors = open_descriptors () in
      let entry_mask = Unix.sigprocmask Unix.SIG_BLOCK [] in
      Printf.printf "phase\trun\n%!";
      (match Test_run.run run specification with
       | exception Waiting_handler_raised -> Printf.printf "phase\treturned\n%!"
       | _ -> failwith "the C10 handler exception did not escape Test_run.run");
      ignore (extra_run_descriptors ~max_extra:0 descriptors);
      check "the exception path did not restore the entry mask"
        (Unix.sigprocmask Unix.SIG_BLOCK [] = entry_mask);
      invalid_argument (fun () -> Test_run.run run specification);
      Printf.printf "caught\tC10\n%!";
      Sys.set_signal Sys.sigterm previous;
      Sys.set_signal Sys.sigusr1 previous_ignore;
      ignore (Unix.sigprocmask Unix.SIG_SETMASK previous_mask);
      ok (Test_work.remove handle);
      Test_work.release handle;
      exit 0);
    Printf.printf "run\t%s\nphase\trun\n%!" (Test_work.run_path run);
    let result = Test_run.run run specification in
    Printf.printf "phase\treturned\n%!";
    Sys.set_signal Sys.sigterm previous;
    Sys.set_signal Sys.sigusr1 previous_ignore;
    ignore (Unix.sigprocmask Unix.SIG_SETMASK previous_mask);
    let class_name = match result.class_ with
      | Pass -> "pass" | Failure -> "failure" | Infrastructure_error -> "infrastructure-error"
      | Timeout -> "timeout"
    in
    Printf.printf "class\t%s\n%!" class_name;
    let ending = match result.ending with
      | Refused _ -> "refused" | Lost _ -> "lost" | Failed _ -> "failed"
      | Not_started _ -> "not-started" | Deadline -> "deadline"
      | Exited _ -> "exited" | Signaled _ -> "signaled"
    in
    Printf.printf "ending\t%s\n%!" ending;
    Option.iter (Printf.printf "reason\t%s\n%!") result.reason;
    (match result.statement with
     | Unreadable reason -> Printf.printf "statement-error\t%s\n%!" reason
     | _ -> ());
    List.iter (fun (name, (file : result_file)) ->
      let kind = match file with
        | Present _ -> "present" | Absent -> "absent"
        | Not_regular -> "not-regular" | Unreadable _ -> "unreadable"
      in
      Printf.printf "result-%s\t%s\n%!" name kind;
      match file with
      | Unreadable reason -> Printf.printf "result-%s-error\t%s\n%!" name reason
      | _ -> ()) result.result_files;
    Option.iter (Printf.printf "stdout\t%s\n%!") result.stdout;
    Option.iter (Printf.printf "stderr\t%s\n%!") result.stderr;
    if kind = "clean-live" then (ok (Test_work.remove handle); Test_work.release handle);
    if kind = "remove-record" then (
      let path = Test_work.run_path run in
      let start = Unix.gettimeofday () in
      Printf.printf "phase\tremove\n%!";
      let removed = Test_work.remove handle in
      Printf.printf "phase\treturned\nremove-seconds\t%.6f\n%!" (Unix.gettimeofday () -. start);
      match removed with
      | Error reason -> Printf.printf "remove-error\t%s\n%!" reason; exit 1
      | Ok () ->
        Test_work.release handle;
        Printf.printf "removed\t%s\n%!" path)
  | ["acquire"; work] ->
    Printf.printf "phase\tacquire\n%!";
    let acquired = Test_work.acquire work in
    Printf.printf "phase\treturned\n%!";
    (match acquired with
     | Error reason -> Printf.printf "remove-error\t%s\n%!" reason; exit 1
     | Ok handle -> Printf.printf "acquired\t%s\n%!" (Test_work.path handle); Test_work.release handle)
  | ["prepare"; work] ->
    let handle = ok (Test_work.acquire work) in
    Printf.printf "phase\tprepare\n%!";
    let prepared = Test_work.prepare handle in
    Printf.printf "phase\treturned\n%!";
    (match prepared with
     | Error reason -> Printf.printf "prepare-error\t%s\n%!" reason; exit 1
     | Ok run ->
       Printf.printf "prepared\t%s\n%!" (Test_work.run_path run);
       ok (Test_work.remove handle);
       Test_work.release handle)
  | ["wait"; path] ->
    let record =
      match Test_work.read_supervision (read (path / "supervision")) with
      | Record record -> record
      | _ -> failwith "wait fixture requires a complete supervision record"
    in
    Printf.printf "phase\twait\n%!";
    let result = Test_work.wait_for_supervisor record ~at_most_ms:None in
    Printf.printf "phase\treturned\n%!";
    (match result with
     | Error reason -> Printf.printf "wait-error\t%s\n%!" reason; exit 1
     | Ok () -> Printf.printf "waited\t%s\n%!" path)
  | ["remove"; work; ("small" | "wide" | "deep" | "reopen" | "gate" as kind)] ->
    let handle = ok (Test_work.acquire work) in
    let run = ok (Test_work.prepare handle) in
    let path = Test_work.run_path run in
    let directory = path / "work" in
    write (directory / "sentinel") "keep on a failed directory read\n";
    (if kind = "small" then (
      write (path / "supervision") "test-supervision 1\n";
      let closed = directory / "closed" in
      Unix.mkdir closed 0o700;
      write (closed / "leaf") "fixture";
      Unix.chmod closed 0)
    else if kind = "wide" then
      for i = 1 to 1500 do
        write (directory / Printf.sprintf "%04d-%s" i (String.make 100 'w')) ""
      done
    else if kind = "deep" then create_deep_tree directory
    else if kind = "reopen" then create_deep_tree ~levels:32 directory
    else if kind = "gate" then (
      Unix.mkdir (directory / "mounted") 0o700;
      Printf.printf "phase\tmount-ready\n%!";
      if input_line stdin <> "remove" then failwith "expected remove gate"));
    Printf.printf "phase\tremove\n%!";
    let removed = Test_work.remove handle in
    Printf.printf "phase\treturned\n%!";
    (match removed with
     | Error reason -> Printf.printf "remove-error\t%s\n%!" reason; exit 1
     | Ok () -> Printf.printf "removed\t%s\n%!" path);
    Test_work.release handle
  | _ -> failwith "usage: drive run WORK FIXTURE | acquire WORK | prepare WORK | wait RUN | remove WORK small|wide|deep|reopen|gate"

let () =
  match Array.to_list Sys.argv with
  | _ :: "as-program" :: args -> as_program args
  | _ :: "drive" :: args -> drive args
  | [_] ->
    run_classes ();
    statement_read_boundary ();
    record_removal ();
    replaced_entries ();
    permissions ();
    signals_during_forks ();
    raising_handler ();
    input_checks ();
    inheritance ();
    deadlines ();
    memory_bound ();
    finish ()
  | _ -> failwith "unexpected test executable arguments"
