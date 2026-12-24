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

let report_inheritance () =
  let status = status_fields () in
  let get key = List.assoc key status in
  let fd_names = directory_names "/proc/self/fd" in
  (* Exactly one entry vanishes when the directory reader closes its own descriptor. *)
  let descriptors = List.sort String.compare fd_names |> List.filter_map (fun name ->
    match Unix.readlink ("/proc/self/fd" / name) with
    | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None
    | path -> Some (name ^ " " ^ path))
  in
  check "expected exactly one transient directory descriptor"
    (List.length fd_names = List.length descriptors + 1);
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

let run_case ?(place = fun directory -> copy_probe directory "probe") fields verify =
  let specification = ok (make fields) in
  temporary "supervise" (fun work ->
    let handle = ok (Test_work.acquire work) in
    let run = ok (Test_work.prepare handle) in
    let path = Test_work.run_path run in
    Fun.protect ~finally:(fun () ->
      ok (Test_work.remove handle);
      Test_work.release handle;
      check "WORK/run survived successful remove" (absent path)) (fun () ->
      place (Test_work.inputs run);
      flush_all ();
      let start = Unix.gettimeofday () in
      let result = Test_run.run run specification in
      verify path result (Unix.gettimeofday () -. start)))

let role args = fields ("as-program" :: args)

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
      let reason = "command: openat " ^ path / "out" / "statement" ^ ": not a regular file" in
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
        text "" (read (path / "stderr"))))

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
        run_case { (role ["report"; ""; "a b"]) with environment } (fun path result _ ->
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
            Printf.sprintf "uid %d %d" (Unix.getuid ()) (Unix.getuid ());
            Printf.sprintf "gid %d %d" (Unix.getgid ()) (Unix.getgid ());
            "CapInh 0000000000000000"; "CapPrm 0000000000000000";
            "CapEff 0000000000000000"; "CapAmb 0000000000000000"; "";
          ] in
          text (String.concat "\n" expected) (String.concat "\n" report);
          text "stderr witness\n" (read (path / "stderr")))))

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
    ["large"; "small"]

let drive = function
  | ["run"; work; ("matrix" | "live" | "clean-live" as kind)] ->
    let handle = ok (Test_work.acquire work) in
    let run = ok (Test_work.prepare handle) in
    let directory = Test_work.inputs run in
    Unix.mkdir (directory / "bin") 0o700;
    copy_probe directory ("bin" / "probe");
    let states_class = kind = "matrix" in
    let result_files = if states_class then ["z"] else [] in
    let specification = ok (make {
      (role [if kind = "clean-live" then "live" else kind]) with program = "bin/probe";
      inputs = [{ path = "bin/probe"; executable = true }];
      states_class; result_files; deadline_ms = if states_class then 5000 else 30000;
    }) in
    Printf.printf "run\t%s\nphase\trun\n%!" (Test_work.run_path run);
    let result = Test_run.run run specification in
    Printf.printf "phase\treturned\n%!";
    let class_name = match result.class_ with
      | Pass -> "pass" | Failure -> "failure" | Infrastructure_error -> "infrastructure-error"
      | Timeout -> "timeout"
    in
    Printf.printf "class\t%s\n%!" class_name;
    Option.iter (Printf.printf "reason\t%s\n%!") result.reason;
    Option.iter (Printf.printf "stdout\t%s\n%!") result.stdout;
    Option.iter (Printf.printf "stderr\t%s\n%!") result.stderr;
    if kind = "clean-live" then (ok (Test_work.remove handle); Test_work.release handle)
  | ["acquire"; work] ->
    (match Test_work.acquire work with
     | Error reason -> Printf.printf "remove-error\t%s\n%!" reason; exit 1
     | Ok handle -> Printf.printf "acquired\t%s\n%!" (Test_work.path handle); Test_work.release handle)
  | ["wait"; path] ->
    let descriptor = Test_linux.open_directory path in
    Printf.printf "phase\twait\n%!";
    let result = Test_work.wait_for_supervisor descriptor ~run_path:path in
    (match result with
     | Error reason -> Printf.printf "wait-error\t%s\n%!" reason; exit 1
     | Ok () -> Printf.printf "waited\t%s\n%!" path);
    Unix.close descriptor
  | ["remove"; work; ("small" | "wide" | "deep" | "gate" as kind)] ->
    let handle = ok (Test_work.acquire work) in
    let run = ok (Test_work.prepare handle) in
    let path = Test_work.run_path run in
    let directory = path / "work" in
    write (directory / "sentinel") "keep on a failed directory read\n";
    (if kind = "wide" then
      for i = 1 to 1500 do
        write (directory / Printf.sprintf "%04d-%s" i (String.make 100 'w')) ""
      done
    else if kind = "deep" then create_deep_tree directory
    else if kind = "gate" then (
      Unix.mkdir (directory / "mounted") 0o700;
      Printf.printf "phase\tmount-ready\n%!";
      if input_line stdin <> "remove" then failwith "expected remove gate"));
    Printf.printf "phase\tremove\n%!";
    (match Test_work.remove handle with
     | Error reason -> Printf.printf "remove-error\t%s\n%!" reason; exit 1
     | Ok () -> Printf.printf "removed\t%s\n%!" path);
    Test_work.release handle
  | _ -> failwith "usage: drive run WORK matrix|live|clean-live | acquire WORK | wait RUN | remove WORK small|wide|deep|gate"

let () =
  match Array.to_list Sys.argv with
  | _ :: "as-program" :: args -> as_program args
  | _ :: "drive" :: args -> drive args
  | [_] ->
    run_classes ();
    input_checks ();
    inheritance ();
    deadlines ();
    memory_bound ();
    finish ()
  | _ -> failwith "unexpected test executable arguments"
