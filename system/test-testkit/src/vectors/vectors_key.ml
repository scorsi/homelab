(* The vectors of the run key (test-engine/docs/reuse.md, "The key of a run"): first what each
   one is made of, then the code that encodes it. *)

open Vectors_layout

(* The fixtures. *)

type reference = { kind : int; size : int64; algorithm : int; digest : string }

type input =
  | File of string * int * reference  (* path, executable flag *)
  | Root of string * reference list  (* path, packages *)
  | Given of string * reference
  | Tagged of int * input  (* the input with its tag replaced *)

type run = {
  program : string;
  arguments : string list;
  environment : (string * string) list;
  deadline : int64;
  memory : int64;
  states_class : int;
  results : string list;
  inputs : input list;
}

type source =
  | Run of run
  | Changed of change * run
  | Without_inputs of run * string  (* all that precedes the inputs, then these bytes *)
  | Bytes of string

type vector =
  | Accepted of run
  | Refused of source * string  (* the message of the table of "Reading a run" *)

(* Distinct bytes and lengths of the references catch two of them swapped, a kind lost or an
   integer narrowed. *)
let blob_of size byte = { kind = blob; size; algorithm = blake3; digest = repeated byte }
let node_of size byte = { kind = node; size; algorithm = blake3; digest = repeated byte }
let blob_bytes digest bytes =
  { kind = blob; size = Int64.of_int (String.length bytes); algorithm = blake3;
    digest = digest bytes }
let runner_size = 0x0102030405060708L
let runner = blob_of runner_size 0x12
let data = blob_of 17L 0x34
let changed = blob_of 17L 0x35
let node_a = node_of 80L 0xfe
let node_b = node_of 81L 0x23

let declaration = File ("declaration.sexp", 0, data)
let installed = Root ("environments/e/root", [node_a; node_b])
let program = File ("runner/main", 1, runner)
let other_program = File ("runner/other", 1, data)

let minimal =
  { program = "runner/main"; arguments = []; environment = []; deadline = 1L; memory = 2L;
    states_class = 0; results = []; inputs = [program] }

let scenario =
  { program = "runner/main"; arguments = [""; "\xff\x80"];
    environment = ["Z", ""; "\x81", "\xfe"]; deadline = 0x04030201L; memory = 4294967298L;
    states_class = 1; results = ["log"; "report"];
    inputs = [declaration; installed; program; other_program] }

(* The inputs of the scenario run with its first or its second replaced. *)
let with_declaration input = { scenario with inputs = [input; installed; program; other_program] }
let with_root input = { scenario with inputs = [declaration; input; program; other_program] }

(* The minimal run with other inputs, other result files, or another blob for its program. *)
let inputs inputs = { minimal with inputs }
let results results = { minimal with results }
let main reference = inputs [File ("runner/main", 1, reference)]

let under_root = "environments/e/root/a"
let not_a_run = "not a run"
let not_executable = "program is not an executable input"
let under = "an input lies under a root"

let vectors digest =
  let configuration limit =
    blob_bytes digest
      ("build-engine-config 3\n"
       ^ "eval-time-limit-ms " ^ limit ^ "\n"
       ^ "eval-memory-limit-bytes 1073741824\n"
       ^ "eval-depth-limit 10000\n"
       ^ "language-library foundation/sexp-lang\n")
  in
  let configuration, changed_configuration = configuration "60000", configuration "60001" in
  let config_path = "environments/e/config" in
  let with_configuration reference =
    { scenario with
      inputs = [declaration; Given (config_path, reference); installed; program; other_program] }
  in
  let wrong_kind = { configuration with kind = tree } in
  [ "minimal", Accepted minimal;
    "maximum-deadline", Accepted { minimal with deadline = largest };
    "maximum-memory", Accepted { minimal with memory = largest };
    "scenario", Accepted scenario;
    "scenario-given", Accepted (with_configuration configuration);
    "scenario-given-moved",
    Accepted
      { scenario with
        inputs =
          [declaration; installed; Given ("environments/e/settings", configuration); program;
           other_program] };
    "scenario-given-reference", Accepted (with_configuration changed_configuration);
    "root-prefix-neighbour",
    Accepted
      { scenario with
        inputs =
          [declaration; installed; File ("environments/e/rootish/note", 0, data); program;
           other_program] };
    "scenario-program", Accepted { scenario with program = "runner/other" };
    "scenario-arguments", Accepted { scenario with arguments = [""; "\xfe\x80"] };
    "scenario-argument-order", Accepted { scenario with arguments = ["\xff\x80"; ""] };
    "scenario-variable-name",
    Accepted { scenario with environment = ["Y", ""; "\x81", "\xfe"] };
    "scenario-variable-value",
    Accepted { scenario with environment = ["Z", "\xfd"; "\x81", "\xfe"] };
    "scenario-variable-order",
    Accepted { scenario with environment = ["\x81", "\xfe"; "Z", ""] };
    "scenario-deadline", Accepted { scenario with deadline = 0x04030202L };
    "scenario-memory", Accepted { scenario with memory = 4294967299L };
    "scenario-states-class", Accepted { scenario with states_class = 0 };
    "scenario-result-name", Accepted { scenario with results = ["log"; "trace"] };
    "scenario-file-path", Accepted (with_declaration (File ("description.sexp", 0, data)));
    "scenario-file-flag", Accepted (with_declaration (File ("declaration.sexp", 1, data)));
    "scenario-file-reference",
    Accepted (with_declaration (File ("declaration.sexp", 0, changed)));
    "scenario-root-path",
    Accepted (with_root (Root ("environments/e/new", [node_a; node_b])));
    "scenario-root-package", Accepted (with_root (Root ("environments/e/root", [node_a])));
    "scenario-package-order",
    Accepted (with_root (Root ("environments/e/root", [node_b; node_a])));
    "scenario-input-tag", Accepted (with_declaration (Root ("declaration.sexp", [node_a])));

    "short-magic", Refused (Bytes "HTS", "truncated");
    "wrong-magic-only", Refused (Bytes "XXXX", not_a_run);
    "short-header", Refused (Changed (Take 5, minimal), "truncated");
    "short-reference", Refused (Changed (Cut 1, minimal), "truncated");
    "short-string", Refused (Changed (Take 12, minimal), "truncated");
    "wrong-magic", Refused (Changed (Overwrite (0, "?"), minimal), not_a_run);
    "wrong-kind", Refused (Changed (Overwrite (4, "\x02"), minimal), not_a_run);
    "version-one",
    Refused (Changed (Overwrite (5, "\x01"), minimal), "unknown run version 1");
    "wrong-version",
    Refused (Changed (Overwrite (5, "\xff"), minimal), "unknown run version 255");
    "deadline-too-large",
    Refused (Run { minimal with deadline = too_large }, "number too large");
    "memory-too-large", Refused (Run { minimal with memory = too_large }, "number too large");
    (* A count of 2^32 - 1 and one byte. *)
    "impossible-input-count",
    Refused (Without_inputs (minimal, "\xff\xff\xff\xff\xff"), "truncated");
    "flag-states-class", Refused (Run { minimal with states_class = 2 }, "invalid flag");
    "flag-executable",
    Refused (Run (inputs [File ("runner/main", 255, runner)]), "invalid flag");
    "input-tag", Refused (Run (inputs [Tagged (254, program)]), "unknown input tag 254");
    "blob-kind", Refused (Run (main node_a), "invalid reference");
    "blob-algorithm", Refused (Run (main { runner with algorithm = 2 }), "invalid reference");
    "blob-size-too-large",
    Refused (Run (main (blob_of too_large 0x12)), "number too large");
    "size-before-wrong-reference-kind",
    Refused (Run (main (node_of too_large 0x12)), "number too large");
    "node-size-too-large",
    Refused
      (Run (inputs [Root ("environments/e/root", [node_of too_large 0xfe]); program]),
       "number too large");
    "root-reference",
    Refused
      (Run
         { scenario with
           inputs = [declaration; Root ("environments/e/root", [runner]); program] },
       "invalid reference");
    "result-utf8", Refused (Run (results ["\xc0\xaf"]), "invalid UTF-8");
    "result-order",
    Refused (Run (results ["report"; "log"]), "result files are not in order");
    "result-duplicate",
    Refused (Run (results ["log"; "log"]), "result files are not in order");
    "input-order", Refused (Run (inputs [program; declaration]), "inputs are not in order");
    "input-duplicate", Refused (Run (inputs [program; program]), "inputs are not in order");
    "given-input-order",
    Refused
      (Run (inputs [Given ("environments/e/z", configuration); Given (config_path, configuration);
                    program]),
       "inputs are not in order");
    "given-reference-kind",
    Refused (Run (with_configuration wrong_kind), "invalid reference");
    "given-reference-algorithm",
    Refused
      (Run (with_configuration { configuration with algorithm = 2 }), "invalid reference");
    "given-size-before-wrong-reference-kind",
    Refused
      (Run (with_configuration { wrong_kind with size = too_large }), "number too large");
    "given-short-reference",
    Refused (Changed (Cut 1, inputs [program; Given ("settings", configuration)]), "truncated");
    "program-absent",
    Refused (Run { minimal with program = "runner/other" }, not_executable);
    "program-root",
    Refused
      (Run { minimal with program = "environments/e/root"; inputs = [installed; program] },
       not_executable);
    "program-given",
    Refused
      (Run { minimal with program = config_path; inputs = [Given (config_path, configuration)] },
       not_executable);
    "program-not-executable",
    Refused (Run (inputs [File ("runner/main", 0, runner)]), not_executable);
    "file-under-root",
    Refused (Run (inputs [installed; File (under_root, 0, data); program]), under);
    "root-under-root",
    Refused (Run (inputs [installed; Root (under_root, [node_a]); program]), under);
    "given-under-root",
    Refused (Run (inputs [installed; Given ("environments/e/root/config", configuration); program]),
       under);
    "file-under-root-before-truncation",
    Refused
      (Changed (Cut 1, inputs [installed; File (under_root, 0, data); program]), "truncated");
    "order-before-program-check",
    Refused
      (Run { minimal with program = "absent"; inputs = [program; declaration] },
       "inputs are not in order");
    "trailing", Refused (Changed (Append "\x00", minimal), "trailing bytes") ]

(* The encoding. Nothing is validated or sorted: a refused vector has the same layout as an
   accepted one. *)

let encode_reference { kind; size; algorithm; digest } =
  Vectors_layout.reference ~kind ~size ~algorithm digest

let rec encode_input = function
  | File (path, executable, reference) ->
      u8 1 ^ bstr path ^ u8 executable ^ encode_reference reference
  | Root (path, packages) -> u8 2 ^ bstr path ^ list (List.map encode_reference packages)
  | Given (path, reference) -> u8 3 ^ bstr path ^ encode_reference reference
  | Tagged (tag, input) ->
      let bytes = encode_input input in
      u8 tag ^ String.sub bytes 1 (String.length bytes - 1)

(* All of a run but its inputs, which come last. *)
let before_inputs run =
  "HTST" ^ u8 1 ^ u8 2
  ^ bstr run.program
  ^ list (List.map bstr run.arguments)
  ^ list (List.map (fun (name, value) -> bstr name ^ bstr value) run.environment)
  ^ u64 run.deadline ^ u64 run.memory ^ u8 run.states_class
  ^ list (List.map bstr run.results)

let encode run = before_inputs run ^ list (List.map encode_input run.inputs)

let key digest bytes = digest ("homelab-test-run-key\x00" ^ bytes)

let bytes_of = function
  | Run run -> encode run
  | Changed (edit, run) -> change edit (encode run)
  | Without_inputs (run, more) -> before_inputs run ^ more
  | Bytes bytes -> bytes

let accepted digest =
  List.filter_map (function
    | name, Accepted run ->
        let bytes = encode run in
        Some (name, [hex bytes; hex (key digest bytes)])
    | _, Refused _ -> None) (vectors digest)

let refused digest =
  List.filter_map (function
    | name, Refused (source, message) ->
        Some (Vectors_layout.refused (name, bytes_of source, message))
    | _, Accepted _ -> None) (vectors digest)
