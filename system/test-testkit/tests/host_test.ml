(* What the harness observes of the host by itself (system/test-cli/docs/verification.md, "What
   the harness observes by itself"), on processes and files that this test makes. The test program
   started with the name of a fixture is that fixture.

   No case depends on how fast the machine is. A fixture lives until the case ends it, and a case
   waits for an event, never for a time that stands for one. *)

let ( / ) = Filename.concat
let executable = Unix.readlink "/proc/self/exe"

let read path = In_channel.with_open_bin path In_channel.input_all

(* The file appears with its contents. *)
let write path text =
  Out_channel.with_open_bin (path ^ ".part") (fun out -> output_string out text);
  Unix.rename (path ^ ".part") path

let number path = int_of_string (read path)

(* The fixtures. *)

let fork child =
  match Unix.fork () with
  | 0 -> (try child () with _ -> Unix._exit 99); Unix._exit 0
  | pid -> pid

let collect pid = ignore (Unix.waitpid [] pid)

(* The standard input of a fixture is a pipe that the test program alone holds open and never
   writes to: it ends when the test program does, however that ends, and not before. *)
let test_ended ~within =
  match Unix.select [Unix.stdin] [] [] within with [], _, _ -> false | _ -> true

(* Live until the test ends this process, or has ended. *)
let hold () = ignore (test_ended ~within:(-1.))

let await path =
  while not (Sys.file_exists path) do
    if test_ended ~within:0.01 then Unix._exit 97
  done

(* Leave a process in a session of its own. The file, which has its number, appears once its
   parent has ended and was collected. *)
let leave_orphan path =
  collect (fork (fun () ->
    ignore (Unix.setsid ());
    ignore (fork (fun () ->
      ignore (Unix.setsid ());
      write (path ^ ".alive") (string_of_int (Unix.getpid ()));
      hold ()))));
  await (path ^ ".alive");
  Unix.rename (path ^ ".alive") path

let fixture = function
  | ["exit"; status] -> exit (int_of_string status)
  | ["hold"] -> hold ()
  | ["sleep"; seconds] -> Unix.sleepf (float_of_string seconds)
  | ["orphan"; path] -> leave_orphan path
  | ["orphan-and-wait"; path] -> leave_orphan path; hold ()
  (* As a tracer: the command below it leaves a process, and the tracer stays. *)
  | ["tracer"; path; go] ->
      let command = fork (fun () ->
        await go;
        leave_orphan path)
      in
      collect command;
      hold ()
  | ["zombie"; path] ->
      let child = fork (fun () -> ()) in
      write path (string_of_int child);
      hold ()
  (* Processes that end one after another, some of them the parents of others. *)
  | ["churn"] ->
      while not (test_ended ~within:0.) do
        collect (fork (fun () -> collect (fork (fun () -> ()))))
      done
  | ["inherits"; path] ->
      let descriptors =
        List.filter (fun fd ->
          match Unix.fstat (Obj.magic fd : Unix.file_descr) with
          | _ -> true
          | exception Unix.Unix_error (EBADF, _, _) -> false)
          (List.init 256 Fun.id)
      in
      let mask =
        String.split_on_char '\n' (read "/proc/self/status")
        |> List.find (String.starts_with ~prefix:"SigIgn:")
      in
      let environment = String.concat "," (Array.to_list (Unix.environment ())) in
      write path
        (String.concat "\n"
           [String.concat " " (List.map string_of_int descriptors); mask; environment;
            Sys.getcwd ()])
  | _ -> prerr_endline "host_test: unknown fixture"; exit 98

(* The tests. *)

external entries : string -> string list = "hlab_testkit_entries"

let passed = ref 0
let failed = ref 0

(* A directory whose modes a test has put back; that of a test that failed is kept. *)
let erase directory =
  List.iter (fun (entry : Host_files.entry) ->
    let path = directory / entry.path in
    if entry.kind = Directory then Unix.rmdir path else Unix.unlink path)
    (List.rev (Host_files.list directory));
  Unix.rmdir directory

let test name run =
  let directory = Filename.temp_dir ~temp_dir:(Sys.getcwd ()) "host-" ".test" in
  match run directory; erase directory with
  | () -> incr passed; Printf.printf "PASS %s\n%!" name
  | exception failure ->
      incr failed;
      Printf.eprintf "FAIL %s: %s; evidence: %s\n%!" name (Printexc.to_string failure)
        directory

let check what holds = if not holds then failwith what

let text what expected actual =
  if expected <> actual then failwith (Printf.sprintf "%s: expected %S, got %S" what expected actual)

let lines what expected actual =
  text what (String.concat "\n" expected) (String.concat "\n" actual)

let in_ms ms = Host_clock.after (Host_clock.now ()) ms

(* How long a case waits for an event that must come. It only decides how late a case fails when
   the event never comes: no case that passes comes near it, on a loaded machine and traced. *)
let patience_ms = 600_000
let patience () = in_ms patience_ms

(* The two ends of the standard input of the fixtures: made by the test program and not by a
   fixture, which is the same program. *)
let fixtures_input = lazy (Unix.pipe ~cloexec:true ())

let command ?(ignored = []) ?(environment = []) directory arguments : Host_reaper.command =
  { program = executable; arguments; environment; directory; stdin = fst (Lazy.force fixtures_input);
    stdout = Unix.stderr; stderr = Unix.stderr; ignored }

let ended reaper =
  match Host_reaper.wait reaper ~until:(patience ()) with
  | Some ending -> ending
  | None -> failwith "the command has not ended"

let appears path =
  match
    Host_clock.look ~every_ms:5 ~until:(patience ()) (fun () ->
      if Sys.file_exists path then Some () else None)
  with
  | Some _ -> ()
  | None -> failwith (path ^ " has not appeared")

(* A test that raises leaves no process: what it started is ended by its reaper. *)
let under command f =
  let reaper = Host_reaper.start command in
  Fun.protect (fun () -> f reaper) ~finally:(fun () ->
    match Host_reaper.descendants reaper with
    | exception Invalid_argument _ -> ()
    | _ ->
        ignore (Host_reaper.end_descendants reaper ~until:(patience ()));
        Host_reaper.release reaper)

let pids = List.map (fun (found : Host_process.t) -> found.identity.pid)
let numbers list = String.concat " " (List.map string_of_int list)
let text_numbers what expected actual = text what (numbers expected) (numbers actual)

let identity pid =
  match Host_process.read pid with
  | Some found -> found.identity
  | None -> failwith (Printf.sprintf "process %d does not exist" pid)

let raises what expected run =
  match run () with
  | _ -> failwith (what ^ ": accepted")
  | exception Failure message ->
      check (Printf.sprintf "%s: %S" what message) (String.starts_with ~prefix:expected message)

let reaper_tests () =
  test "the reaper lists a process that left its session and its parent, and no other tree's"
    (fun dir ->
      under (command dir ["orphan-and-wait"; dir / "other"]) (fun other ->
        appears (dir / "other");
        under (command dir ["orphan"; dir / "left"]) (fun reaper ->
          check "status" ((ended reaper).status = WEXITED 0);
          let left = number (dir / "left") in
          (match Host_reaper.descendants reaper with
           | [found] ->
               check "the number" (found.identity.pid = left);
               check "a session of its own" (found.session = left);
               check "its parent is neither this test nor the command"
                 (found.parent <> Unix.getpid ()
                  && found.parent <> (Host_reaper.started reaper).pid);
               check "its arguments"
                 (Host_process.command_line found.identity
                  = [executable; "orphan"; dir / "left"])
           | others -> text_numbers "the listing" [left] (pids others));
          raises "a release with a process left" "the reaper has descendants that live: process "
            (fun () -> Host_reaper.release reaper);
          text_numbers "what is ended" [left]
            (pids (Host_reaper.end_descendants reaper ~until:(patience ())));
          text_numbers "nothing is left" [] (pids (Host_reaper.descendants reaper));
          Host_reaper.release reaper);
        let other_left = number (dir / "other") in
        text_numbers "the other tree is as it was"
          (List.sort compare [(Host_reaper.started other).pid; other_left])
          (List.sort compare (pids (Host_reaper.descendants other)))));
  test "a command that leaves nothing has an empty listing, and its status" (fun dir ->
    under (command dir ["exit"; "7"]) (fun reaper ->
      check "status" ((ended reaper).status = WEXITED 7);
      check "asked again" ((ended reaper).status = WEXITED 7);
      text_numbers "the listing" [] (pids (Host_reaper.descendants reaper));
      Host_reaper.release reaper));
  test "under a tracer, the command is found, and what it left is listed when it ends" (fun dir ->
    under (command dir ["tracer"; dir / "left"; dir / "go"]) (fun reaper ->
      let tracer = Host_reaper.started reaper in
      let traced =
        match Host_reaper.traced reaper ~until:(patience ()) with
        | Some traced -> traced
        | None -> failwith "no command"
      in
      text_numbers "before" [traced.pid] (pids (Host_reaper.others reaper));
      check "the command lives" (Host_process.wait_end traced ~until:(in_ms 0) = None);
      write (dir / "go") "";
      check "the command ends" (Host_process.wait_end traced ~until:(patience ()) <> None);
      text_numbers "after" [number (dir / "left")] (pids (Host_reaper.others reaper));
      check "the tracer lives" (Host_process.lives tracer);
      check "no ending" (Host_reaper.wait reaper ~until:(in_ms 0) = None)));
  test "a program that cannot be started is an error that names the call" (fun dir ->
    let start (command : Host_reaper.command) =
      match Host_reaper.start command with
      | _ -> "started"
      | exception Unix.Unix_error (error, call, argument) ->
          String.concat " " [Unix.error_message error; call; argument]
    in
    let base = command dir [] in
    text "no program" ("No such file or directory execve " ^ dir / "none")
      (start { base with program = dir / "none" });
    text "no directory" ("No such file or directory chdir " ^ dir / "none")
      (start { base with directory = dir / "none" });
    match Unix.waitpid [WNOHANG] (-1) with
    | exception Unix.Unix_error (ECHILD, _, _) -> ()
    | _ -> failwith "a process of this test is left");
  test "a command inherits three descriptors, its environment and the signals asked for" (fun dir ->
    let extra = Unix.openfile "/dev/null" [O_RDONLY] 0 in
    Fun.protect ~finally:(fun () -> Unix.close extra) (fun () ->
      under (command ~ignored:[Sys.sigchld] ~environment:["A=1"; "B=2"] dir ["inherits"; dir / "seen"])
        (fun reaper ->
          check "status" ((ended reaper).status = WEXITED 0);
          (* SIGCHLD is 17: bit 16 of the mask. *)
          lines "inherited" ["0 1 2"; "SigIgn:\t0000000000010000"; "A=1,B=2"; Unix.realpath dir]
            (String.split_on_char '\n' (read (dir / "seen"))))));
  test "run fails on what a command left, names it and ends it" (fun dir ->
    raises "run" "processes left: process " (fun () ->
      Host_reaper.run (command dir ["orphan"; dir / "left"]) ~grace_ms:patience_ms (fun reaper ->
        ignore (ended reaper)));
    let left = number (dir / "left") in
    check "it was ended" (Host_process.read left = None);
    match
      Host_reaper.run (command dir ["orphan-and-wait"; dir / "raised"]) ~grace_ms:patience_ms (fun _ ->
        appears (dir / "raised"); raise Exit)
    with
    | () -> failwith "the exception was lost"
    | exception Exit -> check "ended too" (Host_process.read (number (dir / "raised")) = None))

let process_tests () =
  test "a process that ends during the listing is not a failure" (fun dir ->
    under (command dir ["churn"]) (fun churning ->
      under (command dir ["orphan-and-wait"; dir / "left"]) (fun still ->
        appears (dir / "left");
        let started = (Host_reaper.started churning).pid in
        let expected =
          List.sort compare [(Host_reaper.started still).pid; number (dir / "left")] in
        let met = ref false in
        for _ = 1 to 50 do
          let found = pids (Host_reaper.descendants churning) in
          check "the parent of those that end" (List.mem started found);
          (* What a listing meets: a number that /proc gave and that is gone when it is read. *)
          if List.exists (fun name ->
               match int_of_string_opt name with
               | Some pid -> Host_process.read pid = None
               | None -> false)
               (entries "/proc") then met := true;
          text_numbers "a tree beside it" expected
            (List.sort compare (pids (Host_reaper.descendants still)))
        done;
        check "no listing met one of those that end" !met)));
  test "a process that has ended and was not collected does not live" (fun dir ->
    under (command dir ["zombie"; dir / "child"]) (fun reaper ->
      appears (dir / "child");
      let child = identity (number (dir / "child")) in
      check "it ends" (Host_process.wait_end child ~until:(patience ()) <> None);
      (match Host_process.find child with
       | Some found -> check "it is a zombie" (found.state = 'Z' && found.ended)
       | None -> failwith "it was collected");
      text_numbers "the listing" [(Host_reaper.started reaper).pid]
        (pids (Host_reaper.descendants reaper));
      check "no signal" (Host_process.signal child Sys.sigterm = Ended)));
  test "a listing of the descendants of a process that does not exist is refused" (fun _ ->
    let child = Unix.fork () in
    if child = 0 then Unix._exit 0;
    let gone = identity child in
    collect child;
    raises "descendants" "process " (fun () -> Host_process.descendants gone));
  test "a signal reaches the process whose number and start time are right, and no other"
    (fun dir ->
      under (command dir ["hold"]) (fun reaper ->
        let right = Host_reaper.started reaper in
        check "a recycled number is refused"
          (Host_process.signal { right with start = right.start - 1 } Sys.sigint = Another right);
        check "and a later one"
          (Host_process.signal { right with start = right.start + 1 } Sys.sigint = Another right);
        (* Had one of the two been sent, SIGINT would be what ended it: of two signals that wait,
           the kernel delivers the lower number first. *)
        check "sent" (Host_process.signal right Sys.sigterm = Sent);
        check "received" ((ended reaper).status = WSIGNALED Sys.sigterm);
        check "ended" (Host_process.signal right Sys.sigterm = Ended)));
  test "the namespaces of a process, and who is in them" (fun dir ->
    under (command dir ["hold"]) (fun reaper ->
      let started = Host_reaper.started reaper in
      let own = Host_namespaces.own () in
      check "those of its parent" (Host_namespaces.read started = Namespaces own);
      check "nothing foreign" (Host_namespaces.foreign own = []);
      check "one foreign" (Host_namespaces.foreign { own with pid = "pid:[1]" } = ["pid:[1]"]);
      let members = Host_namespaces.members [own.ipc; "pid:[1]"] in
      let shared pid =
        List.find_map (fun ((found : Host_process.t), shared) ->
          if found.identity.pid = pid then Some shared else None) members in
      check "the process" (shared started.pid = Some [own.ipc]);
      check "this test" (shared (Unix.getpid ()) = Some [own.ipc]);
      check "no process" (Host_namespaces.members ["pid:[1]"] = []);
      ignore (Host_reaper.end_descendants reaper ~until:(patience ()));
      check "ended" (Host_namespaces.read started = Ended)))

let clock_tests () =
  test "the clock bounds a sleep on both sides" (fun dir ->
    let since = Host_clock.now () in
    under (command dir ["sleep"; "1"]) (fun reaper ->
      let at = (ended reaper).at in
      (* The upper side is when this test saw the end, in milliseconds rounded up: a loaded
         machine starts a process late and collects it late. *)
      let after = Int.div ((Host_clock.now () :> int) - (since :> int)) 1_000_000 + 1 in
      let place from_ms to_ms = Host_clock.place ~since ~from_ms ~to_ms at in
      check ("within, " ^ Host_clock.elapsed ~since at) (place 1_000 after = Within);
      check "too soon" (place after (after + 1) = Too_soon);
      check "too late" (place 0 999 = Too_late)));
  test "the bounds are included, and in order" (fun _ ->
    let since = Host_clock.of_nanoseconds 5_000_000 in
    let place at = Host_clock.place ~since ~from_ms:10 ~to_ms:20 (Host_clock.of_nanoseconds at) in
    check "before" (place 14_999_999 = Too_soon);
    check "lower" (place 15_000_000 = Within);
    check "upper" (place 25_000_000 = Within);
    check "after" (place 25_000_001 = Too_late);
    text "elapsed" "2500.125 ms"
      (Host_clock.elapsed ~since (Host_clock.of_nanoseconds 2_505_125_000));
    match Host_clock.place ~since ~from_ms:2 ~to_ms:1 since with
    | exception Invalid_argument _ -> ()
    | _ -> failwith "bounds in the wrong order");
  test "a sleep does not end before its instant" (fun _ ->
    let until = in_ms 50 in
    Host_clock.sleep_until until;
    check "early" (Host_clock.now () >= until));
  test "a look says between which instants the thing appeared" (fun dir ->
    let looks = ref 0 and made = ref None in
    (* The file is made after the second look has found nothing: between the two instants. *)
    let found () =
      incr looks;
      if Sys.file_exists (dir / "file") then Some "value"
      else begin
        if !looks = 2 then begin
          write (dir / "file") "";
          made := Some (Host_clock.now ())
        end;
        None
      end
    in
    let since = Host_clock.now () in
    (match Host_clock.look ~every_ms:20 ~until:(patience ()) found, !made with
     | Some { value; absent = Some absent; seen }, Some made ->
         text "value" "value" value;
         check "the third look found it" (!looks = 3);
         check "absent is of the second look"
           (Host_clock.place ~since ~from_ms:0 ~to_ms:19 absent = Too_late);
         check "in order" (absent < made && made < seen)
     | _ -> failwith "not found, or found at the first look");
    match Host_clock.look ~every_ms:20 ~until:since found with
    | Some { absent = None; _ } -> ()
    | _ -> failwith "found at the first look: nothing bounds it from below");
  test "a look goes on until its instant, and looks once more then" (fun _ ->
    let until = in_ms 50 and last = ref (Host_clock.of_nanoseconds 0) in
    let never () = last := Host_clock.now (); None in
    check "nothing" (Host_clock.look ~every_ms:20 ~until never = None);
    check "the last look" (!last >= until))

(* The modes are set after the creation, on which the mask of whoever starts the test acts. Some
   are wider than the mask 077 lets through, under which the copy is made. *)
let make_tree directory =
  Unix.mkdir directory 0o700;
  Unix.chmod directory 0o755;
  Unix.mkdir (directory / "sub") 0o700;
  Unix.chmod (directory / "sub") 0o750;
  write (directory / "sub" / "deep") "12345";
  Unix.chmod (directory / "sub" / "deep") 0o644;
  write (directory / "sub.x") "";
  Unix.chmod (directory / "sub.x") 0o440;
  Unix.symlink "nowhere" (directory / "link")

let tree = ["link"; "sub/"; "sub.x"; "sub/deep"]

let file_tests () =
  test "the listing of files is exact: one more and one fewer are found" (fun dir ->
    let root = dir / "root" in
    make_tree root;
    let difference () =
      let { Host_files.missing; extra } =
        Host_files.difference ~expected:tree ~seen:(Host_files.paths (Host_files.list root)) in
      String.concat " " (("missing" :: missing) @ ("extra" :: extra))
    in
    text "exact" "missing extra" (difference ());
    write (root / "sub" / "more") "";
    text "one more" "missing extra sub/more" (difference ());
    Unix.unlink (root / "sub" / "deep");
    text "and one fewer" "missing sub/deep extra sub/more" (difference ());
    Unix.unlink (root / "sub" / "more");
    text "one fewer" "missing sub/deep extra" (difference ()));
  test "a large directory is listed to its end" (fun dir ->
    let names = List.init 3_000 (Printf.sprintf "a-name-that-is-rather-long-%04d") in
    List.iter (fun name -> write (dir / name) "") names;
    lines "names" names (Host_files.paths (Host_files.list dir)));
  test "an entry has its kind, its mode and its size" (fun dir ->
    let root = dir / "root" in
    make_tree root;
    Unix.mkfifo (root / "fifo") 0o600;
    let show (entry : Host_files.entry) =
      match entry.kind with
      | File -> Printf.sprintf "%s file %o %d" entry.path entry.mode entry.size
      | Directory -> Printf.sprintf "%s directory %o" entry.path entry.mode
      | Link target -> Printf.sprintf "%s link %s" entry.path target
      | Fifo -> entry.path ^ " fifo"
      | Socket -> entry.path ^ " socket"
      | Device -> entry.path ^ " device"
    in
    lines "entries"
      ["fifo fifo"; "link link nowhere"; "sub directory 750"; "sub.x file 440 0";
       "sub/deep file 644 5"]
      (List.map show (Host_files.list root)));
  test "a directory that cannot be read is an error, not an empty one" (fun dir ->
    let refused what path =
      match Host_files.list path with
      | exception Sys_error message ->
          check (what ^ ": " ^ message) (String.starts_with ~prefix:(path ^ ": open: ") message)
      | _ -> failwith (what ^ ": listed")
    in
    refused "absent" (dir / "none");
    Unix.symlink "." (dir / "link");
    refused "a link" (dir / "link");
    Unix.unlink (dir / "link");
    if Unix.geteuid () <> 0 then begin
      Unix.mkdir (dir / "closed") 0o000;
      Fun.protect ~finally:(fun () -> Unix.rmdir (dir / "closed")) (fun () ->
        match Host_files.list dir with
        | exception Sys_error _ -> ()
        | _ -> failwith "a closed directory: listed")
    end);
  test "the copy of a workspace has the same entries, bytes and modes" (fun dir ->
    let source = dir / "source" and destination = dir / "copy" in
    make_tree source;
    let large = String.init 200_000 (fun i -> Char.chr (i * 7 land 255)) in
    write (source / "large") large;
    let mask = Unix.umask 0o077 in
    Fun.protect ~finally:(fun () -> ignore (Unix.umask mask)) (fun () ->
      Host_workspace.copy ~source ~destination);
    let described root =
      List.filter_map (fun (entry : Host_files.entry) ->
        if entry.kind = Directory then Some { entry with size = 0 } else Some entry)
        (Host_files.list root) in
    check "entries" (described source = described destination);
    check "root" ((Unix.stat destination).st_perm = 0o755);
    check "bytes" (read (destination / "large") = large && read (destination / "sub/deep") = "12345");
    (match Host_workspace.copy ~source ~destination with
     | exception Unix.Unix_error (EEXIST, _, _) -> ()
     | () -> failwith "a destination that exists");
    Unix.mkfifo (source / "fifo") 0o600;
    raises "a fifo" (source / "fifo") (fun () ->
      Host_workspace.copy ~source ~destination:(dir / "second")))

let mount_tests () =
  test "the mounts of the host are read, and compared by their lines" (fun dir ->
    let all = Host_mounts.all () in
    check "the root" (List.exists (fun (mount : Host_mounts.t) -> mount.point = "/") all);
    check "proc" (List.exists (fun (mount : Host_mounts.t) -> mount.filesystem = "proc") all);
    check "all under the root" (Host_mounts.under "/" all = all);
    check "none under a new directory" (Host_mounts.under dir all = []);
    let first = List.hd all in
    let real = Unix.realpath dir in
    let made point root filesystem : Host_mounts.t =
      { line = point ^ root; device = "none"; root; point; filesystem } in
    let inside = made (real / "m") "/" "tmpfs" and beside = made (real ^ "x") "/" "nsfs" in
    check "a mount point under it" (Host_mounts.under dir [inside; beside; first] = [inside]);
    check "nsfs" (Host_mounts.namespaces [inside; beside] = [beside]);
    let { Host_mounts.added; removed } =
      Host_mounts.difference ~before:(first :: [inside]) ~after:(first :: [beside]) in
    check "the difference" (added = [beside] && removed = [inside]))

let () =
  match List.tl (Array.to_list Sys.argv) with
  | [] ->
      reaper_tests ();
      process_tests ();
      clock_tests ();
      file_tests ();
      mount_tests ();
      Printf.printf "%d passed, %d failed\n%!" !passed !failed;
      if !failed > 0 then exit 1
  | arguments -> fixture arguments
