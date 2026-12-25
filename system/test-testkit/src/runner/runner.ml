(* The suite `runner` (docs/checks.md): the test program of `test-runner:runner`, started through
   its `drive` roles on fixtures that its `external-` modes prepare and judge. *)

open Runner_tools

let scenario = "test-runner:checks"
let unit_path = "in/modules/test/checks.sexp"

(* A mode of the driver that prepares or judges a run directory: it succeeds or it fails. *)
let drive ~driver directory ~label arguments =
  let stdout = directory / (label ^ ".stdout") and stderr = directory / (label ^ ".stderr") in
  let ended =
    run ~program:driver ~arguments ~directory ~stdout ~stderr ~timeout_ms:20_000
  in
  status ~evidence:stderr (WEXITED 0) ended

let prepare ~driver directory kind name =
  let root = directory / name in
  drive ~driver directory ~label:("prepare-" ^ name) [ "external-prepare"; kind; root ];
  root

(* A traced run of a role of the driver in ROOT/work, its streams in ROOT. *)
let traced_role ~tracer ~driver ~calls ~rules ~role root =
  let trace = root / "trace" in
  let ended, events =
    traced ~tracer ~trace ~calls ~bytes:512 ~rules ~program:driver ~arguments:[ role ]
      ~directory:(root / "work") ~stdout:(root / "stdout") ~stderr:(root / "stderr")
      ~timeout_ms:15_000
  in
  ended, events, trace

(* The bytes recorded of a write and the path of its descriptor. *)
let written (call : Reader.call) =
  match call.arguments with
  | Descriptor (_, Some path) :: Buffer (bytes, _) :: _ -> Some (path, bytes)
  | _ -> None

let writes_to call suffix fragment =
  match written call with
  | Some (path, bytes) -> String.ends_with ~suffix path && contains bytes fragment
  | None -> false

(* The occurrence of the one call of the baseline that [wanted] accepts. *)
let unique ~evidence what events call wanted =
  match List.filter (fun (_, c) -> wanted c) (occurrences events call) with
  | [ occurrence, _ ] -> occurrence
  | found ->
    Suite.fail ~expected:("one " ^ what)
      ~seen:(Printf.sprintf "%d of them" (List.length found)) ~evidence

(* The file access and publication check: the driver's `trace-child` role, which writes a marker
   and then runs the runner, under the tracer. *)

let marker = "runner trace starts here\n"

let traced_calls =
  [ "open"; "openat"; "openat2"; "creat"; "mkdir"; "mkdirat"; "unlink"; "unlinkat"; "rename";
    "renameat"; "renameat2"; "read"; "pread64"; "readv"; "write"; "pwrite64"; "writev" ]

let o_wronly = 0o1
and o_rdwr = 0o2
and o_creat = 0o100
and o_trunc = 0o1000
and o_append = 0o2000

(* The flags of an open, where the trace has them. *)
let flags (call : Reader.call) =
  match call.name, call.arguments with
  | "open", _ :: Number flags :: _ | "openat", _ :: _ :: Number flags :: _ ->
    Some (Int64.to_int flags)
  | "openat2", _ :: _ :: Open_how how :: _ -> Some (Int64.to_int how.flags)
  | "creat", _ -> Some o_creat
  | _ -> None

let line (call : Reader.call) =
  let argument = function
    | Reader.Number number -> Int64.to_string number
    | Descriptor (number, path) -> Printf.sprintf "%d<%s>" number (Option.value ~default:"" path)
    | Text text -> Printf.sprintf "%S" text
    | Buffer (bytes, length) -> Printf.sprintf "%S/%d" bytes length
    | Open_how { flags; mode; resolve } -> Printf.sprintf "%Ld/%Ld/%Ld" flags mode resolve
    | Undecoded -> "-"
  in
  Printf.sprintf "%s(%s)" call.name (String.concat ", " (List.map argument call.arguments))

let check_accesses ~evidence root calls =
  let work = root / "work" in
  let below directory path =
    path = root / directory || String.starts_with ~prefix:(root / directory ^ "/") path
  in
  let may_write path = below "work" path || below "out" path in
  let may_read path =
    may_write path
    || List.mem path
         (List.map (( / ) root)
            [ "in"; "in/declaration.sexp"; "in/host-paths"; "in/modules"; "in/modules/test";
              unit_path ])
  in
  let refuse what call =
    Suite.fail ~expected:("no " ^ what) ~seen:(line call) ~evidence
  in
  List.iter (fun (call : Reader.call) ->
    match call.name with
    | "open" | "openat" | "openat2" | "creat" ->
      (* Without its flags an open is judged as one that writes. *)
      let writing =
        match flags call with
        | Some flags -> flags land (o_wronly lor o_rdwr lor o_creat lor o_trunc) <> 0
        | None -> true
      in
      let allowed path =
        if writing then may_write path && path <> root / "out/statement" else may_read path
      in
      (match named_paths ~cwd:work call with
       | [ path ] when allowed path -> ()
       | _ -> refuse "out-of-run open" call);
      (match call.returned with
       | Some (Opened (_, Some path)) -> if not (allowed path) then refuse "out-of-run open" call
       | Some (Failed _) -> ()
       | _ -> refuse "successful open of an unknown target" call)
    | "write" | "writev" | "pwrite64" ->
      (match descriptor_path call with
       | Some path when may_write path && path <> root / "out/statement" -> ()
       | _ -> refuse "out-of-run write" call)
    | "read" | "readv" | "pread64" ->
      (match descriptor_path call with
       | Some path when may_read path -> ()
       | _ -> refuse "out-of-run read" call)
    | _ ->
      (match named_paths ~cwd:work call with
       | _ :: _ as paths when List.for_all may_write paths -> ()
       | _ -> refuse "out-of-run path mutation" call))
    calls

let check_streams ~evidence root calls =
  List.iter (fun stream ->
    let path = root / "out" / stream in
    let opens =
      List.filter (fun (call : Reader.call) ->
        List.mem call.name [ "open"; "openat"; "openat2"; "creat" ]
        && named_paths ~cwd:(root / "work") call = [ path ])
        calls
    in
    match opens with
    | [ call ] ->
      let wanted = o_rdwr lor o_append in
      check ~evidence ("an open of " ^ stream ^ " to read and append")
        (Option.fold ~none:false ~some:(fun flags -> flags land wanted = wanted) (flags call))
        (line call)
    | _ ->
      Suite.fail ~expected:("one open of " ^ stream)
        ~seen:(string_of_int (List.length opens) ^ " of them") ~evidence)
    [ "environment-box.stderr"; "environment-box.stdout"; "environment-unused.stderr";
      "environment-unused.stdout" ]

let check_publication ~evidence root calls =
  let publishes (call : Reader.call) =
    List.mem call.name [ "rename"; "renameat"; "renameat2" ]
    && named_paths ~cwd:(root / "work") call = [ root / "out/.statement"; root / "out/statement" ]
  in
  let rec after_end = function
    | (call : Reader.call) :: rest
      when List.mem call.name [ "write"; "writev" ]
           && writes_to call (root / "out/report") " end pass\n" -> Some rest
    | _ :: rest -> after_end rest
    | [] -> None
  in
  (match after_end calls with
   | None -> Suite.fail ~expected:"a final write of the report" ~seen:"none" ~evidence
   | Some rest ->
     check ~evidence "a rename of the statement after the report's end"
       (List.exists publishes rest) "none");
  let renames = List.length (List.filter publishes calls) in
  check ~evidence "one rename of the statement" (renames = 1) (string_of_int renames)

let check_passed root =
  let evidence = root / "out/statement" in
  (match Format_statement.read (read evidence) with
   | Ok { class_ = Pass; reason = None } -> ()
   | _ -> Suite.fail ~expected:"a pass statement" ~seen:(read evidence) ~evidence);
  let evidence = root / "out/report" in
  match Format_report.read (read evidence) with
  | Ok { events; finished = true } ->
    let expected =
      [ Format_report.Start_run
          { scenario; namespace = "test.checks"; test = "witness"; backend = "fake" };
        Called; Returned; End Pass ]
    in
    check ~evidence "a report of a pass with no operation"
      (List.map (fun (event : Format_report.event) -> event.body) events = expected)
      (read evidence)
  | _ -> Suite.fail ~expected:"a finished report" ~seen:(read evidence) ~evidence

(* The prepared program of a kind `reply` starts an environment, which reads the contents of it.
   The check is of a test that asks for nothing, under a soft deadline that a tracer does not
   reach. *)
let publication_trace ~tracer ~driver ~shared:_ directory =
  let root = prepare ~driver directory "reply" "run" in
  write (root / unit_path)
    "(ns test.checks {:sexp-lang/core false})\n(def ^:test witness (fn* witness [] :ignored))\n";
  let declaration = read (root / "in/declaration.sexp") in
  let soft = ":soft-deadline-ms 1500" in
  let at =
    let rec find i =
      if i + String.length soft > String.length declaration then
        Suite.fail ~expected:soft ~seen:declaration ~evidence:(root / "in/declaration.sexp")
      else if String.sub declaration i (String.length soft) = soft then i
      else find (i + 1)
    in
    find 0
  in
  let tail = at + String.length soft in
  write (root / "in/declaration.sexp")
    (String.sub declaration 0 at ^ ":soft-deadline-ms 15000"
     ^ String.sub declaration tail (String.length declaration - tail));
  let ended, events, trace =
    traced_role ~tracer ~driver ~calls:traced_calls ~rules:[] ~role:"trace-child" root
  in
  status ~evidence:(root / "stderr") (WEXITED 0) ended;
  text ~evidence:(root / "stderr") marker (read (root / "stderr"));
  let is_marker (call : Reader.call) =
    call.name = "write"
    && (match call.arguments with
        | Descriptor (2, _) :: Buffer (bytes, _) :: _ -> bytes = marker
        | _ -> false)
    && call.returned = Some (Value (Int64.of_int (String.length marker)))
  in
  let rec after = function
    | call :: rest when is_marker call -> Some rest
    | _ :: rest -> after rest
    | [] -> None
  in
  let calls =
    match after (Reader.calls events "0") with
    | Some calls -> calls
    | None -> Suite.fail ~expected:"the marker of the runner" ~seen:"no such write" ~evidence:trace
  in
  check_accesses ~evidence:trace root calls;
  check_streams ~evidence:trace root calls;
  check_passed root;
  check_publication ~evidence:trace root calls

(* The kills. *)

let report_line root suffix =
  match read (root / "out/report") with
  | report -> List.exists (String.ends_with ~suffix) (String.split_on_char '\n' report)
  | exception Sys_error _ -> false

let ready kind root =
  match kind with
  | "run" ->
    (match read (root / "out/environment-box.stdout") with
     | "partial output" -> true
     | _ -> false
     | exception Sys_error _ -> false)
  | "sleep" -> report_line root " operation 1 sleep 86400000"
  | "hard" -> report_line root " operation 2 sleep 86400000"
  | "log" -> report_line root " log \"last log\""
  | "step-begin" -> report_line root " step-begin \"paused\""
  | "step-end" -> report_line root " step-end \"paused\" returned"
  | _ -> Sys.file_exists (root / "work/kill-ready")

let pause ms = Host_clock.sleep_until (Host_clock.after (Host_clock.now ()) ms)

let killed kind ~driver ~shared:_ directory =
  let root = prepare ~driver directory kind "run" in
  let stderr = root / "stderr" in
  command ~program:driver ~arguments:[ "kill-" ^ kind ] ~directory:(root / "work")
    ~stdout:(root / "stdout") ~stderr (fun command ->
      Host_reaper.run command ~grace_ms:2000 (fun reaper ->
        let alive what =
          if Host_reaper.wait reaper ~until:(Host_clock.now ()) <> None then
            Suite.fail ~expected:what ~seen:"the runner ended" ~evidence:stderr
        in
        (* Ten seconds to reach the event on a loaded host; the test process has a longer
           deadline and waits after the chosen event. *)
        let until = Host_clock.after (Host_clock.now ()) 10_000 in
        (match
           Host_clock.look ~every_ms:25 ~until (fun () ->
             if ready kind root then Some ()
             else (alive ("a runner that reaches " ^ kind); None))
         with
         | Some _ -> ()
         | None ->
           Suite.fail ~expected:("the runner to reach " ^ kind) ~seen:"not within 10 s"
             ~evidence:stderr);
        if kind = "load" then pause 250;
        (* The grace is 2 s: after the second sleep is seen, the runner is given all of it and
           750 ms more, and must still live. *)
        if kind = "hard" then (
          pause 2750;
          alive "a runner that does not end its own grace");
        (match Host_process.signal (Host_reaper.started reaper) Sys.sigkill with
         | Sent -> ()
         | Ended | Another _ ->
           Suite.fail ~expected:"a runner to kill" ~seen:"it had ended" ~evidence:stderr);
        status ~evidence:stderr (WSIGNALED Sys.sigkill)
          (wait ~evidence:stderr ~timeout_ms:5000 reaper)));
  drive ~driver directory ~label:"judge" [ "external-killed"; kind; root ]

(* The faults. A baseline that several cases share is made once, by whichever needs it first; one
   that failed leaves a directory without the file that says it was made, and fails the rest. *)

let shared_run shared name make =
  let directory = shared / name in
  let done_ = directory / "done" in
  if Sys.file_exists directory then
    check ~evidence:directory ("the baseline " ^ name) (Sys.file_exists done_)
      "it failed in an earlier case"
  else (
    Unix.mkdir directory 0o700;
    make directory;
    write done_ "")

(* The control run of the write failures: the trace of the writes of `write-fault`. *)
let write_control ~tracer ~driver shared =
  let name = "write-control" in
  shared_run shared name (fun directory ->
    let root = prepare ~driver directory "write-fault" "run" in
    let ended, _, _ =
      traced_role ~tracer ~driver ~calls:[ "write" ] ~rules:[] ~role:"write-fault" root
    in
    status ~evidence:(root / "stderr") (WEXITED 1) ended;
    check ~evidence:root "a second environment started"
      (Sys.file_exists (root / "work/backend-start-environment-2"))
      "no work/backend-start-environment-2";
    check ~evidence:(root / "out/statement") "a statement of the class timeout"
      (List.mem "class timeout" (String.split_on_char '\n' (read (root / "out/statement"))))
      (read (root / "out/statement")));
  shared / name / "run"

let control_case ~tracer ~driver ~shared _ = ignore (write_control ~tracer ~driver shared)

(* The calls that a rule was applied to are those of the site that the case names. *)
let landed ~evidence events expected =
  let found = applied events in
  check ~evidence
    (Printf.sprintf "%d injected calls, each at its file" (List.length expected))
    (List.length found = List.length expected
     && List.for_all2 (fun (suffix, result) (_, (call : Reader.call)) ->
          (match descriptor_path call with
           | Some path -> String.ends_with ~suffix path
           | None -> false)
          && call.returned = Some result)
          expected found)
    (String.concat "; " (List.map (fun (_, call) -> line call) found))

let enospc = Reader.Failed "ENOSPC"

let write_failure event ~tracer ~driver ~shared directory =
  let control = write_control ~tracer ~driver shared in
  let fragment =
    match event with
    | "step-begin" -> " step-begin "
    | "operation" -> " operation 1 start "
    | _ -> " soft-deadline"
  in
  let trace = control / "trace" in
  let occurrence =
    unique ~evidence:trace ("report write of " ^ event) (Reader.read trace) "write" (fun call ->
      writes_to call "/out/report" fragment)
  in
  let root = prepare ~driver directory "write-fault" "run" in
  let ended, events, trace =
    traced_role ~tracer ~driver ~calls:[ "write" ]
      ~rules:[ rule "write" occurrence (Error "ENOSPC") ] ~role:"write-fault" root
  in
  status ~evidence:(root / "stderr") (WEXITED 2) ended;
  landed ~evidence:trace events [ "/out/report", enospc ];
  drive ~driver directory ~label:"judge" [ "external-write-failure"; event; root ]

let stream_control ~tracer ~driver shared =
  let name = "stream-control" in
  shared_run shared name (fun directory ->
    let root = prepare ~driver directory "reply" "run" in
    let ended, _, _ =
      traced_role ~tracer ~driver ~calls:[ "write" ] ~rules:[] ~role:"child" root
    in
    status ~evidence:(root / "stderr") (WEXITED 0) ended;
    drive ~driver directory ~label:"judge" [ "external-stream-write"; "control"; root ]);
  shared / name / "run"

let stream_control_case ~tracer ~driver ~shared _ =
  ignore (stream_control ~tracer ~driver shared)

let stream_failure mode ~tracer ~driver ~shared directory =
  let trace = stream_control ~tracer ~driver shared / "trace" in
  let occurrence =
    unique ~evidence:trace "write to environment-box.stdout" (Reader.read trace) "write"
      (fun call -> writes_to call "/out/environment-box.stdout" "")
  in
  (* Both file writes fail in the second mode, which leaves standard error able to tell it. *)
  let occurrences, expected, files =
    match mode with
    | "stream-only" -> [ occurrence ], 1, [ "/out/environment-box.stdout", enospc ]
    | _ ->
      [ occurrence; occurrence + 1 ], 2,
      [ "/out/environment-box.stdout", enospc; "/out/report", enospc ]
  in
  let root = prepare ~driver directory "reply" "run" in
  let rules = List.map (fun n -> rule "write" n (Error "ENOSPC")) occurrences in
  let ended, events, trace =
    traced_role ~tracer ~driver ~calls:[ "write" ] ~rules ~role:"child" root
  in
  landed ~evidence:trace events files;
  status ~evidence:(root / "stderr") (WEXITED expected) ended;
  drive ~driver directory ~label:"judge" [ "external-stream-write"; mode; root ]

let opens = [ "open"; "openat"; "openat2" ]

let opened_source (call : Reader.call) =
  match call.returned with
  | Some (Opened (_, Some path)) ->
    String.ends_with ~suffix:"/modules/test/checks.sexp" path
  | _ -> false

let late_load ~tracer ~driver ~shared:_ directory =
  let prepared name = prepare ~driver directory "load-refusal" name in
  let load root rules =
    traced_role ~tracer ~driver ~calls:opens ~rules ~role:"blocked-alarm" root
  in
  let before = prepared "before" and after = prepared "after" in
  let ended, events, trace = load before [] in
  status ~evidence:(before / "stderr") (WEXITED 1) ended;
  drive ~driver directory ~label:"judge-before" [ "external-load-refusal"; "before"; before ];
  let site =
    List.concat_map (fun name ->
      List.filter_map (fun (n, call) -> if opened_source call then Some (name, n) else None)
        (occurrences events name))
      opens
  in
  let call, occurrence =
    match site with
    | [ site ] -> site
    | _ ->
      Suite.fail ~expected:"one open of the scenario namespace"
        ~seen:(string_of_int (List.length site) ^ " of them") ~evidence:trace
  in
  (* That open is delayed while SIGALRM is blocked. The load still finds the refusal of the
     syntax, and the runner must record the soft deadline that passed. *)
  let ended, events, trace = load after [ rule call occurrence (Delay 2000) ] in
  status ~evidence:(after / "stderr") (WEXITED 1) ended;
  (match applied events with
   | [ _, delayed ] when opened_source delayed -> ()
   | _ ->
     Suite.fail ~expected:"the delay at the open of the scenario source"
       ~seen:"it was applied elsewhere or not at all" ~evidence:trace);
  drive ~driver directory ~label:"judge-after" [ "external-load-refusal"; "after"; after ]

let lost_write call = writes_to call "/out/report" " lost "

let alarm_after_loss ~tracer ~driver ~shared:_ directory =
  let prepared name = prepare ~driver directory "reply" name in
  let lose root rules =
    traced_role ~tracer ~driver ~calls:[ "write" ] ~rules ~role:"lose-run" root
  in
  let before = prepared "before" and after = prepared "after" in
  let ended, events, trace = lose before [] in
  status ~evidence:(before / "stderr") (WEXITED 1) ended;
  drive ~driver directory ~label:"judge-before" [ "external-loss"; before ];
  let occurrence = unique ~evidence:trace "write of the lost event" events "write" lost_write in
  (* Held on the way out of that write, after it reached the file. Two seconds span the timer of
     1.5 s even when the loss was immediate. *)
  let ended, events, trace =
    lose after [ rule ~moment:At_exit "write" occurrence (Delay 2000) ]
  in
  status ~evidence:(after / "stderr") (WEXITED 1) ended;
  let calls = Reader.calls events "0" in
  let index wanted = function
    | Reader.Enter { place = "0"; index; _ } ->
      List.exists (fun (call : Reader.call) -> call.index = index && wanted call) calls
    | _ -> false
  in
  let delayed = function
    | Reader.Applied { place = "0"; index; _ } ->
      List.exists (fun (call : Reader.call) -> call.index = index && lost_write call) calls
    | _ -> false
  in
  let alarm = function
    | Reader.Signal { place = "0"; name = "SIGALRM" } -> true
    | _ -> false
  in
  let ending = index (fun call -> writes_to call "/out/report" " end infrastructure-error") in
  (* The first delayed lost write, then the alarm, then the end of the report. *)
  let rec ordered wanted events =
    match wanted, events with
    | [], _ -> true
    | _, [] -> false
    | first :: rest, event :: following ->
      ordered (if first event then rest else wanted) following
  in
  check ~evidence:trace "SIGALRM between the lost and end writes"
    (ordered [ delayed; alarm; ending ] events) "another order, or one of the three absent";
  drive ~driver directory ~label:"judge-after" [ "external-loss"; after ]

let cases ~tracer ~driver =
  let case name (run : tracer:string -> driver:string -> shared:string -> string -> unit) =
    { Suite.name; run = (fun ~shared directory ->
        run ~tracer ~driver ~shared (Unix.realpath directory)) }
  in
  let kill kind =
    case ("runner killed at " ^ kind) (fun ~tracer:_ ~driver ~shared directory ->
      killed kind ~driver ~shared directory)
  in
  [ case "runner file-access and publication trace" publication_trace ]
  @ List.map kill
      [ "load"; "start"; "run"; "read"; "read-bytes"; "export"; "stop"; "sleep"; "hard"; "log";
        "step-begin"; "step-end" ]
  @ [ case "report write control reaches cleanup" control_case ]
  @ List.map (fun event ->
      case ("runner exits at failed " ^ event ^ " write") (write_failure event))
      [ "step-begin"; "operation"; "soft-deadline" ]
  @ [ case "stream write control publishes a pass statement" stream_control_case;
      case "a failed stream write is reported as a lost environment"
        (stream_failure "stream-only");
      case "a failed stream write followed by a failed report write exits 2"
        (stream_failure "stream-and-report");
      case "a refusal after the soft deadline during loading still states infrastructure error"
        late_load;
      case "a delivered SIGALRM after lost cannot write a soft-deadline event" alarm_after_loss ]

let suite : Suite.t =
  { name = "runner";
    arguments = [ "TRACER"; "RUNNER-TEST" ];
    cases =
      (function
        | [ tracer; driver ] -> cases ~tracer ~driver
        | _ -> invalid_arg "runner takes two arguments") }
