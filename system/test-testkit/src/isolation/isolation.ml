(* The suite `isolation` (docs/checks.md): the backend that runs the commands of a test, judged
   from outside. What each case must find is test-backend-process/docs/process.md. *)

open Isolation_run
module Calls = Isolation_calls

let eio = "Input/output error"
let eacces = "Permission denied"
let error_eio = Reader.Error "EIO"

(* What several cases need is made once, by the first of them, under WORK/shared. *)
let once made name make =
  let result =
    match Hashtbl.find_opt made name with
    | Some result -> result
    | None ->
        let result = try Ok (make ()) with exception_ -> Error exception_ in
        Hashtbl.replace made name result;
        result
  in
  match result with
  | Ok value -> value
  | Error exception_ -> raise exception_

let shared_directory shared name =
  let directory = shared / name in
  Unix.mkdir directory 0o700;
  directory

(* ---- the phases of the table ---- *)

(* The driver's words for a phase, and its result without a fault. *)
let fixture = function
  | "open" -> "open", "normal", "Ok"
  | "start" -> "start", "normal", "Ok"
  | "read" -> "read", "normal", "Ok"
  | "empty-read" -> "read", "empty", "Ok"
  | "export" -> "export", "normal", "Ok"
  | "run" -> "run", "normal", "Ok"
  | "empty-input" -> "run", "empty", "Ok"
  | "drain" -> "run", "drain", "Lost pselect6: " ^ eio
  | "expired" -> "run", "timeout", "Expired"
  | "first-killed" ->
      "run", "first-killed", "Lost the command's first process was killed by signal 9"
  | phase -> failwith ("process.sites: no fixture is written for the phase " ^ phase)

(* The first poll of R10 is the second of the runner: R7 makes one. *)
let first_poll = 2

(* Before each poll of R10 the command writes all that it can: the number of the rounds is then the
   same from one run to the next. A round that is not made leaves its rule unused. *)
let steady_polls =
  List.init 14 (fun n -> rule runner "pselect6" (first_poll + n) (Reader.Delay 20))

(* The first poll of R10 goes on once the helper ends: what the command wrote is in the pipes. *)
let hold_first_poll = rule runner "pselect6" first_poll (Reader.Hold "poll")
let release_at_helper_end = "release poll when " ^ helper ^ ":exit_group:1\n"

type conditions = { needed : Reader.rule list; others : Reader.rule list; control : string option }

let conditions phase =
  let none = { needed = []; others = []; control = None } in
  match phase with
  | "run" | "empty-input" -> { none with others = steady_polls }
  | "drain" ->
      { none with needed = [hold_first_poll; rule runner "pselect6" first_poll error_eio];
                  control = Some release_at_helper_end }
  | "first-killed" -> { none with needed = [rule first "mount" 1 Reader.Kill] }
  | _ -> none

(* What the command of "drain" writes. *)
let drained = ["stdout", "\x00\xff\rO"; "stderr", "\xfe\x00E\n"]

let operate arguments ~directory ~phase result =
  let operation, variant, _ = fixture phase in
  let { needed; others; control } = conditions phase in
  let t = returned arguments ~directory ~operation ~variant ~rules:needed ~others ?control result in
  if phase = "drain" then check_streams t drained;
  t

type baseline = { trace : t; sites : Sites.site list }

let baselines : (string, (baseline, exn) result) Hashtbl.t = Hashtbl.create 16

(* The calls of a role: for the runner, between the marks; for the command, up to its program. *)
let span_of trace place calls : Sites.span =
  if place = runner then
    let first, last = span trace in
    Between { first; last }
  else
    match List.find_opt (fun (call : Reader.call) -> call.name = "execve") calls with
    | Some call -> Between { first = 1; last = call.index }
    | None -> Whole

let baseline arguments table outside shared phase =
  once baselines phase (fun () ->
    let _, _, result = fixture phase in
    let directory = shared_directory shared phase in
    let trace = operate arguments ~directory ~phase result in
    let evidence = trace_of directory in
    let roles = Sites.roles table ~phase in
    List.iter (function
      | Reader.Process { place; _ }
        when String.starts_with ~prefix:(runner ^ ".") place
             && not (List.exists (fun (_, known) -> known = place) roles) ->
          fail ~expected:"the processes of the table alone"
            ~seen:("a process at " ^ place) ~evidence
      | _ -> ())
      trace.events;
    let sites =
      List.concat_map (fun (role, place) ->
        let calls = trace.calls place in
        match Sites.align table ~outside ~phase ~role ~span:(span_of trace place calls) ~calls with
        | Error { expected; seen } -> fail ~expected ~seen ~evidence
        | Ok sites ->
            Calls.check_paths trace ~phase ~role sites;
            sites)
        roles
    in
    Calls.check_openings trace;
    if trace.operation = "run" then Calls.check_pipes trace sites;
    if List.mem phase ["run"; "empty-input"] then
      check_streams trace ["stdout", String.make 131_072 'O'; "stderr", String.make 131_072 'E'];
    { trace; sites })

(* ---- a fault at a site ---- *)

let message = function
  | "EIO" -> eio
  | "EACCES" -> eacces
  | error -> failwith ("no message is written for " ^ error)

(* What the document gives for a failure of the call that the rule met. *)
let expected_result t ~phase ~(site : Sites.site) ~error call =
  let lost = "Lost " ^ Calls.diagnostic call (message error) in
  let helper_status n = Printf.sprintf "Lost the command's helper exited with status %d" n in
  match phase, site.role, site.step with
  | "open", _, _ -> "Open_error " ^ Calls.diagnostic call (message error)
  | "export", _, _ when error = "EACCES" ->
      (match Calls.path call with
       | Some path when below path t.environment ->
           (* The path inside the directory that is exported; the directory itself is ".". *)
           let tree = t.environment / "tree/" in
           let entry =
             if String.starts_with ~prefix:tree path then
               String.sub path (String.length tree) (String.length path - String.length tree)
             else "."
           in
           "Refused No_access " ^ entry
       | _ -> lost)
  | "drain", _, _ -> "Lost pselect6: " ^ eio  (* the first call that failed *)
  | "expired", "helper", "H8" -> "Expired"  (* which comes before what the helper says *)
  | _, "helper", "H8" -> helper_status 1
  | _, "first", "F10" -> helper_status 0
  | _, "command", ("K5" | "K6") -> "Refused Not_started " ^ message error
  | _ -> lost

(* R13: the end of a pipe whose close failed is closed again. *)
let check_closed_again t (call : Reader.call) =
  let number (call : Reader.call) =
    match argument call 0 with Descriptor (number, _) -> number | _ -> -1 in
  match
    List.find_opt (fun (next : Reader.call) -> next.index > call.index && next.name = "close")
      (runner_calls t)
  with
  | Some next when number next = number call -> ()
  | _ ->
      fail ~expected:(Printf.sprintf "descriptor %d closed a second time" (number call))
        ~seen:"another call" ~evidence:(trace_of t.directory)

let attempts = 5

(* Fail one site and judge the result. The rounds of R10 are as many as the baseline had but by an
   accident of the scheduler: a rule that met a call of another round, or none, shows nothing about
   this site, and the fault is tried again. That run is judged all the same, by what was met. *)
let fault arguments baseline ~directory ~phase ~error (site : Sites.site) =
  let wanted = Calls.position baseline.trace site.place (Calls.call_at baseline.trace site) in
  let operation, variant, unharmed = fixture phase in
  let { needed; others; control } = conditions phase in
  let injected = Sites.rule site (Reader.Error error) At_entry in
  let rec attempt n seen =
    if n > attempts then
      fail ~expected:(Sites.name site ^ " met: " ^ wanted) ~seen:(shown (List.rev seen))
        ~evidence:directory;
    let directory = directory / string_of_int n in
    Unix.mkdir directory 0o700;
    let t =
      drive arguments ~directory ~operation ~variant ?control ()
        ~rules:(others @ needed @ [injected]) in
    let met = applied t injected in
    check_applied t needed;
    check_result t
      (match met with
       | None -> unharmed
       | Some call -> expected_result t ~phase ~site ~error call);
    check_no_process t;
    if phase = "drain" then check_streams t drained;
    (match met with
     | Some call when site.step = "R13" -> check_closed_again t call
     | _ -> ());
    discard t;
    let position =
      match met with None -> "never met" | Some call -> Calls.position t site.place call in
    if position <> wanted then attempt (n + 1) (position :: seen)
  in
  attempt 1 []

let cases_of_phase arguments table outside phase =
  let run_case case error ~shared directory =
    let baseline = baseline arguments table outside shared phase in
    match case with
    | Sites.Baseline -> ()
    | case ->
        match Sites.sites_of table case baseline.sites with
        | [] -> fail ~expected:"a call that the baseline shows" ~seen:"none"
                  ~evidence:(trace_of baseline.trace.directory)
        | sites ->
            List.iteri (fun n site ->
              let directory = directory / string_of_int (n + 1) in
              Unix.mkdir directory 0o700;
              fault arguments baseline ~directory ~phase ~error site)
              sites
  in
  List.concat_map (fun (case, name) ->
    let one error : Suite.case =
      { name = name ^ ": " ^ error; run = run_case case error } in
    match case with
    | Sites.Baseline -> [{ Suite.name; run = run_case case "" }]
    | _ when phase = "export" -> [one "EIO"; one "EACCES"]
    | _ -> [one "EIO"])
    (Sites.cases table ~phase)

(* ---- the relocation ---- *)

let relocations : (string, (string list, exn) result) Hashtbl.t = Hashtbl.create 1

(* The test executable looks from inside: the toolchain, the workspace and the store are first
   visible, then hidden, and the bundled program runs in both. *)
let relocated arguments line ~shared _ =
  let printed =
    once relocations "relocation" (fun () ->
      let directory = shared_directory shared "relocation" in
      Unix.mkdir (directory / "work") 0o755;
      let create = create_in directory in
      let stdin = Unix.openfile "/dev/null" [O_RDONLY; O_CLOEXEC] 0 in
      let stdout = create "output" in
      let stderr = create "error" in
      let status =
        Fun.protect ~finally:(fun () -> List.iter Unix.close [stdin; stdout; stderr]) (fun () ->
          Host_reaper.run ~grace_ms:10_000
            { program = arguments.test;
              arguments =
                ["--relocate"; directory / "work"; arguments.probe; arguments.toolchains;
                 arguments.workspace; arguments.store];
              environment = []; directory; stdin; stdout; stderr; ignored = [] }
            (fun reaper -> Host_reaper.wait reaper
              ~until:(Host_clock.after (Host_clock.now ()) limit_ms)))
      in
      (match status with
       | Some { status = WEXITED 0; _ } -> ()
       | _ ->
           fail ~expected:"an exit with status 0" ~seen:(String.trim (read (directory / "error")))
             ~evidence:(directory / "error"));
      lines (read (directory / "output")))
  in
  if not (List.mem line printed) then
    fail ~expected:line ~seen:(shown printed) ~evidence:(shared / "relocation/output")

(* ---- the runner, the helper and the first process killed ---- *)

(* The processes of the driver, by their parents: each has one child, and the command of `run` the
   one that it detached. *)
type family = {
  members : Host_process.t list;
  supervisor_id : Host_process.identity;
  runner_id : Host_process.identity;
  chain : Host_process.identity list;  (* the holder first *)
}

let family reaper directory ~expected =
  let until = Host_clock.after (Host_clock.now ()) 5_000 in
  let root =
    match Host_reaper.traced reaper ~until with
    | Some root -> root
    | None -> fail ~expected:"a driver under the tracer" ~seen:"none" ~evidence:directory
  in
  let members = Host_process.descendants root in
  let rec chain identity =
    let of_it (one : Host_process.t) = one.parent = identity.Host_process.pid in
    match List.filter of_it members with
    | [] -> []
    | [only] -> only.identity :: chain only.identity
    | several ->
        fail ~expected:"one child of each process"
          ~seen:(shown (List.map Host_process.describe several))
          ~evidence:directory
  in
  let chain = chain root in
  if List.length chain <> expected || List.length members <> expected then
    fail ~expected:(Printf.sprintf "%d processes in one line" expected)
      ~seen:(shown (List.map Host_process.describe members)) ~evidence:directory;
  let record = record directory in
  let holder_id = List.nth chain 0 and supervisor_id = List.nth chain 1 in
  if (record.holder, record.supervisor, int_of_string record.start)
     <> (holder_id.pid, supervisor_id.pid, supervisor_id.start) then
    fail ~expected:"the holder and the supervisor of the record" ~seen:"others"
      ~evidence:(run_of directory / "supervision");
  { members; supervisor_id; runner_id = List.nth chain 2; chain }

let wait_for ~what ~evidence test =
  let until = Host_clock.after (Host_clock.now ()) 15_000 in
  match Host_clock.look ~every_ms:20 ~until (fun () -> if test () then Some () else None) with
  | Some _ -> ()
  | None -> fail ~expected:what ~seen:"nothing in 15 s" ~evidence

let has_line file line = Sys.file_exists file && List.mem line (lines (read file))

type victim = Runner | Helper | First

let kill arguments ~operation victim ~shared:_ directory =
  let run = run_of directory in
  let (variant, held), ready, expected =
    match operation with
    | "start" ->
        ("normal", Some "rename"), run / "work/backend/environments/1/incoming/staged/marker", 3
    | "export" -> ("normal", Some "symlinkat"), run / "work/exported/link", 3
    | _ -> ("hold", None), run / "out/environment-sample.stdout", 7
  in
  let rules =
    match held with
    | Some call -> [rule runner call 1 ~moment:At_exit (Reader.Hold "victim")]
    | None -> []
  in
  let lost =
    match victim with
    | Runner -> None
    | Helper -> Some "Lost the command's helper was killed by signal 9"
    | First -> Some "Lost the command's first process was killed by signal 9"
  in
  let killed = ref [] in
  let during reaper =
    (match held with
     | Some call ->
         let held line = String.starts_with ~prefix:("held victim " ^ runner ^ " ") line in
         wait_for ~what:("the runner held after its " ^ call) ~evidence:(trace_of directory)
           (fun () ->
           Sys.file_exists (trace_of directory)
             && List.exists held (lines (read (trace_of directory))));
         if not (Sys.file_exists ready) then fail ~expected:ready ~seen:"nothing" ~evidence:run
     | None -> wait_for ~what:"a command that is ready" ~evidence:ready
         (fun () -> has_line ready "ready"));
    let stdout = run / "stdout" in
    if List.exists (String.starts_with ~prefix:"result ") (lines (read stdout)) then
      fail ~expected:"an operation in progress" ~seen:"its result" ~evidence:stdout;
    let family = family reaper directory ~expected in
    killed := List.map (fun (one : Host_process.t) -> one.identity) family.members;
    let target = List.nth family.chain (match victim with Runner -> 2 | Helper -> 3 | First -> 4) in
    (match Host_process.signal target Sys.sigkill with
     | Sent -> ()
     | Ended | Another _ -> fail ~expected:"a process to kill" ~seen:"it had ended"
         ~evidence:directory);
    match lost with
    | None -> ()
    | Some lost ->
        wait_for ~what:("result " ^ lost) ~evidence:stdout
          (fun () -> has_line stdout ("result " ^ lost));
        (* The runner is alive and waits: nothing but the three processes of the supervision lives,
           and the runner has no child, not even one that ended and was not collected. *)
        let living = Host_process.descendants (List.hd family.chain) in
        let known = [family.supervisor_id; family.runner_id] in
        if List.sort compare (List.map (fun (one : Host_process.t) -> one.identity) living)
           <> List.sort compare known then
          fail ~expected:"the supervisor and the runner alone"
            ~seen:(shown (List.map Host_process.describe living))
            ~evidence:directory;
        let child (one : Host_process.t) = one.parent = family.runner_id.pid in
        (match List.filter child (Host_process.all ()) with
         | [] -> ()
         | left -> fail ~expected:"a runner without a child"
                     ~seen:(shown (List.map Host_process.describe left)) ~evidence:directory);
        write (run / "work/acknowledged") ""
  in
  let control = if held = None then None else Some "" in
  let t = drive arguments ~directory ~operation ~variant ~rules ?control ~during () in
  check_applied t rules;
  List.iter (fun identity ->
    match Host_process.find identity with
    | None -> ()
    | Some found ->
        fail ~expected:"every process of the run collected" ~seen:(Host_process.describe found)
          ~evidence:directory)
    !killed;
  match lost with
  | Some lost -> check_result t lost; check_no_process t
  | None ->
      let stdout = run / "stdout" in
      if List.exists (String.starts_with ~prefix:"result ") (lines (read stdout)) then
        fail ~expected:"no result of a runner that was killed" ~seen:"one" ~evidence:stdout;
      check_supervised t "supervised outcome: signaled 9";
      check_supervised t "supervised class: infrastructure-error"

(* ---- the faults of special cases ---- *)

let special : (string, (t, exn) result) Hashtbl.t = Hashtbl.create 8

(* The cases that look at one trace share it: the first of them makes it. *)
let special_run shared name make = once special name (fun () -> make (shared_directory shared name))

let next_call t (call : Reader.call) =
  List.find_opt (fun (next : Reader.call) -> next.index > call.index) (runner_calls t)

(* After a write to a stream file that failed, the name of its descriptor is looked up. *)
let check_name_looked_up t fault =
  let failed = Option.get (applied t fault) in
  match next_call t failed, argument failed 0 with
  | Some next, Descriptor (number, _)
    when next.name = "readlink"
         && text (argument next 0) = "/proc/self/fd/" ^ string_of_int number -> next
  | _ -> fail ~expected:"readlink of the descriptor that was written" ~seen:"another call"
           ~evidence:(trace_of t.directory)

(* "What a tracer sees", a directory at a path of more than 4,095 bytes: 17 names of 255 bytes.
   Down to the sixteenth, one openat2 each; for the last, one for each part, on both sides. *)
let check_deep t =
  Calls.check_openings t;
  let evidence = trace_of t.directory in
  let calls = runner_calls t in
  let opens = named "openat2" calls in
  let length call = String.length (text (argument call 1)) in
  let tree = t.environment / "tree" and into = t.run / "work/exported" in
  let bad expected (call : Reader.call option) =
    fail ~expected
      ~seen:(match call with
          | None -> "no more openat2"
          | Some call -> Printf.sprintf "openat2 of %d bytes, call %d" (length call) call.index)
      ~evidence
  in
  let take_path opens path =
    match opens with
    | call :: rest when Calls.path call = Some path -> rest
    | rest -> bad ("openat2 of " ^ path) (List.nth_opt rest 0)
  in
  let take_length opens expected =
    match opens with
    | call :: rest when length call = expected -> rest
    | rest -> bad (Printf.sprintf "openat2 of %d bytes" expected) (List.nth_opt rest 0)
  in
  let whole depth = 256 * depth - 1 in
  let opens = List.fold_left take_path opens [tree; tree; into] in
  let opens =
    List.init 16 (fun n -> [whole (n + 1); whole (n + 1)])
    |> List.concat |> List.fold_left take_length opens
  in
  let number = function Reader.Descriptor (number, _) -> number | _ -> -1 in
  let rec parts covered previous = function
    | (call : Reader.call) :: rest when covered < whole 17 && length call > 0
        && length call <= 4_095 ->
        (match previous with
         | None -> ()
         | Some (before : Reader.call) ->
             let given = match before.returned with Some (Opened (fd, _)) -> fd | _ -> -2 in
             if number (argument call 0) <> given then
               fail ~expected:(Printf.sprintf "the next part opened from descriptor %d" given)
                 ~seen:"another" ~evidence;
             if not (List.exists (fun (later : Reader.call) ->
                 later.index > call.index && number (argument later 0) = given)
                 (named "close" calls))
             then fail ~expected:"the directory that was passed closed" ~seen:"no close" ~evidence);
        parts (covered + 1 + length call) (Some call) rest
    | rest when covered = whole 17 -> rest
    | rest -> bad (Printf.sprintf "parts that cover %d bytes" (whole 17)) (List.nth_opt rest 0)
  in
  match parts (-1) None (parts (-1) None opens) with
  | [] -> ()
  | extra :: _ -> bad "no openat2 after the last directory" (Some extra)

(* The refusal of the root of the environment names the root, by ".". *)
let check_closed_root t =
  let denied (call : Reader.call) = call.returned = Some (Failed "EACCES") in
  match List.filter denied (runner_calls t) with
  | [call] when call.name = "openat2" && Calls.path call = Some t.environment
                && String.length (text (argument call 1)) = 1 -> ()
  | calls ->
      fail ~expected:("one call refused, openat2 of " ^ t.environment)
        ~seen:(shown (List.map (fun call -> Calls.diagnostic call eacces) calls))
          ~evidence:(trace_of t.directory)

(* "When nothing can be killed": the two kills, then a hundred rounds. *)
let cannot_end arguments ~variant ~trigger ~least_ms ~shared:_ directory =
  let signals = 102 and kills = 101 in
  let refused name count first_error =
    List.init count (fun n ->
      rule runner name (n + 1) (Reader.Error (if n = 0 then first_error else "EACCES")))
  in
  let rules = trigger @ refused "pidfd_send_signal" signals "EIO" @ refused "kill" kills "EACCES" in
  let t = drive arguments ~directory ~operation:"run" ~variant ~rules () in
  let evidence = trace_of directory in
  check_applied t rules;
  check_result t ("Lost the command could not be ended: pidfd_send_signal: " ^ eio);
  let ready = t.run / "out/environment-sample.stdout" in
  if read ready <> "ready\n" then fail ~expected:"ready" ~seen:(String.escaped (read ready))
    ~evidence:ready;
  let names = ["pidfd_send_signal"; "kill"; "wait4"; "clock_nanosleep"] in
  let calls = runner_calls t in
  let ending = List.filter (fun (call : Reader.call) -> List.mem call.name names) calls in
  let expected =
    ["pidfd_send_signal"; "pidfd_send_signal"; "kill"]
    @ List.concat (List.init 100 (fun _ -> names)) in
  if List.map (fun (call : Reader.call) -> call.name) ending <> expected then
    fail ~expected:"a hundred whole rounds"
      ~seen:(Printf.sprintf "%d calls" (List.length ending)) ~evidence;
  List.iter (fun (call : Reader.call) ->
    if call.name = "wait4" && argument call 2 <> Number 1L then
      fail ~expected:"wait4 with WNOHANG" ~seen:"another option" ~evidence)
    ending;
  (* A hundred sleeps of 10 ms: the trace does not have the length of one. *)
  if t.elapsed_ms < least_ms || t.elapsed_ms > least_ms + 8_000 then
    fail ~expected:(Printf.sprintf "%d ms to %d ms" least_ms (least_ms + 8_000))
      ~seen:(Printf.sprintf "%d ms" t.elapsed_ms) ~evidence;
  let start = (List.hd ending).index in
  let polls =
    List.filter (fun (call : Reader.call) -> call.index < start) (named "pselect6" calls) in
  let stopped : Reader.returned = if trigger = [] then Value 0L else Failed "EIO" in
  if (List.hd (List.rev polls)).returned <> Some stopped then
    fail ~expected:"the kills after the end of the wait that the case makes"
      ~seen:"another" ~evidence;
  let alive = ended_at_result t in
  if alive <> [helper; first; first ^ ".1"] then
    fail ~expected:"the helper, the first process and the command alive at the return"
      ~seen:(shown alive) ~evidence

(* The one unshare of the helper fails, and no other. *)
let helper_unshare arguments ~shared:_ directory =
  let fault = rule helper "unshare" 1 error_eio in
  let t =
    returned arguments ~directory ~operation:"run" ~variant:"normal"
      ~rules:[fault] ("Lost unshare: " ^ eio) in
  let places =
    List.filter_map (function
      | Reader.Enter { place; name = "unshare"; _ } -> Some place
      | _ -> None) t.events in
  let failed place =
    List.exists (fun (call : Reader.call) ->
      match call.returned with Some (Failed _) -> true | _ -> false)
      (named "unshare" (t.calls place)) in
  if List.filter failed places <> [helper] then
    fail ~expected:("one unshare that fails, at " ^ helper)
      ~seen:(shown (List.filter failed places))
      ~evidence:(trace_of directory)

(* ---- a work that crosses `until` ---- *)

let past_ms = 2_500  (* the driver gives the operation 1.5 s *)

(* The call returns, and gave something, and its process then waits until `until` is past. *)
let past_until arguments ~operation ~variant ?(others = []) ?control name rank directory =
  let delay = rule runner name rank ~moment:At_exit (Reader.Delay past_ms) in
  let t =
    returned arguments ~directory ~operation ~variant ?control
      ~rules:(others @ [delay]) "Expired" in
  (match applied t delay with
   | Some { returned = Some (Value count); _ } when count >= 0L && (name <> "pselect6"
       || count > 0L) -> ()
   | _ -> fail ~expected:("a " ^ name ^ " that succeeds before the wait") ~seen:"another end"
       ~evidence:(trace_of directory));
  (* Nothing was left to kill: what expired is the collection, not the command. *)
  List.iter (fun (call : Reader.call) ->
    if call.name = "pidfd_send_signal" && call.returned <> Some (Failed "ESRCH") then
      fail ~expected:"no process left to kill" ~seen:"a signal that was sent"
        ~evidence:(trace_of directory))
    (runner_calls t);
  t

(* The rank of the [nth] call of a name in an operation, from a run of the same fixture without a
   rule. *)
let past_until_after_look arguments ~operation name ~shared:_ directory =
  let look = directory / "look" and late = directory / "late" in
  Unix.mkdir look 0o700;
  Unix.mkdir late 0o700;
  let t = returned arguments ~directory:look ~operation ~variant:"late" "Ok" in
  ignore (past_until arguments ~operation ~variant:"late" name (rank t name 1) late)

(* ---- modes ---- *)

let check_mode path expected =
  let seen = (Unix.stat path).st_perm in
  if seen <> expected then
    fail ~expected:(Printf.sprintf "mode %o" expected) ~seen:(Printf.sprintf "%o" seen)
      ~evidence:path

(* ---- what start and export refuse ---- *)

(* The driver does not say which refusal it was given: "other" is any but two. The trace and the
   files say what was refused. *)
let refused = "Refused other"

(* "A staged directory whose path is a file … that step 2 made … is `Refused (Exists PATH)`. The
   environment of this start is abandoned, and nothing else changes." *)
let refuses_existing_path arguments ~shared:_ directory =
  let t = returned arguments ~directory ~operation:"start" ~variant:"exists" refused in
  let evidence = trace_of directory in
  (match List.rev (named "newfstatat" (runner_calls t)), named "rename" (runner_calls t) with
   | last :: _, [] when Calls.path last = Some (t.environment / "file") -> ()
   | _ -> fail ~expected:"the path looked at, and no rename" ~seen:"other calls" ~evidence);
  let work = t.run / "work" in
  List.iter (fun (path, bytes) ->
    let seen = if Sys.file_exists path then read path else "no file" in
    if seen <> bytes then
      fail ~expected:(String.escaped bytes) ~seen:(String.escaped seen) ~evidence:path)
    [work / "staged/marker", "staged\n"; t.environment / "file", "file bytes\n";
     work / "matrix-contents/file", "file bytes\n";
     work / "matrix-contents/sub/item", "nested bytes\n"]

(* "An entry that is none of the three": `Refused (Not_copied ENTRY)`. The pipe is looked at and
   never opened, which could wait for ever, and nothing takes its place in the copy. *)
let refuses_pipe arguments ~shared:_ directory =
  let t = returned arguments ~directory ~operation:"export" ~variant:"fifo" refused in
  let evidence = trace_of directory in
  let pipe = t.environment / "tree/pipe" in
  let on_pipe = List.filter (fun call -> Calls.path call = Some pipe) (runner_calls t) in
  let last_look = List.nth_opt (List.rev (named "newfstatat" (runner_calls t))) 0 in
  (match on_pipe with
   | [{ name = "newfstatat"; _ } as call] when last_look = Some call -> ()
   | calls ->
       fail ~expected:"one newfstatat of the pipe, the last entry looked at"
         ~seen:(shown (List.map (fun (call : Reader.call) -> call.name) calls)) ~evidence);
  let copy = t.run / "work/exported" in
  match List.sort compare (Suite.entries copy) with
  | ["file"; "link"] -> ()
  | names -> fail ~expected:"the entries before the pipe" ~seen:(shown names) ~evidence:copy

(* ---- the cases ---- *)

let cases arguments table outside =
  let baseline = baseline arguments table outside in
  let case name run : Suite.case = { name; run } in
  let run_rank shared step role call =
    let baseline = baseline shared "run" in
    match
      List.find_opt (fun (site : Sites.site) ->
        (site.step, site.role, site.call) = (step, role, call)) baseline.sites
    with
    | Some site -> site.rank
    | None -> fail ~expected:(step ^ " " ^ call) ~seen:"none"
        ~evidence:(trace_of baseline.trace.directory)
  in
  (* A run of the driver under rules made from the baseline of "run". *)
  let faulted ?(operation = "run") variant rules result ~shared directory =
    ignore (returned arguments ~directory ~operation ~variant ~rules:(rules shared) result)
  in
  let first_record shared = run_rank shared "H6" "helper" "write" in
  let stream_write shared =
    rule runner "write" (run_rank shared "R10" "runner" "write") error_eio in
  let readlink shared n error =
    rule runner "readlink" (rank (baseline shared "run").trace "readlink" n) error in
  let stream_path directory = run_of directory / "out/environment-sample.stdout" in
  let stream_faults ~named rules directory =
      returned arguments ~directory ~operation:"run" ~variant:"normal" ~rules ~others:steady_polls
        ("Lost write" ^ (if named then " " ^ stream_path directory else "") ^ ": " ^ eio)
  in
  let with_name shared =
    special_run shared "stream-write-names-file" (fun directory ->
      stream_faults ~named:true [stream_write shared] directory) in
  let without_name shared =
    special_run shared "stream-write-without-file-name" (fun directory ->
      stream_faults ~named:false [stream_write shared; readlink shared 1 error_eio] directory) in
  let deep shared =
    special_run shared "calls-deep-export" (fun directory ->
      let t = returned arguments ~directory ~operation:"export" ~variant:"deep" "Ok" in
      discard t;
      t) in
  let closed_root shared =
    special_run shared "export-unsearchable-root" (fun directory ->
      returned arguments ~directory ~operation:"export"
        ~variant:"closed-root" "Refused No_access .") in
  let command_place = first ^ ".1" in
  [ case "process.relocatable-with-hidden-toolchain"
      (relocated arguments "PASS process.relocatable-with-hidden-toolchain");
    case "process.relocatable-visibility-control"
      (relocated arguments "PASS process.relocatable-visibility-control") ]
  @ List.map (fun operation ->
      case ("trace-" ^ operation) (fun ~shared:_ directory ->
        ignore (returned arguments ~directory ~operation ~variant:"normal" "Ok")))
      ["open"; "start"; "run"; "read"; "export"]
  @ [ case "refused-exec"
        (faulted "missing" (fun _ -> []) "Refused Not_started No such file or directory");
      case "kill-start-runner" (kill arguments ~operation:"start" Runner);
      case "kill-run-helper" (kill arguments ~operation:"run" Helper);
      case "kill-run-first" (kill arguments ~operation:"run" First);
      case "kill-run-runner" (kill arguments ~operation:"run" Runner);
      case "kill-export-runner" (kill arguments ~operation:"export" Runner) ]
  @ List.concat_map (cases_of_phase arguments table outside) (Sites.phases table)
  @ [ case "helper-killed-before-report"
        (faulted "normal" (fun shared -> [rule helper "write" (first_record shared) Reader.Kill])
           "Lost the command's helper was killed by signal 9");
      case "helper-exits-before-report"
        (faulted "normal" (fun shared ->
          [rule helper "write" (first_record shared) (Reader.Exit_with 37)])
           "Lost the command's helper exited with status 37");
      case "helper-cannot-report-failure"
        (faulted "normal" (fun shared ->
             let rank = first_record shared in
             [rule helper "write" rank error_eio; rule helper "write" (rank + 1) error_eio])
           "Lost the command's helper exited with status 1");
      case "command-reports-failed-not-started"
        (faulted "missing"
          (fun _ -> [rule command_place "write" 1 error_eio]) ("Lost write: " ^ eio));
      case "command-cannot-report-not-started"
        (faulted "missing-report" (fun _ ->
             [rule command_place "execve" 1 error_eio; rule command_place "write" 1 error_eio;
              rule command_place "write" 2 error_eio])
           "Ok");
      case "stream-write-names-file" (fun ~shared _ -> ignore (with_name shared));
      case "stream-write-without-file-name" (fun ~shared _ -> ignore (without_name shared));
      case "compare-stream-write-name" (fun ~shared _ ->
        ignore (check_name_looked_up (with_name shared) (stream_write shared)));
      case "compare-stream-write-no-name" (fun ~shared _ ->
        ignore (check_name_looked_up (without_name shared) (stream_write shared)));
      case "retry-interrupted-stream-name" (fun ~shared directory ->
        let write = stream_write shared in
        let t =
          stream_faults ~named:true [write; readlink shared 1 (Reader.Error "EINTR")] directory in
        let lookup = check_name_looked_up t write in
        match next_call t lookup with
        | Some ({ returned = Some (Value length); _ } as again)
          when lookup.returned = Some (Failed "EINTR") && again.name = "readlink"
               && argument again 0 = argument lookup 0 && length > 0L -> ()
        | _ -> fail ~expected:"the readlink that was interrupted made again" ~seen:"another call"
                 ~evidence:(trace_of directory));
      case "calls-deep-export" (fun ~shared _ -> ignore (deep shared));
      case "compare-deep-export" (fun ~shared _ -> check_deep (deep shared));
      case "export-unsearchable-root" (fun ~shared _ -> ignore (closed_root shared));
      case "compare-unsearchable-root" (fun ~shared _ -> check_closed_root (closed_root shared));
      case "retry-close-before-go" (fun ~shared directory ->
        let close = rule runner "close" (run_rank shared "R9" "runner" "close") error_eio in
        let t =
          returned arguments ~directory ~operation:"run" ~variant:"normal"
            ~rules:[rule runner "pidfd_open" (run_rank shared "R8" "runner" "pidfd_open") error_eio;
                    close]
            ("Lost pidfd_open: " ^ eio) in
        check_closed_again t (Option.get (applied t close)));
      case "fallback-kill-helper" (fun ~shared:_ directory ->
        let t =
          returned arguments ~directory ~operation:"run" ~variant:"timeout"
            ~rules:[rule runner "pidfd_send_signal" 1 error_eio;
              rule runner "pidfd_send_signal" 2 error_eio]
            ("Lost pidfd_send_signal: " ^ eio) in
        (* The number is that of the runner's namespace, by which R6 opened the helper. *)
        let calls name = named name (runner_calls t) in
        match calls "kill", calls "pidfd_open" with
        | [{ arguments = [pid; Number 9L]; _ }], opened :: _ when pid = argument opened 0 -> ()
        | _ -> fail ~expected:"one kill, of the helper by signal 9" ~seen:"none, or another"
            ~evidence:(trace_of directory));
      case "cannot-end-after-fault" (fun ~shared directory ->
        cannot_end arguments ~variant:"unkillable" ~least_ms:1_000 ~shared directory
          ~trigger:[rule runner "pselect6" (first_poll + 1) error_eio]);
      case "cannot-end-after-until" (fun ~shared directory ->
        cannot_end arguments ~variant:"unkillable-timeout" ~trigger:[]
          ~least_ms:2_500 ~shared directory);
      case "tracer-helper-unshare" (helper_unshare arguments);
      case "start-work-past-until" 
        (past_until_after_look arguments ~operation:"start" "getdents64");
      case "read-work-past-until" (past_until_after_look arguments ~operation:"read" "pread64");
      case "export-work-past-until" 
        (past_until_after_look arguments ~operation:"export" "getdents64");
      case "run-work-past-until" (fun ~shared:_ directory ->
        (* The poll starts once the helper has had time to end: it shows every end at once. *)
        let t =
          past_until arguments ~operation:"run" ~variant:"late"
            ~others:[hold_first_poll; rule runner "pselect6" first_poll (Reader.Delay 300)]
            ~control:release_at_helper_end "pselect6" first_poll directory in
        check_streams t drained);
      case "run-not-started-past-until" (fun ~shared:_ directory ->
        ignore (past_until arguments ~operation:"run" ~variant:"late-missing" "wait4" 1 directory));
      case "reap-helper-after-two-failed-waits"
        (faulted "normal" (fun _ -> [rule runner "wait4" 1 error_eio;
          rule runner "wait4" 2 error_eio])
           ("Lost wait4: " ^ eio));
      case "reap-helper-after-one-failed-wait"
        (faulted "normal" (fun _ -> [rule runner "wait4" 1 error_eio]) ("Lost wait4: " ^ eio));
      case "start-root-mode-under-setgid" (fun ~shared:_ directory ->
        let t = returned arguments ~directory ~operation:"start" ~variant:"setgid" "Ok" in
        check_mode t.backend 0o2755;
        List.iter (fun path -> check_mode path 0o755)
          [t.backend / "environments"; t.environment; t.environment / "sub"]);
      case "export-mode-under-setgid" (fun ~shared:_ directory ->
        let t = returned arguments ~directory ~operation:"export" ~variant:"setgid" "Ok" in
        let parent = t.run / "work/setgid" in
        check_mode parent 0o2755;
        List.iter (fun path -> check_mode path 0o755)
          [parent / "exported"; parent / "exported/sub"]);
      case "open-empty-file-mode" (fun ~shared _ ->
        check_mode ((baseline shared "open").trace.backend / "empty") 0o444);
      case "start-root-mode" (fun ~shared _ ->
        check_mode (baseline shared "start").trace.environment 0o755);
      case "export-destination-mode" (fun ~shared _ ->
        check_mode ((baseline shared "export").trace.run / "work/exported") 0o755);
      case "start-number-after-expiry" (fun ~shared:_ directory ->
        let t = returned arguments ~directory ~operation:"start" ~variant:"after-expired" "Ok" in
        let environments = t.backend / "environments" in
        match Suite.entries environments with
        | ["2"] -> ()
        | names -> fail ~expected:"the environment 2 alone" ~seen:(shown names)
            ~evidence:environments);
      case "start-refuses-existing-path" (refuses_existing_path arguments);
      case "export-refuses-pipe" (refuses_pipe arguments) ]

let suite : Suite.t =
  { name = "isolation";
    arguments =
      ["TRACER"; "TABLES"; "ISOLATION-TEST"; "RELOCATABLE-PROBE"; "TOOLCHAINS"; "WORKSPACE";
        "STORE"];
    cases = (function
      | [tracer; tables; test; probe; toolchains; workspace; store] ->
          let table = Sites.read ~tables ~name:"process" and outside = Sites.read_outside ~tables in
          let arguments = { tracer; test; probe; toolchains; workspace; store } in
          List.iter (fun phase -> ignore (fixture phase)) (Sites.phases table);
          cases arguments table outside
      | _ -> invalid_arg "isolation: arguments") }
