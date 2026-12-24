open Test_support
module Tools = Test_support.Request_tools
module Plan = Test_plan
module Request = Test_request

let mkdir path = Unix.mkdir path 0o700
let sorted = List.sort String.compare
let capability = "linux-process"
let runner_bytes = lazy (read "tests/fixtures/request/runner.sh")
let runner_ref () = Store.hash_bytes (Lazy.force runner_bytes)
let statement_pass = "test-statement 1\nclass pass\n"
let statement_failure = "test-statement 1\nclass failure\nreason wrong answer\n"
let statement_timeout = "test-statement 1\nclass timeout\n"
let statement_broken = "test-statement 1\nclass pas"

type fixture = {
  directory : string;
  request : Plan.request;
  control : string;
  passes : string;
  core : string;
  testing : string;
}

let source f project = f.request.workspace / "system" / project / "tests/modules/cases.sexp"
let test_file f project = f.request.workspace / "system" / project / "test.sexp"
let work_run f = f.request.work / "run"
let runner_log f = f.directory / "runner-calls"

let setup directory =
  let workspace = directory / "workspace" and control = directory / "tools" in
  List.iter (fun path -> mkdir (directory / path))
    ["workspace"; "workspace/foundation"; "workspace/foundation/lexicon";
     "workspace/foundation/lexicon/modules"; "workspace/system"; "workspace/system/vocabulary";
     "workspace/system/vocabulary/modules"; "workspace/system/alpha"; "workspace/system/omega";
     "workspace/system/plain"; "workspace/system/alpha/tests"; "workspace/system/omega/tests";
     "workspace/system/alpha/tests/modules"; "workspace/system/omega/tests/modules";
     "tools"; "work"];
  List.iter (fun (path, project, product) ->
    write (workspace / path / "build.sexp")
      (Printf.sprintf "(ns build {:project %S :product %S})\n" project product))
    ["foundation/lexicon", "lexicon", "sexp-lang"; "system/vocabulary", "vocabulary", "test";
     "system/alpha", "alpha", "alpha"; "system/omega", "omega", "omega";
     "system/plain", "plain", "plain"];
  let core = read "tests/fixtures/sexp-lang/core.sexp" in
  let testing = read "tests/fixtures/sexp-lang/test.sexp" in
  write (workspace / "foundation/lexicon/modules/core.sexp") core;
  write (workspace / "foundation/lexicon/modules/test.sexp") testing;
  write (workspace / "system/vocabulary/modules/core.sexp") (read "modules/core.sexp");
  let hlab_build = control / "hlab-build" and hlab_package = control / "hlab-package" in
  let executable = Unix.realpath Sys.executable_name in
  Unix.symlink executable hlab_build;
  Unix.symlink executable hlab_package;
  write (control / "calls") "";
  let request : Plan.request = {
    configuration = directory / "test config"; workspace; hlab_build; hlab_package;
    revision = String.make 40 'a';
    build_config = directory / "build config"; package_config = directory / "package config";
    store = directory / "store"; index = directory / "engine index";
    scratch = directory / "engine scratch"; trace = directory / "engine trace";
    work = directory / "work";
  } in
  let f = {directory; request; control; passes = directory / "passes"; core; testing} in
  write (runner_log f) "";
  f

let with_fixture name run =
  test name (fun () ->
    let path = Filename.temp_file ~temp_dir:(Sys.getcwd ()) "request-" ".test" in
    Unix.unlink path;
    mkdir path;
    match run (setup path) with
    | () -> erase path
    | exception e ->
      Printf.eprintf "fixture: %s\n%!" path;
      raise e)

let scenario ?(backend = "process") ?(runner = "tool:run") ?(environment = "[]")
    name namespace tests =
  Printf.sprintf
    "(defscenario %s {:backend %S :environments {\"box\" %s} :grace-ms 500 :limits {:depth 37 :memory-bytes 123456 :processor-ms 71} :namespace %S :runner %S :runner-memory-bytes 134217728 :soft-deadline-ms 4000 :tests [%s]})\n"
    name backend environment namespace runner (Tools.list_text tests)

let declare f project forms =
  write (test_file f project)
    ("(ns test (:require [test.core :refer [defscenario]]))\n" ^ String.concat "" forms)

let standard_source project tests =
  Printf.sprintf "(ns %s.cases (:require [sexp-lang.test :refer [deftest]]))\n" project
  ^ String.concat "" (List.map (Printf.sprintf "(deftest %s [] nil)\n") tests)

let first f tests =
  declare f "alpha" [scenario "early" "alpha.cases" tests];
  write (source f "alpha") (standard_source "alpha" tests)

let later f =
  declare f "omega" [scenario "later" "omega.cases" ["good"]];
  write (source f "omega") (standard_source "omega" ["good"])

let label = ["alpha:early"]
let two_labels = ["omega:later"; "alpha:early"]
let build f project report labels =
  let r = f.request in
  [r.hlab_build; "artifacts"; "--config"; r.build_config; "--workspace"; r.workspace;
   "--store"; r.store; "--index"; r.index; "--scratch"; r.scratch; "--trace"; r.trace;
   "--consumer"; project; "--emit"; r.work / "requests" / report] @ labels

let build_tool f project = build f project (project ^ ".report") ["tool:run"]
let report project = Tools.report project "tool:run" (runner_ref ())
let answer project = Tools.Report (report project)
let script f = Tools.script f.control
let calls f = Tools.commands f.control
let hits = "hit fixture\n"

let declaration (d : Plan.declaration) =
  Printf.sprintf
    "{:backend %S :environments [%s] :grace-ms %d :limits {:depth %d :memory-bytes %d :processor-ms %d} :namespace %S :scenario %S :soft-deadline-ms %d :test %S}\n"
    d.backend (Tools.list_text d.environments) d.grace_ms d.limits.depth d.limits.memory_bytes
    d.limits.processor_ms d.namespace d.scenario d.soft_deadline_ms d.test

let host_paths paths =
  "test-host-paths 1\n" ^ String.concat "" (List.map (fun path -> path ^ "\000") paths)

let runner : Plan.runner =
  let call evaluation = function
    | [cap] ->
      ignore (Sexp_eval.Capability.check evaluation cap);
      failwith "planning called a test procedure"
    | _ -> failwith "unexpected native arity" in
  {interface = {namespace = "test.native"; natives = [{name = "probe"; arities = [Exactly 1]; call}]};
   handed = ["log"; "clock"]; backends = ["process", capability; "other", "other-host"];
   declaration; host_paths;
   module_path = (fun ns -> "modules" / String.concat "/" (String.split_on_char '.' ns) ^ ".sexp")}

let config ?(capabilities = [capability, true]) ?(hidden_paths = []) () : Request.configuration =
  {limits = {time_ms = 60_000.; memory_bytes = 128_000_000.; max_depth = 10_000};
   language_library = "foundation/lexicon"; namespace_projects = []; capabilities; hidden_paths}

let create_store f =
  Store.create f.request.store ~layout_version:1l ~algorithm:"b3" ~encoding:"none"

let seed f =
  create_store f;
  Store.with_store f.request.store (fun store ->
    let path = f.directory / "publish" in
    write path (Lazy.force runner_bytes);
    check "runner fixture reference differs" (Cas_ref.equal (runner_ref ()) (Store.put_file store path)))

let rec listing base prefix =
  let path = if prefix = "" then base else base / prefix in
  directory_names path |> sorted |> List.concat_map (fun name ->
    let relative = if prefix = "" then name else prefix / name in
    let full = base / relative in
    match Unix.lstat full with
    | {st_kind = Unix.S_DIR; _} -> (relative, None) :: listing base relative
    | {st_kind = Unix.S_REG; st_perm; _} -> [relative, Some (st_perm, read full)]
    | _ -> failwith ("unexpected non-regular entry " ^ full))

let output out expected =
  let show entries =
    List.map (function
      | path, None -> Printf.sprintf "directory %S\n" path
      | path, Some (mode, bytes) -> Printf.sprintf "file %04o %S %S\n" mode path bytes)
      (List.sort compare entries)
    |> String.concat "" in
  text (show expected) (show (listing out ""))

let run_output project scenario test files =
  let mid = project / scenario in
  let path = mid / test in
  [project, None; mid, None; path, None]
  @ List.map (fun (name, bytes) -> path / name, Some (0o644, bytes)) files

let streams_and_results name =
  ["stdout", "stdout of " ^ name ^ "\000\n"; "stderr", "stderr of " ^ name ^ "\n";
   "report", "partial report of " ^ name ^ "\n"; "environment-box.stdout", "environment output\n"]

let pass_output project scenario name =
  run_output project scenario name
    (streams_and_results name @ ["statement", statement_pass; "environment-box.stderr", "environment error\n"])

let clean f =
  check "WORK/run survived" (absent (work_run f));
  check "engine index was created" (absent f.request.index);
  check "engine scratch was created" (absent f.request.scratch);
  check "engine trace was created" (absent f.request.trace);
  (* A separate open-file description must be able to take the lock. Bound the
     check so a leaked lock is reported as a failure rather than hanging the suite. *)
  let pending, ready = Unix.pipe ~cloexec:true () in
  flush_all ();
  match Unix.fork () with
  | 0 ->
    Unix.close pending;
    let fd = Test_linux.open_directory f.request.work in
    Test_linux.lock_exclusive fd;
    send ready;
    Unix.close fd;
    Unix._exit 0
  | pid ->
    Unix.close ready;
    Fun.protect ~finally:(fun () -> Unix.close pending; stop pid) (fun () ->
      receive pending;
      reap pid)

let call ?(runner = runner) ?(configuration = config ()) ?(out_name = "out") ?(merge = false) ?work
    f labels ~status ~stdout ~stderr =
  let out = f.directory / out_name in
  let request = match work with None -> f.request | Some work -> {f.request with work} in
  let result, actual_out, actual_err = Tools.capture ~merge f.directory (fun () ->
    Request.run ~runner configuration request {passes = f.passes; out} labels) in
  text stdout actual_out;
  text stderr actual_err;
  check (Printf.sprintf "expected status %d, got %d" status result) (result = status);
  out

(* A key oracle from reuse.md and the stand-in's declaration format. No byte
   of the expected line or entry path comes from Test_request, Test_plan or Test_key. *)
let encoded_key ?(roots = []) ?module_bytes f project scenario name tests =
  let declaration = Printf.sprintf
    "{:backend \"process\" :environments [\"box\"] :grace-ms 500 :limits {:depth 37 :memory-bytes 123456 :processor-ms 71} :namespace \"%s.cases\" :scenario \"%s:%s\" :soft-deadline-ms 4000 :test %S}\n"
    project project scenario name in
  let module_bytes = match module_bytes with
    | Some bytes -> bytes
    | None -> standard_source project tests in
  let files = [
    "declaration.sexp", false, declaration;
    "modules/" ^ project ^ "/cases.sexp", false, module_bytes;
    "modules/sexp-lang/core.sexp", false, f.core;
    "modules/sexp-lang/test.sexp", false, f.testing;
    "runner/run", true, Lazy.force runner_bytes;
  ] in
  let open Tools in
  let input (path, executable, bytes) =
    path, "\001" ^ bstr path ^ (if executable then "\001" else "\000")
      ^ Cas_ref.wire (Store.hash_bytes bytes) in
  let root (path, packages) =
    path, "\002" ^ bstr path ^ array (List.map (fun p -> Cas_ref.any_wire (Cas_ref.Node p)) packages) in
  let inputs = List.map input files @ List.map root roots |> List.sort compare |> List.map snd in
  let bytes =
    "homelab-test-run-key\000HTST\001\001" ^ bstr "runner/run" ^ array [] ^ array []
    ^ uint 8 4500 ^ uint 8 134217728 ^ "\001"
    ^ array (List.map bstr ["environment-box.stderr"; "environment-box.stdout"; "report"])
    ^ array inputs in
  Store.blake3 bytes |> Blake3_digest.wire |> String.to_seq
  |> Seq.map (fun c -> Printf.sprintf "%02x" (Char.code c)) |> List.of_seq |> String.concat ""

let key f name tests = encoded_key f "alpha" "early" name tests
let entry f key = f.passes / "entries" / String.sub key 0 2 / key

let line_cases () =
  let hex = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" in
  let key = Option.get (Test_key.of_hex hex) in
  List.iter (fun (name, outcome, expected) ->
    test ("line: " ^ name) (fun () ->
      text expected (Request.line outcome ~label:"alpha:first" ~test:"one two\nthree\\four" key)))
    ["hit", Request.Hit,
       "hit alpha:first one\\ two\\nthree\\\\four 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n";
     "pass", Ran (Pass, None),
       "pass alpha:first one\\ two\\nthree\\\\four 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n";
     "failure", Ran (Failure, Some "not in the line\nor in a file"),
       "failure alpha:first one\\ two\\nthree\\\\four 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n";
     "timeout", Ran (Timeout, None),
       "timeout alpha:first one\\ two\\nthree\\\\four 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n";
     "infrastructure-error", Ran (Infrastructure_error, Some "not in the line"),
       "infrastructure-error alpha:first one\\ two\\nthree\\\\four 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\n";
     "unavailable", Unavailable "linux-process",
       "unavailable alpha:first one\\ two\\nthree\\\\four 0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef linux-process\n"]

let reuse () =
  with_fixture "pass, then hit even with capability absent" (fun f ->
    first f ["able"];
    seed f;
    script f [answer "alpha"; answer "alpha"];
    let key = key f "able" ["able"] in
    let out = call f label ~status:0 ~stdout:(hits ^ "pass alpha:early able " ^ key ^ "\n") ~stderr:"" in
    output out (pass_output "alpha" "early" "able");
    text "able\n" (read (runner_log f));
    check "pass entry is absent" (not (absent (entry f key)));
    clean f;
    let configuration = config ~capabilities:[capability, false] () in
    let again = call ~configuration ~out_name:"hit" f label
      ~status:0 ~stdout:(hits ^ "hit alpha:early able " ^ key ^ "\n") ~stderr:"" in
    output again (pass_output "alpha" "early" "able");
    text "able\n" (read (runner_log f));
    calls f [build_tool f "alpha"; build_tool f "alpha"];
    clean f)

let not_passed () =
  List.iter (fun (name, verb, reason, statement) ->
    with_fixture (verb ^ " copies only results and runs again") (fun f ->
      first f [name];
      seed f;
      let before = listing f.request.store "" in
      script f [answer "alpha"; answer "alpha"];
      let stdout = hits ^ Printf.sprintf "%s alpha:early %s %s\n" verb name (key f name [name]) in
      let stderr = Printf.sprintf "error test alpha:early %s: %s\n" name reason in
      List.iteri (fun i out_name ->
        let out = call ~out_name f label ~status:1 ~stdout ~stderr in
        output out (run_output "alpha" "early" name (streams_and_results name @ ["statement", statement]));
        text (String.concat "" (List.init (i + 1) (fun _ -> name ^ "\n"))) (read (runner_log f));
        output f.passes ["entries", None; "tmp", None; "format", Some (0o600, "test-engine-pass-index 1\n")];
        check "a non-pass changed the store" (listing f.request.store "" = before);
        clean f) ["out"; "again"];
      calls f [build_tool f "alpha"; build_tool f "alpha"]))
    ["failing", "failure", "wrong answer", statement_failure;
     "timing", "timeout", "no reason", statement_timeout;
     "broken", "infrastructure-error",
       "the program exited with status 0 with a malformed statement: truncated", statement_broken]

let no_capability () =
  with_fixture "unavailable: no materialization or publication" (fun f ->
    first f ["able"];
    (* The runner blob is intentionally absent. A mistaken materialization cannot
       start it and will instead fail to fetch it. *)
    create_store f;
    let before = listing f.request.store "" in
    script f [answer "alpha"];
    let configuration = config ~capabilities:[capability, false] () in
    let out = call ~configuration f label ~status:1
      ~stdout:(hits ^ "unavailable alpha:early able " ^ key f "able" ["able"] ^ " linux-process\n")
      ~stderr:"error test alpha:early able: host capability linux-process is stated absent\n" in
    output out (run_output "alpha" "early" "able" []);
    output f.passes ["entries", None; "tmp", None; "format", Some (0o600, "test-engine-pass-index 1\n")];
    check "unavailable changed the store" (listing f.request.store "" = before);
    text "" (read (runner_log f));
    calls f [build_tool f "alpha"];
    clean f)

let ordered () =
  with_fixture "bytewise labels, declaration order, continuation after failure, duplicate request" (fun f ->
    let tests = ["failing"; "able"] in
    first f tests;
    later f;
    seed f;
    script f [answer "alpha"; answer "omega"];
    let out = call f (two_labels @ label) ~status:1
      ~stdout:(hits ^ hits ^ "failure alpha:early failing " ^ key f "failing" tests ^ "\n"
        ^ "pass alpha:early able " ^ key f "able" tests ^ "\n"
        ^ "pass omega:later good " ^ encoded_key f "omega" "later" "good" ["good"] ^ "\n")
      ~stderr:"error test alpha:early failing: wrong answer\n" in
    output out (List.sort_uniq compare
      (run_output "alpha" "early" "failing" (streams_and_results "failing" @ ["statement", statement_failure])
       @ pass_output "alpha" "early" "able" @ pass_output "omega" "later" "good"));
    text "failing\nable\ngood\n" (read (runner_log f));
    calls f [build_tool f "alpha"; build_tool f "omega"];
    clean f)

let refused ?(configuration = config ()) ?(status = 1) ?(stdout = "") f labels stderr =
  let out = call ~configuration f labels ~status ~stdout ~stderr in
  output out [];
  text "" (read (runner_log f));
  clean f

let planning_refusals () =
  let at path line column = Printf.sprintf "%s:%d:%d" path line column in
  let located f message = "error test " ^ at (test_file f "omega") 2 14 ^ ": scenario later: " ^ message ^ "\n" in
  List.iter (fun (name, requested, diagnostic) ->
    with_fixture name (fun f ->
      first f ["able"];
      later f;
      refused f ["alpha:early"; requested] ("error test " ^ diagnostic ^ "\n");
      calls f [];
      check "planning refusal opened the pass index" (absent f.passes)))
    ["unknown project", "zeta:later", "unknown project zeta in zeta:later";
     "project without a test file", "plain:later", "project plain has no test file";
     "unknown scenario", "omega:unknown", "unknown scenario omega:unknown"];
  with_fixture "index diagnostic is passed on" (fun f ->
    first f ["able"];
    let path = f.request.workspace / "system/plain/build.sexp" in
    Unix.unlink path;
    Unix.symlink "../alpha/build.sexp" path;
    refused f label ("error index " ^ path ^ ": build file is not a regular file\n");
    calls f []);
  with_fixture "test-file evaluation diagnostic and chain are passed on" (fun f ->
    first f ["able"];
    later f;
    let path = test_file f "omega" in
    write path "(ns test {:unknown true})\n";
    refused f two_labels
      ("error evaluation-invalid " ^ at path 1 10 ^ ": unknown attribute :unknown of a test file\n"
       ^ "  evaluating " ^ path ^ "\n");
    calls f []);
  with_fixture "unstated capability: planning config diagnostic and status 2" (fun f ->
    first f ["able"];
    later f;
    declare f "omega" [scenario ~backend:"other" "later" "omega.cases" ["good"]];
    refused ~status:2 f two_labels
      ("error config " ^ f.request.configuration ^ ": missing capability other-host, which backend other requires\n");
    calls f [];
    check "configuration refusal opened the pass index" (absent f.passes));
  List.iter (fun (name, forms, body, expected) ->
    with_fixture name (fun f ->
      first f ["able"];
      declare f "omega" [forms];
      write (source f "omega") body;
      refused f two_labels (expected f);
      calls f []))
    ["unknown backend", scenario ~backend:"unknown" "later" "omega.cases" ["good"],
       standard_source "omega" ["good"], (fun f -> located f "unknown backend \"unknown\"");
     "undefined test", scenario "later" "omega.cases" ["missing"],
       standard_source "omega" ["good"], (fun f -> located f "omega.cases defines no test missing");
     "unheld test", scenario "later" "omega.cases" ["good"],
       standard_source "omega" ["good"; "stray"], (fun f ->
         "error test " ^ at (source f "omega") 3 10 ^ ": omega.cases/stray is a test that no scenario of omega holds\n");
     "unknown parameter", scenario "later" "omega.cases" ["good"],
       "(ns omega.cases (:require [sexp-lang.test :refer [deftest]]))\n(deftest good [wrong] nil)\n", (fun f ->
         "error test " ^ at (source f "omega") 2 10
         ^ ": omega.cases/good: the parameter wrong is neither an environment of the scenario later nor one of log, clock\n");
     "unknown operation", scenario "later" "omega.cases" ["good"],
       "(ns omega.cases (:require [test.native :as n :refer [probe]]))\n(def good (fn* [log] (n/unknown log)))\n",
       (fun f -> "error evaluation-analysis " ^ at (source f "omega") 2 23
         ^ ": unresolved symbol: n/unknown\n  loading omega.cases for the scenario omega:later\n");
     "wrong arity", scenario "later" "omega.cases" ["good"],
       "(ns omega.cases (:require [test.native :as n :refer [probe]]))\n(def good (fn* [] (probe)))\n",
       (fun f -> "error evaluation-analysis " ^ at (source f "omega") 2 19
         ^ ": wrong number of arguments (0) passed to probe\n  loading omega.cases for the scenario omega:later\n")];
  with_fixture "build label refusal, with the tool's stderr first" (fun f ->
    first f ["able"];
    later f;
    declare f "omega" [scenario ~runner:"tool:unknown" "later" "omega.cases" ["good"]];
    let errors = "error graph consumer omega: unknown target tool:unknown\n" in
    script f [answer "alpha"; Tools.Exit (1, errors)];
    refused ~stdout:hits f two_labels (errors ^ located f "hlab-build refused its labels or could not build them");
    calls f [build_tool f "alpha"; build f "omega" "omega.report" ["tool:unknown"]]);
  with_fixture "build diagnostic without a location" (fun f ->
    first f ["able"];
    script f [Tools.Exit (7, "error execution fixture failed\n")];
    refused f label
      "error execution fixture failed\nerror build hlab-build artifacts for project alpha exited with status 7\n";
    calls f [build_tool f "alpha"])

let node hex =
  match Cas_ref.any_of_text ("node,23,b3:" ^ String.make 64 hex) with
  | Some (Node reference) -> reference
  | _ -> failwith "invalid fixture node"

let root_candidate = node '1'
let root_package = node '3'
let node_text ref_ = Cas_ref.any_text (Cas_ref.Node ref_)
let candidate_output = "package tool:a " ^ node_text root_package ^ "\ncandidate " ^ node_text root_candidate ^ "\n"

let root_scenario f =
  let environment = "[{:directory \"base\" :platform \"a-linux\" :packages [\"tool:a\"]}]" in
  declare f "alpha" [scenario ~environment "early" "alpha.cases" ["able"]];
  write (source f "alpha") (standard_source "alpha" ["able"])

let candidate f =
  let r = f.request in
  [r.hlab_package; "candidate"; "--config"; r.package_config; "--workspace"; r.workspace;
   "--revision"; r.revision; "--platform"; "a-linux"; "--hlab-build"; r.hlab_build;
   "--build-config"; r.build_config; "--store"; r.store; "--index"; r.index; "--scratch"; r.scratch;
   "--trace"; r.trace; "--work"; r.work / "package"; "tool:a"]

let install f =
  [f.request.hlab_package; "install"; "--store"; f.request.store; "--candidate"; node_text root_candidate;
   "--root"; work_run f / "in/environments/box/base"]

let package_cases () =
  with_fixture "package planning diagnostic and tool stderr are passed on" (fun f ->
    root_scenario f;
    script f [answer "alpha"; Tools.Exit (9, "error package fixture failed\n")];
    refused ~stdout:hits f label
      "error package fixture failed\nerror package hlab-package candidate exited with status 9\n";
    calls f [build_tool f "alpha"; candidate f]);
  with_fixture "package install error cleans the run and ends the request" (fun f ->
    root_scenario f;
    later f;
    seed f;
    script f [answer "alpha"; answer "omega"; Tools.Output candidate_output;
              Tools.Exit (7, "error package cannot install fixture\n")];
    refused ~stdout:(hits ^ hits ^ candidate_output) f two_labels
      "error package cannot install fixture\nerror package hlab-package install exited with status 7\n";
    calls f [build_tool f "alpha"; build_tool f "omega"; candidate f; install f]);
  with_fixture "empty installed root is a run infrastructure error and the next run passes" (fun f ->
    root_scenario f;
    later f;
    seed f;
    script f [answer "alpha"; answer "omega"; Tools.Output candidate_output; Tools.Empty_install];
    let root_key = encoded_key ~roots:["environments/box/base", [root_package]] f "alpha" "early" "able" ["able"] in
    let out = call ~merge:true f two_labels ~status:1 ~stderr:""
      ~stdout:(hits ^ hits ^ candidate_output
        ^ "error test alpha:early able: input directory holds \"environments\", which no input names\n"
        ^ "infrastructure-error alpha:early able " ^ root_key ^ "\n"
        ^ "pass omega:later good " ^ encoded_key f "omega" "later" "good" ["good"] ^ "\n") in
    output out (run_output "alpha" "early" "able" [] @ pass_output "omega" "later" "good");
    text "good\n" (read (runner_log f));
    check "an empty-root run was published" (absent (entry f root_key));
    calls f [build_tool f "alpha"; build_tool f "omega"; candidate f; install f];
    clean f)

let work_cases () =
  with_fixture "work held: the request waits without creating OUT and runs after release" (fun f ->
    first f ["able"];
    seed f;
    script f [answer "alpha"];
    let fd = Test_linux.open_directory f.request.work in
    Test_linux.lock_exclusive fd;
    let old = work_run f in
    mkdir old;
    write (old / "leftover") "stale run";
    let started, notify = Unix.pipe ~cloexec:true () in
    let done_read, done_write = Unix.pipe ~cloexec:true () in
    flush_all ();
    match Unix.fork () with
    | 0 ->
      Unix.close fd;
      Unix.close started;
      Unix.close done_read;
      send notify;
      Unix.close notify;
      (try
         let out = call f label ~status:0
           ~stdout:(hits ^ "pass alpha:early able " ^ key f "able" ["able"] ^ "\n") ~stderr:"" in
         output out (pass_output "alpha" "early" "able");
         send done_write;
         Unix._exit 0
       with e -> Printf.eprintf "request child: %s\n%!" (Printexc.to_string e); Unix._exit 1)
    | pid ->
      Unix.close notify;
      Unix.close done_write;
      Fun.protect ~finally:(fun () -> Unix.close started; Unix.close done_read; stop pid) (fun () ->
        Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
          receive started;
          (* A completion notification while the lock is held is always wrong.
             Give the ready child time to reach acquire before releasing. *)
          let ready, _, _ = Unix.select [done_read] [] [] 0.5 in
          check "request ended while WORK was held" (ready = []);
          check "OUT was created before the lock was taken" (absent (f.directory / "out"));
          text "stale run" (read (old / "leftover")));
        receive done_read;
        reap pid;
        text "able\n" (read (runner_log f));
        calls f [build_tool f "alpha"];
        clean f));
  with_fixture "work cannot be resolved; OUT is not created" (fun f ->
    let work = f.directory / "missing-work" in
    let out = call ~work f label ~status:1 ~stdout:""
      ~stderr:("error work command: realpath " ^ work ^ ": No such file or directory\n") in
    check "work refusal created OUT" (absent out);
    check "work refusal created WORK" (absent work);
    text "" (read (runner_log f));
    calls f []);
  with_fixture "work refuses a stale non-directory run and leaves it untouched" (fun f ->
    write (work_run f) "stale file";
    let out = call f label ~status:1 ~stdout:""
      ~stderr:("error work " ^ work_run f ^ " is not a directory\n") in
    check "work refusal created OUT" (absent out);
    text "stale file" (read (work_run f));
    Unix.unlink (work_run f);
    calls f [];
    clean f);
  with_fixture "system planning error escapes a line feed in its path" (fun f ->
    first f ["able"];
    let work = f.directory / "work\nname" in
    mkdir work;
    write (work / "requests") "not a directory";
    let out = call ~work f label ~status:1 ~stdout:""
      ~stderr:("error system " ^ f.directory ^ "/work\\nname/requests: Not a directory\n") in
    output out [];
    check "system failure left a run" (absent (work / "run"));
    calls f [];
    clean {f with request = {f.request with work}})

let host_path_cases () =
  List.iter (fun (limit, expected_status) ->
    with_fixture (Printf.sprintf "host paths: %d bytes" limit) (fun f ->
      first f ["able"];
      seed f;
      script f [answer "alpha"];
      let out = f.directory / "out" in
      let base_paths = [f.request.workspace; f.request.store; f.passes; f.request.work; out; f.directory] in
      let parent = ref f.directory in
      (* Share a long, existing prefix so the fixture uses a few hundred files
         instead of thousands. The full path fits Linux's 4095-byte bound. *)
      for _ = 1 to 15 do
        parent := !parent / String.make 240 'a';
        mkdir !parent
      done;
      let initial_size = String.length (host_paths base_paths) in
      let capacity = String.length !parent + 1 + 240 + 1 in
      let count = Int.div (limit - initial_size + capacity - 1) capacity in
      let unused = capacity * count - (limit - initial_size) in
      let paths = List.init count (fun i ->
        (* Distribute padding so every basename has room for a unique prefix. *)
        let length = 240 - Int.div unused count - (if i < unused mod count then 1 else 0) in
        let prefix = Printf.sprintf "%04d-" i in
        let path = !parent / (prefix ^ String.make (length - String.length prefix) 'b') in
        write path "";
        path) in
      let alias = f.directory / "alias" in
      Unix.symlink (List.hd paths) alias;
      let expected = sorted (base_paths @ paths) in
      check "host-path fixture has the wrong encoded size" (String.length (host_paths expected) = limit);
      let calls_seen = ref 0 in
      let runner = {runner with host_paths = (fun actual ->
        incr calls_seen;
        if expected_status = 0 then
          text (host_paths expected) (host_paths actual);
        host_paths actual)} in
      let configuration = config ~hidden_paths:(alias :: (f.directory / "missing") :: paths) () in
      if expected_status = 0 then begin
        let out = call ~runner ~configuration f label ~status:0
          ~stdout:(hits ^ "pass alpha:early able " ^ key f "able" ["able"] ^ "\n") ~stderr:"" in
        output out (pass_output "alpha" "early" "able");
        check "no host-path file was written" (!calls_seen > 0);
        text "able\n" (read (runner_log f))
      end else begin
        let out = call ~runner ~configuration f label ~status:2 ~stdout:hits
          ~stderr:("error config " ^ f.request.configuration ^ ": the host paths are longer than 1048576 bytes\n") in
        output out [];
        text "" (read (runner_log f))
      end;
      calls f [build_tool f "alpha"];
      clean f))
    [1_048_576, 0; 1_048_577, 2]

let make_index f =
  mkdir f.passes;
  write (f.passes / "format") "test-engine-pass-index 1\n";
  mkdir (f.passes / "entries")

let index_cases () =
  with_fixture "pass-index open refuses an existing empty directory" (fun f ->
    first f ["able"];
    seed f;
    script f [answer "alpha"];
    mkdir f.passes;
    refused ~stdout:hits f label ("error pass-index " ^ f.passes ^ ": not an index of passes\n");
    output f.passes [];
    calls f [build_tool f "alpha"]);
  with_fixture "pass-index-corrupt lookup stops before a run" (fun f ->
    first f ["able"];
    seed f;
    script f [answer "alpha"];
    make_index f;
    let entry = entry f (key f "able" ["able"]) in
    mkdir (Filename.dirname entry);
    write entry "HTS";
    refused ~stdout:hits f label ("error pass-index-corrupt " ^ entry ^ ": truncated\n");
    text "HTS" (read entry);
    calls f [build_tool f "alpha"]);
  with_fixture "pass-index publication fails before commit and does not continue" (fun f ->
    first f ["able"];
    later f;
    seed f;
    script f [answer "alpha"; answer "omega"; answer "alpha"];
    make_index f;
    let tmp = f.passes / "tmp" in
    let target = f.directory / "untouched" in
    mkdir target;
    Unix.symlink target tmp;
    let out = call f two_labels ~status:1 ~stdout:(hits ^ hits)
      ~stderr:("error pass-index " ^ tmp ^ ": Too many levels of symbolic links\n") in
    output out [];
    output (f.passes / "entries") [];
    output target [];
    Store.with_store f.request.store (fun store ->
      check "the blob written before the failed publication is absent"
        (Store.contains store (Store.hash_bytes "stdout of able\000\n")));
    text "able\n" (read (runner_log f));
    clean f;
    Unix.unlink tmp;
    let out = call ~out_name:"retry" f label ~status:0
      ~stdout:(hits ^ "pass alpha:early able " ^ key f "able" ["able"] ^ "\n") ~stderr:"" in
    output out (pass_output "alpha" "early" "able");
    text "able\nable\n" (read (runner_log f));
    calls f [build_tool f "alpha"; build_tool f "omega"; build_tool f "alpha"];
    clean f)

let store_diagnostic expected run =
  match run () with
  | exception Store.Error (status, message) ->
    check ("unexpected store status: " ^ message) (expected status);
    String.concat "\\n" (String.split_on_char '\n' message)
  | _ -> failwith "damaged store fixture still works"

let blob_path f reference =
  let reference = Cas_ref.text reference in
  let id = String.rindex reference ',' + 1 in
  f.request.store / "objects/blob" / String.sub reference (id + 3) 2
  / String.sub reference id (String.length reference - id)

let eviction () =
  List.iter (fun (name, evict) ->
    with_fixture name (fun f ->
      first f ["able"];
      seed f;
      script f [answer "alpha"; answer "alpha"; answer "alpha"];
      let key = key f "able" ["able"] in
      let pass out_name =
        let out = call ~out_name f label ~status:0
          ~stdout:(hits ^ "pass alpha:early able " ^ key ^ "\n") ~stderr:"" in
        output out (pass_output "alpha" "early" "able");
        clean f in
      pass "out";
      evict f key;
      pass "again";
      let out = call ~out_name:"hit" f label ~status:0
        ~stdout:(hits ^ "hit alpha:early able " ^ key ^ "\n") ~stderr:"" in
      output out (pass_output "alpha" "early" "able");
      text "able\nable\n" (read (runner_log f));
      calls f [build_tool f "alpha"; build_tool f "alpha"; build_tool f "alpha"];
      clean f))
    ["evict one pass entry", (fun f key -> Unix.unlink (entry f key));
     "evict one blob of a pass", (fun f _ -> Unix.unlink (blob_path f (Store.hash_bytes "stdout of able\000\n")))]

let stable_inputs () =
  with_fixture "comments and changes to host paths do not change a pass key" (fun f ->
    first f ["able"];
    seed f;
    script f [answer "alpha"; answer "alpha"];
    let key = key f "able" ["able"] in
    let out = call f label ~status:0 ~stdout:(hits ^ "pass alpha:early able " ^ key ^ "\n") ~stderr:"" in
    output out (pass_output "alpha" "early" "able");
    clean f;
    let file = test_file f "alpha" in
    write file ("; a comment does not change scenario values\n" ^ read file);
    let work = f.directory / "another work directory" in
    let hidden = f.directory / "another hidden path" in
    mkdir work;
    mkdir hidden;
    let out = call ~out_name:"hit" ~work ~configuration:(config ~hidden_paths:[hidden] ()) f label
      ~status:0 ~stdout:(hits ^ "hit alpha:early able " ^ key ^ "\n") ~stderr:"" in
    output out (pass_output "alpha" "early" "able");
    text "able\n" (read (runner_log f));
    let args = build_tool f "alpha" in
    let second_args = List.map (fun arg -> if arg = f.request.work / "requests/alpha.report"
        then work / "requests/alpha.report" else arg) args in
    calls f [args; second_args];
    clean {f with request = {f.request with work}})

let closure_change () =
  with_fixture "an edited scenario namespace reruns only the tests whose closure holds it" (fun f ->
    first f ["able"];
    later f;
    seed f;
    script f [answer "alpha"; answer "omega"; answer "alpha"; answer "omega"];
    let alpha = key f "able" ["able"] in
    let omega = encoded_key f "omega" "later" "good" ["good"] in
    let expected = pass_output "alpha" "early" "able" @ pass_output "omega" "later" "good" in
    let out = call f two_labels ~status:0
      ~stdout:(hits ^ hits ^ "pass alpha:early able " ^ alpha ^ "\npass omega:later good " ^ omega ^ "\n") ~stderr:"" in
    output out expected;
    clean f;
    let module_bytes = standard_source "alpha" ["able"] ^ "; the closure's bytes changed\n" in
    write (source f "alpha") module_bytes;
    let changed = encoded_key ~module_bytes f "alpha" "early" "able" ["able"] in
    check "edited module fixture did not change the key" (changed <> alpha);
    let out = call ~out_name:"again" f two_labels ~status:0
      ~stdout:(hits ^ hits ^ "pass alpha:early able " ^ changed ^ "\nhit omega:later good " ^ omega ^ "\n") ~stderr:"" in
    output out expected;
    text "able\ngood\nable\n" (read (runner_log f));
    calls f [build_tool f "alpha"; build_tool f "omega"; build_tool f "alpha"; build_tool f "omega"];
    clean f)

let corrupt_blob path =
  let bytes = read path in
  Unix.chmod path 0o600;
  write path (String.sub bytes 0 (String.length bytes - 1) ^ "!")

let store_cases () =
  with_fixture "opening the store fails before opening the pass index" (fun f ->
    first f ["able"];
    script f [answer "alpha"];
    let diagnostic = store_diagnostic (fun status -> status <> Store.err_corrupt)
        (fun () -> Store.with_store f.request.store (fun _ -> ())) in
    refused ~stdout:hits f label ("error store " ^ diagnostic ^ "\n");
    check "failed store open created passes" (absent f.passes);
    check "request created the store" (absent f.request.store);
    calls f [build_tool f "alpha"]);
  List.iter (fun (name, code, damage, expected) ->
    with_fixture name (fun f ->
      first f ["able"];
      later f;
      seed f;
      let ref_ = runner_ref () in
      damage (blob_path f ref_);
      let diagnostic = Store.with_store f.request.store (fun store ->
        store_diagnostic ((=) expected) (fun () ->
          Store.materialize store ref_ (f.directory / "probe") true)) in
      script f [answer "alpha"; answer "omega"];
      refused ~stdout:(hits ^ hits) f two_labels ("error " ^ code ^ " " ^ diagnostic ^ "\n");
      output (f.passes / "entries") [];
      calls f [build_tool f "alpha"; build_tool f "omega"]))
    ["store artifact missing", "store", Unix.unlink, Store.err_missing;
     "store artifact corrupt", "store-corrupt", corrupt_blob, Store.err_corrupt];
  with_fixture "store corruption of a recorded pass is an error, never a miss" (fun f ->
    first f ["able"];
    seed f;
    script f [answer "alpha"; answer "alpha"];
    let key = key f "able" ["able"] in
    let out = call f label ~status:0 ~stdout:(hits ^ "pass alpha:early able " ^ key ^ "\n") ~stderr:"" in
    output out (pass_output "alpha" "early" "able");
    clean f;
    (* The last file restored in bytewise order; earlier files may remain when
       restore reports the error, depending on where the store detects it. *)
    let ref_ = Store.hash_bytes "stdout of able\000\n" in
    corrupt_blob (blob_path f ref_);
    let lookup_succeeded = ref false in
    let diagnostic = Store.with_store f.request.store (fun store ->
      store_diagnostic ((=) Store.err_corrupt) (fun () ->
        check "corrupt fixture blob is missing" (Store.contains store ref_);
        lookup_succeeded := true;
        Store.materialize store ref_ (f.directory / "probe") false)) in
    let out = call ~out_name:"corrupt-hit" f label ~status:1 ~stdout:hits
      ~stderr:("error store-corrupt " ^ diagnostic ^ "\n") in
    let earlier = List.filter (fun (path, _) -> not (Filename.basename path = "stdout"))
        (pass_output "alpha" "early" "able") in
    if !lookup_succeeded && directory_names out <> [] then output out earlier
    else output out [];
    text "able\n" (read (runner_log f));
    calls f [build_tool f "alpha"; build_tool f "alpha"];
    clean f)

(* A real W7 failure needs a tracer. Run the restorable executable with
   --publication-baseline to locate its first fsync of passes/entries/HH,
   then inject EIO there on a fresh --publication-fsync-error invocation. *)
let publication_case ~fault =
  with_fixture (if fault then "post-commit publication error stops request; retry hits"
                else "post-commit trace baseline") (fun f ->
    first f ["able"];
    later f;
    seed f;
    script f [answer "alpha"; answer "omega"; answer "alpha"];
    let key = key f "able" ["able"] in
    let later_key = encoded_key f "omega" "later" "good" ["good"] in
    let shard = Filename.dirname (entry f key) in
    let status, stdout, stderr, expected_tree, log =
      if fault then 1, hits ^ hits, "error pass-index " ^ shard ^ ": Input/output error\n", [], "able\n"
      else 0, hits ^ hits ^ "pass alpha:early able " ^ key ^ "\npass omega:later good " ^ later_key ^ "\n",
        "", pass_output "alpha" "early" "able" @ pass_output "omega" "later" "good", "able\ngood\n" in
    let out = call f two_labels ~status ~stdout ~stderr in
    output out expected_tree;
    text log (read (runner_log f));
    check "the committed entry is absent" (not (absent (entry f key)));
    check "later publication disagrees with continuation" (absent (entry f later_key) = fault);
    output (f.passes / "tmp") [];
    clean f;
    let configuration = config ~capabilities:[capability, false] () in
    let retry = call ~configuration ~out_name:"retry" f label ~status:0
      ~stdout:(hits ^ "hit alpha:early able " ^ key ^ "\n") ~stderr:"" in
    output retry (pass_output "alpha" "early" "able");
    text log (read (runner_log f));
    calls f [build_tool f "alpha"; build_tool f "omega"; build_tool f "alpha"];
    clean f)

(* Inject EIO into the close of the first lookup's ENTRY descriptor
   (the second request here), using the baseline to identify its ordinal. *)
let lookup_close_case ~fault =
  with_fixture (if fault then "failed close of a lookup is pass-index" else "lookup close trace baseline") (fun f ->
    first f ["able"];
    seed f;
    script f [answer "alpha"; answer "alpha"; answer "alpha"];
    let key = key f "able" ["able"] in
    let normal = pass_output "alpha" "early" "able" in
    let out = call f label ~status:0 ~stdout:(hits ^ "pass alpha:early able " ^ key ^ "\n") ~stderr:"" in
    output out normal;
    clean f;
    let hit = hits ^ "hit alpha:early able " ^ key ^ "\n" in
    let status, stdout, stderr, expected_tree =
      if fault then 1, hits, "error pass-index " ^ entry f key ^ ": Input/output error\n", []
      else 0, hit, "", normal in
    let out = call ~out_name:"lookup" f label ~status ~stdout ~stderr in
    output out expected_tree;
    clean f;
    let out = call ~out_name:"retry" f label ~status:0 ~stdout:hit ~stderr:"" in
    output out normal;
    text "able\n" (read (runner_log f));
    calls f [build_tool f "alpha"; build_tool f "alpha"; build_tool f "alpha"];
    clean f)

let () =
  match Filename.basename Sys.argv.(0), Array.to_list Sys.argv with
  | ("hlab-build" | "hlab-package"), _ -> Tools.helper ()
  | _, [_; "--publication-baseline"] -> publication_case ~fault:false; finish ()
  | _, [_; "--publication-fsync-error"] -> publication_case ~fault:true; finish ()
  | _, [_; "--lookup-close-baseline"] -> lookup_close_case ~fault:false; finish ()
  | _, [_; "--lookup-close-error"] -> lookup_close_case ~fault:true; finish ()
  | _, [_] ->
    Unix.putenv "REQUEST_FIXTURE_AMBIENT" "must not reach tools";
    ignore (Unix.umask 0o022);
    line_cases ();
    reuse ();
    not_passed ();
    no_capability ();
    ordered ();
    planning_refusals ();
    package_cases ();
    work_cases ();
    host_path_cases ();
    index_cases ();
    store_cases ();
    eviction ();
    stable_inputs ();
    closure_change ();
    finish ()
  | _ -> failwith "unexpected request test arguments"
