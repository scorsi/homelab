open Supervision_tools
module Phases = Supervision_phases
module Matrix = Supervision_matrix
module Live = Supervision_live

let case name run : Suite.case = { name; run = fun ~shared dir -> run ~shared ~dir }

(* The directory of the runs of a case. *)
let new_work dir =
  let work = dir / "work" in
  mkdir work;
  work

let status_is ~evidence expected seen =
  equal ~what:"the status of the drive" ~evidence (string_of_int expected) (string_of_int seen)

let after_run tools ~dir (live : Live.t) =
  supervisor_ended ~evidence:(trace live.session) live.record;
  no_mounts live.work;
  reacquire tools ~dir live.work

(* A run that lives. *)

let kill_live tools name target reason =
  case name (fun ~shared:_ ~dir ->
    ignore (new_work dir);
    let live =
      Live.with_run tools ~dir ~kind:"live" (fun live ->
        Live.signal (target live) Sys.sigkill;
        Live.ended_with live 0
          (Some (if reason = "the program was killed by signal 9" then "failure"
                 else "infrastructure-error"));
        has ~out:live.out "reason" (Some reason);
        live)
    in
    after_run tools ~dir live)

let signal_the_group tools ~shared:_ ~dir =
  ignore (new_work dir);
  let live =
    Live.with_run tools ~dir ~kind:"group-live" (fun live ->
      let evidence = trace live.session in
      (match Host_process.find live.holder with
       | Some found -> equal ~what:"the group of the holder" ~evidence
                         (string_of_int live.holder.pid) (string_of_int found.group)
       | None -> failwith "the holder has ended");
      terminate_group live.command;
      let handler = live.work / "handler" in
      (match Host_clock.look ~every_ms:5 ~until:(in_ms 20_000) (fun () ->
         if (not (absent handler)) && read handler <> "" then Some () else None) with
       | Some _ -> ()
       | None -> fail ~expected:"the handler of the command to run" ~seen:"nothing"
                   ~evidence);
      equal ~what:"the process that ran the handler" ~evidence:handler
        (string_of_int live.command.pid) (String.trim (read handler));
      equal ~what:"the run after the signal" ~evidence live.listing (Live.list_again live);
      Live.finish live;
      Live.ended_with live 0 (Some "pass");
      live)
  in
  after_run tools ~dir live

let raise_during_the_wait tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  ignore (new_work dir);
  let live =
    Live.with_run tools ~dir ~kind:"raising-c10"
      ~rules:[Phases.returned_hold baseline ~writes:1] (fun live ->
        let evidence = trace live.session in
        Live.signal live.command Sys.sigterm;
        ignore (held live.session "returned");
        Matrix.nothing_lives live.session;
        command live.session "release returned";
        (* The driver itself requires that no descriptor of the run is left. *)
        Live.ended_with live 0 None;
        has ~out:live.out "caught" (Some "C10");
        equal ~what:"the process that ran the handler" ~evidence
          (string_of_int live.command.pid) (String.trim (read (live.work / "handler")));
        holds ~what:"no run directory" ~evidence (absent (live.work / "run"));
        live)
  in
  after_run tools ~dir live

(* Two commands on one work directory. *)

let contend tools ~dir ~work f =
  traced tools ~dir ~name:"contender" [] ["acquire"; work] (fun session ->
    (match blocked session "0" "flock" with
     | [Descriptor (_, Some locked); Number 2L] when locked = work -> ()
     | _ -> fail ~expected:"an exclusive lock of the work directory waited for"
              ~seen:"another lock" ~evidence:(trace session));
    has ~out:(out session) "acquired" None;
    has ~out:(out session) "remove-error" None;
    f session)

let acquires session work =
  status_is ~evidence:(out session) 0 (join session);
  has ~out:(out session) "acquired" (Some work);
  holds ~what:"no run directory once it is acquired" ~evidence:(trace session)
    (absent (work / "run"))

let second_command tools ~dir f =
  let work = new_work dir in
  let live =
    Live.with_run tools ~dir ~kind:"clean-live" (fun live ->
      contend tools ~dir ~work (f live);
      live)
  in
  supervisor_ended ~evidence:(trace live.session) live.record;
  no_mounts work

let released tools ~shared:_ ~dir =
  second_command tools ~dir (fun live contender ->
    Live.finish live;
    Live.ended_with live 0 (Some "pass");
    acquires contender live.work)

let command_killed tools ~shared:_ ~dir =
  second_command tools ~dir (fun live contender ->
    Live.signal live.command Sys.sigkill;
    acquires contender live.work;
    Live.ended_with live 137 None)

let path_replaced tools ~shared:_ ~dir =
  let original = dir / "work.original" in
  second_command tools ~dir (fun live contender ->
    Unix.rename live.work original;
    mkdir live.work;
    Live.finish ~work:original live;
    (* The first command may fail: its own paths lead elsewhere now. *)
    ignore (join live.session);
    status_is ~evidence:(out contender) 1 (join contender);
    has ~out:(out contender) "remove-error"
      (Some (live.work ^ " changed while its lock was waited for"));
    holds ~what:"nothing made in the directory that replaced it" ~evidence:(trace contender)
      (absent (live.work / "run")));
  no_mounts original;
  reacquire tools ~dir original

let mounted tools ~shared:_ ~dir =
  let work = new_work dir in
  let source = dir / "source" in
  let sentinel = source / "sentinel" in
  let destination = work / "run" / "work" / "mounted" in
  mkdir source;
  write sentinel "outside\n";
  Unix.chmod source 0o755;
  let untouched () =
    equal ~what:"the file under the mount" ~evidence:sentinel "outside\n" (read sentinel);
    equal ~what:"the mode of what is mounted" ~evidence:source "755"
      (Printf.sprintf "%o" ((Unix.stat source).st_perm))
  in
  let name = "drive" in
  let out = out_of ~dir ~name in
  apart (fun () ->
    unshare_mounts ();
    gated tools ~dir ~name ["remove"; work; "gate"] (fun ~go ~join ->
      (match Host_clock.look ~every_ms:5 ~until:(in_ms 20_000) (fun () ->
         if field out "phase" = Some "mount-ready" then Some () else None) with
       | Some _ -> ()
       | None -> fail ~expected:"the fixture to be ready" ~seen:"no word" ~evidence:out);
      bind ~source ~destination;
      Fun.protect ~finally:(fun () -> unmount destination) (fun () ->
        holds ~what:"the mount to be seen under the work directory" ~evidence:out
          (List.exists (fun (mount : Host_mounts.t) -> mount.point = destination)
             (Host_mounts.under work (Host_mounts.all ())));
        go "remove\n";
        status_is ~evidence:out 1 (join ());
        equal ~what:"the file seen through the mount" ~evidence:out "outside\n"
          (read (destination / "sentinel"));
        untouched ())));
  has ~out "remove-error"
    (Some (Printf.sprintf "command: openat2 %s: Invalid cross-device link" destination));
  untouched ();
  no_mounts work;
  reacquire tools ~dir work

let deep tools ~shared:_ ~dir =
  let work = new_work dir in
  let name = "drive" in
  let out = out_of ~dir ~name in
  apart (fun () ->
    limit_descriptors 64;
    status_is ~evidence:out 0 (untraced tools ~dir ~name ["remove"; work; "deep"]));
  has ~out "removed" (Some (work / "run"));
  holds ~what:"no run directory" ~evidence:out (absent (work / "run"));
  no_mounts work

let live tools =
  [
    kill_live tools "real record lists a live run; kill the program during C10"
      (fun live -> live.program) "the program was killed by signal 9";
    kill_live tools "kill the supervisor during C10" (fun live -> live.supervisor)
      "supervisor: was killed by signal 9";
    kill_live tools "kill the holder during C10" (fun live -> live.holder)
      "no outcome: the holder was killed by signal 9";
    case "a signal to the command group reaches the command only" (signal_the_group tools);
    case "a handler raising during C10 leaves no process or descriptor of the run"
      (raise_during_the_wait tools);
    case "second acquire waits during a run and goes on after release" (released tools);
    case "second acquire waits during a run and removes it immediately after command death"
      (command_killed tools);
    case "a work path replaced while acquire waits is refused" (path_replaced tools);
    case "remove refuses a private bind mount and leaves its target intact" (mounted tools);
    case "deep removal works with only 64 available descriptors" (deep tools);
  ]

(* The wait. *)

(* The limit of a pselect6 that a process is held or asleep in: none, or its seconds and its
   nanoseconds. *)
let limit pid =
  match (registers pid).(4) with
  | 0 -> None
  | address ->
      let words = words pid ~address ~count:2 in
      Some (words.(0), words.(1))

let wait_for_a_live_supervisor tools ~shared:_ ~dir =
  let work = new_work dir in
  let run = work / "run" in
  let live =
    Live.with_run tools ~dir ~kind:"live" (fun live ->
      traced tools ~dir ~name:"wait" [] ["wait"; run] (fun waiting ->
        ignore (blocked waiting "0" "pselect6");
        let evidence = trace waiting in
        holds ~what:"a wait without a limit" ~evidence (limit (pid waiting "0") = None);
        holds ~what:"the supervisor alive while it is waited for" ~evidence
          (Host_process.lives live.supervisor);
        equal ~what:"the run during the wait" ~evidence live.listing (Live.list_again live);
        has ~out:(out waiting) "waited" None;
        Live.finish live;
        Live.ended_with live 0 (Some "pass");
        status_is ~evidence:(out waiting) 0 (join waiting);
        has ~out:(out waiting) "waited" (Some run));
      live)
  in
  after_run tools ~dir live

let supervisor_stat_vanishes tools ~shared ~dir =
  let site = Phases.site (Phases.baseline tools ~shared "wait") ~call:"openat" "4" in
  let work = new_work dir in
  let run = work / "run" in
  let name = "drive" in
  mkdir run;
  with_subject ~live:false (fun subject record ->
    write (run / "supervision") record;
    let rule = Sites.rule site (Error "ESRCH") At_entry in
    let status, events = drive tools ~dir ~name [rule] ["wait"; run] in
    let trace = trace_of ~dir ~name and out = out_of ~dir ~name in
    let call = injected ~trace events rule in
    let calls = Reader.calls events "0" in
    equal ~what:"the file whose open fails" ~evidence:trace
      (Printf.sprintf "/proc/%d/stat" subject.pid)
      (Option.value ~default:"" (paths calls call));
    status_is ~evidence:out 0 status;
    has ~out "waited" (Some run);
    holds ~what:"no wait of step 5" ~evidence:trace
      (not (List.exists (fun (call : Reader.call) -> call.name = "pselect6") calls)));
  Unix.unlink (run / "supervision");
  reacquire tools ~dir work

let waits tools =
  [
    case "a live supervisor is waited for without being killed on the word of its record"
      (wait_for_a_live_supervisor tools);
    case "ESRCH opening the supervisor stat ends the wait" (supervisor_stat_vanishes tools);
  ]

(* The deadline of the fixtures "plain", "late-exit" and "deadline-sleep". *)

let deadline_ms = 1500

let is_a_timeout ran =
  Matrix.verdict ran ("timeout", "deadline", Some "the program had not ended after 1500 ms");
  Matrix.outcome ran "test-outcome 1\ndeadline\n"

let entered session at name =
  await session (Printf.sprintf "%s of %s" name at) (function
    | Reader.Enter { place; name = seen; _ } when place = at && seen = name -> Some ()
    | _ -> None)

(* The least and the most time, in milliseconds, that can lie between two things that were seen. *)
let nanoseconds (instant : Host_clock.instant) = (instant :> int)

let not_before (seen : _ Host_clock.seen) =
  match seen.absent with
  | Some absent -> nanoseconds absent
  | None -> 0

let at_least ~from ~upto =
  Int.div (not_before upto - nanoseconds from.Host_clock.seen) 1_000_000

let at_most ~from ~upto =
  Int.div (nanoseconds upto.Host_clock.seen - not_before from + 999_999) 1_000_000

let paused_before_execve tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  let ran =
    Matrix.run tools ~shared ~dir
      [Matrix.hold "program" At_entry (Phases.site baseline "X4")] "plain"
      ~during:(fun session ->
        let start = entered session "0.1.1" "clone" in
        ignore (held session "program");
        (* It is never let go: the supervisor must end it. *)
        let returned = held session "returned" in
        holds ~what:"a return at least 1 second after the start and at most 6.5"
          ~evidence:(trace session)
          (at_most ~from:start ~upto:returned >= 1000
           && at_least ~from:start ~upto:returned <= 6500))
  in
  is_a_timeout ran;
  Matrix.not_started ran;
  Matrix.finish tools ran

let ends_late tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  (* The supervisor is held at the first call of S9 until the program has ended, after the
     deadline: its descriptor is then ready at once, which says that it ended and not when. *)
  let ran =
    Matrix.run tools ~shared ~dir
      [Matrix.hold "supervisor" At_entry (Phases.site baseline ~call:"pidfd_open" "S9")]
      "late-exit" ~during:(fun session ->
        let start = entered session "0.1.1" "clone" in
        ignore (held session "supervisor");
        let ending = ended session "0.1.1.1" in
        let evidence = trace session in
        holds ~what:"a program that exits with status 0" ~evidence (ending.value = Exited 0);
        holds ~what:"a program that ends after the deadline" ~evidence
          (at_least ~from:start ~upto:ending > deadline_ms);
        command session "release supervisor")
  in
  is_a_timeout ran;
  Matrix.finish tools ran

let ready_then_late tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  let site = Phases.site baseline ~call:"pselect6" "S9" in
  let ran =
    Matrix.run tools ~shared ~dir [Matrix.hold "supervisor" At_exit site] "plain"
      ~during:(fun session ->
        (* S6 comes before the reading of the clock at S7. *)
        let start = entered session "0.1.1" "pipe2" in
        let ready = held session "supervisor" in
        let evidence = trace session in
        let calls = Reader.calls (events session) "0.1.1" in
        (match List.rev calls with
         | { name = "pselect6"; returned = Some (Value n); _ } :: { name = "pidfd_open"; _ } :: _
           when n > 0L -> ()
         | _ -> fail ~expected:"the wait of S9 to give the end of the program"
                  ~seen:"another call or none" ~evidence);
        holds ~what:"a program that ended before the deadline" ~evidence
          (at_most ~from:start ~upto:ready < deadline_ms);
        Host_clock.sleep_until (Host_clock.after ready.seen (deadline_ms + 200));
        command session "release supervisor")
  in
  is_a_timeout ran;
  Matrix.finish tools ran

let no_grace tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  let chdir = Phases.site baseline "X4" in
  let wait = Phases.site baseline ~call:"pselect6" "S9" in
  let delay = Sites.rule chdir (Reader.Delay 850) At_entry in
  let ran =
    Matrix.run tools ~shared ~dir [delay; Matrix.hold "supervisor" At_entry wait] "deadline-sleep"
      ~during:(fun session ->
        let evidence = trace session in
        let start = entered session "0.1.1" "clone" in
        ignore (held session "supervisor");
        (* 1500 ms less the 850 of the start, and 150 for what the tracer costs: what is asked of
           the kernel tells, and a host that is late can only make it less. *)
        (match limit (pid session "0.1.1") with
         | Some (0, nanoseconds) when nanoseconds <= 800_000_000 -> ()
         | _ -> fail ~expected:"S9 to wait for what the start left of the deadline"
                  ~seen:"a longer wait" ~evidence);
        command session "release supervisor";
        let killed = entered session "0.1.1" "kill" in
        holds ~what:"S11 at the deadline, within 5 seconds" ~evidence
          (at_least ~from:start ~upto:killed <= deadline_ms + 5000))
  in
  ignore (injected ~trace:ran.trace ran.events delay);
  let calls =
    Reader.calls ran.events "0.1.1"
    |> List.filter (fun (call : Reader.call) -> not (List.mem call.name tools.outside)) in
  let rec from_the_wait = function
    | ({ name = "pidfd_open"; _ } : Reader.call) :: rest -> rest
    | _ :: rest -> from_the_wait rest
    | [] -> []
  in
  (match from_the_wait calls with
   | { name = "pselect6"; returned = Some (Value 0L); _ }
     :: { name = "kill"; arguments = [Number -1L; Number 9L]; _ } :: _ -> ()
   | _ -> fail ~expected:"the end of the wait at the deadline, then S11 and nothing between"
            ~seen:"other calls" ~evidence:ran.trace);
  is_a_timeout ran;
  Matrix.finish tools ran

let deadlines tools =
  [
    case "the deadline covers the program paused before execve" (paused_before_execve tools);
    case "a pidfd that becomes ready after the deadline cannot give a pass" (ends_late tools);
    case "a ready S9 return observed after the deadline gives a timeout" (ready_then_late tools);
    case "S9 spends the remaining deadline and S11 adds no grace" (no_grace tools);
  ]

(* What a failure hands back and says. *)

let closed_stdout tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  let rule = Matrix.error (Phases.site baseline ~call:"fchmod" "C14") in
  let ran = Matrix.run tools ~shared ~dir [rule] "closed-stdout" in
  ignore (injected ~trace:ran.trace ran.events rule);
  let stdout = ran.work / "run" / "stdout" in
  has ~out:ran.out "class" (Some "infrastructure-error");
  has ~out:ran.out "reason"
    (Some (Printf.sprintf "command: fchmod %s: Input/output error" stdout));
  (* "A file whose fchmod failed is not handed: the result has no path for it." *)
  has ~out:ran.out "stdout" None;
  Matrix.finish tools ran

let large_arguments tools ~shared ~dir =
  let ran = Matrix.run tools ~shared ~dir [] "large-argv" in
  let file = ran.work / "run" / "outcome" in
  (match Format_outcome.read (read file) with
   | Some (Signaled signal) ->
       Matrix.verdict ran
         ("failure", "signaled", Some (Printf.sprintf "the program was killed by signal %d" signal))
   | _ -> fail ~expected:"a program that was started and that a signal ended"
            ~seen:(Printf.sprintf "%S" (read file)) ~evidence:ran.trace);
  Matrix.finish tools ran

let report_first tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  let supervisor = Matrix.error (Phases.site baseline ~call:"pidfd_open" "S9") in
  let command = Matrix.error (Phases.site baseline "C9") in
  let ran = Matrix.run tools ~shared ~dir [supervisor; command] "matrix" in
  List.iter (fun rule -> ignore (injected ~trace:ran.trace ran.events rule)) [supervisor; command];
  Matrix.verdict ran
    ("infrastructure-error", "failed", Some "supervisor: pidfd_open: Input/output error");
  Matrix.finish tools ran

let start_read_failed ran =
  Matrix.verdict ran
    ("infrastructure-error", "failed", Some "supervisor: read: Input/output error");
  Matrix.outcome ran "test-outcome 1\nfailed supervisor: read: Input/output error\n";
  Matrix.not_started ran

(* The supervisor fails at S4 while the holder is held at the call, which then meets its absence;
   [fails] when the call would not and is made to. *)
let keeps_the_report tools name (step, call) ~fails =
  case name (fun ~shared ~dir ->
    let baseline = Phases.baseline tools ~shared "run" in
    let start = Phases.site baseline ~call:"read" "S4" in
    let met = Phases.site baseline ~call step in
    let errors = Matrix.error start :: (if fails then [Matrix.error met] else []) in
    let ran =
      Matrix.pair tools ~shared ~dir
        ([Matrix.hold "first" At_entry start; Matrix.hold "second" At_entry met] @ errors)
        ~first:start.place ~by:"release"
    in
    List.iter (fun rule -> ignore (injected ~trace:ran.trace ran.events rule)) errors;
    start_read_failed ran;
    Matrix.finish tools ran)

let untraced_start_read tools attempt =
  case (Printf.sprintf "untraced S4 failure keeps its own diagnostic (%d)" attempt)
    (fun ~shared ~dir ->
      let baseline = Phases.baseline tools ~shared "run" in
      let site = Phases.site baseline ~call:"read" "S4" in
      let descriptor =
        match
          List.find (fun (call : Reader.call) -> call.index = site.index)
            (Reader.calls baseline.events site.place)
        with
        | { arguments = Descriptor (descriptor, _) :: _; _ } -> descriptor
        | _ -> failwith "S4 reads no descriptor"
      in
      let work = new_work dir in
      let name = "drive" in
      let out = out_of ~dir ~name in
      apart (fun () ->
        fail_one_byte_reads descriptor;
        status_is ~evidence:out 0 (untraced tools ~dir ~name ["run"; work; "matrix"]));
      let ran : Matrix.ran =
        { dir; work; out; trace = out; status = 0; events = [] } in
      start_read_failed ran;
      holds ~what:"no child of a program" ~evidence:out (absent (work / "run/work/child"));
      Matrix.finish tools ran)

(* Signals. *)

let before_clone tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  let signal = Sites.rule (Phases.site baseline "C5") (Reader.Send "SIGTERM") At_exit in
  let ran =
    Matrix.run tools ~shared ~dir ~writes:1
      [signal; Matrix.hold "clone" At_entry (Phases.site baseline ~call:"clone" "C7")] "matrix"
      ~during:(fun session ->
        ignore (held session "clone");
        let handler = dir / "work" / "handler" in
        holds ~what:"the handler run before the clone" ~evidence:(trace session)
          (not (absent handler));
        equal ~what:"the process that ran the handler" ~evidence:handler
          (string_of_int (pid session "0")) (String.trim (read handler));
        command session "release clone")
  in
  ignore (injected ~trace:ran.trace ran.events signal);
  Matrix.verdict ran ("pass", "exited", None);
  Matrix.finish tools ran

(* The calls of the command from its mark of "run", as their ranks in the whole process. *)
let ranked ~trace calls =
  let first = mark ~trace "run" calls in
  let counts = Hashtbl.create 32 in
  List.filter_map (fun (call : Reader.call) ->
    let rank = 1 + Option.value ~default:0 (Hashtbl.find_opt counts call.name) in
    Hashtbl.replace counts call.name rank;
    if call.index > first then Some (call, rank) else None) calls

let no_process_but_the_command ~trace events =
  let others =
    List.filter (function
      | Reader.Process { place; _ } -> place <> "0"
      | _ -> false) events in
  holds ~what:"no process but the command" ~evidence:trace (others = [])

let signals_blocked pid =
  let mask = Live.mask pid "SigBlk" in
  List.filter (fun signal -> mask land (1 lsl (signal - 1)) <> 0) (List.init 63 (fun i -> i + 1))

let raise_before_the_fork tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  let drive_in name rules f =
    let work = dir / ("work-" ^ name) in
    mkdir work;
    let trace = trace_of ~dir ~name in
    let status = traced tools ~dir ~name rules ["run"; work; "raising-handler"] f in
    (* The driver requires which handler ran, that the mask is given back and that the run
       directory is as C2 left it. *)
    status_is ~evidence:(out_of ~dir ~name) 0 status;
    let events = Reader.read trace in
    no_process_but_the_command ~trace events;
    holds ~what:"no run directory" ~evidence:trace (absent (work / "run"));
    no_mounts work;
    reacquire tools ~dir ~name:(name ^ "-acquire") work;
    (trace, work, Reader.calls events "0")
  in
  (* First, the calls: those of C1 to C5, no clone, then the close of all that was opened. *)
  let trace, work, calls = drive_in "calls" [] join in
  let _, last = marks ~trace calls "run" in
  let made =
    List.filter (fun ((call : Reader.call), _) ->
      call.index < last && not (List.mem call.name tools.outside)) (ranked ~trace calls) in
  let steps = ["C1"; "C2"; "C3"; "C5"] in
  let expected =
    List.filter_map (fun (site : Sites.site) ->
      if site.role = "command" && List.mem site.step steps
         && not (List.mem site.call tools.outside) then Some site.call else None) baseline.sites in
  let names = List.map (fun ((call : Reader.call), _) -> call.name) made in
  equal ~what:"the calls of a run that a handler ends at C6" ~evidence:trace
    (String.concat " " (expected @ List.init 7 (fun _ -> "close"))) (String.concat " " names);
  let closes = List.filteri (fun i _ -> i >= List.length expected) made in
  let path = paths calls in
  let on =
    List.map (fun ((call : Reader.call), _) ->
      match call.returned, path call, call.arguments with
      | Some (Value 0L), Some path, _ -> path
      | Some (Value 0L), None, Descriptor (_, Some target) :: _
        when String.starts_with ~prefix:"pipe:" target -> "pipe"
      | _ -> "a close that failed") closes in
  let run = work / "run" in
  equal ~what:"what E4 closes" ~evidence:trace
    (String.concat " "
       (List.sort compare
          (["/dev/null"; "pipe"; "pipe"]
           @ List.map (fun name -> run / name) ["supervision"; "outcome"; "stdout"; "stderr"])))
    (String.concat " " (List.sort compare on));
  (* Then the masks, read where the command is held: every signal at E4, its own once it
     returned. *)
  let close_rank = snd (List.hd closes) in
  let return_rank = mark_rank ~trace calls "returned" in
  let show signals = String.concat " " (List.map string_of_int signals) in
  ignore
    (drive_in "masks"
       [rule "0" "close" close_rank (Hold "close"); rule "0" "write" return_rank (Hold "returned")]
       (fun session ->
         let evidence = Supervision_tools.trace session in
         ignore (held session "close");
         let blocked = signals_blocked (pid session "0") in
         (* SIGKILL and SIGSTOP cannot be, and the C library keeps 32 and 33 for itself. *)
         let wanted =
           List.filter (fun signal -> not (List.mem signal [9; 19; 32; 33]))
             (List.init 63 (fun i -> i + 1)) in
         equal ~what:"the signals blocked while E4 closes" ~evidence (show wanted)
           (show (List.filter (fun signal -> signal <> 32 && signal <> 33) blocked));
         command session "release close";
         ignore (held session "returned");
         equal ~what:"the signals blocked once E5 gave the mask back" ~evidence (show [10; 12])
           (show (signals_blocked (pid session "0")));
         command session "release returned";
         join session))

let raise_during_the_opens tools ~shared:_ ~dir =
  (* The fixture without its signal gives the rank of the open; it then refuses to go on. *)
  let learnt = dir / "learnt" in
  mkdir learnt;
  let _, events = drive tools ~dir ~name:"learnt" [] ["run"; learnt; "raising-c2"] in
  let trace = trace_of ~dir ~name:"learnt" in
  let calls = Reader.calls events "0" in
  let path = paths calls in
  let rank =
    match
      List.find_opt (fun ((call : Reader.call), _) ->
        call.name = "openat" && path call = Some (learnt / "run" / "stdout")) (ranked ~trace calls)
    with
    | Some (_, rank) -> rank
    | None -> fail ~expected:"the open of stdout at C2" ~seen:"none" ~evidence:trace
  in
  let work = new_work dir in
  let name = "drive" in
  let trace = trace_of ~dir ~name and out = out_of ~dir ~name in
  let signal = rule ~moment:At_exit "0" "openat" rank (Send "SIGTERM") in
  let hold = rule "0" "write" (mark_rank ~trace calls "run" + 1) (Hold "returned") in
  let status =
    traced tools ~dir ~name [signal; hold] ["run"; work; "raising-c2"] (fun session ->
      ignore (held session "returned");
      Matrix.nothing_lives session;
      command session "release returned";
      join session)
  in
  let events = Reader.read trace in
  let call = injected ~trace events signal in
  equal ~what:"the call that the signal follows" ~evidence:trace (work / "run" / "stdout")
    (Option.value ~default:"" (paths (Reader.calls events "0") call));
  status_is ~evidence:out 0 status;
  has ~out "caught" (Some "C2");
  no_process_but_the_command ~trace events;
  holds ~what:"no run directory" ~evidence:trace (absent (work / "run"));
  no_mounts work;
  reacquire tools ~dir work

(* A record that a program wrote. *)

(* A run whose program leaves the record in the form, then its removal. *)
let with_forged tools ~dir ~form rules f =
  let work = new_work dir in
  let file = dir / "record" in
  let name = "drive" in
  with_subject ~live:true (fun subject record ->
    write file record;
    let status =
      traced tools ~dir ~name rules ["run"; work; "remove-record"; form; file] (fun session ->
        f session subject;
        join session)
    in
    let out = out_of ~dir ~name and trace = trace_of ~dir ~name in
    has ~out "class" (Some "pass");
    (work, subject, record, status, out, trace, Reader.read trace))

let removed ~work ~status ~out =
  status_is ~evidence:out 0 status;
  has ~out "removed" (Some (work / "run"));
  holds ~what:"no run directory" ~evidence:out (absent (work / "run"))

(* The command makes no pselect6 before: its supervisor has been collected at C12. *)
let first_wait = rule "0" "pselect6" 1

let forged_identity tools ~shared:_ ~dir =
  let work, subject, _, status, out, trace, events =
    with_forged tools ~dir ~form:"matching" [first_wait (Hold "wait")] (fun session _ ->
      ignore (held session "wait");
      (match limit (pid session "0") with
       | Some (seconds, nanoseconds)
         when seconds >= 9 && (seconds < 10 || (seconds = 10 && nanoseconds = 0)) -> ()
       | _ -> fail ~expected:"a wait of at most 10 seconds" ~seen:"another limit"
                ~evidence:(Supervision_tools.trace session));
      command session "release wait")
  in
  let calls = Reader.calls events "0" in
  Phases.removal tools ~trace calls ~work (Named subject.pid) Phases.run_tree;
  (match List.find_opt (fun (call : Reader.call) -> call.name = "pselect6") calls with
   | Some { returned = Some (Value 0L); _ } -> ()
   | _ -> fail ~expected:"a wait that its limit ends" ~seen:"another return" ~evidence:trace);
  removed ~work ~status ~out;
  let seconds = float_of_string (Option.value ~default:"nan" (field out "remove-seconds")) in
  holds ~what:"a removal of 9.8 to 13 seconds" ~evidence:out (seconds >= 9.8 && seconds <= 13.);
  no_mounts work;
  reacquire tools ~dir work

let forged_and_failed tools ~shared:_ ~dir =
  let error = first_wait (Error "EIO") in
  let work, _, record, status, out, trace, events =
    with_forged tools ~dir ~form:"matching" [error] (fun _ _ -> ()) in
  let call = injected ~trace events error in
  let first, last = marks ~trace (Reader.calls events "0") "remove" in
  holds ~what:"the wait of the removal to fail" ~evidence:trace
    (call.index > first && call.index < last);
  status_is ~evidence:out 1 status;
  has ~out "remove-error" (Some "command: pselect6: Input/output error");
  let file = work / "run" / "supervision" in
  equal ~what:"the record after the removal that failed" ~evidence:file record (read file);
  Unix.unlink file;
  no_mounts work;
  reacquire tools ~dir work

let no_wait tools ~form ~found ~shared:_ ~dir =
  let work, _, _, status, out, trace, events =
    with_forged tools ~dir ~form [] (fun _ _ -> ()) in
  Phases.removal tools ~trace (Reader.calls events "0") ~work found Phases.run_tree;
  removed ~work ~status ~out;
  no_mounts work;
  reacquire tools ~dir work

(* The removal in the middle of a directory, and on its way back. *)

(* The sites of a call of the phase, each with the path that it works on. *)
let on_paths (baseline : Phases.baseline) name =
  let path = paths baseline.command in
  let call (site : Sites.site) =
    List.find (fun (call : Reader.call) -> call.index = site.index) baseline.command in
  List.filter_map (fun (site : Sites.site) ->
    if site.call = name then Some (site, call site, path (call site)) else None) baseline.sites

let second_batch tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "wide" in
  let batches =
    List.filter (fun (_, (call : Reader.call), path) ->
      path = Some (baseline.work / "run" / "work")
      && (match call.returned with Some (Value n) -> n > 0L | _ -> false))
      (on_paths baseline "getdents64") in
  match batches with
  | _ :: (site, _, _) :: _ ->
      let work = Matrix.removal_fault tools ~dir site in
      let directory = work / "run" / "work" in
      equal ~what:"the entries of the directory that was not read to its end" ~evidence:directory
        "1501" (string_of_int (List.length (Suite.entries directory)));
      equal ~what:"a file of it" ~evidence:directory "keep on a failed directory read\n"
        (read (directory / "sentinel"));
      no_mounts work;
      reacquire tools ~dir work
  | _ -> fail ~expected:"a directory read in two batches or more" ~seen:"fewer"
           ~evidence:baseline.trace

let evicted_ancestor tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "reopen" in
  let opens =
    List.filter (fun (_, _, path) -> path = Some (baseline.work / "run" / "work"))
      (on_paths baseline "openat2") in
  match opens with
  | [_; (site, _, _)] ->
      let work = Matrix.removal_fault tools ~dir site in
      has ~out:(out_of ~dir ~name:"drive") "remove-error"
        (Some (Printf.sprintf "command: openat2 %s: Input/output error" (work / "run" / "work")));
      no_mounts work;
      reacquire tools ~dir work
  | _ -> fail ~expected:"RUN/work opened, then opened again" ~seen:"another count"
           ~evidence:baseline.trace

let sole_unshare tools ~shared ~dir =
  let baseline = Phases.baseline tools ~shared "run" in
  let rule = Matrix.error (Phases.site baseline "H3") in
  let ran = Matrix.run tools ~shared ~dir [rule] "matrix" in
  ignore (injected ~trace:ran.trace ran.events rule);
  Matrix.verdict ran
    ("infrastructure-error", "failed", Some "holder: unshare: Input/output error");
  let record = ran.work / "run" / "supervision" in
  equal ~what:"the supervision record" ~evidence:record "" (read record);
  holds ~what:"no supervisor" ~evidence:ran.trace
    (not (List.exists (function Reader.Process { place = "0.1.1"; _ } -> true | _ -> false)
            ran.events));
  Matrix.finish tools ran

(* Entries that the program replaced. *)

(* No call of the library names or reaches what the links lead to. The calls of the program
   itself, after its [execve], are its own. *)
let stays_inside ~trace ~work events ~mark =
  let outside = List.map (fun name -> work / ("outside-" ^ name)) ["dir"; "file"; "record"] in
  let is_outside text =
    List.exists (fun path -> text = path || String.starts_with ~prefix:(path ^ "/") text) outside in
  let reaches (call : Reader.call) =
    List.exists (function
      | Reader.Text text | Descriptor (_, Some text) -> is_outside text
      | _ -> false) call.arguments
    || (match call.returned with Some (Opened (_, Some text)) -> is_outside text | _ -> false)
  in
  let check place accepted =
    let calls = Reader.calls events place in
    let path = paths calls in
    List.iter (fun (call : Reader.call) ->
      if accepted calls call
         && (reaches call || (match path call with Some path -> is_outside path | None -> false))
      then
        fail ~expected:"no call on what a link leads to"
          ~seen:(Printf.sprintf "%s of %s at index %d" call.name place call.index) ~evidence:trace)
      calls
  in
  let command = Reader.calls events "0" in
  let first, last = marks ~trace command mark in
  check "0" (fun _ call -> call.index > first && call.index < last);
  List.iter (fun place -> check place (fun _ _ -> true)) ["0.1"; "0.1.1"];
  check "0.1.1.1" (fun calls call ->
    match List.find_opt (fun (call : Reader.call) -> call.name = "execve") calls with
    | Some start -> call.index <= start.index
    | None -> true)

let replaced tools entry kind =
  case (Printf.sprintf "replace %s with %s; do not read outside RUN" entry kind)
    (fun ~shared:_ ~dir ->
      let work = new_work dir in
      let run = work / "run" in
      let name = "drive" in
      let out = out_of ~dir ~name and trace = trace_of ~dir ~name in
      let status, events = drive tools ~dir ~name [] ["run"; work; "replace"; entry; kind] in
      status_is ~evidence:out 0 status;
      stays_inside ~trace ~work events ~mark:"run";
      let class_, reason =
        match entry, kind with
        | "out", "directory" ->
            ("infrastructure-error", Some "the program exited with status 0 without a statement")
        | ("out" | "out/statement"), _ ->
            ("infrastructure-error",
             Some (Printf.sprintf "command: openat2 %s: not a regular file"
                     (run / "out/statement")))
        | "out/z", _ -> ("infrastructure-error", Some "result file z is not a regular file")
        | "stdout", _ ->
            ("infrastructure-error",
             Some (run / "stdout" ^ " is no longer the file that was created"))
        | _ -> ("pass", None)
      in
      has ~out "class" (Some class_);
      has ~out "reason" reason;
      if entry = "stdout" then has ~out "stdout" None;
      if entry = "out/z" || (entry = "out" && kind = "link") then
        has ~out "result-z" (Some "not-regular");
      (* The record as the holder wrote it: the file may be another now. *)
      let record =
        List.find_map (fun (call : Reader.call) ->
          match call.name, call.arguments with
          | "write", Descriptor (_, Some target) :: Buffer (text, _) :: _
            when target = run / "supervision" -> Some text
          | _ -> None) (Reader.calls events "0.1")
      in
      (match record with
       | Some record when record <> "" -> supervisor_ended ~evidence:trace record
       | _ -> fail ~expected:"the record that the holder wrote" ~seen:"none"
                ~evidence:trace);
      no_mounts work;
      let name = "acquire" in
      let out = out_of ~dir ~name and trace = trace_of ~dir ~name in
      let status, events = drive tools ~dir ~name [] ["acquire"; work] in
      status_is ~evidence:out 0 status;
      has ~out "acquired" (Some work);
      holds ~what:"no run directory" ~evidence:out (absent run);
      stays_inside ~trace ~work events ~mark:"acquire")

let others tools =
  [
    case "failed C14 mode restoration does not hand back unreadable stdout" (closed_stdout tools);
    case "a short data limit still starts a program with a large argument vector"
      (large_arguments tools);
    case "a reported failure defeats a command-side collection error" (report_first tools);
    keeps_the_report tools "H9 preserves the S4 report when reading a vanished namespace"
      ("H9", "readlink") ~fails:false;
    keeps_the_report tools "H10 preserves the S4 report when its record write fails"
      ("H10", "write") ~fails:true;
    keeps_the_report tools
      "H11 preserves the S4 report when the start-pipe write meets its absence"
      ("H11", "write") ~fails:false;
  ]
  @ List.map (untraced_start_read tools) [1; 2; 3]
  @ [
    case "a signal delivered before clone is handled only by the command" (before_clone tools);
    case "a noted handler raises at C6 before any fork" (raise_before_the_fork tools);
    case "a handler raising during C2 closes the recorded descriptors"
      (raise_during_the_opens tools);
    case "a forged live identity delays removal for at most 10 seconds" (forged_identity tools);
    case "an EIO during bounded removal leaves the live process and directory intact"
      (forged_and_failed tools);
    case "a mode-000 record naming a live process starts no wait"
      (no_wait tools ~form:"closed" ~found:Phases.Refused);
    case "a record of another version naming a live process starts no wait"
      (no_wait tools ~form:"version" ~found:Phases.Ignored);
    case "EIO on the second directory batch does not remove any entries" (second_batch tools);
    case "an EIO reopening an evicted ancestor names it and permits a retry"
      (evicted_ancestor tools);
    case "the tracer injects unshare EIO in the sole H3 process" (sole_unshare tools);
  ]
  @ List.concat_map (fun entry -> List.map (replaced tools entry) ["link"; "directory"])
      ["out"; "out/statement"; "out/z"; "stdout"; "supervision"]
