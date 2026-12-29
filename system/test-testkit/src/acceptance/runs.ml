(* The cases that run scenarios (docs/checks.md, "acceptance"; test-cli/docs/verification.md,
   "Where each criterion is shown"). The line of the command is never what a case passes on: it
   is compared with what the harness saw of the processes, the files, the clock and the bytes
   that a run left. Each request is looked at by [Frame.request] besides. *)

open Frame

let ( / ) = Filename.concat
let corpus name = "corpus-systemtest:" ^ name
let system name = "build-systemtest:" ^ name

let fail_at evidence ~expected fmt =
  Printf.ksprintf (fun seen -> Suite.fail ~expected ~seen ~evidence) fmt

(* What a run left. *)

(* The lines of the report without their times and without the frames of an error, which follow
   the source of the language library. *)
let event_lines directory ~finished =
  let path = directory / "report" in
  if (report directory).finished <> finished then
    fail_at path ~expected:(if finished then "a finished report" else "an unfinished report")
      "the other";
  let bytes = read path in
  let whole = String.sub bytes 0 (String.rindex bytes '\n' + 1) in
  List.filter_map (fun line ->
    match Format_text.cut ' ' line with
    | Some (_, event) when not (String.starts_with ~prefix:"frame " event) -> Some event
    | _ -> None)
    (List.tl (lines whole))

let reported directory ~finished expected =
  same_lines "the events of the report" ~expected (event_lines directory ~finished)
    ~evidence:(directory / "report")

let started label namespace test = Printf.sprintf "start %S %S %S \"process\"" label namespace test

type ran = { start : int; argv : string; status : int; out : string; err : string }

(* The commands of an environment, in order, each with its own bytes of the two streams. Every
   byte of the two files is of one of them. *)
let commands directory environment =
  let path = directory / "report" in
  let stream name = read (directory / Printf.sprintf "environment-%s.%s" environment name) in
  let stdout = stream "stdout" and stderr = stream "stderr" in
  let wrong seen = Suite.fail ~evidence:path ~seen
      ~expected:("commands of " ^ environment ^ " that exit, one after the other") in
  let step (pending, out_end, err_end, found) (event : Format_report.event) =
    match event.body, pending with
    | Operation { ordinal; operation = Run { environment = name; start; argv } }, None
      when name = environment -> (Some (ordinal, start, argv), out_end, err_end, found)
    | Operation { operation = Run { environment = name; _ }; _ }, Some _ when name = environment ->
        wrong "two at once"
    | Done { ordinal; outcome }, Some (pending, start, argv) when ordinal = pending -> (
        match outcome with
        | Exited { status; streams = s }
          when s.stdout_offset = out_end && s.stderr_offset = err_end
               && out_end + s.stdout_length <= String.length stdout
               && err_end + s.stderr_length <= String.length stderr ->
            let out = String.sub stdout out_end s.stdout_length in
            let err = String.sub stderr err_end s.stderr_length in
            (None, out_end + s.stdout_length, err_end + s.stderr_length,
             { start; argv; status; out; err } :: found)
        | _ -> wrong (Printf.sprintf "operation %d ended otherwise" ordinal))
    | _ -> (pending, out_end, err_end, found)
  in
  match List.fold_left step (None, 0, 0, []) (report directory).events with
  | None, out_end, err_end, found
    when out_end = String.length stdout && err_end = String.length stderr -> List.rev found
  | _ -> wrong "a command that did not end, or bytes of none"

(* A string, and a vector of strings, as the language prints them. *)
let printed text =
  let out = Buffer.create (String.length text + 2) in
  Buffer.add_char out '"';
  String.iter (function
    | '"' -> Buffer.add_string out "\\\""
    | '\\' -> Buffer.add_string out "\\\\"
    | '\n' -> Buffer.add_string out "\\n"
    | '\t' -> Buffer.add_string out "\\t"
    | c -> Buffer.add_char out c) text;
  Buffer.add_char out '"';
  Buffer.contents out

let vector texts = "[" ^ String.concat " " (List.map printed texts) ^ "]"

(* A text of a report is cut at 4,096 bytes (test-runner/docs/formats.md); this one is ASCII. *)
let cut text = if String.length text <= 4096 then text else String.sub text 0 4093 ^ "\u{2026}"

let same_tree what expected seen =
  same_lines what ~expected:(tree expected) (tree seen) ~evidence:seen

let succeeded r expected =
  expect_status r 0;
  diagnostics r [];
  runs r expected

let built (r : result) =
  let requests line = String.starts_with ~prefix:"request " line in
  if not (Sys.file_exists r.trace && List.exists requests (lines (read r.trace))) then
    fail_at r.trace ~expected:"build actions" "none"

let executed (r : result) prefix =
  if not (List.exists (String.starts_with ~prefix:("executed " ^ prefix)) (lines r.finished.out))
  then fail_at r.finished.out_file ~expected:("executed " ^ prefix) "no such line"

let same_keys what (first : result) second =
  same_lines what ~expected:(keys first) (keys second) ~evidence:second.finished.out_file

let made = [Child "build"; Made_run_directory; Child "holder"; Executed_runner]

(* A pass, by its statement and its report too. *)
let passed r label test =
  let directory = directory_of_run r ~label ~test in
  statement directory ~class_:"pass" ~reason:None;
  (match List.rev (event_lines directory ~finished:true) with
   | "end pass" :: "returned" :: _ -> ()
   | _ -> fail_at (directory / "report") ~expected:"returned, then end pass" "another end");
  directory

(* The scenarios of build-systemtest. *)

let evaluation_command engine =
  vector
    ["/bin/sh"; "-c";
     Printf.sprintf
       "exec \"$PWD/%s/hlab-build\" evaluate --config \"$PWD/config\" --workspace \
        \"$PWD/workspace\" --emit \"$PWD/%s.bundle\"" engine engine]

(* The bundle that the engine of the host makes of the workspace of the scenario, assembled by the
   table of build-systemtest/README.md, "installed-evaluates". *)
let host_bundle c =
  let fixture = c.workspace / "system/build-systemtest/fixtures/evaluation" in
  let oracle = c.directory / "host-oracle" and bundle = c.directory / "host.bundle" in
  Host_workspace.copy ~source:(fixture / "workspace") ~destination:oracle;
  List.iter (fun project ->
    Sys.rename (oracle / project / "project.sexp") (oracle / project / "build.sexp"))
    ["foundation/sexp-lang"; "system/build-engine"; "system/sample"];
  let modules = "foundation/sexp-lang/modules" in
  Host_workspace.copy ~source:(c.workspace / modules) ~destination:(oracle / modules);
  let modules = "system/build-engine/modules" in
  Unix.mkdir (oracle / modules) 0o755;
  List.iter (fun name -> write (oracle / modules / name) (read (c.workspace / modules / name)))
    ["core.sexp"; "engine.sexp"; "files.sexp"];
  ignore (succeed c "host-evaluate" ~program:c.inputs.hlab_build ~stdin:"/dev/null"
            ["evaluate"; "--config"; fixture / "config"; "--workspace"; oracle; "--emit"; bundle]);
  bundle

let installed_evaluates c =
  let c = { c with traced = true } in
  let test = "installed-evaluates" in
  let label = system test in
  let cold = request c "cold" [label] in
  succeeded cold [Printf.sprintf "pass %s %s" label test];
  built cold;
  (* The run directory is made once planning is done, and the candidate installed there. *)
  steps c cold
    [Child "build"; Child "package"; Made_run_directory; Child "package"; Child "holder";
     Executed_runner];
  nothing_left c;
  let directory = passed cold label test in
  result_files directory
    ["stdout"; "stderr"; "statement"; "report"; "environment-host.stdout";
     "environment-host.stderr"];
  let path = directory / "report" in
  let bundle = host_bundle c in
  let bytes = read bundle in
  (match commands directory "host" with
   | [installed; as_built; export] as all ->
       List.iter (fun ran ->
         if ran.status <> 0 then fail_at path ~expected:"exit status 0" "%d" ran.status) all;
       same "the first command" ~expected:(evaluation_command "installed") installed.argv
         ~evidence:path;
       same "the second command" ~expected:(evaluation_command "built") as_built.argv
         ~evidence:path;
       let hex = match lines export.out with
         | [hex] -> hex
         | _ -> fail_at (directory / "environment-host.stdout") ~expected:"one line exported"
                  "%d bytes" (String.length export.out) in
       same "the last command"
         ~expected:(cut (vector ["/bin/sh"; "-c"; {|printf "%s\n" "$1"|}; "sh"; hex])) export.argv
         ~evidence:path;
       let exported = c.directory / "exported.bundle" in
       (match Format_text.of_hex hex with
        | Some bytes -> write exported bytes
        | None -> fail_at (directory / "environment-host.stdout") ~expected:"hexadecimal" "other");
       same_file ~expected:bytes exported;
       same "the digest of the bundle" ~expected:(digest c bundle) (digest c exported)
         ~evidence:exported
   | found -> fail_at path ~expected:"three commands" "%d" (List.length found));
  (* What the scenario read back as the bundle of the installed engine is of that size. *)
  let events = (report directory).events in
  let sizes =
    List.concat_map (fun (event : Format_report.event) ->
      match event.body with
      | Operation { ordinal; operation = Read_bytes { path = "installed.bundle"; _ } } ->
          List.filter_map (fun (event : Format_report.event) ->
            match event.body with
            | Done { ordinal = ended; outcome = Ok_bytes size } when ended = ordinal -> Some size
            | _ -> None) events
      | _ -> [])
      events in
  if sizes <> [String.length bytes] then
    fail_at path ~expected:(Printf.sprintf "installed.bundle read once, %d bytes"
                              (String.length bytes))
      "[%s]" (String.concat "; " (List.map string_of_int sizes));

  let hit = [Printf.sprintf "hit %s %s" label test] in
  let again c tag labels =
    let r = request c tag labels in
    succeeded r hit;
    same_keys "the key of the run" cold r;
    steps c r [Child "build"; Child "package"];
    nothing_left c;
    same_tree "the output of a hit" cold.output r.output;
    r in
  no_actions (again c "warm" [label; label]);
  let scratch = c.directory / "other-scratch" in
  Unix.mkdir scratch 0o700;
  built (again { c with scratch } "other-scratch" [label])

let ordered_steps c =
  let test = "ordered-steps" in
  let label = system test in
  let r = request c "first" [label] in
  succeeded r [Printf.sprintf "pass %s %s" label test];
  nothing_left c;
  (* The log of each body is between the events of its own step. *)
  reported (passed r label test) ~finished:true
    [ started label "build.ordered-steps" test; "called";
      {|step-begin "zeta"|}; {|log "inside zeta"|}; {|step-end "zeta" returned|};
      {|step-begin "alpha"|}; {|log "inside alpha"|}; {|step-end "alpha" returned|};
      "returned"; "end pass" ]

let fresh_environments c =
  let test = "fresh-environments" in
  let label = system test in
  let r = request c "first" [label] in
  succeeded r [Printf.sprintf "pass %s %s" label test];
  nothing_left c;
  let directory = passed r label test in
  result_files directory
    ["stdout"; "stderr"; "statement"; "report"; "environment-box.stdout"; "environment-box.stderr"];
  let evidence = directory / "report" in
  let events = List.map (fun (event : Format_report.event) -> event.body)
      (report directory).events in
  let numbers = List.filter_map (function
    | Format_report.Done { outcome = Started { start }; _ } -> Some (string_of_int start)
    | _ -> None) events in
  same_lines "the starts" ~expected:["1"; "2"; "3"] numbers ~evidence;
  (* How each look of a start at a path ended. *)
  let looks start path =
    List.concat_map (function
      | Format_report.Operation { ordinal; operation = Read_file found }
        when found.start = start && found.path = path ->
          List.filter_map (function
            | Format_report.Done { ordinal = ended; outcome } when ended = ordinal -> Some outcome
            | _ -> None) events
      | _ -> [])
      events in
  (match looks 2 "state/written.txt" with
   | [Failed { category = ":test/no-file"; _ }] -> ()
   | _ -> fail_at evidence ~expected:"start 2 to find no state/written.txt, once" "otherwise");
  (match looks 3 "received/written.txt" with
   | [Ok_bytes _] -> ()
   | _ -> fail_at evidence ~expected:"start 3 to read received/written.txt" "otherwise");
  let views =
    List.filter_map (fun ran ->
      if ran.status <> 0 || ran.err <> "" then
        fail_at evidence ~expected:"commands that succeed in silence" "%d, %S" ran.status ran.err;
      if ran.out = "" then None else Some (Printf.sprintf "start %d\n%s" ran.start ran.out))
      (commands directory "box") in
  same_lines "what each start saw" views ~evidence:(directory / "environment-box.stdout")
    ~expected:
      [ "start 1\nstate/written.txt: written in first\nstate/fixture.txt: changed fixture\n";
        "start 2\nstate/written.txt: absent\nstate/fixture.txt: original fixture\n";
        "start 1\nstate/second.txt: absent\n";
        "start 3\nreceived/written.txt: written in first\nreceived/fixture.txt: changed fixture\n";
        "start 1\nstate/fixture.txt: changed fixture\n" ]

(* The test file of the project is read as text, and nothing is evaluated: a scenario is declared by
   a line that starts with "(defscenario " and its name. Its form goes on to the next line that
   starts with "(". *)

type token = Word of string | Quoted of string | Mark of char

(* The tokens of a text of the language, without its comments; a string as it is written. *)
let tokens text =
  let length = String.length text in
  let delimiter = function
    | ' ' | '\t' | '\r' | '\n' | ',' | '(' | ')' | '[' | ']' | '{' | '}' | ';' | '"' -> true
    | _ -> false in
  let rec until stop i = if i >= length || stop text.[i] then i else until stop (i + 1) in
  let rec closing i =
    if i >= length then failwith "a string that does not end"
    else match text.[i] with '"' -> i | '\\' -> closing (i + 2) | _ -> closing (i + 1) in
  let rec go i =
    if i >= length then []
    else match text.[i] with
      | ' ' | '\t' | '\r' | '\n' | ',' -> go (i + 1)
      | ';' -> go (until (( = ) '\n') i)
      | '"' ->
          let stop = closing (i + 1) in
          Quoted (String.sub text (i + 1) (stop - i - 1)) :: go (stop + 1)
      | '(' | ')' | '[' | ']' | '{' | '}' as mark -> Mark mark :: go (i + 1)
      | _ ->
          let stop = until delimiter i in
          Word (String.sub text i (stop - i)) :: go stop in
  go 0

(* The strings of the vector `:tests` of a scenario, in their order. *)
let declared_tests path scenario =
  let unreadable seen =
    Suite.fail ~evidence:path ~seen
      ~expected:(Printf.sprintf "the :tests of the scenario %s, a vector of strings" scenario) in
  let opens line = String.starts_with ~prefix:"(" line in
  let declares line =
    String.starts_with ~prefix:"(defscenario " line
    && match tokens line with _ :: _ :: Word name :: _ -> name = scenario | _ -> false in
  let rec body = function
    | line :: rest when not (opens line) -> line :: body rest
    | _ -> [] in
  let rec forms = function
    | line :: rest when declares line -> text (line :: body rest) :: forms rest
    | _ :: rest -> forms rest
    | [] -> [] in
  let rec vectors = function
    | Word ":tests" :: rest -> rest :: vectors rest
    | _ :: rest -> vectors rest
    | [] -> [] in
  let rec strings = function
    | Quoted name :: rest when not (String.contains name '\\') -> name :: strings rest
    | Mark ']' :: _ -> []
    | _ -> unreadable "something else in the vector" in
  match forms (lines (read path)) with
  | [form] -> (
      match vectors (tokens form) with
      | [Mark '[' :: rest] -> strings rest
      | [_] -> unreadable "no vector after :tests"
      | found -> unreadable (Printf.sprintf ":tests %d times" (List.length found))
      | exception Failure reason -> unreadable reason)
  | found -> unreadable (Printf.sprintf "%d scenarios of this name" (List.length found))

let build_systemtest c =
  show_toolchains c;
  (* In the order of the runs, that of the labels; the request gives them in another. *)
  let scenarios =
    ["distribution"; "fresh-environments"; "inspector"; "installed-evaluates"; "ordered-steps";
     "witness-starts"] in
  let test_file = c.inputs.source / "system/build-systemtest/test.sexp" in
  let tests =
    List.concat_map (fun scenario ->
      List.map (fun test -> (scenario, test)) (declared_tests test_file scenario))
      scenarios in
  let labels = List.rev_map system scenarios in
  let ask c verb =
    let r = request c verb labels in
    succeeded r (List.map (fun (scenario, test) ->
      Printf.sprintf "%s %s %s" verb (system scenario) test) tests);
    nothing_left c;
    List.iter (fun (scenario, test) -> ignore (passed r (system scenario) test)) tests;
    r in
  let first = ask c "pass" in
  let c = { c with traced = true } in
  let second = ask c "hit" in
  no_actions second;
  steps c second [Child "build"; Child "package"];
  same_keys "the keys of the runs" first second;
  same_tree "the output of the hits" first.output second.output

(* The corpus. *)

let absent_capability = "host capability unprivileged-namespaces is stated absent"

let state_absent line =
  if String.starts_with ~prefix:"capability " line then "capability unprivileged-namespaces absent"
  else line

let capability c =
  let valid = lines c.valid_settings in
  let label = corpus "reuse-control" in
  let each verb = List.map (fun test -> Printf.sprintf "%s %s %s" verb label test)
      ["zeta"; "alpha"] in
  ignore (build c "warm" ["test-cli:runner"]);
  let c = { c with traced = true } in
  write c.settings (text (List.map state_absent valid));
  let missed = request c "absent" [label] in
  expect_status missed 1;
  runs missed (List.map (fun run -> run ^ " unprivileged-namespaces") (each "unavailable"));
  diagnostics missed
    (List.map (fun run -> Printf.sprintf "%s: %s" run absent_capability) (each "error test"));
  List.iter (fun test -> result_files (directory_of_run missed ~label ~test) []) ["zeta"; "alpha"];
  steps c missed [Child "build"];
  nothing_left c;
  let empty = tree c.passes in
  same_lines "the files of an index without a pass" ~expected:["format"]
    (List.filter_map (fun (entry : Host_files.entry) ->
       if entry.kind = File then Some entry.path else None) (Host_files.list c.passes))
    ~evidence:c.passes;

  write c.settings
    (text (List.filter (fun line -> not (String.starts_with ~prefix:"capability " line)) valid));
  let unstated = request c "unstated" [label] in
  expect_status unstated 2;
  runs unstated [];
  diagnostics unstated
    [Printf.sprintf
       "error config %s: missing capability unprivileged-namespaces, which backend process requires"
       c.configuration];
  steps c unstated [];
  nothing_left c;
  same_lines "the index of passes" ~expected:empty (tree c.passes) ~evidence:c.passes;

  write c.settings c.valid_settings;
  let present = request c "present" [label] in
  succeeded present (each "pass");
  same_keys "the keys, whatever the capability" missed present;
  List.iter (fun test -> ignore (passed present label test)) ["zeta"; "alpha"];
  nothing_left c;

  (* The lines in another order, too. *)
  write c.settings (text (List.rev (List.map state_absent valid)));
  let hit = request c "hit" [label] in
  succeeded hit (each "hit");
  same_keys "the keys of the hits" present hit;
  steps c hit [Child "build"];
  no_actions hit;
  nothing_left c;
  same_tree "the output of the hits" present.output hit.output

let within what ~since ~from_ms ~to_ms instant ~evidence =
  match Host_clock.place ~since ~from_ms ~to_ms instant with
  | Within -> ()
  | Too_soon | Too_late ->
      fail_at evidence ~expected:(Printf.sprintf "%s from T0 + %d ms to T0 + %d ms" what from_ms
                                    to_ms)
        "T0 + %s" (Host_clock.elapsed ~since instant)

(* T0: the instant at which the harness sees the supervision record. *)
let see_record live =
  let path = run_directory live / "supervision" in
  let look () =
    match read path with
    | "" -> None
    | _ -> Some true
    | exception Sys_error _ -> if Host_process.lives (command live) then None else Some false in
  match Host_clock.look ~every_ms:20 ~until:(limit live) look with
  | Some { value = true; seen; _ } -> seen
  | Some _ | None -> fail_at path ~expected:"a supervision record" "none"

let runner_ends run ~since ~from_ms ~to_ms ~evidence =
  match Host_process.wait_end (process run Runner) ~until:(Host_clock.after since to_ms) with
  | Some { seen; _ } -> within "the end of the runner" ~since ~from_ms ~to_ms seen ~evidence
  | None -> fail_at evidence ~expected:"the end of the runner" "alive at T0 + %d ms" to_ms

(* verification.md, "Time". *)
let soft_deadline live =
  let since = see_record live in
  let run = at_runner live in
  let evidence = run_directory live / "out/report" in
  (* Kept open: the command removes the file as soon as the runner has ended. *)
  In_channel.with_open_bin evidence (fun report ->
    let look () =
      In_channel.seek report 0L;
      let written = String.split_on_char '\n' (In_channel.input_all report) in
      if List.exists (String.ends_with ~suffix:" soft-deadline") written then Some () else None in
    match Host_clock.look ~every_ms:20 ~until:(Host_clock.after since 4_500) look with
    | Some { seen; _ } ->
        within "the line soft-deadline" ~since ~from_ms:2_500 ~to_ms:4_500 seen ~evidence
    | None -> fail_at evidence ~expected:"the line soft-deadline" "none at T0 + 4500 ms");
  runner_ends run ~since ~from_ms:2_500 ~to_ms:5_500 ~evidence;
  run

let hard_deadline live =
  let since = see_record live in
  let run = at_runner live in
  let evidence = run_directory live / "out/report" in
  Host_clock.sleep_until (Host_clock.after since 5_500);
  if not (Host_process.lives (process run Runner)) then
    fail_at evidence ~expected:"the runner alive at T0 + 5500 ms" "it had ended";
  runner_ends run ~since ~from_ms:5_500 ~to_ms:9_000 ~evidence;
  run

(* The one line of the report for the command of the fixture, whose vector is long. *)
let gate_operation directory ~finished =
  let prefix = {|operation 2 run "box" 1 |} in
  match List.filter (String.starts_with ~prefix) (event_lines directory ~finished) with
  | [line] -> line
  | found -> fail_at (directory / "report") ~expected:"one command of the fixture" "%d"
               (List.length found)

let to_gate = ["called"; {|operation 1 start "box"|}; "done 1 started 1"]

(* A run that ended while the command of the fixture waited, with no statement. *)
let interrupted r label =
  let directory = directory_of_run r ~label ~test:"wait-for-release" in
  result_files directory
    ["stdout"; "stderr"; "report"; "environment-box.stdout"; "environment-box.stderr"];
  reported directory ~finished:false
    (started label "corpus.cases" "wait-for-release"
     :: to_gate @ [gate_operation directory ~finished:false]);
  directory

let known_bad c =
  ignore (build c "warm" ["test-cli:runner"]);
  let c = { c with traced = true } in
  let begun name = [started (corpus name) "corpus.cases" name; "called"] in
  let good = request c "passes" [corpus "passes"] in
  succeeded good ["pass " ^ corpus "passes" ^ " passes"];
  let directory = passed good (corpus "passes") "passes" in
  result_files directory ["stdout"; "stderr"; "statement"; "report"];
  reported directory ~finished:true (begun "passes" @ ["returned"; "end pass"]);
  steps c good made;
  nothing_left c;
  let index = tree c.passes and store = tree c.store in

  (* One line, one diagnostic, and nothing recorded. *)
  let bad (r : result) verb name test reason =
    expect_status r 1;
    runs r [Printf.sprintf "%s %s %s%s" verb (corpus name) test
              (if verb = "unavailable" then " unprivileged-namespaces" else "")];
    diagnostics r [Printf.sprintf "error test %s %s: %s" (corpus name) test reason];
    same_lines "the index of passes" ~expected:index (tree c.passes) ~evidence:c.passes;
    same_lines "the store" ~expected:store (tree c.store) ~evidence:c.store;
    nothing_left c;
    directory_of_run r ~label:(corpus name) ~test in
  let silent directory =
    List.iter (fun name -> same_file ~expected:"" (directory / name)) ["stdout"; "stderr"] in
  let ended name r verb reason ~stated events =
    let directory = bad r verb name name reason in
    result_files directory
      (["stdout"; "stderr"; "report"] @ if stated then ["statement"] else []);
    if stated then statement directory ~class_:verb ~reason:(Some reason);
    reported directory ~finished:stated (begun name @ events);
    silent directory;
    steps c r made;
    directory in
  let ask name = request c name [corpus name] in
  let timed name observe =
    let r, run = during c name [corpus name] ~killed:false observe in
    gone run;
    r in

  let assertion = "assertion failed: (= 1 2) (expected: 1, actual: 2)" in
  let failing = ask "failing-assertion" in
  ignore
    (ended "failing-assertion" failing "failure" assertion ~stated:true
       [ Printf.sprintf "error :test/failure %S %S %S" assertion
           "{:actual 2 :expected 1 :form (= 1 2)}" "modules/corpus/cases.sexp:8:3";
         "end failure" ]);
  ignore
    (ended "uncaught-error" (ask "uncaught-error") "failure" "corpus outer" ~stated:true
       [ {|error :user "corpus outer" "{:detail 23}" "modules/corpus/cases.sexp:14:7"|};
         {|cause :user "corpus inner" "{:detail 17}" "modules/corpus/cases.sexp:12:5"|};
         "end failure" ]);
  let directory =
    ended "exceeded-deadline" (timed "exceeded-deadline" soft_deadline) "timeout"
      "the soft deadline of 3000 ms was reached" ~stated:true
      ["soft-deadline"; {|log "soft cleanup"|}; "end timeout"] in
  List.iter (fun (event : Format_report.event) ->
    if event.body = Soft_deadline && (event.time < 3_000 || event.time > 3_500) then
      fail_at (directory / "report") ~expected:"soft-deadline from 3000 to 3500 ms" "%d ms"
        event.time)
    (report directory).events;
  ignore
    (ended "outlasted-grace" (timed "outlasted-grace" hard_deadline) "timeout"
       "the program had not ended after 6000 ms" ~stated:false
       ["soft-deadline"; {|log "hard cleanup began"|}; "operation 1 sleep 86400000"]);

  (* A failure is made again, whether or not a pass is asked with it. *)
  let repeated = request c "repeat-failure" [corpus "failing-assertion"] in
  ignore (bad repeated "failure" "failing-assertion" "failing-assertion" assertion);
  same_keys "the key of the failure" failing repeated;
  steps c repeated made;
  let both = request c "after-failure" [corpus "passes"; corpus "failing-assertion"] in
  expect_status both 1;
  runs both ["failure " ^ corpus "failing-assertion" ^ " failing-assertion";
             "hit " ^ corpus "passes" ^ " passes"];
  same "standard error" ~expected:failing.finished.err both.finished.err
    ~evidence:both.finished.err_file;
  same_tree "the output of the hit" (good.output / "corpus-systemtest/passes")
    (both.output / "corpus-systemtest/passes");
  steps c both made;
  nothing_left c;

  let killed tag name role =
    let r, (run, live_report) =
      during c tag [corpus name] ~killed:false (fun live ->
        let run = at_gate live ~after:None in
        let live_report = read (run_directory live / "out/report") in
        ignore (kill run role);
        (run, live_report)) in
    gone run;
    (r, live_report) in
  let test = "wait-for-release" in
  let streams directory =
    silent directory;
    List.iter (fun name ->
      same_file ~expected:(Printf.sprintf "gate %s\n" name) (directory / "environment-box." ^ name))
      ["stdout"; "stderr"] in
  let name = "crashed-environment" in
  List.iter (fun (tag, role, process) ->
    let r, _ = killed tag name role in
    let loss = Printf.sprintf "the command's %s was killed by signal 9" process in
    let reason = "environment box#1 was lost: " ^ loss in
    let directory = bad r "infrastructure-error" name test reason in
    result_files directory
      ["stdout"; "stderr"; "statement"; "report"; "environment-box.stdout";
       "environment-box.stderr"];
    statement directory ~class_:"infrastructure-error" ~reason:(Some reason);
    reported directory ~finished:true
      (started (corpus name) "corpus.cases" test
       :: to_gate
       @ [ gate_operation directory ~finished:true; "done 2 lost";
           Printf.sprintf "lost \"box\" 1 %S" loss; "end infrastructure-error" ]);
    streams directory;
    steps c r made)
    [name, Helper, "helper"; "crashed-first", First, "first process"];
  let name = "killed-runner" in
  let r, live_report = killed name name Runner in
  ignore (bad r "infrastructure-error" name test
            "the program was killed by signal 9 without a statement");
  let directory = interrupted r (corpus name) in
  same_file ~expected:live_report (directory / "report");
  streams directory;
  steps c r made;

  write c.settings (text (List.map state_absent (lines c.valid_settings)));
  let refused = ask "refused-capability" in
  result_files (bad refused "unavailable" "refused-capability" test absent_capability) [];
  steps c refused [Child "build"]

(* The endings of criterion 9 (verification.md, "Where each criterion is shown"). *)

let cleanup c =
  succeeded (request c "prewarm" [corpus "passes"]) ["pass " ^ corpus "passes" ^ " passes"];
  let c = { c with traced = true } in
  let test = "wait-for-release" in
  let run_path = Unix.realpath c.work / "run" in

  (* The command is killed: nothing is left to remove the run directory. *)
  let label = corpus "interrupted-command" in
  let r, (first, files) =
    during c "command-killed" [label] ~killed:true (fun live ->
      let run = at_gate live ~after:None in
      write (run_path / "left-by-first") "first invocation only\n";
      let files = tree run_path in
      let since = kill run Cli in
      let until = Host_clock.after since 5_000 in
      (match Host_clock.look ~every_ms:20 ~until
               (fun () -> if beside live = [] then Some () else None) with
       | Some { seen; _ } when Host_clock.place ~since ~from_ms:0 ~to_ms:5_000 seen = Within -> ()
       | Some _ | None ->
           fail_at run_path ~expected:"every process ended within 5000 ms of the kill" "%s"
             (String.concat "; " (List.map Host_process.describe (beside live))));
      gone run;
      (run, files)) in
  expect_status r 137;
  runs r [];
  absent (r.output / "corpus-systemtest");
  same_lines "the run directory that is left" ~expected:files (tree run_path) ~evidence:run_path;
  if locked c.work then fail_at "/proc/locks" ~expected:"the work directory unlocked" "a lock";

  (* The next command removes it before its own run. *)
  let r, run =
    during c "recovered" [label] ~killed:false (fun live ->
      let run = at_gate live ~after:(Some first.record) in
      absent (run_path / "left-by-first");
      release_gate live;
      run) in
  succeeded r [Printf.sprintf "pass %s %s" label test];
  same_file ~expected:"gate stdout\nreleased\n"
    (passed r label test / "environment-box.stdout");
  gone run;
  nothing_left c;

  (* The supervisor is killed, the command alive: the kernel ends the runner with it. *)
  let label = corpus "interrupted-supervisor" in
  let r, run =
    during c "supervisor-killed" [label] ~killed:false (fun live ->
      let run = at_gate live ~after:None in
      ignore (kill run Supervisor);
      run) in
  expect_status r 1;
  runs r [Printf.sprintf "infrastructure-error %s %s" label test];
  diagnostics r
    [Printf.sprintf "error test %s %s: supervisor: was killed by signal 9" label test];
  ignore (interrupted r label);
  gone run;
  nothing_left c;

  (* The runner exhausts the memory of its process, not a limit of the evaluation. *)
  let label = corpus "exhausted-runner" and test = "exhaust-memory" in
  let r, run =
    during c "runner-memory" [label] ~killed:false (fun live ->
      let run = at_gate live ~after:None in
      release_gate live;
      run) in
  expect_status r 1;
  runs r [Printf.sprintf "infrastructure-error %s %s" label test];
  let directory = directory_of_run r ~label ~test in
  let evidence = directory / "report" in
  logged directory "allocating";
  let stated = Sys.file_exists (directory / "statement") in
  let events = event_lines directory ~finished:stated in
  let any prefixes = List.exists (fun line ->
    List.exists (fun prefix -> String.starts_with ~prefix line) prefixes) events in
  if any ["limit "; "soft-deadline"; "returned"] then
    fail_at evidence ~expected:"the memory of the process exhausted" "another end";
  if stated then begin
    if not (any [{|defect "Out of memory|}; {|defect "Out_of_memory|}]
            && any ["end infrastructure-error"]) then
      fail_at evidence ~expected:"a defect, out of memory" "another end"
  end else begin
    let prefix = Printf.sprintf "error test %s %s: the program " label test in
    match lines r.finished.err with
    | [line] when String.ends_with ~suffix:" without a statement" line
                  && List.exists (fun how -> String.starts_with ~prefix:(prefix ^ how) line)
                       ["was killed by signal "; "exited with status "] -> ()
    | _ -> fail_at r.finished.err_file ~expected:"the end of the program without a statement" "%S"
             r.finished.err
  end;
  gone run;
  nothing_left c

(* Lines "hidden-path" for new files under a directory, so that with [paths] the file of the host
   paths has exactly this size (test-runner/docs/formats.md, "Host paths"). *)
let fill_host_paths directory ~size paths =
  let deeper parent = parent / String.make 100 'd' in
  let rec nest count parent =
    Unix.mkdir parent 0o700;
    if count = 0 then [parent] else parent :: nest (count - 1) (deeper parent) in
  let parents = nest 18 directory in
  (* A path takes its bytes and a NUL; a name here has from 20 to 250 bytes. The lengths that two
     depths can give overlap, so that every one from the shortest to the longest can be made. *)
  let shortest = String.length directory + 22 in
  let longest = String.length (List.nth parents 18) + 252 in
  let rec go number left =
    if left = 0 then []
    else begin
      let length = if left > longest then min longest (left - shortest) else left in
      let name_in parent = length - String.length parent - 2 in
      let fits parent = name_in parent >= 20 && name_in parent <= 250 in
      let parent = List.find fits parents in
      let path =
        parent / (Printf.sprintf "%020d" number ^ String.make (name_in parent - 20) 'x') in
      write path "";
      ("hidden-path " ^ path) :: go (number + 1) (left - length)
    end in
  let taken = List.fold_left (fun sum path -> sum + String.length path + 1)
      (String.length "test-host-paths 1\n") paths in
  go 0 (size - taken)

let host_paths c =
  let valid = c.valid_settings in
  let at name = c.directory / name in
  let visible = "visible on the host\n" in
  let work = Unix.realpath c.work in
  let toolchains = Unix.realpath c.inputs.toolchains in
  (* What the configuration hides of itself. *)
  let own = List.map (fun path -> Filename.dirname (Unix.realpath path))
      [c.build_config; c.builder; c.packager] in
  Unix.mkdir (at "hidden dir") 0o700;
  write (at "hidden dir/sentinel") visible;
  write (at "hidden-file") visible;
  List.iter (fun (target, link) -> Unix.symlink target (at link))
    [ at "hidden dir", "directory-link"; at "hidden-file", "file-link";
      at "missing", "dangling-link"; work, "work-link"; "/", "root-link" ];
  let c = { c with work = at "work-link" } in
  append c.settings
    (text (List.map (fun name -> "hidden-path " ^ at name)
             ["file-link"; "hidden-file"; "dangling-link"; "directory-link";
              "hidden-file/not-a-directory"; "missing"]));
  let populated = [c.workspace; c.store; c.index; c.passes; c.scratch; toolchains] @ own in
  let line kind path = kind ^ " " ^ path in
  write (c.project / "host-input")
    (text
       ([ line "dir" (at "directory-link"); line "dir" (at "hidden dir");
          line "file" (at "file-link"); line "file" (at "hidden-file");
          line "missing-target" (at "dangling-link"); line "absent" (at "missing") ]
        @ List.map (line "dir") populated
        @ List.map (fun name -> line "absent" (work / name)) ["requests"; "out"; "run/in"]));
  succeeded (request c "prewarm" [corpus "passes"]) ["pass " ^ corpus "passes" ^ " passes"];
  let c = { c with traced = true } in
  let label = corpus "host-paths" in
  let r, run =
    during c "resolved" [label] ~killed:false (fun live ->
      let run = at_gate live ~after:None in
      List.iter (fun path ->
        if Suite.entries path = [] then
          fail_at path ~expected:"something to hide from the probe" "an empty directory")
        populated;
      present (work / "requests/corpus-systemtest.report");
      let hidden = List.sort_uniq String.compare
          (work :: at "hidden dir" :: at "hidden-file" :: populated) in
      same_file (run_directory live / "in/host-paths")
        ~expected:("test-host-paths 1\n"
                   ^ String.concat "" (List.map (fun path -> path ^ "\000") hidden));
      release_gate live;
      run) in
  succeeded r [Printf.sprintf "pass %s wait-for-release" label];
  let directory = passed r label "wait-for-release" in
  same_file ~expected:"gate stdout\nreleased\n" (directory / "environment-box.stdout");
  same_file ~expected:"gate stderr\n" (directory / "environment-box.stderr");
  gone run;
  nothing_left c;
  (* The probe tried to write in each directory. *)
  same_lines "the hidden directory" ~expected:["sentinel"] (Suite.entries (at "hidden dir"))
    ~evidence:(at "hidden dir");
  List.iter (same_file ~expected:visible) [at "hidden dir/sentinel"; at "hidden-file"];

  (* The link is only resolved: nothing is made, locked or removed under a hidden path. *)
  write c.settings (valid ^ text [line "hidden-path" (at "root-link")]);
  let r = request c "hidden-root" [corpus "passes"] in
  expect_status r 2;
  diagnostics r
    [Printf.sprintf "error config %s: hidden path %s leads to /" c.configuration (at "root-link")];
  runs r [];
  steps c r [Child "build"];
  nothing_left c;

  let bound = 1_048_576 in
  List.iter (fun (tag, size) ->
    let paths = work :: populated in
    write c.settings (valid ^ text (fill_host_paths (at tag) ~size paths));
    let r = request c tag [corpus "passes"] in
    if size <= bound then succeeded r ["hit " ^ corpus "passes" ^ " passes"]
    else begin
      expect_status r 2;
      diagnostics r
        [Printf.sprintf "error config %s: the host paths are longer than %d bytes" c.configuration
           bound];
      runs r []
    end;
    steps c r [Child "build"];
    nothing_left c)
    ["bound", bound; "over-bound", bound + 1];

  write c.settings (valid ^ "hidden-path /proc\n");
  let label = corpus "reuse-control" in
  let r = request c "proc-hidden" [label] in
  let refusal = "backend process: hidden path /proc is under /proc" in
  let reason = "before the test: " ^ refusal in
  let tests = ["zeta"; "alpha"] in
  expect_status r 1;
  runs r (List.map (Printf.sprintf "infrastructure-error %s %s" label) tests);
  diagnostics r
    (List.map (fun test -> Printf.sprintf "error test %s %s: %s" label test reason) tests);
  List.iter (fun test ->
    let directory = directory_of_run r ~label ~test in
    statement directory ~class_:"infrastructure-error" ~reason:(Some reason);
    reported directory ~finished:true
      [started label "corpus.reuse" test; Printf.sprintf "refused %S" refusal;
       "end infrastructure-error"])
    tests;
  nothing_left c

(* A request without a label, in a workspace where the test file of the project is the only one: that
   of the corpus has scenarios that fail on purpose. *)
let without_label c =
  List.iter (fun directory ->
    let directory = c.workspace / directory in
    List.iter (fun name ->
      let file = directory / name / "test.sexp" in
      if Sys.file_exists file then Unix.unlink file)
      (Suite.entries directory))
    ["."; "foundation"; "system"];
  let source = c.inputs.source / "system/test-cli/tests/acceptance/fixtures/corpus-systemtest" in
  let declare asked =
    let definitions = List.filter (fun line -> not (String.starts_with ~prefix:"(defscenario " line))
        (lines (read (source / "test.fixture"))) in
    (* What is left of a scenario of several lines starts with a space. *)
    let last = List.find_index (String.starts_with ~prefix:"             :platform") definitions in
    write (c.project / "test.sexp")
      (text (List.filteri (fun i _ -> i <= Option.get last) definitions
             @ [ "(defscenario z-control (assoc reuse :asked " ^ asked ^ " :tests [\"zeta\" \"alpha\"]))";
                 "(defscenario a-helper (assoc reuse :asked :by-name";
                 "  :namespace \"corpus.uses-helper\" :tests [\"check-helper\"]))" ])) in
  let left_out r = List.filter (String.starts_with ~prefix:"by-name ") (lines r.finished.out) in
  declare ":with-workspace";
  let r = request c "without-label" [] in
  succeeded r (List.map (Printf.sprintf "pass %s %s" (corpus "z-control")) ["zeta"; "alpha"]);
  same_lines "the scenarios left out" ~expected:["by-name " ^ corpus "a-helper"] (left_out r)
    ~evidence:r.finished.out_file;
  declare ":by-name";
  let r = request c "nothing-to-ask" [] in
  expect_status r 1;
  diagnostics r
    ["error test the workspace holds no scenario that is asked with the workspace"];
  runs r [];
  same_lines "the scenarios left out" (left_out r) ~evidence:r.finished.out_file
    ~expected:(List.map (fun name -> "by-name " ^ corpus name) ["a-helper"; "z-control"])

(* What a second request does (test-cli/docs/cli.md). *)

let artifact = corpus "reuse-artifact" ^ " check-artifact"
let control = [corpus "reuse-control" ^ " zeta"; corpus "reuse-control" ^ " alpha"]
let helper = corpus "reuse-helper" ^ " check-helper"
let package = corpus "reuse-package" ^ " check-package"
let everything = (artifact :: control) @ [helper; package]

let reuse c =
  let labels = List.map corpus ["reuse-package"; "reuse-helper"; "reuse-control";
                                "reuse-artifact"] in
  (* A request in which these runs are made and the others are hits. *)
  let ask (c : case) tag again =
    let r = request c tag labels in
    succeeded r (List.map (fun run ->
      (if List.mem run again then "pass " else "hit ") ^ run) everything);
    nothing_left c;
    r in
  (* The same, whose keys differ from those of an earlier request for exactly these runs. *)
  let after c (earlier : result) tag ~again ~rekeyed =
    let r = ask c tag again in
    let changed = List.concat (List.map2 (fun run (old, key) -> if old = key then [] else [run])
                                 everything (List.combine (keys earlier) (keys r))) in
    same_lines (tag ^ ": the runs of another key") ~expected:rekeyed changed
      ~evidence:r.finished.out_file;
    r in
  let change c earlier tag runs = after c earlier tag ~again:runs ~rekeyed:runs in
  let no_build c earlier tag runs = let r = change c earlier tag runs in no_actions r; r in
  let says r scenario test message =
    logged (directory_of_run r ~label:(corpus scenario) ~test) message in
  let tests = c.project / "test.sexp" and probe = c.project / "probe.ml" in
  edit tests ~from:{|:artifact "sample"}]}|}
    ~into:{|:artifact "sample"} {:path "build-config" :request :build-config}]}|};
  let first = ask c "first" everything in
  let traced = { c with traced = true } in
  let same = no_build traced first "same" [] in
  steps traced same [Child "build"; Child "package"];
  same_tree "the output of the hits" first.output same.output;

  let artifact_report = c.work / "requests/corpus-systemtest.report" in
  let before = read artifact_report in
  edit c.build_config ~from:"eval-time-limit-ms 60000" ~into:"eval-time-limit-ms 60001";
  let r = no_build c same "build-config-byte" [artifact] in
  (* The report includes the references of all requested artifacts. *)
  same_file ~expected:before artifact_report;
  append tests "\n; same declarations\n";
  let r = no_build c r "comment" [] in
  edit (c.project / "tests/modules/helper.sexp") ~from:"before edit" ~into:"after edit";
  let r = no_build c r "helper" [helper] in
  says r "reuse-helper" "check-helper" "after edit";
  (* The expansion of `step` changes, and neither its value nor its events. *)
  edit (c.workspace / "system/test-runner/modules/scenario.sexp")
    ~from:"`(let* [~the-log ~log" ~into:"`(let* [~the-log (do ~log)";
  let r = no_build c r "macro" [artifact; helper; package] in
  append (c.workspace / "foundation/sexp-lang/modules/core.sexp") "\n; core byte changed\n";
  let r = no_build c r "core" everything in
  edit tests ~from:"(defscenario reuse-control (assoc reuse :tests"
    ~into:"(defscenario reuse-control (assoc reuse :grace-ms 6000 :tests";
  let r = no_build c r "field" control in
  edit tests ~from:":grace-ms 6000 :tests"
    ~into:":grace-ms 6000 :runner-memory-bytes 268435456 :tests";
  let r = no_build c r "memory-field" control in
  write (c.project / "sample") "fixture B\n";
  let r = no_build c r "artifact" [artifact] in
  says r "reuse-artifact" "check-artifact" "fixture B\n";
  edit probe ~from:"\"fixture A\"" ~into:"\"fixture B\"";
  let r = change c r "package" [package] in
  executed r (corpus "probe" ^ " ");
  says r "reuse-package" "check-package" "fixture B\n";
  (* A source that is built again to the same bytes. *)
  let before = build c "probe-before" [corpus "probe"] in
  edit probe ~from:"(* A *)" ~into:"(* B *)";
  let r = change c r "identical" [] in
  executed r (corpus "probe" ^ " ");
  same_tree "the artifacts of the probe" before (build c "probe-after" [corpus "probe"]);
  append (c.workspace / "system/test-cli/src/runner.ml")
    "\nlet acceptance_reuse_marker = Sys.opaque_identity \"acceptance runner edit\"\n";
  let runner = change c r "runner" everything in
  executed runner "test-cli:runner link ";

  let c = { c with work = c.directory / "moved-work" } in
  Unix.mkdir c.work 0o700;
  Unix.mkdir (c.directory / "another-hidden") 0o700;
  append c.settings (text ["hidden-path " ^ c.directory / "another-hidden"]);
  let moved = no_build c runner "moved" [] in
  same_tree "the output of the hits" runner.output moved.output;

  let key = List.assoc helper (List.combine everything (keys moved)) in
  let entry = Format_pass_entry.entry_path ~passes:c.passes ~key in
  present entry;
  Unix.unlink entry;
  let r = after c moved "entry-removed" ~again:[helper] ~rekeyed:[] in
  present entry;
  let report_of r =
    directory_of_run r ~label:(corpus "reuse-helper") ~test:"check-helper" / "report" in
  let blob = object_of c (report_of r) in
  present blob;
  Unix.unlink blob;
  let r = after c r "blob-removed" ~again:[helper] ~rekeyed:[] in
  present (object_of c (report_of r));
  write entry "HTST\002\001";
  let cut = request c "cut-entry" [corpus "reuse-helper"] in
  expect_status cut 1;
  runs cut [];
  diagnostics cut [Printf.sprintf "error pass-index-corrupt %s: truncated" entry];
  nothing_left c;
  Unix.rename c.passes (c.directory / "evicted-index");
  ignore (after c r "index-removed" ~again:everything ~rekeyed:[]);
  without_label c

(* The distribution. *)

let bundle_directory = "moved bundle :;"
let launcher = bundle_directory / "witness"
let shell script = ["/bin/sh"; "-c"; script]

(* The text of a definition of the scenario namespace, to the blank line after it. *)
let definition source name =
  let whole = read source in
  let from = "\n(def " ^ name ^ "\n" in
  let size = String.length from in
  let rec find at part length =
    if at + length > String.length whole then
      fail_at source ~expected:("the definition of " ^ name) "none"
    else if String.sub whole at length = part then at
    else find (at + 1) part length in
  let start = find 0 from size + 1 in
  String.sub whole start (find start "\n\n" 2 - start)

(* A fault: its name, the assertion that it is for, and its one edit. *)
type edit =
  | Text of string * string
  | Moved of string list  (* the arguments of moved-command *)
  | Incomplete of string list  (* those of incomplete-command *)

let prints = "the moved witness prints its original path and arguments"

let from_elsewhere library =
  ( library ^ "-init", Printf.sprintf "%s.so.6 is initialized only from the moved bundle" library,
    Moved
      [ bundle_directory / "ld-linux-x86-64.so.2"; "--inhibit-cache"; "--glibc-hwcaps-mask"; "";
        "--argv0"; launcher; "--library-path";
        Printf.sprintf "apart-%c:$ORIGIN" library.[3]; bundle_directory / "witness-real";
        "two words"; "" ] )

let faults =
  [ ( "extra-bundle-file",
      "the moved bundle has exactly the five files with their expected executable flags",
      Text ({|["/bin/sh" "-ec" listing-script "sh" "."]|},
            {|["/bin/sh" "-ec" (str ": > .unexpected\n" listing-script) "sh" "."]|}) );
    ( "moved-status", "the moved witness exits with status 0",
      Moved (shell {|LD_DEBUG=libs "moved bundle :;/witness" "two words" ""; exit 7|}) );
    ( "argv0", prints,
      Moved (shell {|
LD_DEBUG=libs "moved bundle :;/witness" "two words" "" > witness.stdout || exit
{ IFS= read -r line; printf "%s\n" "argv0: wrong"
  while IFS= read -r line; do printf "%s\n" "$line"; done; } < witness.stdout
|}) );
    "first-argument", prints, Moved [launcher; "wrong"; ""];
    "empty-argument", prints, Moved [launcher; "two words"];
    ( "absolute-root", "the environment root is absolute",
      Text ({|printf '%s' \"$PWD\"|}, "printf '%s' relative") );
    ( "transfer", "the loader transferred control to the witness",
      Moved (shell {|
LD_DEBUG=libs "moved bundle :;/witness" "two words" "" 2> loader.stderr || exit
while IFS= read -r line; do
  case "$line" in
    *"transferring control: moved bundle :;/witness") ;;
    *) printf "%s\n" "$line" >&2 ;;
  esac
done < loader.stderr
|}) );
    from_elsewhere "libc";
    from_elsewhere "libm";
    ( "missing-status", "the incomplete launcher exits with status 1",
      Incomplete (shell "bundle/witness; exit 0") );
    ( "missing-stdout", "the incomplete launcher writes no standard output",
      Incomplete (shell {|printf "%s\n" "unexpected stdout"; exec bundle/witness|}) );
    ( "missing-diagnostic", "the incomplete launcher names the missing library",
      Incomplete (shell {|printf "%s\n" "wrong diagnostic" >&2; exit 1|}) ) ]

let put_fault source = function
  | Text (from, into) -> edit source ~from ~into
  | Moved arguments ->
      edit source ~from:(definition source "moved-command")
        ~into:(Printf.sprintf
                 "(def moved-command\n  (merge t/plain-fields\n         {:arguments %s\n          \
                  :environment {\"LD_DEBUG\" \"libs\"}}))" (vector arguments))
  | Incomplete arguments ->
      edit source ~from:(definition source "incomplete-command")
        ~into:(Printf.sprintf
                 "(def incomplete-command\n  (merge t/plain-fields {:arguments %s}))"
                 (vector arguments))

(* The place of the assertion with this message: the last "(is " up to its line. *)
let assertion_place source message : Format_report.place =
  let contains part line =
    let size = String.length part in
    let rec go at =
      if at + size > String.length line then None
      else if String.sub line at size = part then Some (at + 1)
      else go (at + 1) in
    go 0 in
  let _, _, found =
    List.fold_left (fun (number, last, found) line ->
      let last = match contains "(is " line with
        | Some column -> Some (number, column)
        | None -> last in
      let found = if contains (printed message) line = None then found else last :: found in
      (number + 1, last, found))
      (1, None, []) (lines (read source)) in
  match found with
  | [Some (line, column)] -> { source = "modules/build/distribution.sexp"; line; column }
  | _ -> fail_at source ~expected:("one assertion with " ^ message) "%d" (List.length found)

(* The one error of the report is that of this assertion. *)
let only_assertion directory source message =
  let path = directory / "report" in
  let events = List.map (fun (event : Format_report.event) -> event.body)
      (report directory).events in
  let errors = List.filter_map (function
    | Format_report.Error_ error | Cause error -> Some error
    | _ -> None) events in
  let place = assertion_place source message in
  let states text =
    (* "assertion failed: FORM — MESSAGE", then what was compared, if anything was. *)
    let part = " \u{2014} " ^ message in
    let size = String.length part in
    let rec go at =
      at + size <= String.length text
      && (String.sub text at size = part
          && (at + size = String.length text
              || String.starts_with ~prefix:" ("
                   (String.sub text (at + size) (String.length text - at - size)))
          || go (at + 1)) in
    go 0 in
  match errors, List.rev events with
  | [{ category = ":test/failure"; message = text; place = Some seen; _ }], End Failure :: _
    when seen = place && states text -> ()
  | _ ->
      fail_at path
        ~expected:(Printf.sprintf "only %S failed, at %d:%d" message place.line place.column)
        "%s" (String.concat "; " (List.map (fun (error : Format_report.error) ->
          Printf.sprintf "%s %S%s" error.category error.message
            (match error.place with
             | Some place -> Printf.sprintf " at %s:%d:%d" place.source place.line place.column
             | None -> ""))
          errors))

(* The launcher without its libm.so.6 executes no program but itself: a scenario cannot see it. *)
let launcher_alone c =
  let built = build c "witness" ["build-testkit:witness"] / "build-testkit/witness" in
  let place name =
    let path = c.directory / bundle_directory / name in
    write path (read (built / name));
    Unix.chmod path (Unix.stat (built / name)).st_perm in
  Unix.mkdir (c.directory / bundle_directory) 0o700;
  List.iter place ["ld-linux-x86-64.so.2"; "libc.so.6"; "witness"; "witness-real"];
  let start tag =
    let calls = c.evidence / (tag ^ ".syscalls") in
    let finished =
      execute c tag ~program:c.inputs.tracer ~stdin:"/dev/null"
        ["--output"; calls; "--calls"; "execve,execveat"; "--"; launcher] in
    let events = Reader.read calls in
    let programs = List.filter_map (function
      | Reader.Exec { path; _ } -> Some path | _ -> None) events in
    let attempts = List.length (List.filter (function
      | Reader.Enter _ -> true | _ -> false) events) in
    (finished, programs, attempts, calls) in
  let finished, programs, attempts, evidence = start "missing-libm" in
  same_lines "the programs executed" ~expected:[launcher] programs ~evidence;
  if attempts <> 1 then fail_at evidence ~expected:"no other execve" "%d in all" attempts;
  if finished.status <> 1 then fail_at evidence ~expected:"status 1" "%d" finished.status;
  same "its standard output" ~expected:"" finished.out ~evidence:finished.out_file;
  same "its standard error"
    ~expected:(launcher ^ ": missing distribution file: libm.so.6\n") finished.err
    ~evidence:finished.err_file;
  (* With its five files the same trace shows the program too. *)
  place "libm.so.6";
  let finished, programs, _, evidence = start "with-libm" in
  if finished.status <> 0 || List.length programs < 2 then
    fail_at evidence ~expected:"the launcher and the program" "status %d, %s" finished.status
      (String.concat ", " programs)

let distribution c =
  show_toolchains c;
  let label = system "distribution" and test = "distribution" in
  let ask tag verb =
    let r = request c tag [label] in
    expect_status r (if verb = "pass" then 0 else 1);
    runs r [Printf.sprintf "%s %s %s" verb label test;
            Printf.sprintf "pass %s distribution-builds" label];
    nothing_left c;
    ignore (passed r label "distribution-builds");
    (r, directory_of_run r ~label ~test) in
  let original, directory = ask "original" "pass" in
  diagnostics original [];
  ignore (passed original label test);
  let stream name = directory / "environment-" ^ name in
  result_files directory
    (["stdout"; "stderr"; "statement"; "report"]
     @ List.concat_map (fun name ->
         ["environment-" ^ name ^ ".stdout"; "environment-" ^ name ^ ".stderr"])
         ["moved"; "incomplete"; "builds"]);
  (match commands directory "moved" with
   | [listing; root; witness] as all ->
       let evidence = stream "moved.stdout" in
       List.iter (fun ran ->
         if ran.start <> 1 || ran.status <> 0 then
           fail_at (directory / "report") ~expected:"start 1, status 0" "start %d, status %d"
             ran.start ran.status) all;
       same "the files of the bundle" listing.out ~evidence
         ~expected:"ld-linux-x86-64.so.2 file executable\nlibc.so.6 file plain\nlibm.so.6 file \
                    plain\nwitness file executable\nwitness-real file plain\n";
       if not (String.starts_with ~prefix:"/" root.out) then
         fail_at evidence ~expected:"an absolute root" "%S" root.out;
       same "what the witness printed" witness.out ~evidence
         ~expected:"argv0: moved bundle :;/witness\nargument 1: \"two words\"\nargument 2: \"\"\n";
       List.iter (fun library ->
         (* The loader may write the directory of the bundle after "ROOT/./". *)
         let from place = Printf.sprintf "calling init: %s%s/%s" place bundle_directory library in
         let initialized line = List.exists (fun suffix -> String.ends_with ~suffix line)
             [from (root.out ^ "/"); from (root.out ^ "/./")] in
         if not (List.exists initialized (String.split_on_char '\n' witness.err)) then
           fail_at (stream "moved.stderr") ~expected:(library ^ " of the bundle initialized")
             "no such line")
         ["libc.so.6"; "libm.so.6"]
   | found -> fail_at (directory / "report") ~expected:"three commands" "%d" (List.length found));
  (match commands directory "incomplete" with
   | [{ status = 1; out = ""; err; _ }] ->
       same "the diagnostic of the launcher" err ~evidence:(stream "incomplete.stderr")
         ~expected:"bundle/witness: missing distribution file: libm.so.6\n"
   | _ -> fail_at (directory / "report") ~expected:"one command, status 1, no output" "otherwise");
  launcher_alone c;

  let source = c.workspace / "system/build-systemtest/tests/modules/distribution.sexp" in
  let authored = read source in
  List.iter (fun (name, message, fault) ->
    write source authored;
    put_fault source fault;
    let _, directory = ask name "failure" in
    only_assertion directory source message)
    faults

let cases =
  [ "installed-evaluates", installed_evaluates; "ordered-steps", ordered_steps;
    "fresh-environments", fresh_environments; "build-systemtest", build_systemtest;
    "capability", capability; "corpus", known_bad; "cleanup", cleanup; "host-paths", host_paths;
    "reuse", reuse; "distribution", distribution ]
