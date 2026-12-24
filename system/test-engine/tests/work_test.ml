open Test_support

let with_run f =
  temporary "work" (fun work ->
    let handle = ok (Test_work.acquire work) in
    let run = ok (Test_work.prepare handle) in
    let path = Test_work.run_path run in
    Fun.protect ~finally:(fun () ->
      ignore (Test_work.remove handle);
      Test_work.release handle)
      (fun () -> f work handle run path))

let remove handle path =
  ok (Test_work.remove handle);
  check "WORK/run still exists after remove" (absent path)

let directories () =
  test "prepare creates only the documented directories; a successful remove invalidates the run"
    (fun () -> with_run (fun work handle run path ->
      text (work / "run") path;
      text (path / "in") (Test_work.inputs run);
      check "run's work handle differs" (Test_work.work run == handle);
      check "unexpected directories" (List.sort String.compare (directory_names path) = ["in"; "out"; "work"]);
      List.iter (fun name ->
        let entry = if name = "" then path else path / name in
        let stat = Unix.lstat entry in
        check "expected a real directory with mode 0700"
          (stat.st_kind = Unix.S_DIR && stat.st_perm = 0o700))
        [""; "in"; "out"; "work"];
      invalid_argument (fun () -> Test_work.release handle);
      invalid_argument (fun () -> Test_work.prepare handle);
      remove handle path;
      invalid_argument (fun () -> Test_work.inputs run)));
  test "remove empties a mode-000 directory" (fun () -> with_run (fun _ handle _ path ->
    let directory = path / "work" / "closed" in
    Unix.mkdir directory 0o700;
    write (directory / "data") "delete me";
    Unix.chmod directory 0;
    remove handle path));
  test "remove unlinks a directory symlink without touching its target" (fun () ->
    with_run (fun work handle _ path ->
      let outside = work / "outside" in
      Unix.mkdir outside 0o700;
      write (outside / "sentinel") "keep me";
      Unix.chmod outside 0o500;
      let before = Unix.lstat outside in
      Unix.symlink outside (path / "work" / "link");
      remove handle path;
      check "outside directory identity and mode changed"
        (let after = Unix.lstat outside in
         before.st_ino = after.st_ino && before.st_perm = after.st_perm);
      check "outside directory entries changed" (directory_names outside = ["sentinel"]);
      text "keep me" (read (outside / "sentinel"))));
  test "remove a deep tree whose full path exceeds PATH_MAX" (fun () ->
    with_run (fun _ handle _ path ->
      create_deep_tree (path / "work");
      remove handle path));
  test "remove a wide directory spanning several getdents64 batches" (fun () ->
    with_run (fun _ handle _ path ->
      let directory = path / "work" in
      for i = 1 to 4096 do
        write (directory / Printf.sprintf "%04d-%s" i (String.make 100 'w')) ""
      done;
      remove handle path));
  List.iter (fun (name, create, verify) ->
    test ("acquire refuses a stale RUN that is a " ^ name) (fun () ->
      temporary "non-directory" (fun work ->
        let run = work / "run" in
        create run;
        let before = Unix.lstat run in
        refuses (run ^ " is not a directory") (Test_work.acquire work);
        check "entry identity changed" ((Unix.lstat run).st_ino = before.st_ino);
        verify run)))
    ["file", (fun path -> write path "keep"), (fun path -> text "keep" (read path));
     "symbolic link", (fun path -> Unix.symlink "nothing" path),
       (fun path -> text "nothing" (Unix.readlink path))]

let ns_number pid kind =
  let link = Unix.readlink (Printf.sprintf "/proc/%d/ns/%s" pid kind) in
  let bracket = String.index link '[' + 1 in
  String.sub link bracket (String.length link - bracket - 1)

let stale_directories () =
  let boot = String.trim (read "/proc/sys/kernel/random/boot_id") in
  let record boot pid start =
    Printf.sprintf
      "test-supervision 1\nboot %s\nholder %d\nsupervisor %d %s\npid-namespace %s\nuser-namespace %s\nipc-namespace %s\n"
      boot (Unix.getpid ()) pid start (ns_number pid "pid") (ns_number pid "user")
      (ns_number pid "ipc")
  in
  List.iter (fun (name, bytes) ->
    test ("acquire removes stale RUN: " ^ name) (fun () ->
      temporary "stale" (fun work ->
        let run = work / "run" in
        Unix.mkdir run 0o700;
        Option.iter (write (run / "supervision")) bytes;
        write (run / "leftover") "stale";
        let handle = ok (Test_work.acquire work) in
        Test_work.release handle;
        check "stale run survived acquire" (absent run))))
    ["no record file", None; "empty record", Some ""; "cut-short record", Some "test-supervision 1\nboot "];
  List.iter (fun (name, create) ->
    test ("acquire ignores a non-regular supervision record: " ^ name) (fun () ->
      temporary "record-kind" (fun work ->
        let run = work / "run" in
        let target = work / "outside" in
        Unix.mkdir run 0o700;
        (* Following this link would make removal refuse an unknown version. *)
        write target "test-supervision 2\n";
        create (run / "supervision");
        let handle = ok (Test_work.acquire work) in
        Test_work.release handle;
        check "non-regular record prevented removal" (absent run);
        text "test-supervision 2\n" (read target))))
    ["directory", (fun path -> Unix.mkdir path 0o700);
     "symlink", (fun path -> Unix.symlink "../outside" path)];
  test "acquire refuses a stale RUN with another record version and leaves it untouched" (fun () ->
    temporary "version" (fun work ->
      let run = work / "run" in
      Unix.mkdir run 0o700;
      let record = "test-supervision 2\n" in
      write (run / "supervision") record;
      write (run / "leftover") "keep";
      refuses (run / "supervision" ^ ": unknown supervision version 2") (Test_work.acquire work);
      text record (read (run / "supervision"));
      text "keep" (read (run / "leftover"))));
  List.iter (fun (name, identity) ->
    test ("acquire ignores a stale supervisor identity: " ^ name) (fun () ->
      temporary "stale-identity" (fun work ->
        let run = work / "run" in
        Unix.mkdir run 0o700;
        let wait, release = Unix.pipe ~cloexec:true () in
        flush_all ();
        match Unix.fork () with
        | 0 ->
          Unix.close release;
          let result = try receive wait; 0 with _ -> 2 in
          Unix._exit result
        | child ->
          Unix.close wait;
          Fun.protect ~finally:(fun () -> Unix.close release; stop child) (fun () ->
            let use_boot, use_start = identity boot (start_time (proc_stat child)) in
            write (run / "supervision") (record use_boot child use_start);
            let handle = ok (Test_work.acquire work) in
            Test_work.release handle;
            check "stale run survived acquire" (absent run);
            let previous = Sys.signal Sys.sigpipe Sys.Signal_ignore in
            Fun.protect ~finally:(fun () -> Sys.set_signal Sys.sigpipe previous) (fun () ->
              send release);
            reap child))))
    ["different boot", (fun boot start ->
        let first = if boot.[0] = '0' then "1" else "0" in
        first ^ String.sub boot 1 (String.length boot - 1), start);
     "reused PID", (fun boot start -> boot, Int64.(to_string (succ (of_string start))))]

let acquire_waits () =
  test "a second acquire blocks on the directory until release" (fun () ->
    temporary "lock" (fun work ->
      (* Fork before acquiring so the contender cannot inherit the first lock. *)
      let ready, notify = Unix.pipe ~cloexec:true () in
      let gate, start = Unix.pipe ~cloexec:true () in
      flush_all ();
      match Unix.fork () with
      | 0 ->
        Unix.close ready; Unix.close start;
        receive gate;
        Unix.close gate;
        let status =
          match Test_work.acquire work with
          | Ok second -> send notify; Test_work.release second; 0
          | Error error -> prerr_endline error; 2
        in
        Unix._exit status
      | child ->
        Unix.close notify; Unix.close gate;
        Fun.protect ~finally:(fun () -> Unix.close ready; Unix.close start; stop child) (fun () ->
          let first = ok (Test_work.acquire work) in
          let released = ref false in
          Fun.protect ~finally:(fun () -> if not !released then Test_work.release first) (fun () ->
            send start;
            (* On x86-64 Linux, syscall 73 is flock. Observe the blocked call instead
               of assuming the contender was scheduled before some arbitrary sleep. *)
            let deadline = Unix.gettimeofday () +. 10. in
            let rec wait_for_flock () =
              let readable, _, _ = Unix.select [ready] [] [] 0.01 in
              check "contender returned before release" (readable = []);
              let syscall = read (Printf.sprintf "/proc/%d/syscall" child) in
              if not (String.starts_with ~prefix:"73 " syscall) then (
                check "contender never entered flock" (Unix.gettimeofday () < deadline);
                wait_for_flock ())
            in
            wait_for_flock ();
            Test_work.release first;
            released := true;
            receive ready;
            reap child))))

let () =
  directories ();
  stale_directories ();
  acquire_waits ();
  finish ()
