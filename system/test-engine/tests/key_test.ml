open Test_support
open Test_key
open Vector_support

let blob size byte =
  let hex = String.concat "" (List.init 32 (fun _ -> byte)) in
  Option.get (Cas_ref.of_text ("blob," ^ size ^ ",b3:" ^ hex))

let node size byte =
  let hex = String.concat "" (List.init 32 (fun _ -> byte)) in
  match Cas_ref.any_of_text ("node," ^ size ^ ",b3:" ^ hex) with
  | Some (Cas_ref.Node node) -> node
  | _ -> failwith "invalid fixture node"

let runner = blob "72623859790382856" "12"
let data = blob "17" "34"
let node_a = node "80" "fe"
let node_b = node "81" "23"
let file path executable reference = File { path; executable; reference }
let root path packages = Root { path; packages }
(* The configuration of the vectors that have one (system/test-testkit/src/vectors/vectors_key.ml). *)
let configuration = Store.hash_bytes
  "build-engine-config 3\n\
   eval-time-limit-ms 60000\n\
   eval-memory-limit-bytes 1073741824\n\
   eval-depth-limit 10000\n\
   language-library foundation/sexp-lang\n"
let given path = Given { path; reference = configuration }
let declaration = file "declaration.sexp" false data
let installed = root "environments/e/root" [node_a; node_b]
let main = file "runner/main" true runner
let alternate = file "runner/other" true data

let minimal = {
  program = "runner/main"; arguments = []; environment = [];
  deadline_ms = 1; memory_bytes = 2; states_class = false; result_files = [];
  inputs = [main];
}

let scenario = {
  program = "runner/main"; arguments = [""; "\xff\x80"]; environment = ["Z", ""; "\x81", "\xfe"];
  deadline_ms = 0x04030201; memory_bytes = 4_294_967_298; states_class = true;
  result_files = ["log"; "report"]; inputs = [declaration; installed; main; alternate];
}

let with_given path = { scenario with inputs = given path :: scenario.inputs }

let accepted_fields = function
  | [bytes; hex] -> unhex bytes, hex
  | _ -> failwith "expected canonical bytes and key"

let run_key run = key (encode run)

let () =
  let largest = 4_611_686_018_427_387_903 in
  check_vectors "key.tsv" accepted_fields (fun name (bytes, expected) ->
    let decoded = ok (decode bytes) in
    text bytes (encode decoded);
    text expected (hex (key bytes));
    check "text key parses back to the same key"
      (match of_hex expected with Some parsed -> equal parsed (key bytes) | None -> false);
    match name with
    | "minimal" ->
      check "decoded minimal run fields differ" (decoded = minimal);
      text bytes (encode minimal)
    | "scenario" ->
      check "decoded scenario run fields differ" (decoded = scenario);
      text bytes (encode scenario)
    | "scenario-given" | "scenario-given-moved" ->
      let path = if name = "scenario-given" then "environments/e/config" else "environments/e/settings" in
      let expected_run = with_given path in
      text bytes (encode expected_run);
      let contents =
        if name = "scenario-given" then [given path; installed] else [installed; given path] in
      let expected_decoded = { scenario with inputs = declaration :: contents @ [main; alternate] } in
      check "decoded scenario and its given input differ" (decoded = expected_decoded);
      check "the given input changes the key" (not (equal (run_key scenario) (run_key expected_run)))
    | "maximum-deadline" ->
      let expected = { minimal with deadline_ms = largest } in
      check "decoded maximum deadline differs" (decoded = expected);
      text bytes (encode expected)
    | "maximum-memory" ->
      let expected = { minimal with memory_bytes = largest } in
      check "decoded maximum memory differs" (decoded = expected);
      text bytes (encode expected)
    | _ -> ());
  check_vectors "key-refused.tsv" refused_fields (fun _ (bytes, expected) ->
    refuses expected (decode bytes));
  List.iter (fun (name, variant) ->
    test ("key changes with " ^ name) (fun () ->
      check "unchanged key" (not (equal (run_key scenario) (run_key variant)))))
    [
      "program", { scenario with program = "runner/other" };
      "arguments", { scenario with arguments = [""; "\xfe\x80"] };
      "argument order", { scenario with arguments = List.rev scenario.arguments };
      "environment name", { scenario with environment = ["Y", ""; "\x81", "\xfe"] };
      "environment value", { scenario with environment = ["Z", "\xfd"; "\x81", "\xfe"] };
      "environment order", { scenario with environment = List.rev scenario.environment };
      "deadline", { scenario with deadline_ms = scenario.deadline_ms + 1 };
      "memory limit", { scenario with memory_bytes = scenario.memory_bytes + 1 };
      "statement flag", { scenario with states_class = false };
      "result file names", { scenario with result_files = ["log"; "trace"] };
      "file path", { scenario with inputs = [file "description.sexp" false data; installed; main; alternate] };
      "file flag", { scenario with inputs = [file "declaration.sexp" true data; installed; main; alternate] };
      "file reference size", { scenario with inputs = [file "declaration.sexp" false (blob "18" "34"); installed; main; alternate] };
      "file reference digest", { scenario with inputs = [file "declaration.sexp" false (blob "17" "35"); installed; main; alternate] };
      "program reference", { scenario with inputs = [declaration; installed; file "runner/main" true data; alternate] };
      "sibling executable reference", { scenario with inputs = [declaration; installed; main; file "runner/other" true runner] };
      "root path", { scenario with inputs = [declaration; root "environments/e/new" [node_a; node_b]; main; alternate] };
      "root package references", { scenario with inputs = [declaration; root "environments/e/root" [node_a]; main; alternate] };
      "root package order", { scenario with inputs = [declaration; root "environments/e/root" [node_b; node_a]; main; alternate] };
      "input kind", { scenario with inputs = [root "declaration.sexp" [node_a]; installed; main; alternate] };
    ];
  test "encode sorts sets but preserves sequences" (fun () ->
    let reordered = {
      scenario with result_files = List.rev scenario.result_files; inputs = List.rev scenario.inputs
    } in
    text (encode scenario) (encode reordered);
    check "reordering sets changed the key" (equal (run_key scenario) (run_key reordered)));
  List.iter (fun (name, invalid) ->
    test ("encode refuses " ^ name) (fun () -> invalid_argument (fun () -> encode invalid)))
    [
      "duplicate result files", { minimal with result_files = ["a"; "a"] };
      "duplicate inputs", { minimal with inputs = [main; main] };
      "input under a root", { minimal with inputs = [installed; main; file "environments/e/root/a" false data] };
      "given input under a root", { minimal with inputs = [installed; main; given "environments/e/root/config"] };
      "non-executable program", { minimal with inputs = [file "runner/main" false runner] };
      "negative deadline", { minimal with deadline_ms = -1 };
      "negative memory limit", { minimal with memory_bytes = -1 };
    ];
  test "moving a given input changes the key" (fun () ->
    check "moving the input kept the key"
      (not (equal (run_key (with_given "environments/e/config"))
                  (run_key (with_given "environments/e/settings")))));
  test "identical rebuilt bytes at another location preserve keys; one changed byte affects only consumers"
    (fun () ->
      temporary "key" (fun directory ->
        let before = directory / "original" and after = directory / "rebuilt" in
        Unix.mkdir before 0o700;
        Unix.mkdir after 0o700;
        let runner_path = before / "runner" and moved_runner = after / "moved-runner" in
        let input_path = before / "input" and moved_input = after / "moved-input" in
        write runner_path "runner";
        write moved_runner "runner";
        write input_path "abc";
        write moved_input "abc";
        let consumes runner_path input_path =
          run_key { minimal with inputs = [
            file "input" false (Store.hash_file input_path);
            file "runner/main" true (Store.hash_file runner_path)
          ] }
        in
        let independent runner_path =
          run_key { minimal with inputs = [file "runner/main" true (Store.hash_file runner_path)] }
        in
        let first = consumes runner_path input_path and other = independent runner_path in
        check "rebuild of identical artifacts changed the key" (equal first (consumes moved_runner moved_input));
        write moved_input "axc";
        check "changed artifact kept consumer key" (not (equal first (consumes moved_runner moved_input)));
        check "changed artifact affected a non-consumer" (equal other (independent moved_runner))));
  finish ()
