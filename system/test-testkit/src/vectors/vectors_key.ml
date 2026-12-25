(* The vectors of the run key (test-engine/docs/reuse.md, "The key of a run"). Nothing is
   validated or sorted here: a refused vector has the same layout as an accepted one. *)

open Vectors_layout

type run = {
  program : string;
  arguments : string list;
  environment : (string * string) list;
  deadline : int64;
  memory : int64;
  states_class : int;
  results : string list;
  inputs : string list;  (* each encoded *)
}

(* All of a run but its inputs, which come last. *)
let before_inputs run =
  "HTST" ^ u8 1 ^ u8 1
  ^ bstr run.program
  ^ list (List.map bstr run.arguments)
  ^ list (List.map (fun (name, value) -> bstr name ^ bstr value) run.environment)
  ^ u64 run.deadline ^ u64 run.memory ^ u8 run.states_class
  ^ list (List.map bstr run.results)

let encode run = before_inputs run ^ list run.inputs

let key digest bytes = digest ("homelab-test-run-key\x00" ^ bytes)

let file path executable reference = u8 1 ^ bstr path ^ u8 executable ^ reference
let root path packages = u8 2 ^ bstr path ^ list packages
let given path = u8 3 ^ bstr path

(* The references are fixture values. Distinct bytes and lengths catch two references swapped,
   a kind lost or an integer narrowed. *)
let blob_of ?(algorithm = blake3) size byte = reference ~kind:blob ~size ~algorithm (repeated byte)
let node_of size byte = reference ~kind:node ~size ~algorithm:blake3 (repeated byte)

let runner_size = 0x0102030405060708L
let runner = blob_of runner_size 0x12
let data = blob_of 17L 0x34
let changed = blob_of 17L 0x35
let node_a = node_of 80L 0xfe
let node_b = node_of 81L 0x23

let declaration = file "declaration.sexp" 0 data
let installed = root "environments/e/root" [node_a; node_b]
let program = file "runner/main" 1 runner
let other_program = file "runner/other" 1 data

let minimal =
  { program = "runner/main"; arguments = []; environment = []; deadline = 1L; memory = 2L;
    states_class = 0; results = []; inputs = [program] }

let scenario =
  { program = "runner/main"; arguments = [""; "\xff\x80"];
    environment = ["Z", ""; "\x81", "\xfe"]; deadline = 0x04030201L; memory = 4294967298L;
    states_class = 1; results = ["log"; "report"];
    inputs = [declaration; installed; program; other_program] }

(* The inputs of the scenario run with one of the first two replaced. *)
let with_declaration input = { scenario with inputs = [input; installed; program; other_program] }
let with_root input = { scenario with inputs = [declaration; input; program; other_program] }

let runs =
  let first = List.hd scenario.environment and second = List.nth scenario.environment 1 in
  [ "minimal", minimal;
    "maximum-deadline", { minimal with deadline = largest };
    "maximum-memory", { minimal with memory = largest };
    "scenario", scenario;
    "scenario-given",
    { scenario with
      inputs = [declaration; given "environments/e/config"; installed; program; other_program] };
    "scenario-given-moved",
    { scenario with
      inputs = [declaration; installed; given "environments/e/settings"; program; other_program] };
    "root-prefix-neighbour",
    { scenario with
      inputs =
        [declaration; installed; file "environments/e/rootish/note" 0 data; program;
         other_program] };
    "scenario-program", { scenario with program = "runner/other" };
    "scenario-arguments", { scenario with arguments = [""; "\xfe\x80"] };
    "scenario-argument-order", { scenario with arguments = List.rev scenario.arguments };
    "scenario-variable-name", { scenario with environment = ["Y", ""; second] };
    "scenario-variable-value", { scenario with environment = ["Z", "\xfd"; second] };
    "scenario-variable-order", { scenario with environment = [second; first] };
    "scenario-deadline", { scenario with deadline = Int64.succ scenario.deadline };
    "scenario-memory", { scenario with memory = Int64.succ scenario.memory };
    "scenario-states-class", { scenario with states_class = 0 };
    "scenario-result-name", { scenario with results = ["log"; "trace"] };
    "scenario-file-path", with_declaration (file "description.sexp" 0 data);
    "scenario-file-flag", with_declaration (file "declaration.sexp" 1 data);
    "scenario-file-reference", with_declaration (file "declaration.sexp" 0 changed);
    "scenario-root-path", with_root (root "environments/e/new" [node_a; node_b]);
    "scenario-root-package", with_root (root "environments/e/root" [node_a]);
    "scenario-package-order", with_root (root "environments/e/root" [node_b; node_a]);
    "scenario-input-tag", with_declaration (root "declaration.sexp" [node_a]) ]

let accepted digest =
  List.map (fun (name, run) ->
    let bytes = encode run in
    (name, [hex bytes; hex (key digest bytes)])) runs

(* The messages are those of the table of "Reading a run", in the order of its checks. *)
let refused () =
  let run = encode minimal in
  let inputs inputs = encode { minimal with inputs } in
  let main reference = inputs [file "runner/main" 1 reference] in
  let under_root = "environments/e/root/a" in
  let results results = encode { minimal with results } in
  List.map Vectors_layout.refused
    [ "short-magic", "HTS", "truncated";
      "wrong-magic-only", "XXXX", "not a run";
      "short-header", take 5 run, "truncated";
      "short-reference", cut 1 run, "truncated";
      "short-string", take 12 run, "truncated";
      "wrong-magic", overwrite 0 "?" run, "not a run";
      "wrong-kind", overwrite 4 (u8 2) run, "not a run";
      "wrong-version", overwrite 5 (u8 255) run, "unknown run version 255";
      "deadline-too-large", encode { minimal with deadline = too_large }, "number too large";
      "memory-too-large", encode { minimal with memory = too_large }, "number too large";
      (* A count of 2^32 - 1 and one byte. *)
      "impossible-input-count", before_inputs minimal ^ "\xff\xff\xff\xff\xff", "truncated";
      "flag-states-class", encode { minimal with states_class = 2 }, "invalid flag";
      "flag-executable", inputs [file "runner/main" 255 runner], "invalid flag";
      "input-tag",
      inputs [u8 254 ^ String.sub program 1 (String.length program - 1)],
      "unknown input tag 254";
      "blob-kind", main node_a, "invalid reference";
      "blob-algorithm", main (blob_of ~algorithm:2 runner_size 0x12), "invalid reference";
      "blob-size-too-large", main (blob_of too_large 0x12), "number too large";
      "size-before-wrong-reference-kind", main (node_of too_large 0x12), "number too large";
      "node-size-too-large",
      inputs [root "environments/e/root" [node_of too_large 0xfe]; program],
      "number too large";
      "root-reference",
      encode
        { scenario with
          inputs = [declaration; root "environments/e/root" [runner]; program] },
      "invalid reference";
      "result-utf8", results ["\xc0\xaf"], "invalid UTF-8";
      "result-order", results ["report"; "log"], "result files are not in order";
      "result-duplicate", results ["log"; "log"], "result files are not in order";
      "input-order", inputs [program; declaration], "inputs are not in order";
      "input-duplicate", inputs [program; program], "inputs are not in order";
      "program-absent",
      encode { minimal with program = "runner/other" },
      "program is not an executable input";
      "program-root",
      encode { minimal with program = "environments/e/root"; inputs = [installed; program] },
      "program is not an executable input";
      "program-not-executable",
      inputs [file "runner/main" 0 runner],
      "program is not an executable input";
      "file-under-root",
      inputs [installed; file under_root 0 data; program],
      "an input lies under a root";
      "root-under-root",
      inputs [installed; root under_root [node_a]; program],
      "an input lies under a root";
      "given-under-root",
      inputs [installed; given "environments/e/root/config"; program],
      "an input lies under a root";
      "file-under-root-before-truncation",
      cut 1 (inputs [installed; file under_root 0 data; program]),
      "truncated";
      "order-before-program-check",
      encode { minimal with program = "absent"; inputs = [program; declaration] },
      "inputs are not in order";
      "trailing", run ^ "\x00", "trailing bytes" ]
