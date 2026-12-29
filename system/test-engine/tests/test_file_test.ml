open Test_support
module P = Test_projects
module F = Test_file
module V = Sexp_value

let limits : P.limits = {time_ms = 60_000.; memory_bytes = 128_000_000.; max_depth = 10_000}
let budget () =
  Sexp_budget.start ~now:Test_linux.monotonic_time ~time_ms:limits.time_ms
    ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth

let ok_host = function Ok value -> value | Error d -> failwith (P.render d)

let fixture work =
  List.iter (fun path -> Unix.mkdir (work / path) 0o700)
    ["foundation"; "foundation/lexicon"; "foundation/lexicon/modules"; "system";
     "system/vocabulary"; "system/vocabulary/modules"; "system/unrelated";
     "system/unrelated/modules"; "system/kit"; "system/unrelated/tests";
     "system/unrelated/tests/modules"];
  let project directory name product =
    write (work / directory / "build.sexp")
      (Printf.sprintf "(ns build {:project %S :product %S})\n" name product)
  in
  project "foundation/lexicon" "lexicon" "sexp-lang";
  project "system/vocabulary" "vocabulary" "test";
  project "system/kit" "kit" "kit";
  project "system/unrelated" "unrelated" "unrelated";
  List.iter (fun name ->
    write (work / "foundation/lexicon/modules" / name)
      (read ("tests/fixtures/sexp-lang" / name))) ["core.sexp"; "test.sexp"];
  write (work / "system/vocabulary/modules/core.sexp") (read "modules/core.sexp");
  (* This would be loadable if the resolver treated the native name as a module. *)
  write (work / "system/vocabulary/modules/native.sexp")
    "(ns test.native {:export :public})\n(def start (fn* [env dirs timeout] nil))\n";
  write (work / "system/vocabulary/modules/scenario.sexp")
    (read "tests/fixtures/test-runner/scenario.sexp");
  write (work / "system/vocabulary/modules/pure.sexp") {|
(ns test.pure {:export :public})
(def process-backend (str "pro" "cess"))
(def ^:scenario ignored {})
|};
  write (work / "system/unrelated/modules/helper.sexp") {|
(ns unrelated.helper {:export :public} (:require [test.scenario :as run]))
(def never-reached (run/start nil 1))
|};
  write (work / "system/unrelated/tests/modules/only.sexp") {|
(ns unrelated.only (:require [test.scenario]))
|};
  write (work / "system/unrelated/test.sexp") {|(ns test (:require [test.core :refer [defscenario]]))
(def unrelated-helper "another backend")
(defscenario unrelated {:asked :with-workspace :backend "another" :environments {} :grace-ms 1
  :limits {:depth 1 :memory-bytes 1 :processor-ms 1} :namespace "unrelated.only"
  :runner "unrelated:runner" :runner-memory-bytes 1 :soft-deadline-ms 1 :tests [unrelated-helper]})
|}

let index work limits =
  ok_host (P.create ~limits ~root:work ~language_library:"foundation/lexicon" ~namespace_projects:[])

let site source line column : V.location = {source; line; column}
let site_text (s : V.location) = Printf.sprintf "%s:%d:%d" s.source s.line s.column
let quote value = Sexp_printer.to_string (budget ()) (V.String value)
let vector item items = "[" ^ String.concat " " (List.map item items) ^ "]"

let limits_text (l : F.limits) =
  Printf.sprintf "{:depth %d :memory-bytes %d :processor-ms %d}" l.depth l.memory_bytes l.processor_ms

let content_text = function
  | F.File {path; target; artifact} ->
    Printf.sprintf "{:artifact %s :path %s :target %s}" (quote artifact) (quote path) (quote target)
  | F.Directory {directory; target} ->
    Printf.sprintf "{:directory %s :target %s}" (quote directory) (quote target)
  | F.Root {directory; packages; platform} ->
    Printf.sprintf "{:directory %s :packages %s :platform %s}"
      (quote directory) (vector quote packages) (quote platform)
  | F.Workspace {directory; projects; entries; fixtures} ->
    Printf.sprintf "{:directory %s :entries %s :fixtures %s :projects %s :request :workspace}"
      (quote directory) (vector quote entries) (vector quote fixtures) (vector quote projects)
  | F.Toolchains {directory} ->
    Printf.sprintf "{:directory %s :request :toolchains}" (quote directory)
  | F.Build_config {path} ->
    Printf.sprintf "{:path %s :request :build-config}" (quote path)

let normalized (s : F.scenario) =
  let environments =
    List.map (fun (name, contents) -> quote name ^ " " ^ vector content_text contents) s.environments
    |> String.concat " "
  in
  Printf.sprintf
    "{:asked %s :backend %s :environments {%s} :grace-ms %d :limits %s :namespace %s :runner %s :runner-memory-bytes %d :soft-deadline-ms %d :tests %s}\n"
    (match s.asked with With_workspace -> ":with-workspace" | By_name -> ":by-name")
    (quote s.backend) environments s.grace_ms (limits_text s.limits) (quote s.namespace)
    (quote s.runner) s.runner_memory_bytes s.soft_deadline_ms (vector quote s.tests)

(* This is a projection of the public record. Test_file does not expose a run or a printer. *)
let declaration (s : F.scenario) test =
  Printf.sprintf
    "{:backend %s :environments %s :grace-ms %d :limits %s :namespace %s :scenario %s :soft-deadline-ms %d :test %s}\n"
    (quote s.backend) (vector quote (List.map fst s.environments)) s.grace_ms (limits_text s.limits)
    (quote s.namespace) (quote s.label) s.soft_deadline_ms (quote test)

let after prefix line = String.sub line (String.length prefix) (String.length line - String.length prefix)
let starts prefix line = String.starts_with ~prefix line
let split description line =
  match String.index_opt line ' ' with
  | Some i when i > 0 && i < String.length line - 1 ->
    String.sub line 0 i, String.sub line (i + 1) (String.length line - i - 1)
  | _ -> failwith ("expected " ^ description ^ ", got " ^ line)

let at text =
  let positive part =
    match int_of_string_opt part with
    | Some n when n > 0 && string_of_int n = part -> n
    | _ -> failwith ("invalid corpus coordinate " ^ part)
  in
  match String.split_on_char ':' text with
  | [line; column] -> positive line, positive column
  | _ -> failwith ("invalid corpus location " ^ text)

type accepted = {
  label : string;
  line : int;
  column : int;
  fields : string;
  declarations : string list;
}

type expected =
  | Accepted of accepted list
  | Refused of {code : string; place : string; message : string; chain : string list}

let rec outputs = function
  | [] -> []
  | line :: rest when starts "scenario " line ->
    let label, body = split "label and scenario" (after "scenario " line) in
    let location, fields = split "location and fields" body in
    let line, column = at location in
    let declarations = List.take_while (starts "declaration ") rest in
    check "scenario expectation needs declarations" (declarations <> []);
    let rest = List.drop (List.length declarations) rest in
    {label; line; column; fields = fields ^ "\n";
     declarations = List.map (fun line -> after "declaration " line ^ "\n") declarations}
    :: outputs rest
  | _ -> failwith "malformed scenario expectation"

let expectation = function
  | ["empty"] -> Accepted []
  | line :: rest when starts "error " line ->
    let code, body = split "code and diagnostic" (after "error " line) in
    let place, message = split "location and message" body in
    check "malformed diagnostic chain" (List.for_all (starts "chain ") rest);
    Refused {code; place; message; chain = List.map (after "chain ") rest}
  | (_ :: _ as lines) -> Accepted (outputs lines)
  | [] -> failwith "missing case expectation"

let cases path =
  let lines = String.split_on_char '\n' (read path)
    |> List.filter (fun line -> line <> "" && line.[0] <> '#') in
  let rec parse = function
    | [] -> []
    | title :: rest when starts "case " title ->
      let source = List.take_while (starts "in ") rest in
      check "missing case source" (source <> []);
      let rest = List.drop (List.length source) rest in
      let result = List.take_while (fun line -> not (starts "case " line)) rest in
      let source = String.concat "" (List.map (fun line -> after "in " line ^ "\n") source) in
      (after "case " title, source, expectation result) :: parse (List.drop (List.length result) rest)
    | _ -> failwith "malformed case"
  in
  check ("empty corpus " ^ path) (lines <> []);
  parse lines

let location work file place =
  let source, coordinates =
    match String.index_opt place '@' with
    | None -> file, place
    | Some i -> work / String.sub place 0 i, String.sub place (i + 1) (String.length place - i - 1)
  in
  let line, column = at coordinates in
  site source line column

let chain_line work file line =
  if line = "evaluating" then "  evaluating " ^ file ^ "\n"
  else
    let i = String.rindex line ' ' in
    let prefix = String.sub line 0 i in
    let place = String.sub line (i + 1) (String.length line - i - 1) in
    "  " ^ prefix ^ " (" ^ site_text (location work file place) ^ ")\n"

let compare_accepted file expected actual =
  check "scenario count" (List.length expected = List.length actual);
  List.iter2 (fun (wanted : accepted) (s : F.scenario) ->
    text wanted.label s.label;
    text (List.nth (String.split_on_char ':' wanted.label) 1) s.name;
    check "definition location" (s.defined_at = site file wanted.line wanted.column);
    text wanted.fields (normalized s);
    text (String.concat "" wanted.declarations) (String.concat "" (List.map (declaration s) s.tests)))
    expected actual

let compare work expected result =
  let file = work / "system/kit/test.sexp" in
  match expected, result with
  | Accepted expected, Ok actual -> compare_accepted file expected actual
  | Refused {code; place; message; chain}, Error (d : P.diagnostic) ->
    text code d.code;
    text message d.message;
    check "diagnostic file" (d.file = Some file);
    let expected_site = if place = "-" then None else Some (location work file place) in
    check "diagnostic location" (d.location = expected_site);
    let start = Option.fold ~none:file ~some:site_text expected_site in
    text (Printf.sprintf "error %s %s: %s\n%s" code start message
            (String.concat "" (List.map (chain_line work file) chain)))
      (P.render d)
  | Accepted _, Error d -> failwith (P.render d)
  | Refused {message; _}, Ok _ -> failwith ("accepted: expected " ^ message)

let evaluate work limits source =
  write (work / "system/kit/test.sexp") source;
  let idx = index work limits in
  let project = Option.get (P.project idx "kit") in
  idx, project

let corpus work path =
  List.iter (fun (name, source, expected) ->
    test name (fun () ->
      let idx, project = evaluate work limits source in
      compare work expected (F.evaluate idx (P.modules idx) project))) (cases path)

let header = "(ns test (:require [test.core :refer [defscenario]]))\n"

let request_contents work =
  let run contents =
    let source = header ^ Printf.sprintf
      {|(defscenario demo {:asked :with-workspace :backend "p" :environments {"host" [%s]}
  :grace-ms 1 :limits {:depth 1 :memory-bytes 1 :processor-ms 1} :namespace "kit.probe"
  :runner "kit:r" :runner-memory-bytes 1 :soft-deadline-ms 1 :tests ["probe"]})
|} contents in
    let idx, project = evaluate work limits source in
    F.evaluate idx (P.modules idx) project in
  List.iter (fun (name, contents, expected) ->
    test name (fun () ->
      match ok_host (run contents) with
      | [scenario] ->
        text "kit:demo" scenario.label;
        check "definition location" (scenario.defined_at = site (work / "system/kit/test.sexp") 2 14);
        check "request content, path or order" (scenario.environments = ["host", expected]);
        text
          ("{:backend \"p\" :environments [\"host\"] :grace-ms 1 :limits {:depth 1 :memory-bytes 1 :processor-ms 1} :namespace \"kit.probe\" :scenario \"kit:demo\" :soft-deadline-ms 1 :test \"probe\"}\n")
          (declaration scenario "probe");
        check "test names" (scenario.tests = ["probe"])
      | _ -> failwith "expected one scenario"))
    ["request workspace at a directory",
       {|{:directory "checkout" :request :workspace :projects ["kit" "a"] :entries ["README.md" ".x"] :fixtures ["f"]}|},
       [F.Workspace {directory = "checkout"; projects = ["kit"; "a"];
                     entries = ["README.md"; ".x"]; fixtures = ["f"]}];
     "request build config at a path", {|{:path "config/build" :request :build-config}|},
       [F.Build_config {path = "config/build"}];
     "request workspace at dot can share the environment with the build config",
       {|{:directory "." :request :workspace :projects ["kit"] :entries [] :fixtures []} {:path "config" :request :build-config}|},
       [F.Workspace {directory = "."; projects = ["kit"]; entries = []; fixtures = []}; F.Build_config {path = "config"}]];
  let shape = "expected :path, :target and :artifact; or :directory and :target; or :directory, :packages and :platform; or :directory, :request, :projects, :entries and :fixtures; or :directory and :request; or :path and :request" in
  let request = "expected :request :workspace with :directory and its three lists, :request :toolchains with :directory, or :request :build-config with :path" in
  List.iter (fun (name, contents, message) ->
    test name (fun () ->
      (* A valid first content distinguishes the content number from a fixed 1. *)
      let contents = {|{:path "fixture" :target "kit:t" :artifact "data"} |} ^ contents in
      compare work (Refused {
        code = "evaluation-invalid"; place = "2:14"; chain = ["evaluating"];
        message = {|scenario demo: field :environments: environment "host": content 2: |} ^ message;
      }) (run contents)))
    ["request alone is not a content shape", "{:request :workspace}", shape;
     "request content cannot hold extra keys", {|{:directory "copy" :request :workspace :projects ["kit"] :entries [] :fixtures [] :target "kit:t"}|}, shape;
     "request workspace directory must be a string", {|{:directory 1 :request :workspace :projects ["kit"] :entries [] :fixtures []}|}, shape;
     "request build config path must be a string", "{:path nil :request :build-config}", shape;
     "request workspace needs directory", {|{:path "copy" :request :workspace}|}, request;
     "request build config needs path", {|{:directory "config" :request :build-config :projects ["kit"] :entries [] :fixtures []}|}, request;
     "unknown request keyword is refused", {|{:directory "copy" :request :store :projects ["kit"] :entries [] :fixtures []}|}, request;
     "request value must be one of the keywords", {|{:path "config" :request "build-config"}|}, request;
     "request workspace directory is checked", {|{:directory "copy/../work" :request :workspace :projects ["kit"] :entries [] :fixtures []}|},
       {|"copy/../work" is not a path of a directory|};
     "request build config path is checked", {|{:path "/config" :request :build-config}|},
       {|"/config" is not a path of a file|};
     "request build config cannot be at dot", {|{:path "." :request :build-config}|},
       {|"." is not a path of a file|}]

let repeated work =
  let original =
    header ^ {|
(def common {:depth 10000 :memory-bytes 2000 :processor-ms 30})
(defscenario zebra {:asked :with-workspace :tests ["z" "a"] :backend "process" :environments {"host" []}
  :grace-ms 7 :limits common :namespace "kit.probe" :runner "kit:runner"
  :runner-memory-bytes 1000 :soft-deadline-ms 20})
(defscenario alpha {:asked :with-workspace :tests ["q"] :backend "process" :environments {} :grace-ms 7
  :limits common :namespace "kit.probe" :runner "kit:runner" :runner-memory-bytes 1000
  :soft-deadline-ms 20})
|}
  in
  let edited =
    header ^ {|; Same scenarios, with reordered definitions and an inlined helper.
(defscenario alpha {:asked :with-workspace :tests ["q"] :backend (str "pro" "cess") :environments {} :grace-ms 7
  :limits {:depth 10000 :processor-ms 30 :memory-bytes 2000} :namespace "kit.probe"
  :runner "kit:runner" :runner-memory-bytes 1000 :soft-deadline-ms 20})
(def renamed {:memory-bytes 2000 :processor-ms 30 :depth 10000})
(defscenario zebra {:asked :with-workspace :backend "process" :environments {"host" []} :grace-ms 7 :limits renamed
  :namespace "kit.probe" :runner "kit:runner" :runner-memory-bytes 1000 :soft-deadline-ms 20
  :tests ["z" "a"]})
|}
  in
  let idx, project = evaluate work limits original in
  let same_modules = P.modules idx in
  let first = ok_host (F.evaluate idx same_modules project) in
  check "original order" (List.map (fun (s : F.scenario) -> s.name) first = ["zebra"; "alpha"]);
  check "second evaluation on the same command"
    (ok_host (F.evaluate idx same_modules project) = first);
  let unrelated = ok_host (F.evaluate idx same_modules (Option.get (P.project idx "unrelated"))) in
  check "unrelated evaluation actually collected its scenario"
    (List.map (fun (s : F.scenario) -> s.label) unrelated = ["unrelated:unrelated"]);
  check "after an unrelated test file" (ok_host (F.evaluate idx same_modules project) = first);
  let fresh = index work limits in
  check "in a fresh command"
    (ok_host (F.evaluate fresh (P.modules fresh) (Option.get (P.project fresh "kit"))) = first);
  let idx, project = evaluate work limits edited in
  let second = ok_host (F.evaluate idx (P.modules idx) project) in
  check "edited order" (List.map (fun (s : F.scenario) -> s.name) second = ["alpha"; "zebra"]);
  let by_label scenarios =
    List.map (fun (s : F.scenario) -> s.label, (normalized s, List.map (declaration s) s.tests)) scenarios
    |> List.sort (fun (a, _) (b, _) -> String.compare a b)
  in
  check "equal normalized values and declaration bytes" (by_label second = by_label first)

let evaluation_limits work =
  let expect kind limits source =
    let idx, project = evaluate work limits source in
    let expected = Refused {
      code = "evaluation-" ^ kind ^ "-limit"; place = "-";
      message = "evaluation exceeded its " ^ kind ^ " limit"; chain = [];
    } in
    compare work expected (F.evaluate idx (P.modules idx) project)
  in
  List.iter (fun (kind, limits, source) ->
    test (kind ^ " evaluation limit") (fun () -> expect kind limits source))
    [ "memory", {limits with memory_bytes = 100_000.}, "(ns test)\n;" ^ String.make 100_001 ' ';
      "depth", {limits with max_depth = 50}, "(ns test)\n" ^ String.make 100 '(' ];
  test "time evaluation limit" (fun () ->
    (* Give the one-second evaluation budget 30 seconds of wall time to report,
       even on a loaded host; removing the time check must not hang the suite. *)
    let old = Sys.signal Sys.sigalrm (Sys.Signal_handle (fun _ -> failwith "time limit did not end evaluation")) in
    ignore (Unix.alarm 30);
    Fun.protect
      ~finally:(fun () -> ignore (Unix.alarm 0); Sys.set_signal Sys.sigalrm old)
      (fun () -> expect "time" {limits with time_ms = 1_000.} "(ns test)\n(loop* [] (recur))\n"))

let name_bounds () =
  let name64 = "a" ^ String.make 63 '0' in
  let yes predicate values = List.iter (fun s -> check ("refused " ^ quote s) (predicate s)) values in
  let no predicate values = List.iter (fun s -> check ("accepted " ^ quote s) (not (predicate s))) values in
  yes F.is_label ["a:b"; name64 ^ ":" ^ name64; "a-1:z-2"];
  no F.is_label ["a"; "a:"; ":b"; "a:b:c"; "0a:b"; "a:b/z"; "a:" ^ name64 ^ "0"];
  yes F.is_test_name ["a"; ".hidden"; "A test"; "é" ^ String.make 253 'x'];
  no F.is_test_name [""; "."; ".."; "a/b"; "a\000b"; "é" ^ String.make 254 'x']

let environment_path_bound work =
  let prefix = String.concat "/" (List.init 15 (fun _ -> String.make 255 'a')) ^ "/" in
  let exact = prefix ^ String.make 160 'b' in
  check "fixture path has 4000 bytes" (String.length exact = 4_000);
  let run path =
    let source = header ^ Printf.sprintf
      {|(defscenario edge {:asked :with-workspace :backend "p" :environments {"host" [{:path "%s" :target "kit:t" :artifact "probe"}]}
   :grace-ms 1 :limits {:depth 1 :memory-bytes 1 :processor-ms 1} :namespace "kit.probe"
   :runner "kit:r" :runner-memory-bytes 1 :soft-deadline-ms 1 :tests ["probe"]})
|} path in
    let idx, project = evaluate work limits source in
    F.evaluate idx (P.modules idx) project
  in
  (match ok_host (run exact) with
   | [s] ->
     check "the 4000-byte path is preserved"
       (s.environments = ["host", [F.File {path = exact; target = "kit:t"; artifact = "probe"}]])
   | _ -> failwith "expected one scenario");
  let long = exact ^ "b" in
  compare work (Refused {
    code = "evaluation-invalid"; place = "2:14";
    message = "scenario edge: field :environments: environment \"host\": content 1: \"" ^
              long ^ "\" is not a path of a file";
    chain = ["evaluating"];
  }) (run long)

let declaration_limit work =
  (* In the documented declaration, the fixed parts and a 12-byte test name take
     179 bytes with LF and an empty environment vector. Its 975 64-byte names and
     one 30-byte name then add 975 * 67 + 32 = 65,357 bytes. *)
  let names = List.init 975 (Printf.sprintf "env%061d") @ [String.make 30 'z'] in
  let exact = "xxxxxxxxxxxx" in
  let source tests =
    let envs = String.concat " " (List.map (fun name -> quote name ^ " []") names) in
    header ^ Printf.sprintf
      "(defscenario edge {:asked :with-workspace :backend \"p\" :environments {%s} :grace-ms 1 :limits {:depth 1 :memory-bytes 1 :processor-ms 1} :namespace \"kit.edge\" :runner \"kit:r\" :runner-memory-bytes 1 :soft-deadline-ms 1 :tests %s})\n"
      envs (vector quote tests)
  in
  let run tests =
    let idx, p = evaluate work limits (source tests) in
    F.evaluate idx (P.modules idx) p
  in
  (match ok_host (run [exact]) with
   | [s] ->
     check "exact-boundary scenario kept its test" (s.tests = [exact]);
     check "exact-boundary declaration has 65536 bytes" (String.length (declaration s exact) = 65_536)
   | _ -> failwith "expected the boundary scenario");
  let first_oversize = "xxxxxxxxxxx\"" in
  compare work (Refused {
    code = "evaluation-invalid"; place = "2:14";
    message = {|scenario edge: the declaration of the test "xxxxxxxxxxx\"" is longer than 65536 bytes|};
    chain = ["evaluating"];
  }) (run [exact; first_oversize; exact ^ "a"])

let test_file_replaced_by_link work =
  let bytes = "(ns test)\n" in
  let idx, project = evaluate work limits bytes in
  let path = work / "system/kit/test.sexp" in
  check "the index found the regular test file" (project.test_file = Some path);
  Unix.rename path (work / "system/kit/original.sexp");
  Unix.symlink "original.sexp" path;
  text bytes (read path);
  match F.evaluate idx (P.modules idx) project with
  | Error d ->
    check "unlocated index refusal" (d.location = None && d.chain = []);
    text "error index system/kit/test.sexp: test file is not a regular file\n" (P.render d)
  | Ok _ -> failwith "evaluation accepted a symbolic link substituted for the indexed test file"

let () =
  temporary "test-file" (fun work ->
    fixture work;
    corpus work "tests/corpus/test-files/scenarios.cases";
    corpus work "tests/corpus/test-files/host.cases";
    request_contents work;
    test "repeat evaluation and edit without changing a declaration" (fun () -> repeated work);
    test "label and test name byte boundaries" name_bounds;
    test "environment paths accept 4000 bytes and refuse 4001" (fun () -> environment_path_bound work);
    evaluation_limits work;
    test "declaration byte limit, including LF, in test order" (fun () -> declaration_limit work);
    test "an indexed test file replaced by a symbolic link is refused"
      (fun () -> test_file_replaced_by_link work));
  finish ()
