open Supervision_tools
module Phases = Supervision_phases

type ran = {
  dir : string;
  work : string;
  out : string;
  trace : string;
  status : int;
  events : Reader.event list;
}

let places events =
  List.filter_map (function
    | Reader.Process { place; pid } -> Some (place, pid)
    | _ -> None) events

(* The holder gave the command a complete record: the command then waited for the supervisor. *)
let supervisor_was_named events =
  List.exists (fun (call : Reader.call) ->
    match call.name, call.arguments, call.returned with
    | "write", Descriptor (_, Some target) :: Buffer (text, _) :: _, Some (Value _) ->
        String.starts_with ~prefix:"pipe:" target
        && String.starts_with ~prefix:"test-supervision 1\n" text
    | _ -> false)
    (Reader.calls events "0.1")

let nothing_lives session =
  let events = events session in
  let places = places events in
  let evidence = trace session in
  let command = List.assoc "0" places in
  let supervisor = List.assoc_opt "0.1.1" places in
  let fail what found =
    fail ~expected:"no process of the run when it returned"
      ~seen:(what ^ " " ^ Host_process.describe found) ~evidence
  in
  List.iter (fun (found : Host_process.t) ->
    let pid = found.identity.pid in
    if pid = command then ()
    else if Some pid = supervisor && not (supervisor_was_named events) then
      (* "A supervisor whose record was never completed, which started nothing and is ending." *)
      ()
    else fail "the living" found)
    (living session);
  (* A supervisor that ended before its holder may stay, uncollected; nothing else may. *)
  List.iter (fun (place, pid) ->
    if place <> "0" && place <> "0.1.1" then
      match Host_process.read pid with
      | Some found when List.exists (fun (_, parent) -> parent = found.parent) places ->
          fail "the uncollected" found
      | _ -> ()) places

let written_at session index =
  List.find_map (fun (call : Reader.call) ->
    match call.arguments with
    | _ :: Buffer (text, _) :: _ when call.index = index -> Some text
    | _ -> None) (Reader.calls (events session) "0")

(* The command held as it says that the run returned, or its end. *)
let look_at_return session =
  let reached =
    await session "the return of the run" (function
      | Reader.Held { label = "returned"; index; _ } -> Some (Some index)
      | Reader.End { place = "0"; _ } -> Some None
      | _ -> None)
  in
  match reached.value with
  | None -> ()
  | Some index ->
      equal ~what:"the write that the command is held at" ~evidence:(trace session)
        "phase\treturned\n" (Option.value ~default:"" (written_at session index));
      nothing_lives session;
      command session "release returned"

let run tools ~shared ~dir ?(writes = 0) ?(during = ignore) rules kind =
  let baseline = Phases.baseline tools ~shared "run" in
  let work = dir / "work" in
  mkdir work;
  let name = "drive" in
  let status =
    traced tools ~dir ~name (rules @ [Phases.returned_hold baseline ~writes])
      ["run"; work; kind] (fun session ->
        during session;
        look_at_return session;
        join session)
  in
  let trace = trace_of ~dir ~name in
  { dir; work; out = out_of ~dir ~name; trace; status; events = Reader.read trace }

let verdict ran (class_, ending, reason) =
  equal ~what:"the status of the command" ~evidence:ran.out "0" (string_of_int ran.status);
  has ~out:ran.out "class" (Some class_);
  has ~out:ran.out "ending" (Some ending);
  has ~out:ran.out "reason" reason

let outcome ran expected =
  let file = ran.work / "run" / "outcome" in
  equal ~what:"the outcome record" ~evidence:file expected (read file)

let not_started ran =
  List.iter (function
    | Reader.Exec { place = "0.1.1.1"; _ } ->
        fail ~expected:"no program" ~seen:"an execve that succeeded" ~evidence:ran.trace
    | _ -> ()) ran.events;
  List.iter (fun name ->
    let path = ran.work / "run" / "out" / name in
    holds ~what:("no " ^ path) ~evidence:ran.trace (absent path)) ["statement"; "z"]

let finish tools ran =
  nothing_left ran.work;
  reacquire tools ~dir:ran.dir ran.work

let infrastructure ending reason = ("infrastructure-error", ending, Some reason)

(* The faults. *)

(* The error that the document gives for the failure of a call: the diagnostic of the call, but
   for the two writes after which nobody is left to say it. *)
let reason_of (site : Sites.site) calls (call : Reader.call) ~work =
  match site.phase, site.step, site.call with
  | "run", "H14", _ -> "no outcome: the holder exited with status 1"
  | "run", "S12", _ -> "supervisor: exited with status 1"
  (* "The one exception is realpath, which resolves a path with one readlink for each component." *)
  | "acquire", _, "readlink" -> Printf.sprintf "command: realpath %s: Input/output error" work
  | _ -> diagnostic ~who:site.role calls call

let error site = Sites.rule site (Error "EIO") At_entry

let after events (call : Reader.call) =
  List.filter (fun (later : Reader.call) -> later.index > call.index) (Reader.calls events "0")

(* "The call that failed is made a second time"; "for C12 it is the whole wait that is made again,
   from its first step". *)
let made_again ran (site : Sites.site) (call : Reader.call) =
  let expect what name accepted =
    let later = after ran.events call in
    match List.find_opt (fun (later : Reader.call) -> later.name = name) later with
    | Some again when accepted again -> ()
    | _ -> fail ~expected:what ~seen:"none" ~evidence:ran.trace
  in
  match site.step with
  | "C9" | "C10" | "C11" ->
      expect ("a second " ^ site.call ^ " after the one that failed") site.call
        (fun _ -> true)
  | "C12" ->
      expect "the wait again from its first step" "openat" (fun again ->
        match again.arguments with
        | _ :: Text "/proc/sys/kernel/random/boot_id" :: _ -> true
        | _ -> false)
  | _ -> ()

let before_the_holder = ["C1"; "C2"; "C3"; "C4"; "C5"; "C6"; "C7"]

let run_fault tools ~shared ~dir (site : Sites.site) =
  let early = List.mem site.step before_the_holder in
  let fails = site.expectation = Fails in
  let rule = error site in
  let ran =
    run tools ~shared ~dir [rule] (if early && fails then "preflight" else "matrix") in
  let call = injected ~trace:ran.trace ran.events rule in
  if fails then begin
    let calls = Reader.calls ran.events site.place in
    let reason = reason_of site calls call ~work:ran.work in
    equal ~what:"the status of the command" ~evidence:ran.out "0" (string_of_int ran.status);
    has ~out:ran.out "class" (Some "infrastructure-error");
    has ~out:ran.out "reason" (Some reason);
    if early then begin
      holds ~what:"no holder" ~evidence:ran.trace (List.length (places ran.events) = 1);
      has ~out:ran.out "ending" (Some "refused");
      has ~out:ran.out "result-z" (Some "absent");
      has ~out:ran.out "result-a" (Some "absent")
    end;
    if site.role = "program" then not_started ran;
    if site.step = "C15" then has ~out:ran.out "statement-error" (Some reason);
    if site.step = "C16" then begin
      has ~out:ran.out "result-z" (Some "unreadable");
      has ~out:ran.out "result-z-error" (Some reason)
    end;
    made_again ran site call
  end
  else begin
    verdict ran ("pass", "exited", None);
    outcome ran "test-outcome 1\nexited 0\n"
  end;
  finish tools ran

(* A drive of one operation that is not a run: its work directory, the call that failed and every
   call of the command. *)
let operation tools ~dir ~work (site : Sites.site) =
  let name = "drive" in
  let rule = error site in
  let status, events =
    drive tools ~dir ~name [rule] (Phases.arguments ~phase:site.phase ~work) in
  let call = injected ~trace:(trace_of ~dir ~name) events rule in
  let calls = Reader.calls events "0" in
  let out = out_of ~dir ~name in
  let refused key =
    equal ~what:"the status of the drive" ~evidence:out "1" (string_of_int status);
    has ~out key (Some (reason_of site calls call ~work))
  in
  let succeeded key value =
    equal ~what:"the status of the drive" ~evidence:out "0" (string_of_int status);
    has ~out key (Some value)
  in
  (refused, succeeded)

let removal_fault tools ~dir site =
  let work = dir / "work" in
  mkdir work;
  let refused, _ = operation tools ~dir ~work site in
  refused "remove-error";
  holds ~what:"the run directory kept by a removal that failed" ~evidence:dir
    (Sys.is_directory (work / "run"));
  work

let operation_fault tools ~shared ~dir (site : Sites.site) =
  let work = dir / "work" in
  let fails = site.expectation = Fails in
  let run = work / "run" in
  match site.phase with
  | "remove" | "wide" | "reopen" when fails ->
      let work = removal_fault tools ~dir site in
      no_mounts work;
      reacquire tools ~dir work
  | "wait" when fails ->
      (* The wait only looks at a supervisor that lives, also when it fails. *)
      mkdir work;
      Supervision_live.with_run tools ~dir ~kind:"live" (fun live ->
        let refused, _ = operation tools ~dir ~work site in
        refused "wait-error";
        holds ~what:"the supervisor alive after the wait that failed" ~evidence:dir
          (Host_process.lives live.supervisor);
        Supervision_live.finish live;
        Supervision_live.ended_with live 0 (Some "pass"));
      reacquire tools ~dir work
  | "wait" ->
      mkdir work;
      mkdir run;
      with_subject ~live:false (fun _ record ->
        write (run / "supervision") record;
        let _, succeeded = operation tools ~dir ~work site in
        succeeded "waited" run);
      Unix.unlink (run / "supervision");
      reacquire tools ~dir work
  | phase ->
      mkdir work;
      let refused, succeeded = operation tools ~dir ~work site in
      (match phase, fails with
       | "acquire", true -> refused "remove-error"
       | "acquire", false -> succeeded "acquired" work
       | "prepare", true -> refused "prepare-error"
       | "prepare", false -> succeeded "prepared" run
       | _ -> succeeded "removed" run);
      holds ~what:"no run directory" ~evidence:dir (absent run);
      no_mounts work;
      reacquire tools ~dir work

let fault tools ~shared ~dir (site : Sites.site) =
  if site.phase = "run" then run_fault tools ~shared ~dir site
  else operation_fault tools ~shared ~dir site

let fault_case tools phase (case, name) : Suite.case option =
  let named (line : Sites.line) =
    name ^ if line.expectation = Ignored then ": EIO is ignored" else ": EIO" in
  let make line one : Suite.case =
    { name = named line;
      run = fun ~shared dir ->
        let baseline = Phases.baseline tools ~shared phase in
        match Sites.sites_of (tools.table phase) case baseline.sites with
        | [] ->
            fail ~expected:"a call of the baseline that the line names" ~seen:"none"
              ~evidence:baseline.trace
        | [site] when one -> fault tools ~shared ~dir site
        | sites ->
            List.iter (fun (site : Sites.site) ->
              let dir = dir / string_of_int site.occurrence in
              mkdir dir;
              within (Sites.name site) (fun () -> fault tools ~shared ~dir site)) sites }
  in
  match case with
  | Sites.Baseline -> None
  | Occurrence (line, _) -> Some (make line true)
  | Each line -> Some (make line false)

let faults tools =
  List.concat_map (fun phase ->
    List.filter_map (fault_case tools phase) (Sites.cases (tools.table phase) ~phase))
    Phases.names

(* The kills. *)

let killed_reason = function
  | "holder" -> infrastructure "lost" "no outcome: the holder was killed by signal 9"
  | "supervisor" -> infrastructure "failed" "supervisor: was killed by signal 9"
  | "program" -> infrastructure "not-started" "program: was killed by signal 9 before execve"
  | role -> invalid_arg ("Supervision_matrix.killed_reason: " ^ role)

let kill_command tools ~shared ~dir site =
  let rule = Sites.rule site Reader.Kill At_entry in
  let ran = run tools ~shared ~dir [rule] "matrix" in
  ignore (injected ~trace:ran.trace ran.events rule);
  equal ~what:"the status of the command that was killed" ~evidence:ran.out "137"
    (string_of_int ran.status);
  has ~out:ran.out "class" None;
  let file = ran.work / "run" / "supervision" in
  let record = if absent file then "" else read file in
  reacquire tools ~dir ran.work;
  supervisor_ended ~evidence:ran.trace record;
  no_mounts ran.work

let kill_at tools ~shared ~dir (site : Sites.site) =
  if site.role = "command" then kill_command tools ~shared ~dir site
  else begin
    let rule = Sites.rule site Reader.Kill At_entry in
    let ran = run tools ~shared ~dir [rule] "matrix" in
    ignore (injected ~trace:ran.trace ran.events rule);
    verdict ran (killed_reason site.role);
    if site.role = "program" then not_started ran;
    if site.step = "H15" then outcome ran "test-outcome 1\nexited 0\n";
    if site.call = "exit_group" && site.step = "S12" then
      outcome ran "test-outcome 1\nfailed supervisor: was killed by signal 9\n";
    finish tools ran
  end

let numbered letter from upto = List.init (upto - from + 1) (fun i -> letter, from + i)

let steps =
  List.map (fun (letter, number) -> Printf.sprintf "%s%d" letter number)
    (numbered "C" 1 17 @ numbered "H" 1 15 @ numbered "S" 1 3 @ numbered "S" 5 12
     @ numbered "X" 1 6)

(* Where a step with several calls is killed. "clone" is between two blocks of the signals. *)
let killed_call = function
  | "C7" | "H6" | "S7" -> Some "clone"
  | "X6" -> Some "write"
  | _ -> None

let case name run : Suite.case = { name; run = fun ~shared dir -> run ~shared ~dir }

let hold label moment site = Sites.rule site (Reader.Hold label) moment

let pair tools ~shared ~dir rules ~first ~by =
  run tools ~shared ~dir rules "matrix" ~during:(fun session ->
    ignore (held session "first");
    ignore (held session "second");
    command session (by ^ " first");
    ignore (ended session first);
    command session "release second")

let kill_pair tools name ~killed:(step, call) ~held:(other_step, other_call, moment) judge =
  case name (fun ~shared ~dir ->
    let baseline = Phases.baseline tools ~shared "run" in
    let killed = Phases.site baseline ~call step in
    let other = Phases.site baseline ~call:other_call other_step in
    let ran =
      pair tools ~shared ~dir [hold "first" At_entry killed; hold "second" moment other]
        ~first:killed.place ~by:"kill"
    in
    judge ran;
    not_started ran;
    finish tools ran)

let supervisor_killed ran = verdict ran (killed_reason "supervisor")

let vanished_namespace ran =
  let supervisor = List.assoc "0.1.1" (places ran.events) in
  let accepted =
    List.map (fun name ->
      Printf.sprintf "holder: readlink /proc/%d/ns/%s: No such file or directory" supervisor name)
      ["pid"; "user"; "ipc"]
  in
  match field ran.out "reason" with
  | Some reason when List.mem reason accepted -> verdict ran (infrastructure "failed" reason)
  | _ -> verdict ran (infrastructure "failed" (List.hd accepted))

let kill_program tools name ~at:(step, call) ~kind judge =
  case name (fun ~shared ~dir ->
    let site = Phases.site (Phases.baseline tools ~shared "run") ~call step in
    let rule = Sites.rule site Reader.Kill At_entry in
    let ran = run tools ~shared ~dir [rule] kind in
    ignore (injected ~trace:ran.trace ran.events rule);
    judge ran;
    not_started ran;
    finish tools ran)

(* S11: every process of the namespace is killed, then each is waited for. *)
let killed_and_reaped ran =
  let rec killed = function
    | ({ name = "kill"; arguments = [Number -1L; Number 9L]; _ } : Reader.call) :: rest ->
        List.exists (fun (call : Reader.call) ->
          call.name = "wait4" && List.nth_opt call.arguments 0 = Some (Number (-1L))) rest
    | _ :: rest -> killed rest
    | [] -> false
  in
  holds ~what:"S11 to kill every process and to wait for each" ~evidence:ran.trace
    (killed (Reader.calls ran.events "0.1.1"))

let kills tools =
  List.map (fun step ->
    case (step ^ ": SIGKILL at entry") (fun ~shared ~dir ->
      let baseline = Phases.baseline tools ~shared "run" in
      kill_at tools ~shared ~dir (Phases.site baseline ?call:(killed_call step) step))) steps
  @ [
    kill_pair tools "S4: kill the supervisor after the holder wrote the start byte"
      ~killed:("S4", "read") ~held:("H11", "write", At_exit) supervisor_killed;
    kill_pair tools "H8: kill supervisor before ready while holder waits for !"
      ~killed:("S1", "prctl") ~held:("H8", "read", At_entry) supervisor_killed;
    kill_pair tools "H9: kill supervisor after stat and before readlink"
      ~killed:("S4", "read") ~held:("H9", "readlink", At_entry) vanished_namespace;
    kill_pair tools "H11: kill supervisor before the holder writes the start byte"
      ~killed:("S4", "read") ~held:("H11", "write", At_entry)
      (fun ran -> verdict ran (infrastructure "failed" "holder: write: Broken pipe"));
    kill_pair tools "hold supervisor before S1, kill holder at H8, then allow S1"
      ~killed:("H8", "read") ~held:("S1", "prctl", At_entry)
      (fun ran -> verdict ran (killed_reason "holder"));
    case "S12: kill the supervisor after its report and before exit" (fun ~shared ~dir ->
      let baseline = Phases.baseline tools ~shared "run" in
      kill_at tools ~shared ~dir (Phases.site baseline ~call:"exit_group" "S12"));
    kill_program tools "kill the program before execve in a run that states no class"
      ~at:("X4", "chdir") ~kind:"plain" (fun ran -> verdict ran (killed_reason "program"));
    kill_program tools "kill after x at execve entry: the program counts as started"
      ~at:("X6", "execve") ~kind:"plain" (fun ran ->
        verdict ran ("failure", "signaled", Some "the program was killed by signal 9");
        outcome ran "test-outcome 1\nsignaled 9\n");
    kill_program tools "S11 kills and reaps after Not_started" ~at:("X4", "chdir") ~kind:"plain"
      (fun ran ->
        verdict ran (killed_reason "program");
        killed_and_reaped ran);
  ]
