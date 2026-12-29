(* The cases of the command's contract (docs/checks.md, "acceptance"): what it refuses and how
   (test-cli/docs/cli.md), what planning starts, what a build sees of the test files, what the
   programs are given and what the output holds. Each request is looked at by [Frame.request],
   whatever the case asks of it besides. *)

open Frame

let ( / ) = Filename.concat
let corpus name = "corpus-systemtest:" ^ name

let replace_line number line =
  List.mapi (fun i old -> if i + 1 = number then line else old)

let nine =
  [ "hlab-build"; "build-config"; "hlab-package"; "package-config"; "store"; "index"; "passes";
    "scratch"; "work" ]

let usage c =
  let ask c tag arguments diagnostic = refused c (raw c tag arguments) ("usage " ^ diagnostic) in
  let unused = c.directory / "unused" in
  ask c "no-command" [] "expected run";
  ask c "wrong-command" ["build"] "expected run";
  ask c "another-option" ["run"; "--config"; unused; "--workspace"; c.workspace]
    "unknown or duplicate option --workspace";
  ask c "duplicate" ["run"; "--config"; unused; "--config"; unused]
    "unknown or duplicate option --config";
  ask c "no-value" ["run"; "--config"] "missing value for --config";
  ask c "option-value" ["run"; "--config"; "--unknown"] "missing value for --config";
  ask c "relative" ["run"; "--config"; "relative"; "--unknown"]
    "expected absolute path for --config";
  ask c "missing" ["run"; corpus "passes"] "missing --config";
  ask c "invalid-label" ["run"; "--config"; unused; corpus "UPPER"]
    ("unexpected argument " ^ corpus "UPPER");
  (* A working directory that is no workspace, before a configuration that is not there. *)
  let linked = c.directory / "linked" in
  Unix.mkdir linked 0o700;
  Unix.symlink (c.workspace / "system") (linked / "system");
  List.iter (fun (tag, workspace) ->
    ask { c with workspace } tag ["run"; "--config"; unused]
      (Printf.sprintf "the working directory %s is no workspace: it holds no layer" workspace))
    ["no-layer", c.directory; "project", c.project; "linked-layer", linked]

let config c =
  let path = c.configuration in
  let valid = lines (configuration_text c) in
  let next = List.length valid + 1 in
  let ask tag diagnostic =
    refused c (raw c tag ["run"; "--config"; path; corpus "passes"]) ("config " ^ diagnostic) in
  let with_text tag bytes diagnostic = write path bytes; ask tag (path ^ ": " ^ diagnostic) in
  ask "unreadable" (path ^ ": No such file or directory");
  Unix.mkdir path 0o700;
  ask "config-is-directory" "Is a directory";
  Unix.rmdir path;
  with_text "missing-final-lf" "test-config 2" "missing final LF";
  let without keywords =
    List.filter (fun line -> not (List.exists (fun keyword ->
      String.starts_with ~prefix:(keyword ^ " ") line) keywords)) valid in
  List.iter (fun (keyword, missing) ->
    with_text ("missing-" ^ keyword) (text (without [keyword])) ("missing " ^ missing))
    (("test-config", "test-config 2")
     :: List.map (fun keyword -> keyword, keyword)
          (["eval-time-limit-ms"; "eval-memory-limit-bytes"; "eval-depth-limit";
            "language-library"] @ nine));
  with_text "limits-first" "test-config 2\n" "missing eval-time-limit-ms";
  with_text "first-of-the-nine" (text (without ["index"; "work"])) "missing index";
  let malformed tag lines number =
    with_text tag (text lines) (Printf.sprintf "malformed or duplicate line %d" number) in
  List.iteri (fun i line ->
    malformed (Printf.sprintf "duplicate-%d" (i + 1)) (valid @ [line]) next) valid;
  let external_ = "namespace-project " ^ (c.directory / "external/system/check") in
  malformed "duplicate-namespace" (valid @ [external_; external_]) (next + 1);
  List.iter (fun (tag, number, line) -> malformed tag (replace_line number line valid) number)
    [ "version", 1, "test-config 1";
      "time-malformed", 2, "eval-time-limit-ms 60000ms";
      "time-zero", 2, "eval-time-limit-ms 0";
      "memory-overflow", 3, "eval-memory-limit-bytes 18446744073709551616";
      "depth-overflow", 4, "eval-depth-limit 10001";
      "library-parent", 5, "language-library ../escape" ];
  List.iter (fun keyword ->
    let others = without [keyword] in
    malformed ("relative-" ^ keyword) (others @ [keyword ^ " relative"]) (List.length others + 1))
    nine;
  List.iter (fun (tag, line) -> malformed tag (valid @ [line]) next)
    [ "namespace-relative", "namespace-project system/check";
      "hidden-relative", "hidden-path relative";
      "hidden-dot-dot", Printf.sprintf "hidden-path %s/directory/../bad" c.directory;
      "capability-name", "capability 2bad present";
      "capability-state", "capability some-feature maybe";
      "unknown", "unknown thing";
      "blank", "";
      "comment", "# comment";
      "nul", Printf.sprintf "hidden-path %s/prefix\000suffix" c.directory;
      "utf8", Printf.sprintf "hidden-path %s/prefix\255suffix" c.directory ];

  (* A configuration hides its own files: each of the five things in turn is in sight. *)
  let unhidden = "is not hidden: no hidden-path line covers it" in
  let hidden path = "hidden-path " ^ path in
  let own = Filename.dirname path in
  let shown directory = List.filter (( <> ) (hidden directory)) valid in
  write path (text (shown own));
  ask "file-in-sight" (path ^ " " ^ unhidden);
  let apart = c.directory / "apart" in
  Unix.mkdir apart 0o700;
  List.iter (fun keyword ->
    let line = keyword ^ " " ^ (apart / keyword) in
    with_text (keyword ^ "-in-sight") (text (without [keyword] @ [line])) (line ^ " " ^ unhidden))
    ["build-config"; "package-config"];
  let builder = Filename.dirname c.builder and packager = Filename.dirname c.packager in
  with_text "hlab-build-in-sight" (text (shown builder))
    (Printf.sprintf "hlab-build %s %s" c.builder unhidden);
  (* Four are covered, by a directory above and through a link; a line that leads nowhere covers
     nothing. *)
  let link = c.directory / "builder-link" in
  Unix.symlink builder link;
  let covered =
    List.filter (fun line -> not (List.mem line (List.map hidden [own; builder; packager]))) valid
    @ List.map hidden [c.directory; link; packager / "nothing"] in
  with_text "hlab-package-in-sight" (text covered)
    (Printf.sprintf "hlab-package %s %s" c.packager unhidden)

let overlaps c =
  (* Every place that a broken command could lock, make or remove is made for this case. *)
  let place name = c.directory / ("overlap-" ^ name) in
  let alias name = place name ^ "-alias" in
  (* What each holds: a name that the command makes, for the work directory. *)
  let child name = alias name / "out" in
  List.iter (fun name ->
    Unix.mkdir (place name) 0o700;
    Unix.mkdir (place name / "out") 0o700;
    Unix.symlink (place name) (alias name))
    ["workspace"; "store"; "index"; "passes"; "scratch"; "work"];
  let workspace path = Unix.mkdir path 0o700; Unix.mkdir (path / "system") 0o700; path in
  Unix.mkdir (place "workspace" / "system") 0o700;
  let c =
    { c with workspace = place "workspace"; store = place "store"; index = place "index";
             scratch = place "scratch"; work = place "work"; passes = place "passes" } in
  let count = ref 0 in
  let ask c diagnostic =
    incr count;
    refused c (request c (Printf.sprintf "overlap-%d" !count) [corpus "passes"])
      ("config " ^ diagnostic) in
  let line keyword path diagnostic =
    ask { c with replaced = [keyword, path] }
      (Printf.sprintf "%s: %s %s is %s" c.configuration keyword path diagnostic) in
  let inside keyword path directory =
    line keyword path (Printf.sprintf "inside %s %s" directory (place directory)) in
  List.iter (fun keyword ->
    List.iter (fun path -> line keyword path ("inside the workspace " ^ c.workspace))
      [alias "workspace"; child "workspace"; alias "workspace" / "unborn"])
    ["store"; "index"; "passes"; "scratch"; "work"];
  (* Two directories that are one are refused as the first in the other. *)
  let apart keyword others =
    List.iter (fun other ->
      List.iter (fun path -> inside keyword path other) [alias other; child other];
      List.iter (fun path -> inside other path keyword) [child keyword; child keyword / "unborn"])
      others;
    let c = { c with workspace = workspace (place keyword / "workspace") } in
    ask c (Printf.sprintf "%s: the workspace %s is inside %s %s" c.configuration c.workspace keyword
             (place keyword)) in
  apart "work" ["store"; "index"; "passes"; "scratch"];
  apart "passes" ["store"; "index"; "scratch"];
  (* What is read or run, in the output that a request removes. *)
  let removed name = place "work" / "out" / name in
  let own = { c with configuration = removed "test-config" } in
  ask own (Printf.sprintf "%s is inside work %s" own.configuration c.work);
  List.iter (fun keyword -> inside keyword (removed keyword) "work")
    ["build-config"; "package-config"; "hlab-build"; "hlab-package"];
  Unix.symlink "nowhere" (place "nowhere");
  line "index" (place "nowhere") "a link that leads nowhere";
  (* The command line, then the configuration, then the paths. *)
  let c = { c with replaced = ["passes", alias "store" / "new-passes"] } in
  refused c (request c "command-line-before-configuration" ["bad-label"])
    "usage unexpected argument bad-label";
  write c.settings "unknown\n";
  refused c (request c "configuration-before-overlap" [corpus "passes"])
    (Printf.sprintf "config %s: malformed or duplicate line 1" c.configuration)

let locks (r : result) =
  let is_lock = function Reader.Enter { name = "flock"; _ } -> true | _ -> false in
  List.length (List.filter is_lock r.events)

let syscalls c (r : result) = c.evidence / (r.finished.tag ^ ".syscalls")

let work_directory c =
  let refused_unlocked r status diagnostic =
    expect_status r status;
    diagnostics r ["error " ^ diagnostic];
    same "standard output" ~expected:"" r.finished.out ~evidence:r.finished.out_file;
    absent r.output;
    absent r.trace in
  ignore (build c "warm" ["test-cli:runner"]);
  let c = { c with traced = true } in
  List.iter (fun name -> Unix.mkdir (c.work / name) 0o700) ["run"; "requests"; "package"; "out"];
  write (c.work / "run/owned") "keep this run\n";
  write (c.work / "out/earlier") "keep this output\n";
  write (c.work / "trace") "keep this trace\n";
  write (c.work / "a-foreign") "the first foreign file\n";
  write (c.work / "z-foreign") "another foreign file\n";
  let before = tree c.work in
  let r = request c "foreign-file" [corpus "passes"] in
  refused_unlocked r 2
    (Printf.sprintf "config %s: work %s holds a-foreign, which the test command did not make"
       c.configuration c.work);
  if locks r <> 0 then
    Suite.fail ~expected:"no lock before the look" ~seen:"flock" ~evidence:(syscalls c r);
  same_lines "the work directory" ~expected:before (tree c.work) ~evidence:c.work;

  List.iter (fun name -> Unix.unlink (c.work / name)) ["a-foreign"; "z-foreign"];
  let r = request c "only-command-entries" [corpus "passes"] in
  expect_status r 0;
  diagnostics r [];
  runs r ["pass " ^ corpus "passes" ^ " passes"];
  (* The listing of the output says that nothing of the earlier one is left. The engine has only
     hits, and writes no trace. *)
  absent r.trace;
  (* The same look does see a lock when one is taken. *)
  if locks r = 0 then
    Suite.fail ~expected:"the lock of a request" ~seen:"no flock" ~evidence:(syscalls c r);
  nothing_left c;

  let file = c.directory / "not-directory" in
  write file "regular file\n";
  let r = request { c with work = file } "not-directory" [corpus "passes"] in
  refused_unlocked r 1 (Printf.sprintf "system %s: Not a directory" file);
  same_file ~expected:"regular file\n" file;
  let missing = c.directory / "missing-work" in
  let r = request { c with work = missing } "missing-directory" [corpus "passes"] in
  refused_unlocked r 1
    (Printf.sprintf "work command: realpath %s: No such file or directory" missing);
  absent missing

let signals c =
  let installed = "build-systemtest:installed-evaluates" in
  (* Nothing is built yet: it waits for the engine, the package manager and the run. *)
  let r = request { c with ignored = [Sys.sigchld] } "ignored-sigchld" [installed] in
  expect_status r 0;
  diagnostics r [];
  runs r ["pass " ^ installed ^ " installed-evaluates"];
  nothing_left c;

  let c = { c with closed_output = true } in
  (* The first line that the engine writes ends it. *)
  let r = request c "broken-pipe-build" [corpus "passes"] in
  expect_status r 1;
  diagnostics r
    ["error build hlab-build artifacts for project corpus-systemtest was killed by signal 13"];
  nothing_left c;
  let quiet = proxy c "quiet-build" in
  plan quiet [Quiet];
  (* The first that the command writes itself, once planning has ended, ends the request. *)
  let c = { c with builder = program quiet } in
  let r = request c "broken-pipe-planned" [corpus "passes"] in
  expect_status r 1;
  diagnostics r ["error system Broken pipe"];
  same_lines "the output" ~expected:[] (Suite.entries r.output) ~evidence:r.output;
  nothing_left c

let plan_module = {|(ns corpus.plan
  (:require [sexp-lang.test :refer [deftest]]
            [test.scenario :as t]))
(deftest expected [] nil)
|}

let planning c =
  let c = { c with traced = true } in
  let test_file = c.project / "test.sexp" in
  let source = c.project / "tests/modules/plan.sexp" in
  let misplaced = c.project / "modules/plan.sexp" in
  let valid = read test_file in
  let refused_by_planning c r told started =
    expect_status r 1;
    diagnostics r told;
    nothing_planned c r;
    steps c r started;
    if started = [] then begin
      same "standard output" ~expected:"" r.finished.out ~evidence:r.finished.out_file;
      absent r.trace
    end in

  (* No procedure is called: that of the first scenario never returns. *)
  write source
    "(ns corpus.plan (:require [sexp-lang.test :refer [deftest]]))\n\
     (deftest never-returns [] (loop* [] (recur)))\n";
  append test_file
    "(defscenario a-never (assoc corpus :namespace \"corpus.plan\" :tests [\"never-returns\"]))\n\
     (defscenario z-refuse (assoc corpus :namespace \"corpus.plan\" :tests [\"missing\"]))\n";
  edit c.settings ~from:"eval-time-limit-ms 60000" ~into:"eval-time-limit-ms 20000";
  let r = request c "no-procedure" [corpus "a-never"; corpus "z-refuse"] in
  refused_by_planning c r
    [Printf.sprintf "error test %s: scenario z-refuse: corpus.plan defines no test missing"
       (site test_file "z-refuse")] [];
  if r.elapsed_ms > 10_000 then
    Suite.fail ~expected:"a refusal within 10000 ms" ~seen:(Printf.sprintf "%d ms" r.elapsed_ms)
      ~evidence:(syscalls c r);
  write c.settings c.valid_settings;

  (* What the last problems build, built before it is traced. *)
  ignore (build c "warm" ["test-cli:runner"; "corpus-systemtest:data"]);
  let failing = proxy c "failing-builder" in
  plan failing [Refuse "error execution: fixture engine failure"];
  let plain = {|(assoc corpus :namespace "corpus.plan" :tests ["expected"]|} in
  let chain = "  loading corpus.plan for the scenario " ^ corpus "z-refuse" in
  let nothing _ = () in
  let define line = edit source ~from:"(deftest expected [] nil)" ~into:line in
  let could_not at =
    Printf.sprintf
      "error test %s: scenario z-refuse: hlab-build refused its labels or could not build \
       them" at in
  let graph text at = [text; text; could_not at] in
  let build_ = Child "build" in
  (* Its name, the fields of the scenario, what else it changes, the whole standard error given the
     place of the scenario, and what planning had started. *)
  let problem (name, fields, change, told, started) =
    write test_file valid;
    if Sys.file_exists misplaced then Unix.unlink misplaced;
    write source plan_module;
    change ();
    if fields <> "" then append test_file (Printf.sprintf "\n(defscenario z-refuse %s)\n" fields);
    let at = if fields = "" then "" else site test_file "z-refuse" in
    (* The first scenario is valid: it would pass and be published, were anything run before the
       refusal of the second. *)
    let c, labels =
      if name = "engine-failure" then ({ c with builder = program failing }, [corpus "z-refuse"])
      else (c, [corpus "z-refuse"; corpus "reuse-control"]) in
    refused_by_planning c (request c name labels) (told at) started in
  List.iter problem
    [ ( "missing-scenario", "", nothing,
        (fun _ -> ["error test unknown scenario " ^ corpus "z-refuse"]), [] );
      ( "unknown-backend", plain ^ {| :backend "missing")|}, nothing,
        (fun at ->
          [Printf.sprintf {|error test %s: scenario z-refuse: unknown backend "missing"|} at]),
        [] );
      ( "missing-test", {|(assoc corpus :namespace "corpus.plan" :tests ["absent"])|}, nothing,
        (fun at ->
          [Printf.sprintf "error test %s: scenario z-refuse: corpus.plan defines no test absent"
             at]),
        [] );
      ( "unheld", plain ^ ")", (fun () -> append source "(deftest unheld [] nil)\n"),
        (fun _ ->
          [Printf.sprintf
             "error test %s: corpus.plan/unheld is a test that no scenario of corpus-systemtest \
              holds"
             (site source "unheld")]), [] );
      ( "parameter", plain ^ ")", (fun () -> define "(deftest expected [undeclared] nil)"),
        (fun _ ->
          [Printf.sprintf
             "error test %s: corpus.plan/expected: the parameter undeclared is neither an \
              environment of the scenario z-refuse nor one of log, clock"
             (site source "expected")]),
        [] );
      ( "operation", plain ^ ")", (fun () -> define "(def unexpected (fn* [log] (t/unknown log)))"),
        (fun _ ->
          [Printf.sprintf "error evaluation-analysis %s: unresolved symbol: t/unknown"
             (site source "t/unknown"); chain]), [] );
      ( "arity", plain ^ ")", (fun () -> define "(def unexpected (fn* [] (t/start)))"),
        (fun _ ->
          [Printf.sprintf
             "error evaluation-analysis %s: wrong number of arguments (0) passed to start"
             (site source "(t/start"); chain]), [] );
      ( "missing-namespace", plain ^ ")", (fun () -> Unix.unlink source),
        (fun at ->
          [Printf.sprintf
             "error evaluation-load %s: namespace corpus.plan cannot be found: no project of \
              product corpus has modules/plan.sexp" at; chain]), [] );
      ( "misplaced-namespace", plain ^ ")",
        (fun () ->
          if not (Sys.file_exists (c.project / "modules")) then
            Unix.mkdir (c.project / "modules") 0o755;
          Sys.rename source misplaced),
        (fun at ->
          [Printf.sprintf
             "error test %s: scenario z-refuse: corpus.plan is not under tests/modules of \
              corpus-systemtest" at]), [] );
      ( "exporting-namespace", plain ^ ")",
        (fun () -> edit source ~from:"(ns corpus.plan" ~into:"(ns corpus.plan {:export :public}"),
        (fun _ ->
          [Printf.sprintf
             "error test %s:1:1: corpus.plan is under tests/modules and states an :export" source]),
        [] );
      ( "top-level", plain ^ ")", (fun () -> append source "(def before (t/start nil {} 10))\n"),
        (fun _ ->
          let at = site source "(t/start" in
          [Printf.sprintf
             "error evaluation-runtime %s: start: argument 1: expected an environment, got nil" at;
           Printf.sprintf "  in start (%s)" at; chain]), [] );
      ( "unknown-target", plain ^ {| :runner "corpus-systemtest:missing")|}, nothing,
        graph "error graph consumer corpus-systemtest: unknown target corpus-systemtest:missing",
        [build_; build_; build_] );
      ( "private-target", plain ^ {| :runner "build-cli:hlab-build")|}, nothing,
        graph "error graph consumer corpus-systemtest: dependency build-cli:hlab-build has product \
               visibility (build, not corpus)", [build_; build_; build_] );
      ( "engine-failure", plain ^ ")", nothing,
        (fun at -> ["error execution: fixture engine failure"; could_not at]), [build_] );
      ( "nonexistent-artifact",
        plain ^ {|
  :environments {"box" [{:path "file" :target "corpus-systemtest:data" :artifact "missing"}]})|},
        nothing,
        (fun at ->
          [Printf.sprintf
             "error test %s: scenario z-refuse: environment \"box\": content 1: target \
              corpus-systemtest:data exports no artifact \"missing\""
             at]), [build_] );
      ( "missing-package",
        plain ^ {|
  :environments {"box" [{:directory "." :packages ["corpus-systemtest:missing"]
                         :platform "x86_64-unknown-linux-gnu"}]})|},
        nothing,
        (fun _ ->
          ["error package unknown package corpus-systemtest:missing";
           "error package hlab-package candidate exited with status 1"]),
        [build_; Child "package"] ) ]

(* The engine on the workspace, without the test command: the file that it emits. *)
let emit c tag operation =
  let path = c.directory / tag in
  ignore (succeed c tag ~program:c.inputs.hlab_build ~stdin:"/dev/null"
            [operation; "--config"; c.build_config; "--workspace"; c.workspace; "--emit"; path]);
  path

let effects c =
  let build_file = c.project / "build.sexp" and test_file = c.project / "test.sexp" in
  let package_file = c.project / "package.sexp" in
  let base_build = read build_file in
  let require_ path name =
    edit path ~from:"(:require " ~into:(Printf.sprintf "(:require [%s] " name) in
  require_ build_file "test.core";
  let bundle = emit c "with-tests" "evaluate" in
  let summary = emit c "with-tests-summary" "summarize" in
  let built = build c "with-tests-build" [corpus "probe"] in
  let base_test = read test_file in
  Unix.unlink test_file;
  let same_as path other = same_file ~expected:(read path) other in
  same_as bundle (emit c "without-tests" "evaluate");
  same_as summary (emit c "without-tests-summary" "summarize");
  let rebuilt = build c "without-tests-build" [corpus "probe"] in
  same_lines "the outputs of the build" ~expected:(tree built) (tree rebuilt) ~evidence:rebuilt;
  let trace = c.directory / "traces/without-tests-build" in
  if Sys.file_exists trace then same_file ~expected:"" trace;

  (* A scenario namespace is none of a build file. *)
  write build_file base_build;
  require_ build_file "corpus.cases";
  let forbidden = c.directory / "forbidden" in
  let expect_refusal (finished : finished) lines =
    if finished.status <> 1 then
      Suite.fail ~expected:(finished.tag ^ " to exit with 1") ~seen:(string_of_int finished.status)
        ~evidence:finished.err_file;
    same "standard error" ~expected:(text lines) finished.err ~evidence:finished.err_file;
    same "standard output" ~expected:"" finished.out ~evidence:finished.out_file in
  expect_refusal
    (execute c "forbidden" ~program:c.inputs.hlab_build ~stdin:"/dev/null"
       ["evaluate"; "--config"; c.build_config; "--workspace"; c.workspace; "--emit"; forbidden])
    [Printf.sprintf
       "error evaluation-load %s: namespace corpus.cases cannot be found: no project of product \
        corpus has modules/cases.sexp" (site build_file "[corpus.cases]");
     "  evaluating " ^ build_file];
  absent forbidden;
  write build_file base_build;

  (* Nor are the operations of a scenario of a package file or of a test file. *)
  let native = site (c.workspace / "system/test-runner/modules/scenario.sexp") "[test.native" in
  let base_package = read package_file in
  require_ package_file "test.scenario";
  let work = c.directory / "package-work" in
  Unix.mkdir work 0o700;
  expect_refusal
    (execute c "package-forbidden" ~program:c.inputs.hlab_package ~stdin:"/dev/null"
       ["candidate"; "--config"; c.package_config; "--workspace"; c.workspace; "--revision";
        "acceptance"; "--platform"; "x86_64-unknown-linux-gnu"; "--hlab-build"; c.inputs.hlab_build;
        "--build-config"; c.build_config; "--store"; c.store; "--index"; c.index; "--scratch";
        c.scratch; "--trace"; c.directory / "traces/package-forbidden"; "--work"; work;
        corpus "hlab-probe"])
    [Printf.sprintf
       "error evaluation-load %s: namespace test.native cannot be found: no project of product \
        test has modules/native.sexp" native;
     Printf.sprintf "  required by package (%s)" (site package_file "[test.scenario]");
     "  evaluating " ^ package_file];
  absent (c.directory / "traces/package-forbidden");
  write package_file base_package;
  write test_file base_test;
  require_ test_file "test.scenario";
  let c = { c with traced = true } in
  let r = request c "test-file" [corpus "passes"] in
  expect_status r 1;
  diagnostics r
    [Printf.sprintf
       "error evaluation-load %s: namespace test.native cannot be found: test.native is native to \
        the runner: a test file has no such namespace" native;
     Printf.sprintf "  required by test (%s)" (site test_file "[test.scenario]");
     "  evaluating " ^ test_file];
  nothing_planned c r;
  steps c r []

let materialization c =
  let interposed = proxy c "interposed-builder" in
  let through = { c with builder = program interposed } in
  let reference_build = build c "reference" ["test-cli:runner"; corpus "data"] in
  let helper = corpus "reuse-helper" and checked = "check-helper" in
  let source = c.project / "tests/modules/helper.sexp" in

  (* The source is edited once the engine has reported: the run has the bytes that were planned. *)
  let arguments =
    ["artifacts"; "--config"; c.build_config; "--workspace"; c.workspace; "--store"; c.store;
     "--index"; c.index; "--scratch"; c.scratch; "--trace"; c.work / "trace";
     "--system-consumer"; "corpus-systemtest"; "--emit";
     c.work / "requests/corpus-systemtest.report"; "test-cli:runner"] in
  let given_nothing = recorded_of_nothing c interposed arguments in
  plan interposed
    [Replace_source { file = source; from = "before edit"; into = "changed while building" }];
  let stale = request through "stale-source" [helper] in
  expect_status stale 0;
  diagnostics stale [];
  runs stale [Printf.sprintf "pass %s %s" helper checked];
  logged (directory_of_run stale ~label:helper ~test:checked) "before edit";
  ignore (site source "changed while building");
  same_lines "what hlab-build was given" ~expected:given_nothing (recorded interposed)
    ~evidence:(Filename.dirname (program interposed) / "record");
  nothing_left c;
  let fresh = request c "new-source" [helper] in
  expect_status fresh 0;
  diagnostics fresh [];
  runs fresh [Printf.sprintf "pass %s %s" helper checked];
  logged (directory_of_run fresh ~label:helper ~test:checked) "changed while building";
  if keys fresh = keys stale then
    Suite.fail ~expected:"another key for another source" ~seen:"the same"
      ~evidence:fresh.finished.out_file;

  (* An artifact that is gone, or is not itself any more, once the engine has reported it. *)
  let sample = c.project / "sample" in
  let object_ = object_of c sample and reference = reference c sample in
  List.iter (fun (tag, change, code, word) ->
    plan interposed [change];
    let r = request through tag [corpus "reuse-artifact"] in
    expect_status r 1;
    runs r [];
    if r.planned <> Some 1 then
      Suite.fail ~expected:"planned 1, and no line of a run" ~seen:r.finished.out
        ~evidence:r.finished.out_file;
    absent (r.output / "corpus-systemtest");
    nothing_left c;
    (match lines r.finished.err with
     | [line] when String.starts_with ~prefix:(Printf.sprintf "error %s " code) line
                   && String.ends_with ~suffix:(Printf.sprintf "%s %s" word reference) line -> ()
     | _ ->
         Suite.fail ~expected:(Printf.sprintf "error %s … %s %s" code word reference)
           ~seen:r.finished.err ~evidence:r.finished.err_file);
    if word = "missing" then absent object_ else Unix.unlink object_;
    ignore (build c ("restored-" ^ tag) [corpus "data"]);
    present object_)
    [ "artifact-remove", Remove_object object_, "store", "missing";
      "artifact-corrupt", Corrupt_object object_, "store-corrupt", "corrupt" ];

  (* What a live run was given, against what the engine and the package manager give. *)
  let work = c.directory / "oracle-work" and root = c.directory / "oracle-root" in
  Unix.mkdir work 0o700;
  let candidate =
    succeed c "oracle-candidate" ~program:c.inputs.hlab_package ~stdin:"/dev/null"
      ["candidate"; "--config"; c.package_config; "--workspace"; c.workspace; "--revision";
       "acceptance"; "--platform"; "x86_64-unknown-linux-gnu"; "--hlab-build"; c.inputs.hlab_build;
       "--build-config"; c.build_config; "--store"; c.store; "--index"; c.index; "--scratch";
       c.scratch; "--trace"; c.directory / "traces/oracle"; "--work"; work; corpus "hlab-probe"] in
  let node =
    match List.filter (String.starts_with ~prefix:"candidate ") (lines candidate.out) with
    | [line] -> String.sub line 10 (String.length line - 10)
    | _ -> Suite.fail ~expected:"one candidate" ~seen:candidate.out ~evidence:candidate.out_file in
  ignore (succeed c "oracle-install" ~program:c.inputs.hlab_package ~stdin:"/dev/null"
            ["install"; "--store"; c.store; "--candidate"; node; "--root"; root]);
  let c = { c with traced = true } in
  let label = corpus "installed-root" in
  let r, run =
    during c "live-inputs" [label] ~killed:false (fun live ->
      let run = at_gate live ~after:None in
      let inputs = run_directory live / "in" in
      let same_tree what expected seen =
        same_lines what ~expected:(tree expected) (tree seen) ~evidence:seen in
      same_tree "the runner" (reference_build / "test-cli/runner") (inputs / "runner");
      same_tree "the installed root" root (inputs / "environments/box");
      List.iter (fun (name, source) ->
        same_file ~expected:(read (c.workspace / source)) (inputs / "modules" / name))
        [ "corpus/cases.sexp", "system/corpus-systemtest/tests/modules/cases.sexp";
          "sexp-lang/core.sexp", "foundation/sexp-lang/modules/core.sexp";
          "sexp-lang/test.sexp", "foundation/sexp-lang/modules/test.sexp";
          "test/scenario.sexp", "system/test-runner/modules/scenario.sexp" ];
      same_file (inputs / "declaration.sexp")
        ~expected:
          "{:backend \"process\" :environments [\"box\"] :grace-ms 5000 :limits {:depth 10000 \
           :memory-bytes 134217728 :processor-ms 60000} :namespace \"corpus.cases\" :scenario \
           \"corpus-systemtest:installed-root\" :soft-deadline-ms 30000 :test \
           \"wait-for-release\"}\n";
      same_lines "the inputs of the run"
        ~expected:["declaration.sexp"; "environments"; "host-paths"; "modules"; "runner"]
        (List.sort String.compare (Suite.entries inputs)) ~evidence:inputs;
      release_gate live;
      run) in
  expect_status r 0;
  diagnostics r [];
  runs r [Printf.sprintf "pass %s wait-for-release" label];
  gone run;
  nothing_left c

let output_copy c =
  let stated = "test-statement 1\nclass failure\nreason " ^ String.make 6000 '0' ^ "\n" in
  (* In the place of the runner, a program that leaves this statement, more than the engine reads
     of one, and a file that nothing declares. *)
  let runner = c.workspace / "system/test-cli/tests/acceptance/fixtures/synthetic-runner" in
  let put = succeed c "put-program" ~program:c.inputs.cas_test_tool ~stdin:"/dev/null"
              ["put-blob"; c.store; runner] in
  let builder = proxy c "output-builder" in
  plan builder
    [Replace_artifact { label = "test-cli:runner"; artifact = "test-runner";
                        reference = String.trim put.out }];
  let label = corpus "passes" in
  let r = request { c with builder = program builder } "long-statement" [label] in
  expect_status r 1;
  runs r [Printf.sprintf "infrastructure-error %s passes" label];
  diagnostics r
    [Printf.sprintf
       "error test %s passes: the program exited with status 1 with a malformed statement: longer \
        than 4096 bytes" label];
  let result = directory_of_run r ~label ~test:"passes" in
  result_files result ["stdout"; "stderr"; "statement"; "report"];
  same_file ~expected:stated (result / "statement");
  List.iter (fun name -> same_file ~expected:(Printf.sprintf "synthetic %s\n" name) (result / name))
    ["stdout"; "stderr"; "report"];
  nothing_left c;
  (* Nothing was published. *)
  same_lines "the index of passes" ~expected:["entries"; "format"; "tmp"]
    (List.sort String.compare (Suite.entries c.passes)) ~evidence:c.passes;
  same_lines "the entries of the index" ~expected:[] (Suite.entries (c.passes / "entries"))
    ~evidence:c.passes

let cases =
  [ "usage", usage; "config", config; "overlaps", overlaps; "work-directory", work_directory;
    "signals", signals; "planning", planning; "effects", effects;
    "materialization", materialization; "output-copy", output_copy ]
