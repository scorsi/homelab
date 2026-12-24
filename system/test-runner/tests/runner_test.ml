module R = Test_report
module S = Test_statement
module F = Fake_backend
module B = Test_backend
open R
open Runner_test_support

let fixture = "tests/fixtures/sexp-lang"
let scenario_path = "tests/modules/scenario-test.sexp"
let executable = Unix.realpath Sys.executable_name
let scenario = "test-runner:checks"
let unit_ns = "test.checks"
let library_ns = "test.scenario-test"
let unit_path = "modules/test/checks.sexp"

let put root path bytes =
  let destination = root / path in
  mkdir (Filename.dirname destination);
  write destination bytes

let declaration ?(backend = "fake") ?(environments = {|["box" "unused"]|})
    ?(grace = 2000) ?(depth = 1000) ?(memory = 134_217_728) ?(processor = 3000)
    ?(soft = 15_000) ?(namespace = unit_ns) name =
  Printf.sprintf
    "{:backend \"%s\" :environments %s :grace-ms %d :limits {:depth %d :memory-bytes %d :processor-ms %d} :namespace \"%s\" :scenario \"test-runner:checks\" :soft-deadline-ms %d :test \"%s\"}\n"
    backend environments grace depth memory processor namespace soft name

let prepare root bytes =
  List.iter (fun dir -> mkdir (root / dir)) ["in"; "out"; "work"];
  put root "in/declaration.sexp" bytes;
  put root "in/host-paths" "test-host-paths 1\n/first\000/second\000";
  put root "in/environments/box/sample" "original";
  put root "in/environments/box/binary" "\000\255";
  Unix.chmod (root / "in/environments/box/sample") 0o700

let core root =
  List.iter (fun name -> put root ("in/modules/sexp-lang/" ^ name ^ ".sexp")
    (read (fixture / (name ^ ".sexp")))) ["core"; "test"]

let library root =
  core root;
  put root "in/modules/test/scenario.sexp" (read "modules/scenario.sexp");
  put root "in/modules/test/scenario-test.sexp" (read scenario_path)

let kernel_only = "(ns test.checks {:sexp-lang/core false})\n"
let standard = "(ns test.checks (:require [sexp-lang.test :refer [deftest is]]))\n"
let direct_native =
  "(ns test.checks {:sexp-lang/core false} (:require [test.native :as n]))\n"
let program_with root contents = put root ("in/" ^ unit_path) contents
let ordinary root = program_with root (kernel_only ^ "(def ^:test witness (fn* witness [] :ignored))\n")

let output root name = read (root / "out" / name)
let statement root = ok (S.parse (output root "statement"))
let timed_report root = ok (R.read (output root "report"))
let events root = List.map snd (fst (timed_report root))
let absent root name = check ("unexpected " ^ name) (stat (root / "out" / name) = None)

let start_of namespace test =
  R.Start_of_run {scenario; namespace; test; backend="fake"}

let start = start_of unit_ns
let library_start = start_of library_ns

let finished root expected =
  let actual, complete = timed_report root in
  check "report unfinished" complete;
  if List.map snd actual <> expected then failwith ("unexpected events:\n" ^ output root "report")

let unfinished root expected =
  let actual, complete = timed_report root in
  check "report should be unfinished" (not complete);
  absent root "statement";
  absent root ".statement";
  if List.map snd actual <> expected then failwith ("unexpected unfinished events:\n" ^ output root "report")

let status_text = function
  | Unix.WEXITED n -> Printf.sprintf "exited %d" n
  | Unix.WSIGNALED n -> Printf.sprintf "signaled %d" n
  | Unix.WSTOPPED n -> Printf.sprintf "stopped %d" n

let capture path =
  Unix.openfile path [Unix.O_CREAT; Unix.O_EXCL; Unix.O_WRONLY; Unix.O_CLOEXEC] 0o600

let launch ?(role = "ordinary") ?command root =
  let command, arguments = match command with
    | Some command -> command
    | None -> executable, [|executable; role|]
  in
  let stdout = capture (root / "stdout") in
  let stderr = capture (root / "stderr") in
  let pid =
    match Unix.fork () with
    | 0 ->
      (try
         Unix.dup2 stdout Unix.stdout;
         Unix.dup2 stderr Unix.stderr;
         Unix.chdir (root / "work");
         Unix.execve command arguments [||]
       with ex ->
         Printf.eprintf "child setup: %s\n%!" (Printexc.to_string ex);
         Unix._exit 125)
    | pid -> Unix.close stdout; Unix.close stderr; pid
  in
  let reaped = ref false in
  let kill () =
    try Unix.kill pid Sys.sigkill
    with Unix.Unix_error (Unix.ESRCH, _, _) -> ()
  in
  let reap () =
    let _, status = Unix.waitpid [] pid in
    reaped := true;
    status
  in
  Fun.protect
    ~finally:(fun () -> if not !reaped then (kill (); ignore (reap ())))
    (fun () ->
      let fd = Test_linux.pidfd_open pid in
      Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
        (* Allow ordinary cases to finish even on a busy machine. A regression
           that never finishes is killed by the harness. *)
        let ready, _, _ = Unix.select [fd] [] [] 10. in
        check "runner did not exit within 10 seconds" (ready <> []);
        reap ()))

let run ?role root expected =
  let actual = launch ?role root in
  if actual <> Unix.WEXITED expected then
    failwith (Printf.sprintf "expected exit %d, got %s\n%s"
      expected (status_text actual) (read (root / "stderr")));
  text "" (read (root / "stdout"));
  if expected <> 2 then text "" (read (root / "stderr"))

let verdict root class_ reason =
  let actual = statement root in
  check "statement class differs" (actual.class_ = class_);
  (match reason, actual.reason with
   | None, None -> ()
   | Some expected, Some value -> text expected value
   | _ -> failwith ("unexpected reason in statement:\n" ^ output root "statement"));
  absent root ".statement"

let pass root expected =
  run root 0;
  verdict root S.Pass None;
  finished root expected

let strip_times bytes =
  match String.split_on_char '\n' bytes with
  | header :: lines ->
    String.concat "\n" (header :: List.map (function
      | "" -> ""
      | line ->
        let index = String.index line ' ' in
        let time = String.sub line 0 index in
        check "noncanonical timestamp"
          (time <> "" && (time = "0" || time.[0] <> '0') &&
           String.for_all (function '0' .. '9' -> true | _ -> false) time);
        String.sub line (index + 1) (String.length line - index - 1)) lines)
  | [] -> assert false

let refused ?role root ~started message =
  run ?role root 1;
  verdict root S.Infrastructure_error (Some ("before the test: " ^ message));
  finished root (started @ [R.Refused message; End_of_run Infrastructure_error]);
  check "refused run started an environment" (stat (root / "work/start-seen") = None);
  if started <> [] then
    List.iter (fun stream -> text "" (output root stream))
      ["environment-box.stderr"; "environment-box.stdout";
       "environment-unused.stderr"; "environment-unused.stdout"]

let format_checks () =
  test "declaration and report numbers fit exactly in an OCaml int" (fun () ->
    let maximum = 4_611_686_018_427_387_903 in
    let value = ok (Test_declaration.read (declaration ~grace:maximum "witness")) in
    check "wrong greatest grace value" (value.grace_ms = maximum);
    let too_large =
      {|{:backend "fake" :environments [] :grace-ms 4611686018427387904 :limits {:depth 1 :memory-bytes 1 :processor-ms 1} :namespace "test.checks" :scenario "test-runner:checks" :soft-deadline-ms 1 :test "witness"}|}
      ^ "\n" in
    check "oversized declaration integer has the wrong refusal"
      (Test_declaration.read too_large = Error ":grace-ms: 4611686018427387904 is out of range");
    check "the largest report time or ordinal was refused"
      (R.read "test-report 1\n4611686018427387903 operation 4611686018427387903 sleep 1\n" =
       Ok ([(maximum, Operation (maximum, Sleep {milliseconds=1}))], false));
    check "oversized time did not give no time"
      (R.read "test-report 1\n4611686018427387904 called\n" = Error "line 2: no time");
    check "oversized ordinal did not give wrong fields"
      (R.read "test-report 1\n0 operation 4611686018427387904 sleep 1\n" = Error "line 2: wrong fields"));
  test "a cut report place preserves its line and column" (fun () ->
    let prefix = "source:" ^ String.make 4079 'x' in
    let event place = R.Frame {kind=Call; label="witness"; site=Some (place, 12, 34)} in
    let expected = "0 frame call \"witness\" \"" ^ prefix ^ "…:12:34\"\n" in
    text expected (R.line ~time:0 (event (prefix ^ "é:tail")));
    check "reader did not preserve the cut source and coordinates"
      (R.read ("test-report 1\n" ^ expected) = Ok ([(0, event (prefix ^ "…"))], false)))

let basic () =
  test "argument refused before creating outputs" (fun () ->
    temporary "usage" (fun root ->
      prepare root (declaration "witness");
      ordinary root;
      run ~role:"usage" root 2;
      text "error usage the runner takes no argument\n" (read (root / "stderr"));
      check "usage created results" (names (root / "out") = [])));
  test "pure pass writes the exact report, statement and both empty streams of every environment" (fun () ->
    temporary "pass" (fun root ->
      prepare root (declaration "witness");
      ordinary root;
      pass root [start "witness"; Called; Returned_event; End_of_run Pass];
      text {|test-report 1
start "test-runner:checks" "test.checks" "witness" "fake"
called
returned
end pass
|} (strip_times (output root "report"));
      text "test-statement 1\nclass pass\n" (output root "statement");
      let streams = ["environment-box.stderr"; "environment-box.stdout";
                     "environment-unused.stderr"; "environment-unused.stdout"] in
      List.iter (fun name -> text "" (output root name)) streams;
      check "unexpected result files"
        (List.sort String.compare (names (root / "out")) = streams @ ["report"; "statement"]);
      check "pure test started an environment" (stat (root / "work/start-seen") = None)));
  List.iter (fun (name, setup, started, message) ->
    test name (fun () ->
      temporary "refusal" (fun root ->
        prepare root (declaration "witness");
        ordinary root;
        setup root;
        refused root ~started:(if started then [start "witness"] else []) message)))
    [ "declaration absent", (fun root -> Unix.unlink (root / "in/declaration.sexp")), false,
      "declaration.sexp: No such file or directory";
      "declaration oversize", (fun root -> put root "in/declaration.sexp" (String.make 65_537 ' ')), false,
      "declaration.sexp: longer than 65536 bytes";
      "declaration reader", (fun root -> put root "in/declaration.sexp" ")\n"), false,
      "declaration.sexp: declaration.sexp:1:1: unexpected )";
      "declaration multiple values", (fun root -> put root "in/declaration.sexp" "{} {}\n"), false,
      "declaration.sexp: expected one value, found 2";
      "declaration not a map", (fun root -> put root "in/declaration.sexp" "[]\n"), false,
      "declaration.sexp: expected a map";
      "declaration missing key", (fun root -> put root "in/declaration.sexp" "{}\n"), false,
      "declaration.sexp: missing key :backend";
      "declaration unknown key", (fun root ->
        let valid = declaration "witness" in
        put root "in/declaration.sexp" (String.sub valid 0 (String.length valid - 2) ^ " :unknown nil}\n")), false,
      "declaration.sexp: unknown key :unknown";
      "declaration kind", (fun root -> put root "in/declaration.sexp"
        "{:backend nil :environments [] :grace-ms 1 :limits {} :namespace \"test.checks\" :scenario \"test-runner:checks\" :soft-deadline-ms 1 :test \"witness\"}\n"), false,
      "declaration.sexp: :backend: expected a string";
      "declaration limits", (fun root -> put root "in/declaration.sexp"
        "{:backend \"fake\" :environments [] :grace-ms 1 :limits {} :namespace \"test.checks\" :scenario \"test-runner:checks\" :soft-deadline-ms 1 :test \"witness\"}\n"), false,
      "declaration.sexp: missing key :limits :depth";
      "declaration noncanonical", (fun root -> put root "in/declaration.sexp" (" " ^ declaration "witness")), false,
      "declaration.sexp: not in canonical form";
      "declaration out of range", (fun root -> put root "in/declaration.sexp" (declaration ~soft:0 "witness")), false,
      "declaration.sexp: :soft-deadline-ms: 0 is out of range";
      "environment named log", (fun root -> put root "in/declaration.sexp" (declaration ~environments:{|["log"]|} "witness")), false,
      "declaration.sexp: :environments: \"log\" is not an environment name";
      "environment named clock", (fun root -> put root "in/declaration.sexp" (declaration ~environments:{|["clock"]|} "witness")), false,
      "declaration.sexp: :environments: \"clock\" is not an environment name";
      "host paths absent", (fun root -> Unix.unlink (root / "in/host-paths")), false,
      "host-paths: No such file or directory";
      "host paths refused", (fun root -> put root "in/host-paths" "test-host-paths 1\n/path"), false,
      "host-paths: truncated";
      "backend absent", (fun root -> put root "in/declaration.sexp" (declaration ~backend:"missing" "witness")), false,
      "backend \"missing\" is not in this runner, which has: aaa, fake";
      "backend open refused", (fun root -> put root "in/host-paths" "test-host-paths 1\n/refuse-open\000"), true,
      "backend fake: scripted open refusal";
      "no module", (fun root -> Unix.unlink (root / "in" / unit_path)), true,
      "load refusal: namespace test.checks cannot be found: no file modules/test/checks.sexp among the inputs of the run";
      "reader refusal", (fun root -> program_with root (kernel_only ^ ")\n")), true,
      "modules/test/checks.sexp:2:1: reader refusal: unexpected )";
      "analysis refusal", (fun root -> program_with root (kernel_only ^ "missing\n")), true,
      "modules/test/checks.sexp:2:1: analysis refusal: unresolved symbol: missing";
      "load refusal", (fun root -> program_with root "(ns test.checks {:sexp-lang/core false} (:require [test.helper]))\n"), true,
      "modules/test/checks.sexp:1:51: load refusal: namespace test.helper cannot be found: no file modules/test/helper.sexp among the inputs of the run";
      "top-level ordinary error", (fun root -> program_with root (kernel_only ^ "(throw (ex-info \"during load\" {}))\n")), true,
      "modules/test/checks.sexp:2:1: error :user: during load";
      "loading has no capabilities", (fun root -> program_with root (direct_native ^ "(n/log nil \"not written\")\n")), true,
      "modules/test/checks.sexp:2:1: error :type: log: argument 1: expected the log, got nil";
      "static native arity", (fun root -> program_with root (direct_native ^ "(def ^:test witness (fn* [] (n/now)))\n")), true,
      "modules/test/checks.sexp:2:29: analysis refusal: wrong number of arguments (0) passed to now";
      "unknown operation", (fun root -> program_with root (direct_native ^ "(def ^:test witness (fn* [] (n/unknown)))\n")), true,
      "modules/test/checks.sexp:2:30: analysis refusal: unresolved symbol: n/unknown";
      "no such test", (fun root -> program_with root kernel_only), true,
      "test.checks defines no witness";
      "unmarked", (fun root -> program_with root (kernel_only ^ "(def witness (fn* [] nil))\n")), true,
      "test.checks/witness is not a test";
      "not a function", (fun root -> program_with root (kernel_only ^ "(def ^:test witness nil)\n")), true,
      "test.checks/witness is not a function";
      "unknown parameter", (fun root ->
        core root; program_with root (standard ^ "(deftest witness [unknown] nil)\n")), true,
      "test.checks/witness: nothing is handed for the parameter unknown" ];
  List.iter (fun directory ->
    test ("step 8 refuses an existing " ^ directory) (fun () ->
      temporary "mkdir-refusal" (fun root ->
        prepare root (declaration "witness");
        ordinary root;
        let path = root / "work" / directory in
        mkdir path;
        refused ~role:"check-setup" root ~started:[start "witness"] ("mkdir " ^ path ^ ": File exists");
        check "backend opened before step 8 finished" (stat (root / "work/open-seen") = None))))
    ["backend"; "staging"];
  test "both step 8 directories are private before opening the backend" (fun () ->
    temporary "mkdir-modes" (fun root ->
      prepare root (declaration "witness");
      ordinary root;
      run ~role:"check-setup" root 0;
      text "opened" (read (root / "work/open-seen"));
      verdict root S.Pass None;
      finished root [start "witness"; Called; Returned_event; End_of_run Pass]));
  List.iter (fun (name, setup, path) ->
    test name (fun () -> temporary "cannot-report" (fun root ->
      prepare root (declaration "witness");
      ordinary root;
      setup root;
      run root 2;
      absent root "statement";
      let stderr = read (root / "stderr") in
      check ("unexpected report diagnostic: " ^ stderr)
        (String.starts_with ~prefix:("error report " ^ path ^ ": ") stderr))))
    [ "cannot create report", (fun root -> mkdir (root / "out/report")), "../out/report";
      "cannot create stream", (fun root -> mkdir (root / "out/environment-box.stdout")), "../out/environment-box.stdout";
      "cannot create statement", (fun root -> mkdir (root / "out/.statement")), "../out/.statement" ]

let classify_errors () =
  test "an empty error message is a failure without a statement reason" (fun () ->
    temporary "empty-reason" (fun root ->
      prepare root (declaration "witness");
      program_with root (kernel_only ^ "(def ^:test witness (fn* witness [] (throw (ex-info \"\" {}))))\n");
      run root 1;
      verdict root S.Failure None;
      finished root [
        start "witness"; Called;
        Error_event {category=":user"; message=""; data="{}"; place=Some (unit_path,2,37)};
        Frame {kind=Call; label="witness"; site=None}; End_of_run Failure]));
  test "an error with 65 frames reports 64 and one omitted" (fun () ->
    temporary "frame-bound" (fun root ->
      prepare root (declaration "witness");
      program_with root (kernel_only ^ {|
(def descend (fn* descend [n]
  (if (= n 0) (throw (ex-info "at the bottom" {})) [(descend (- n 1))])))
(def ^:test witness (fn* witness [] (descend 64)))
|});
      run root 1;
      verdict root S.Failure (Some "at the bottom");
      let frame = R.Frame {kind=Call; label="descend"; site=Some (unit_path,4,53)} in
      finished root ([
        start "witness"; Called;
        Error_event {category=":user"; message="at the bottom"; data="{}"; place=Some (unit_path,4,15)}]
        @ List.init 64 (fun _ -> frame)
        @ [Frames_omitted 1; End_of_run Failure])));
  test "an error with nine causes reports eight and one omitted" (fun () ->
    temporary "cause-bound" (fun root ->
      prepare root (declaration "witness");
      program_with root (kernel_only ^ {|
(def ^:test witness
  (fn* witness []
    (loop* [n 1 previous nil]
      (if (= n 10)
        (throw (ex-info "outer cause" {} previous))
        (recur (+ n 1) (ex-info "cause" {:ordinal n} previous))))))
|});
      run root 1;
      verdict root S.Failure (Some "outer cause");
      let causes = List.init 8 (fun index -> R.Cause {category=":user"; message="cause";
        data=Printf.sprintf "{:ordinal %d}" (9 - index); place=None}) in
      finished root ([
        start "witness"; Called;
        Error_event {category=":user"; message="outer cause"; data="{}"; place=Some (unit_path,7,9)};
        Frame {kind=Call; label="witness"; site=None}]
        @ causes @ [Causes_omitted 1; End_of_run Failure])));
  test "failing is reports the assertion, data and retained call site" (fun () ->
    temporary "assertion" (fun root ->
      prepare root (declaration "witness");
      core root;
      program_with root (standard ^ "(deftest witness [] (is (= 1 2)))\n");
      run root 1;
      verdict root S.Failure (Some "assertion failed: (= 1 2) (expected: 1, actual: 2)");
      match events root with
      | head :: Called :: Error_event {category=":test/failure"; message; data; place} :: _ ->
        check "start and end" (head = start "witness" && List.hd (List.rev (events root)) = R.End_of_run Failure);
        text "assertion failed: (= 1 2) (expected: 1, actual: 2)" message;
        text "{:actual 2 :expected 1 :form (= 1 2)}" data;
        check "assertion site" (place = Some (unit_path, 2, 21))
      | _ -> failwith (output root "report")));
  test "uncaught errors preserve data, location, traces, and their cause" (fun () ->
    temporary "cause" (fun root ->
      prepare root (declaration "witness");
      program_with root (kernel_only ^ {|
(def inner (fn* inner [] (throw (error :inner "cause" {:part 1}))))
(def ^:test witness
  (fn* witness []
    (try (inner)
      (catch :inner e
        (throw (error :outer "outer" {:part 2} e))))))
|});
      run root 1;
      verdict root S.Failure (Some "outer");
      finished root [
        start "witness"; Called;
        Error_event {category=":outer"; message="outer"; data="{:part 2}"; place=Some (unit_path,8,9)};
        Frame {kind=Call; label="witness"; site=None};
        Cause {category=":inner"; message="cause"; data="{:part 1}"; place=Some (unit_path,3,26)};
        Frame {kind=Call; label="inner"; site=Some (unit_path,6,10)};
        Frame {kind=Call; label="witness"; site=None};
        End_of_run Failure ]));
  test "error in a macro expansion records the expansion site" (fun () ->
    temporary "expansion" (fun root ->
      prepare root (declaration "witness");
      program_with root (kernel_only ^ {|
(def ^:macro wrap (fn* [body] body))
(def ^:test witness (fn* witness [] (wrap (throw (ex-info "expanded" {})))))
|});
      run root 1;
      verdict root S.Failure (Some "expanded");
      finished root [
        start "witness"; Called;
        Error_event {category=":user"; message="expanded"; data="{}"; place=Some (unit_path,4,43)};
        Frame {kind=Expansion; label="wrap"; site=Some (unit_path,4,37)};
        Frame {kind=Call; label="witness"; site=None};
        End_of_run Failure ]))

let operation ordinal event = R.Operation (ordinal, event)
let done_ ordinal outcome = R.Done (ordinal, outcome)
let start_box ordinal number =
  [operation ordinal (Start {environment="box"}); done_ ordinal (Started {start=number})]
let end_box ordinal number =
  [operation ordinal (End {environment="box"; start=number}); done_ ordinal Ok]
let read_box ordinal number path bytes =
  [operation ordinal (Read_file {environment="box"; start=number; path}); done_ ordinal (Read {bytes})]
let run_box ordinal number arguments =
  operation ordinal (Run {environment="box"; start=number; arguments})
let sleep ordinal milliseconds = operation ordinal (Sleep {milliseconds})
let range offset length : R.range = {offset; length}
let reply ordinal =
  done_ ordinal (Exited {status=0; stdout=range 0 2; stderr=range 0 0})

let scenario_fixture ?(soft = 15_000) ?(processor = 3000) name f =
  temporary "scenario" (fun root ->
    prepare root (declaration ~namespace:library_ns ~soft ~processor name);
    library root;
    f root)

let library_pass name expected =
  test name (fun () -> scenario_fixture name (fun root ->
    pass root ([library_start name; R.Called] @ expected @ [Returned_event; End_of_run Pass])))

let library_failure name reason prefix check_error =
  test name (fun () -> scenario_fixture name (fun root ->
    run root 1;
    verdict root S.Failure (Some reason);
    let report, finished = timed_report root in
    check "failure report unfinished" finished;
    let expected = library_start name :: R.Called :: prefix in
    let before, after = List.take (List.length expected) report, List.drop (List.length expected) report in
    check "wrong events before the error" (List.map snd before = expected);
    match List.map snd after |> List.rev with
    | End_of_run Failure :: ending -> check_error (List.rev ending)
    | _ -> failwith "missing end failure"))

let library_surface () =
  let module E = Sexp_eval in
  let module V = Sexp_value in
  let b = Sexp_budget.start ~now:Sys.time ~time_ms:5000. ~memory_bytes:128_000_000. ~max_depth:1000 in
  let find namespace =
    let name, source, bytes = match namespace with
      | "sexp-lang.core" -> "core", "modules/sexp-lang/core.sexp", None
      | "sexp-lang.test" -> "test", "modules/sexp-lang/test.sexp", None
      | "test.scenario" -> "", "modules/test/scenario.sexp", Some (read "modules/scenario.sexp")
      | "test.identity" -> "", "probe.sexp", Some {|(ns test.identity (:require [test.native :as n]
                                                                [test.scenario :as t]))
(def same [(= t/start n/start) (= t/end n/end) (= t/run n/run)
           (= t/read-file n/read-file) (= t/read-bytes n/read-bytes)
           (= t/directory n/directory) (= t/log n/log) (= t/now n/now) (= t/sleep n/sleep)])
|}
      | _ -> failwith ("unexpected library dependency " ^ namespace)
    in
    let bytes = match bytes with Some bytes -> bytes | None -> read (fixture / (name ^ ".sexp")) in
    Result.Ok {E.source; bytes; exports=V.Map.empty}
  in
  let eval = E.create b ~namespace:"probe.host"
    {E.resolver={find; visible=(fun ~requirer:_ ~required:_ -> Ok ())};
     interfaces=[Sexp_kernel.interface; Test_native.interface]} in
  let show = Sexp_printer.to_string b in
  (match E.load eval "test.identity" with E.Value _ -> () | _ -> failwith "cannot load the library identity probe");
  (match E.definition eval ~namespace:"test.identity" "same" with
   | Some {value=Some v; _} -> text "[true true true true true true true true true]" (show v)
   | _ -> failwith "no native identity result");
  List.iter (fun (name, args) ->
    match E.definition eval ~namespace:"test.scenario" name with
    | Some {metadata=Some m; private_=false; macro=false; _} ->
      let key name = V.Keyword {namespace=None; name} in
      (match V.Map.find b (key "doc") m with
       | Some (V.String description) -> check "empty :doc" (description <> "")
       | _ -> failwith (name ^ " has no docstring"));
      (match V.Map.find b (key "arglists") m with
       | Some value -> text args (show value)
       | None -> failwith (name ^ " lacks :arglists"))
    | _ -> failwith (name ^ " is not a public native binding"))
    [ "start", "([environment directories timeout])"; "end", "([started timeout])";
      "run", "([started command timeout])"; "read-file", "([started path timeout])";
      "read-bytes", "([started path timeout])"; "directory", "([started path])";
      "log", "([log message])"; "now", "([clock])"; "sleep", "([clock duration])" ];
  List.iter (fun name ->
    check (name ^ " should not be bound by the library")
      (E.definition eval ~namespace:"test.scenario" name = None)) ["begin-step"; "end-step"]

let environment_syntax () =
  List.iter (fun (binding, data) ->
    test ("invalid with-environment binding: " ^ binding) (fun () ->
      temporary "syntax" (fun root ->
        prepare root (declaration "witness");
        library root;
        program_with root
          ("(ns test.checks (:require [test.scenario :as t]))\n" ^
           "(def ^:test witness (fn* [] (t/with-environment " ^ binding ^ " nil)))\n");
        let b = Sexp_budget.start ~now:Sys.time ~time_ms:5000. ~memory_bytes:128_000_000. ~max_depth:1000 in
        let eval = Sexp_eval.create b ~namespace:"probe.host"
          {Sexp_eval.resolver=Test_runner.resolver ~inputs:(root / "in") b;
           interfaces=[Sexp_kernel.interface; Test_native.interface]} in
        match Sexp_eval.load eval unit_ns with
        | Sexp_eval.Error e ->
          let print = Sexp_printer.to_string b in
          text ":syntax" (print (Sexp_value.Keyword e.category));
          text "with-environment: expected [name environment directories timeout]" e.message;
          text data (print (Sexp_value.Map (e.data, Sexp_value.no_annotation)))
        | _ -> failwith "expected the with-environment syntax error")))
    [ "(e box {} 1)", "{:form (e box {} 1)}";
      "[e box {}]", "{:form [e box {}]}";
      "[e box {} 1 nil]", "{:form [e box {} 1 nil]}";
      "[ns/e box {} 1]", "{:form [ns/e box {} 1]}";
      "[42 box {} 1]", "{:form [42 box {} 1]}" ]

let library_checks () =
  test "scenario bindings are the nine natives, with documented argument lists" library_surface;
  environment_syntax ();
  library_pass "bindings"
    (start_box 1 1 @ start_box 2 2 @ read_box 3 2 "copy/sample" 8 @
     [operation 4 (Read_bytes {environment="box"; start=1; path="binary"}); done_ 4 (Read {bytes=2});
      run_box 5 2 {|["reply"]|}; reply 5; Log "bindings"; sleep 6 25; done_ 6 Ok] @
     end_box 7 1 @ end_box 8 2);
  library_pass "steps"
    [Log "name"; Step_begin "zeta"; Step_end ("zeta", Returned);
     Step_begin "alpha"; Step_begin "inner"; Step_end ("inner", Raised); Step_end ("alpha", Returned)];
  library_failure "step-assertion" "outer: inner: assertion failed: false"
    [Step_begin "outer"; Step_begin "inner"; Step_end ("inner", Raised); Step_end ("outer", Raised)]
    (function
     | Error_event {category=":test/failure"; message="outer: inner: assertion failed: false"; data="{:form false}"; _} :: frames ->
       check "assertion cause missing" (List.exists (function
         | R.Cause {category=":test/failure"; message="assertion failed: false"; data="{:form false}";
                    place=Some ("modules/test/scenario-test.sexp",33,23)} -> true
         | _ -> false) frames)
     | _ -> failwith "wrong step assertion error");
  library_pass "environment-return"
    ([R.Log "timeout"] @ start_box 1 1 @ [Log "body"] @ read_box 2 1 "sample" 8 @
     end_box 3 1 @ [Log "after"]);
  library_pass "environment-raise"
    (start_box 1 1 @ read_box 2 1 "sample" 8 @ end_box 3 1 @ [Log "caught"]);
  test "with-environment: stop failure replaces the error in flight" (fun () ->
    scenario_fixture "environment-end-raises" (fun root ->
      run ~role:"expire-stop" root 1;
      verdict root S.Failure (Some "end: not done after 1000 ms");
      let expected = [library_start "environment-end-raises"; R.Called] @ start_box 1 1 @
        [operation 2 (End {environment="box"; start=1});
         done_ 2 (Error {category=":test/timeout"; message="end: not done after 1000 ms"})] in
      let report = events root in
      check "end timeout event sequence" (List.take (List.length expected) report = expected);
      match List.drop (List.length expected) report with
      | Error_event {category=":test/timeout"; message="end: not done after 1000 ms";
                     data={|{:operation "end" :timeout-ms 1000}|}; _} :: frames ->
        check "wrong terminal class or unexpected cause"
          (List.hd (List.rev frames) = R.End_of_run Failure &&
           List.for_all (function R.Frame _ | End_of_run Failure -> true | _ -> false) frames)
      | _ -> failwith (output root "report")));
  List.iter (fun (name, reason, data, line) ->
    library_failure name reason [] (function
      | Error_event {category=":test/failure"; message; data=actual_data; place} :: frames ->
        text reason message;
        text data actual_data;
        check "succeeded should be located at its call"
          (place = Some ("modules/test/scenario-test.sexp",line,3));
        (match frames with
         | R.Frame {kind=Expansion; label="succeeded"; site} :: rest ->
           check "succeeded expansion site differs from its call" (site = place);
           check "unexpected succeeded call frame" (not (List.exists (function
             | R.Frame {kind=Call; label="succeeded"; _} -> true
             | _ -> false) rest))
         | _ -> failwith "first frame is not the succeeded expansion")
      | _ -> failwith "expected a succeeded error"))
    [ "succeeded-status", "the command exited with status 12",
      {|{:result {:exit 12 :signal nil :stderr ""}}|}, 94;
      "succeeded-signal", "the command was killed by signal 9",
      {|{:result {:exit nil :signal 9 :stderr nil}}|}, 97;
      "succeeded-stderr", "the command exited with status 3, standard error: because",
      {|{:result {:exit 3 :signal nil :stderr "because"}}|}, 100 ];
  test "succeeded: error includes the last 2000 characters of stderr" (fun () ->
    scenario_fixture "succeeded-tail" (fun root ->
      run root 1;
      let prefix = "the command exited with status 3, standard error: " in
      let message = prefix ^ String.concat "" (List.init 2000 (fun _ -> "é")) in
      match events root with
      | head :: Called :: Error_event {category=":test/failure"; message=actual; _} :: rest ->
        text message actual;
        check "wrong terminal class" (head = library_start "succeeded-tail" && List.hd (List.rev rest) = R.End_of_run Failure);
        verdict root S.Failure (Some (prefix ^ String.concat "" (List.init 1973 (fun _ -> "é")) ^ "…"))
      | _ -> failwith (output root "report")))

let environment_checks () =
  test "starts have fresh contents, exports are snapshots, and streams are per name across starts" (fun () ->
    temporary "isolation" (fun root ->
      prepare root (declaration ~environments:{|["box" "other"]|} "witness");
      core root;
      program_with root {|(ns test.checks (:require [sexp-lang.test :refer [deftest is]]
                                        [test.native :as n]))
(defn command [name]
  {:arguments [name] :directory "." :environment {} :input ""})
(deftest witness [other box]
  (let [first (n/start box {} 1000)
        second (n/start box {} 1000)
        dir (n/directory first ".")]
    (n/run first (command "mutate") 1000)
    (let [received (n/start other {"copy" dir} 1000)
          third (n/start box {} 1000)]
      (n/run first (command "again") 1000)
      (n/run received (command "other") 1000)
      (n/run third (command "reply") 1000)
      (is (= "again" (n/read-file first "sample" 1000)))
      (is (= "original" (n/read-file second "sample" 1000)))
      (is (= "changed" (n/read-file received "copy/sample" 1000)))
      (is (= "original" (n/read-file third "sample" 1000))))))
|};
      pass root ([start "witness"; Called] @ start_box 1 1 @ start_box 2 2 @
        [run_box 3 1 {|["mutate"]|}; done_ 3 (Exited {status=0; stdout=range 0 3; stderr=range 0 1});
         operation 4 (Start {environment="other"}); done_ 4 (Started {start=3})] @
        start_box 5 4 @
        [run_box 6 1 {|["again"]|}; done_ 6 (Exited {status=0; stdout=range 3 1; stderr=range 1 4});
         operation 7 (Run {environment="other"; start=3; arguments={|["other"]|}});
         done_ 7 (Exited {status=0; stdout=range 0 4; stderr=range 0 3});
         run_box 8 4 {|["reply"]|}; done_ 8 (Exited {status=0; stdout=range 4 2; stderr=range 5 0})] @
        read_box 9 1 "sample" 5 @ read_box 10 2 "sample" 8 @
        [operation 11 (Read_file {environment="other"; start=3; path="copy/sample"});
         done_ 11 (Read {bytes=7})] @ read_box 12 4 "sample" 8 @
        [Returned_event; End_of_run Pass]);
      text "one!ok" (output root "environment-box.stdout");
      text "etwo!" (output root "environment-box.stderr");
      text "them" (output root "environment-other.stdout");
      text "err" (output root "environment-other.stderr");
      text "original" (read (root / "in/environments/box/sample"))))

let exceptional_operations () =
  List.iter (fun (role, test_name, reason, suffix) ->
    test test_name (fun () -> temporary "operation-error" (fun root ->
      prepare root (declaration "witness");
      program_with root (direct_native ^ {|
(def command {:arguments ["reply"] :directory "." :environment {} :input nil})
(def ^{:test true :arglists '([box log])} witness
  (fn* witness [box log]
    (try (n/run (n/start box {} 1000) command 1000)
      (catch :default e (n/log log "caught"))
      (finally (n/log log "finally")))))
|});
      run ~role root 1;
      verdict root S.Infrastructure_error (Some reason);
      finished root ([start "witness"; Called] @ start_box 1 1 @ [run_box 2 1 {|["reply"]|}] @ suffix))))
    [ "lose-run", "lost operation beats catch and finally",
      "environment box#1 was lost: scripted loss",
      [done_ 2 Lost; Lost_event {environment="box"; start=1; diagnostic="scripted loss"}; End_of_run Infrastructure_error];
      "defect", "defect beats catch and finally", {|defect: Failure("scripted defect")|},
      [R.Defect {|Failure("scripted defect")|}; End_of_run Infrastructure_error] ];
  List.iter (fun catches ->
    test (if catches then "caught operation timeout passes" else "uncaught operation timeout fails") (fun () ->
      temporary "operation-timeout" (fun root ->
        prepare root (declaration "witness");
        let body = {|(n/run (n/start box {} 1000) {:arguments ["reply"] :directory "." :environment {} :input nil} 1000)|} in
        let body = if catches then
            "(try " ^ body ^ " (catch :test/timeout e (n/log log (ex-message e))))" else body in
        program_with root (direct_native ^
          "(def ^{:test true :arglists '([box log])} witness (fn* witness [box log] " ^ body ^ "))\n");
        let prefix = [start "witness"; R.Called] @ start_box 1 1 @
          [run_box 2 1 {|["reply"]|}; done_ 2 (Error {category=":test/timeout"; message="run: not done after 1000 ms"})] in
        run ~role:"expire-run" root (if catches then 0 else 1);
        if catches then (
          verdict root S.Pass None;
          finished root (prefix @ [Log "run: not done after 1000 ms"; Returned_event; End_of_run Pass]))
        else (
          verdict root S.Failure (Some "run: not done after 1000 ms");
          let report = events root in
          check "timeout operation events" (List.take (List.length prefix) report = prefix);
          match List.drop (List.length prefix) report with
          | [R.Error_event {category=":test/timeout"; message="run: not done after 1000 ms";
                            data={|{:operation "run" :timeout-ms 1000}|}; place=Some _};
             Frame {kind=Call; label="run"; _}; Frame {kind=Call; label="witness"; site=None};
             End_of_run Failure] -> ()
          | _ -> failwith (output root "report")))))
    [true; false]

let namespaces () =
  test "the import closure comes only from modules under in; edit a helper between runs" (fun () ->
    List.iter (fun value -> temporary "namespace" (fun root ->
      prepare root (declaration "witness");
      let requiring =
        "(ns test.checks {:sexp-lang/core false}\n  (:require [test.helper :refer [answer]] [test.native :as n]))\n" in
      program_with root (requiring ^
        "(def ^{:test true :arglists '([log])} witness (fn* [log] (n/log log answer)))\n");
      put root "work/modules/test/helper.sexp" "(ns test.helper {:sexp-lang/core false})\n(def answer \"outside\")\n";
      put root "in/helper.sexp" "(ns test.helper {:sexp-lang/core false})\n(def answer \"unmapped\")\n";
      match value with
      | None -> refused root ~started:[start "witness"]
        "modules/test/checks.sexp:2:13: load refusal: namespace test.helper cannot be found: no file modules/test/helper.sexp among the inputs of the run"
      | Some message ->
        put root "in/modules/test/helper.sexp"
          (Printf.sprintf "(ns test.helper {:sexp-lang/core false})\n(def answer %S)\n" message);
        pass root [start "witness"; Called; Log message; Returned_event; End_of_run Pass]))
      [None; Some "old"; Some "new"]);
  test "a standard-library namespace furnished as a fixture is not found outside run modules" (fun () ->
    temporary "repository-namespace" (fun root ->
      prepare root (declaration "witness");
      check "standard library fixture missing" (read (fixture / "test.sexp") <> "");
      put root "in/modules/sexp-lang/core.sexp" (read (fixture / "core.sexp"));
      program_with root (standard ^ "(deftest witness [] nil)\n");
      refused root ~started:[start "witness"]
        "modules/test/checks.sexp:1:27: load refusal: namespace sexp-lang.test cannot be found: no file modules/sexp-lang/test.sexp among the inputs of the run"))

let timeout_reason = "the soft deadline of 1500 ms was reached"

let loss_source = direct_native ^ {|
(def ^{:test true :arglists '([box])} witness
  (fn* witness [box]
    (n/run (n/start box {} 1000)
      {:arguments ["reply"] :directory "." :environment {} :input nil} 86400000)))
|}

let loss_reason = "environment box#1 was lost: scripted loss"

let loss_prefix =
  [start "witness"; Called] @ start_box 1 1 @
  [run_box 2 1 {|["reply"]|}]

let loss_ending diagnostic =
  [done_ 2 Lost; Lost_event {environment="box"; start=1; diagnostic};
   End_of_run Infrastructure_error]

let loss_events = loss_prefix @ loss_ending "scripted loss"

let deadlines () =
  List.iter (fun (name, role, class_, report_class, reason, outcome) ->
    test name (fun () ->
      temporary "open-deadline" (fun root ->
        prepare root (declaration ~soft:1500 "witness");
        (* There is no namespace file: neither outcome may try to load it. *)
        run ~role root 1;
        verdict root class_ (Some reason);
        finished root ([start "witness"; Soft_deadline] @ outcome @ [End_of_run report_class]);
        let report, _ = timed_report root in
        let time, _ = List.find (fun (_, event) -> event = R.Soft_deadline) report in
        check "open deadline reported early" (time >= 1500))))
    [ "deadline during successful backend open is a timeout before load",
      "deadline-open", S.Timeout, R.Timeout, timeout_reason, [];
      "deadline during failed backend open is still a refusal",
      "deadline-open-refused", S.Infrastructure_error, R.Infrastructure_error,
      "before the test: backend fake: scripted open refusal",
      [Refused "backend fake: scripted open refusal"] ];
  test "a loss returned past the deadline writes no soft-deadline event" (fun () ->
    temporary "loss-deadline" (fun root ->
      prepare root (declaration ~soft:1500 "witness");
      program_with root loss_source;
      run ~role:"lose-at-deadline" root 1;
      verdict root S.Infrastructure_error (Some loss_reason);
      finished root loss_events));
  List.iter (fun (name, body) ->
    test name (fun () ->
      scenario_fixture ~soft:1500 ~processor:6000 name (fun root ->
        run ~role:(if name = "deadline-start" then name else "ordinary") root 1;
        verdict root S.Timeout (Some timeout_reason);
        finished root ([library_start name; R.Called] @ body @ [End_of_run Timeout]);
        let report, _ = timed_report root in
        let time, _ = List.find (fun (_, event) -> event = R.Soft_deadline) report in
        check "soft deadline reported early" (time >= 1500);
        if name = "deadline-run" || name = "deadline-start" then
          text name (read (root / "work/backend/waited"));
        check "interrupted backend left a pending operation" (stat (root / "work/backend/pending") = None))))
    [ "deadline-sleep", start_box 1 1 @ [R.Step_begin "waiting"; sleep 2 86400000;
        Soft_deadline; done_ 2 Interrupted; Log "inner finally"] @ read_box 3 1 "sample" 8 @
        [run_box 4 1 {|["reply"]|}; reply 4] @ end_box 5 1;
      "deadline-run", start_box 1 1 @ [run_box 2 1 {|["wait"]|}; Soft_deadline;
        done_ 2 Interrupted; Log "run finally"] @ end_box 3 1;
      "deadline-start", [operation 1 (Start {environment="box"}); Soft_deadline;
        done_ 1 Interrupted; Log "start finally"];
      "deadline-compute", [R.Soft_deadline; Log "compute finally"] ];
  test "the soft deadline is armed during loading" (fun () ->
    temporary "load-deadline" (fun root ->
      prepare root (declaration ~soft:1500 ~processor:6000 "witness");
      program_with root (kernel_only ^ "(loop* [] (recur))\n");
      run root 1;
      verdict root S.Timeout (Some timeout_reason);
      finished root [start "witness"; Soft_deadline; End_of_run Timeout]));
  test "with SIGALRM blocked, backend expiration interrupts the operation" (fun () ->
    scenario_fixture ~soft:1500 ~processor:6000 "deadline-run" (fun root ->
      run ~role:"blocked-alarm" root 1;
      verdict root S.Timeout (Some timeout_reason);
      text "deadline-run" (read (root / "work/backend/waited"));
      check "interrupted backend left a pending operation" (stat (root / "work/backend/pending") = None);
      finished root ([library_start "deadline-run"; Called] @ start_box 1 1 @
        [run_box 2 1 {|["wait"]|}; Soft_deadline; done_ 2 Interrupted; Log "run finally"] @
        end_box 3 1 @ [End_of_run Timeout])));
  List.iter (fun (name, role) -> test name (fun () ->
    temporary "deadline-boundary" (fun root ->
      prepare root (declaration ~soft:1500 ~processor:6000 "witness");
      program_with root (direct_native ^ {|
(def ^{:test true :arglists '([box])} witness
  (fn* witness [box]
    (n/run (n/start box {} 1000)
      {:arguments ["at-deadline"] :directory "." :environment {} :input nil} 86400000)))
|});
      run ~role root 1;
      verdict root S.Timeout (Some timeout_reason);
      text "success at deadline" (read (root / "work/backend/boundary"));
      let actual, complete = timed_report root in
      let actual = List.map snd actual in
      let prefix = [start "witness"; R.Called] @ start_box 1 1 @ [run_box 2 1 {|["at-deadline"]|}] in
      check "missing operation or wrong terminal class" (complete && List.take (List.length prefix) actual = prefix &&
        List.hd (List.rev actual) = R.End_of_run Timeout);
      check "expected exactly one soft deadline" (List.filter ((=) R.Soft_deadline) actual = [R.Soft_deadline]))))
    ["a successful backend result at the soft-deadline boundary is a timeout", "ordinary";
     "with SIGALRM blocked, success at the boundary still times out", "blocked-alarm"];
  List.iter (fun (role, reason, suffix) ->
    test (role ^ " during grace takes precedence over timeout") (fun () ->
      temporary "grace-priority" (fun root ->
        prepare root (declaration ~soft:1500 ~processor:6000 "witness");
        program_with root (direct_native ^ {|
(def ^{:test true :arglists '([box clock])} witness
  (fn* witness [box clock]
    (let* [e (n/start box {} 1000)]
      (try (n/sleep clock 86400000)
        (finally
          (n/run e {:arguments ["reply"] :directory "." :environment {} :input nil} 1000))))))
|});
        run ~role root 1;
        verdict root S.Infrastructure_error (Some reason);
        finished root ([start "witness"; Called] @ start_box 1 1 @
          [sleep 2 86400000; Soft_deadline; done_ 2 Interrupted; run_box 3 1 {|["reply"]|}] @
          suffix @ [End_of_run Infrastructure_error]))))
    [ "lose-run", "environment box#1 was lost: scripted loss",
      [done_ 3 Lost; Lost_event {environment="box"; start=1; diagnostic="scripted loss"}];
      "defect", {|defect: Failure("scripted defect")|}, [R.Defect {|Failure("scripted defect")|}] ]

let memory_body =
  (* Retain successively double-sized strings so memory grows in a few
     calls rather than racing the processor limit through a long loop. *)
  {|(loop* [chunk "0123456789" held ()]
      (recur (str chunk chunk) (conj held chunk)))|}

let limits () =
  test "evaluation creation can exhaust memory before the load" (fun () ->
    temporary "before-load-limit" (fun root ->
      (* A one-byte budget cannot make an evaluation. With no module file, a
         lookup would instead give a load refusal. *)
      prepare root (declaration ~memory:1 "witness");
      run root 1;
      verdict root S.Infrastructure_error (Some "the evaluation exhausted its memory limit");
      finished root [start "witness"; Limit Memory; End_of_run Infrastructure_error]));
  List.iter (fun (name, kind, body, depth, memory, processor) ->
    test ("evaluation " ^ name ^ " limit") (fun () ->
      temporary "limit" (fun root ->
        prepare root (declaration ~depth ~memory ~processor "witness");
        program_with root (direct_native ^
          "(def recurse (fn* recurse [] [(recurse)]))\n" ^
          "(def ^{:test true :arglists '([log])} witness\n" ^
          "  (fn* witness [log]\n" ^
          "    (try " ^ body ^ " (catch :default e (n/log log \"caught\"))\n" ^
          "      (finally (n/log log \"finally\")))))\n");
        run root 1;
        verdict root S.Infrastructure_error (Some ("the evaluation exhausted its " ^ name ^ " limit"));
        finished root [start "witness"; Called; Limit kind; End_of_run Infrastructure_error])))
    [ "time", R.Time, "(loop* [] (recur))", 1000, 100_000_000, 125;
      "memory", R.Memory, memory_body, 1000, 8_000_000, 60_000;
      "depth", R.Depth, "(recurse)", 80, 100_000_000, 5000 ];
  test "waiting on a command is not evaluation processor time" (fun () ->
    temporary "processor-clock" (fun root ->
      prepare root (declaration ~processor:400 "witness");
      program_with root (direct_native ^ {|
(def ^{:test true :arglists '([box])} witness
  (fn* witness [box]
    (n/run (n/start box {} 1000)
      {:arguments ["slow-reply"] :directory "." :environment {} :input nil} 5000)))
|});
      pass root ([start "witness"; Called] @ start_box 1 1 @
        [run_box 2 1 {|["slow-reply"]|}; reply 2; Returned_event; End_of_run Pass])));
  test "loading counts toward the evaluation budget" (fun () ->
    temporary "load-limit" (fun root ->
      prepare root (declaration ~processor:125 "witness");
      program_with root (kernel_only ^ "(loop* [] (recur))\n");
      run root 1;
      verdict root S.Infrastructure_error (Some "the evaluation exhausted its time limit");
      finished root [start "witness"; Limit Time; End_of_run Infrastructure_error]))

let fields ?(modules = []) ~deadline_ms ~memory_bytes () =
  let input ?(executable = false) path : Test_run.input = {path; executable} in
  ok (Test_run.make {
    program="runner"; arguments=["ordinary"];
    inputs=[input ~executable:true "runner"; input "declaration.sexp"; input "host-paths";
            input ~executable:true "environments/box/sample"; input "environments/box/binary"]
           @ List.map input modules;
    environment=[]; deadline_ms; memory_bytes; states_class=true;
    result_files=["environment-box.stderr"; "environment-box.stdout";
                  "environment-unused.stderr"; "environment-unused.stdout"; "report"] })

let supervised ~modules ~deadline_ms ~memory_bytes setup inspect =
  temporary "supervised" (fun work_path ->
    let work = ok (Test_work.acquire work_path) in
    Fun.protect ~finally:(fun () -> ignore (ok (Test_work.remove work)); Test_work.release work)
      (fun () ->
        let run_dir = ok (Test_work.prepare work) in
        let root = Test_work.run_path run_dir in
        put root "in/runner" (read executable);
        Unix.chmod (root / "in/runner") 0o700;
        setup root;
        let result = Test_run.run run_dir (fields ~modules ~deadline_ms ~memory_bytes ()) in
        inspect root result;
        ok (Test_work.remove work);
        check "supervised run directory was not removed" (stat root = None)))

let supervised_checks () =
  test "supervisor kills a finally that outlasts grace and classifies timeout" (fun () ->
    supervised ~deadline_ms:3500 ~memory_bytes:256_000_000
      ~modules:["modules/sexp-lang/core.sexp"; "modules/sexp-lang/test.sexp";
                "modules/test/scenario.sexp"; "modules/test/scenario-test.sexp"]
      (fun root -> prepare root (declaration ~namespace:library_ns ~soft:1500 "deadline-hard"); library root)
      (fun root result ->
        check "supervisor did not report deadline and timeout"
          (result.Test_run.class_ = Timeout && result.ending = Deadline &&
           result.reason = Some "the program had not ended after 3500 ms");
        unfinished root [library_start "deadline-hard"; Called; sleep 1 86400000;
                         Soft_deadline; done_ 1 Interrupted; Log "hard finally"; sleep 2 86400000];
        let bytes = output root "report" in
        let original = timed_report root in
        check "reader did not drop the partly written event"
          (ok (R.read (bytes ^ "3500 log \"cut")) = original)));
  test "the process memory bound is infrastructure error, not evaluation failure" (fun () ->
    supervised ~deadline_ms:8000 ~memory_bytes:48_000_000 ~modules:[unit_path]
      (fun root ->
        prepare root (declaration ~memory:1_000_000_000 ~processor:60_000 "witness");
        program_with root (kernel_only ^ "(def ^:test witness (fn* witness [] " ^ memory_body ^ "))\n"))
      (fun root result ->
        check "expected infrastructure error from process memory" (result.Test_run.class_ = Infrastructure_error);
        check "runner never called the procedure under the process bound" (List.mem R.Called (events root));
        match result.ending, List.rev (events root) with
        | Exited 1, End_of_run Infrastructure_error :: Defect "Out of memory" :: _ -> ()
        | Signaled 6, _ | Exited 2, _ ->
          let _, finished = timed_report root in
          check "fatal memory exhaustion left a finished report" (not finished);
          absent root "statement"
        | _ -> failwith ("did not observe OCaml allocation failure:\n" ^ output root "report")))

let kill_case kind =
  let cases =
    let native body =
       "(def ^{:test true :arglists '([box clock log])} witness (fn* witness [box clock log] " ^ body ^ "))\n" in
     let live after = native ("(let* [e (n/start box {} 86400000)] " ^ after ^ ")") in
     let after events = native ("(do " ^ events ^ " (loop* [] (recur)))") in
     [ "load", "(loop* [] (recur))\n", [];
       "start", native "(n/start box {} 86400000)", [Called; operation 1 (Start {environment="box"})];
       "run", live {|(n/run e {:arguments ["reply"] :directory "." :environment {} :input nil} 86400000)|},
       [R.Called] @ start_box 1 1 @ [run_box 2 1 {|["reply"]|}];
       "read", live "(n/read-file e \"sample\" 86400000)",
       [R.Called] @ start_box 1 1 @ [operation 2 (Read_file {environment="box"; start=1; path="sample"})];
       "read-bytes", live "(n/read-bytes e \"sample\" 86400000)",
       [R.Called] @ start_box 1 1 @ [operation 2 (Read_bytes {environment="box"; start=1; path="sample"})];
       "export", live "(n/start box {\"copy\" (n/directory e \".\")} 86400000)",
       [R.Called] @ start_box 1 1 @ [operation 2 (Start {environment="box"})];
       "stop", live "(n/end e 86400000)",
       [R.Called] @ start_box 1 1 @ [operation 2 (End {environment="box"; start=1})];
       "sleep", native "(n/sleep clock 86400000)", [Called; sleep 1 86400000];
       "hard", native {|(try (n/sleep clock 86400000)
          (finally (n/log log "hard finally") (n/sleep clock 86400000)))|},
       [Called; sleep 1 86400000; Soft_deadline; done_ 1 Interrupted; Log "hard finally"; sleep 2 86400000];
       "log", after {|(n/log log "last log")|}, [Called; Log "last log"];
       "step-begin", after {|(n/begin-step log "paused")|}, [Called; Step_begin "paused"];
       "step-end", after {|(n/begin-step log "paused") (n/end-step log "paused" :returned)|},
       [Called; Step_begin "paused"; Step_end ("paused", Returned)] ]
  in
  let _, body, suffix = List.find (fun (name, _, _) -> kind = name) cases in
  body, start "witness" :: suffix

let write_fault_source = direct_native ^ {|
(def ^{:test true :arglists '([box clock log])} witness
  (fn* witness [box clock log]
    (try
      (n/begin-step log "fault")
      (n/start box {} 1000)
      (n/sleep clock 86400000)
      (finally (n/start box {} 1000)))))
|}

let external_prepare kind root =
  if kind = "write-fault" then (
    prepare root (declaration ~soft:1500 "witness");
    program_with root write_fault_source)
  else if kind = "load-refusal" then (
    prepare root (declaration ~soft:1500 "witness");
    program_with root (kernel_only ^ "missing\n"))
  else if kind = "reply" then (
    prepare root (declaration ~soft:1500 "witness");
    program_with root loss_source)
  else (
    let body, _ = kill_case kind in
    let soft = if kind = "hard" then 1500 else 30_000 in
    prepare root (declaration ~soft ~processor:20_000 "witness");
    program_with root (direct_native ^ body))

let external_killed kind root =
  let _, expected = kill_case kind in
  unfinished root expected;
  if kind = "run" then text "partial output" (output root "environment-box.stdout");
  let paths = ["environment-box.stderr"; "environment-box.stdout";
               "environment-unused.stderr"; "environment-unused.stdout"; "report"] in
  let files = List.map (fun path -> path, Test_run.Present (root / "out" / path)) paths in
  check "unexpected classification for external SIGKILL"
    (Test_run.classify (fields ~deadline_ms:30000 ~memory_bytes:256_000_000 ())
       (Signaled 9) Missing files =
     (Infrastructure_error, Some "the program was killed by signal 9 without a statement"))

let external_write_failure event root =
  let before = [start "witness"; Called] in
  let expected, starts = match event with
    | "step-begin" -> before, []
    | "operation" -> before @ [Step_begin "fault"], []
    | "soft-deadline" -> before @ [Step_begin "fault"] @ start_box 1 1 @ [sleep 2 86400000],
                         ["backend-start-environment-1"]
    | _ -> failwith ("unknown fault site: " ^ event)
  in
  unfinished root expected;
  text "error report ../out/report: No space left on device\n" (read (root / "stderr"));
  let markers = names (root / "work") |> List.filter (String.starts_with ~prefix:"backend-start-")
    |> List.sort String.compare in
  check "a backend operation reached setup after the failed write" (markers = starts)

let external_load_refusal moment root =
  let message = "modules/test/checks.sexp:2:1: analysis refusal: unresolved symbol: missing" in
  let deadline = match moment with
    | "before" -> []
    | "after" -> [R.Soft_deadline]
    | _ -> failwith "expected before or after"
  in
  verdict root S.Infrastructure_error (Some ("before the test: " ^ message));
  finished root ([start "witness"] @ deadline @ [Refused message; End_of_run Infrastructure_error]);
  check "refused load started an environment" (stat (root / "work/start-seen") = None)

let external_loss root =
  verdict root S.Infrastructure_error (Some loss_reason);
  finished root loss_events

let external_stream_write mode root =
  match mode with
  | "control" ->
    verdict root S.Pass None;
    finished root (loss_prefix @ [reply 2; Returned_event; End_of_run Pass]);
    text "ok" (output root "environment-box.stdout")
  | "stream-only" ->
    verdict root S.Infrastructure_error
      (Some "environment box#1 was lost: write: No space left on device");
    finished root (loss_prefix @ loss_ending "write: No space left on device");
    text "" (read (root / "stderr"))
  | "stream-and-report" ->
    unfinished root loss_prefix;
    text "error report ../out/report: No space left on device\n" (read (root / "stderr"))
  | _ -> failwith ("unknown stream write case: " ^ mode)

let append descriptor bytes =
  let rec write offset =
    if offset <> String.length bytes then
      let count = Unix.write_substring descriptor bytes offset (String.length bytes - offset) in
      if count = 0 then failwith "zero-byte stream write" else write (offset + count)
  in
  write 0

let child role =
  let hold_alarm = role = "blocked-alarm" || role = "lose-at-deadline" in
  let check_held_alarm () =
    if hold_alarm then
      check "runner unblocked the deliberately held SIGALRM"
        (List.mem Sys.sigalrm (Unix.sigprocmask Unix.SIG_BLOCK []))
  in
  let park until =
    write "kill-ready" "";
    wait_until until;
    Result.Error B.Expired
  in
  let parked_operation root name until =
    let backend = Filename.dirname root in
    let marker = backend / "pending" in
    write marker "";
    write (backend / "waited") name;
    wait_until until;
    Unix.unlink marker;
    Result.Error B.Expired
  in
  let open_ (context : B.context) : (unit, string) result =
    if context.hidden = ["/refuse-open"] then Error "scripted open refusal"
    else (
      check_held_alarm ();
      check "backend context has wrong root" (context.run = Unix.realpath "..");
      check "backend context has wrong work directory"
        (context.directory = Unix.realpath "." / "backend");
      check "backend directory is not empty" (names context.directory = []);
      check "incorrect hidden paths" (context.hidden = ["/first"; "/second"]);
      check "incorrect path for box contents"
        (context.contents "box" = Some (context.run / "in/environments/box"));
      check "incorrect path for empty contents" (context.contents "unused" = None);
      if role = "check-setup" then (
        write "open-seen" "opened";
        List.iter (fun path ->
          let info = Unix.lstat path in
          check (path ^ " is not a private directory") (info.st_kind = Unix.S_DIR && info.st_perm = 0o700))
          [context.directory; context.run / "work/staging"]);
      if role = "kill-load" then write "kill-ready" "";
      if role = "deadline-open" || role = "deadline-open-refused" then (
        (* Simulate an open that spans the 1.5 s runner deadline. The report
           must still contain only start while the backend is opening. *)
        wait_until (now () +. 1.6);
        check "deadline was reported inside open_"
          (events context.run = [start "witness"]));
      if role = "deadline-open-refused" then Error "scripted open refusal" else Ok ())
  in
  let start call proceed : (unit, B.failure) result =
    match call with
    | F.Start {root; until; _} ->
      if role = "write-fault" then write ("backend-start-" ^ Filename.basename root) "called";
      write "../work/start-seen" "";
      if role = "kill-start" then park until
      else if role = "deadline-start" then parked_operation root "deadline-start" until
      else proceed ()
    | _ -> assert false
  in
  let run call : F.command_reply =
    check_held_alarm ();
    match call with
    | F.Run {root; command; until; _} ->
      let exited out err =
        F.reply ~stdout:out ~stderr:err (Result.Ok (B.Exited 0))
      in
      (match role, command.arguments with
       | "kill-run", _ ->
         {stdout_bytes="partial output"; stderr_bytes="";
          finish=(fun () -> wait_until until; Error B.Expired)}
       | "lose-run", _ -> F.reply (Error (B.Lost "scripted loss"))
       | "lose-at-deadline", _ ->
         (* A pending blocked alarm proves we reached the deadline without
            letting its handler report it before the backend returns Lost. *)
         wait_until (until +. 0.100);
         check "soft deadline alarm is not pending" (List.mem Sys.sigalrm (Unix.sigpending ()));
         F.reply (Error (B.Lost "scripted loss"))
       | "defect", _ -> failwith "scripted defect"
       | "expire-run", _ -> wait_until until; F.reply (Error B.Expired)
       | _, ["reply"] -> exited "ok" ""
       | _, ["slow-reply"] -> wait_until (min until (now () +. 1.3)); exited "ok" ""
       | _, ["at-deadline"] ->
         (* Return the already available successful result just as the runner
            receives SIGALRM. An unset timer cannot satisfy this rendezvous. *)
         (if role = "blocked-alarm" then
            (* The result is ready. Allow two milliseconds past [until] to
               model its handover across a millisecond clock boundary. *)
            wait_until (until +. 0.002)
          else
            match Unix.select [] [] [] 8. with
            | _ -> failwith "no alarm at the return boundary"
            | exception Unix.Unix_error (Unix.EINTR, _, _) -> ());
         write (Filename.dirname root / "boundary") "success at deadline";
         exited "ok" ""
       | _, ["wait"] -> F.reply (parked_operation root "deadline-run" until)
       | _, ["mutate"] -> write (root / "sample") "changed"; exited "one" "e"
       | _, ["again"] -> write (root / "sample") "again"; exited "!" "two!"
       | _, ["other"] -> exited "them" "err"
       | _ -> failwith "unscripted command")
    | _ -> assert false
  in
  let read call proceed : (string, B.failure) result =
    match call with
    | F.Read {until; _} when role = "kill-read" || role = "kill-read-bytes" -> park until
    | _ -> proceed ()
  in
  let export call proceed : (unit, B.failure) result =
    match call with
    | F.Export {until; _} when role = "kill-export" -> park until
    | _ -> proceed ()
  in
  let stop call proceed : (unit, B.failure) result =
    match call with
    | F.Stop {until; _} when role = "expire-stop" -> wait_until until; Error B.Expired
    | F.Stop {until; _} when role = "kill-stop" -> park until
    | _ -> proceed ()
  in
  let backend, _ = F.create {open_; start; run; read; export; stop} in
  let extra, _ = F.create ~name:"aaa" F.script in
  if role = "trace-child" then append Unix.stderr "runner trace starts here\n";
  if hold_alarm then ignore (Unix.sigprocmask Unix.SIG_BLOCK [Sys.sigalrm]);
  Test_runner.main ~backends:[backend; extra] (if role = "usage" then ["extra"] else [])

(* This check takes the tracer explicitly: native build-test actions have no
   declared strace toolchain. The child marker excludes dynamic-loader I/O. *)
let trace runner_tracer =
  temporary "trace" (fun root ->
    prepare root (declaration "witness");
    ordinary root;
    let trace_path = root / "trace" and tracer = Unix.realpath runner_tracer in
    let command = tracer,
      [|tracer; "-qq"; "-yy"; "-s"; "512"; "-o"; trace_path;
        "-e"; "trace=open,openat,openat2,creat,mkdir,mkdirat,unlink,unlinkat,rename,renameat,renameat2,read,pread64,readv,write,pwrite64,writev";
        executable; "trace-child"|] in
    let status = launch ~command root in
    check ("trace child failed: " ^ read (root / "stderr")) (status = Unix.WEXITED 0);
    text "runner trace starts here\n" (read (root / "stderr"));
    let path_below directory path =
      path = root / directory || String.starts_with ~prefix:(root / directory ^ "/") path
    in
    let has fragment line =
      let n = String.length fragment in
      let rec search i = i + n <= String.length line &&
        (String.sub line i n = fragment || search (i + 1)) in
      search 0
    in
    let descriptor_path s =
      match String.index_opt s '<', String.index_opt s '>' with
      | Some a, Some b when a < b -> Some (String.sub s (a + 1) (b - a - 1))
      | _ -> None
    in
    let resolve directory path =
      let absolute = if Filename.is_relative path then directory / path else path in
      let stack = List.fold_left (fun stack -> function
        | "" | "." -> stack
        | ".." -> (match stack with [] -> [] | _ :: rest -> rest)
        | name -> name :: stack) [] (String.split_on_char '/' absolute) in
      "/" ^ String.concat "/" (List.rev stack)
    in
    let paths line =
      let rec paths = function
        | before :: path :: rest ->
          let base = Option.value (descriptor_path before) ~default:(root / "work") in
          resolve base path :: paths rest
        | _ -> []
      in
      paths (String.split_on_char '"' line)
    in
    let may_write path = path_below "work" path || path_below "out" path in
    let may_read path =
      may_write path ||
      List.mem path (List.map (( / ) root)
        ["in"; "in/declaration.sexp"; "in/host-paths"; "in/modules"; "in/modules/test"; "in/" ^ unit_path])
    in
    let starts names line = List.exists (fun name -> String.starts_with ~prefix:(name ^ "(") line) names in
    let trace_lines = String.split_on_char '\n' (read trace_path) in
    let marker line = String.starts_with ~prefix:"write(2<" line &&
      String.ends_with ~suffix:"\"runner trace starts here\\n\", 25) = 25" line in
    let lines = List.drop_while (fun line -> not (marker line)) trace_lines in
    check "trace lacks the runner boundary" (lines <> []);
    let lines = List.tl lines in
    List.iter (fun line ->
      if starts ["open"; "openat"; "openat2"; "creat"] line then (
        let writing = starts ["creat"] line ||
          List.exists (fun flag -> has flag line) ["O_WRONLY"; "O_RDWR"; "O_CREAT"; "O_TRUNC"] in
        let allowed path =
          if writing then may_write path && path <> root / "out/statement" else may_read path
        in
        check ("out-of-run open: " ^ line) (match paths line with [path] -> allowed path | _ -> false);
        (* With -yy, successful opens carry the resolved pathname after the
           return fd. Check that as well as the access mode of the open. *)
        let result =
          match String.rindex_opt line '=' with
          | Some i -> String.trim (String.sub line (i + 1) (String.length line - i - 1))
          | None -> failwith ("cannot read traced open: " ^ line)
        in
        match descriptor_path result with
        | Some path -> check ("out-of-run open: " ^ line) (allowed path)
        | None -> check ("undecoded successful open: " ^ line) (String.starts_with ~prefix:"-1 " result))
      else if starts ["write"; "writev"; "pwrite64"] line then (
        match descriptor_path line with
        | Some path -> check ("out-of-run write: " ^ line) (may_write path && path <> root / "out/statement")
        | None -> failwith ("cannot locate traced write: " ^ line))
      else if starts ["read"; "readv"; "pread64"] line then (
        match descriptor_path line with
        | Some path -> check ("out-of-run read: " ^ line) (may_read path)
        | None -> failwith ("cannot locate traced read: " ^ line))
      else if starts ["mkdir"; "mkdirat"; "unlink"; "unlinkat"; "rename"; "renameat"; "renameat2"] line then (
        let paths = paths line in
        check ("out-of-run path mutation: " ^ line)
          (paths <> [] && List.for_all may_write paths)))
      lines;
    List.iter (fun stream ->
      let path = root / "out" / stream in
      let opens = List.filter (fun line ->
        starts ["open"; "openat"; "openat2"; "creat"] line && paths line = [path]) lines in
      match opens with
      | [line] -> check ("stream was not opened to read and append: " ^ line)
                    (has "O_RDWR" line && has "O_APPEND" line)
      | _ -> failwith ("expected one open of " ^ stream))
      ["environment-box.stderr"; "environment-box.stdout";
       "environment-unused.stderr"; "environment-unused.stdout"];
    let from_end = List.drop_while (fun line -> not (starts ["write";"writev"] line &&
      descriptor_path line = Some (root / "out/report") && has " end pass\\n" line)) lines in
    check "no final report write in trace" (from_end <> []);
    let publishes line = starts ["rename";"renameat";"renameat2"] line &&
      paths line = [root / "out/.statement"; root / "out/statement"] in
    check "statement was not renamed after the report's end" (List.exists publishes (List.tl from_end));
    check "statement was renamed more than once" (List.length (List.filter publishes lines) = 1);
    verdict root S.Pass None;
    finished root [start "witness"; Called; Returned_event; End_of_run Pass])

let () =
  match Array.to_list Sys.argv with
  | [_; "external-prepare"; kind; root] -> external_prepare kind root
  | [_; "external-killed"; kind; root] -> external_killed kind root
  | [_; "external-write-failure"; event; root] -> external_write_failure event root
  | [_; "external-load-refusal"; moment; root] -> external_load_refusal moment root
  | [_; "external-loss"; root] -> external_loss root
  | [_; "external-stream-write"; mode; root] -> external_stream_write mode root
  | [_; "trace-check"; tracer] -> test "trace run file accesses and publication order" (fun () -> trace tracer); finish ()
  | [_; role] -> child role
  | [_] ->
    format_checks (); basic (); classify_errors (); library_checks (); environment_checks ();
    exceptional_operations (); namespaces (); deadlines (); limits ();
    supervised_checks (); finish ()
  | _ -> failwith "expected a test role or trace-check STRACE"
