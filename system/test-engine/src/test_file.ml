module B = Sexp_budget
module E = Sexp_eval
module M = Sexp_module
module N = Sexp_number
module P = Test_projects
module V = Sexp_value

type content =
  | File of { path : string; target : string; artifact : string }
  | Directory of { directory : string; target : string }
  | Root of { directory : string; packages : string list; platform : string }

type limits = { depth : int; memory_bytes : int; processor_ms : int }

type scenario = {
  name : string;
  label : string;
  backend : string;
  environments : (string * content list) list;
  grace_ms : int;
  limits : limits;
  namespace : string;
  runner : string;
  runner_memory_bytes : int;
  soft_deadline_ms : int;
  tests : string list;
  defined_at : V.location;
}

(* Names *)

let is_name text =
  let letter c = c >= 'a' && c <= 'z' in
  text <> "" && String.length text <= 64 && letter text.[0] &&
  String.for_all (fun c -> letter c || (c >= '0' && c <= '9') || c = '-') text

let is_label text =
  match String.split_on_char ':' text with
  | [project; named] -> is_name project && is_name named
  | _ -> false

let is_namespace_name text =
  String.length text <= 255 && String.contains text '.' &&
  List.for_all is_name (String.split_on_char '.' text)

let is_artifact_name text =
  not (List.mem text [""; "."; ".."]) &&
  not (String.exists (fun c -> c = '/' || c = '\000') text)

let is_test_name text = is_artifact_name text && String.length text <= 255

(* A component of a path is what a test name is. *)
let is_file_path text =
  String.length text <= 4000 && List.for_all is_test_name (String.split_on_char '/' text)

let is_directory_path text = text = "." || is_file_path text

let is_platform text =
  text <> "" && String.length text <= 64 &&
  String.for_all (function
      | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | '.' -> true
      | _ -> false) text

(* The checks of a scenario *)

exception Invalid of string
let invalid fmt = Printf.ksprintf (fun text -> raise (Invalid text)) fmt

let keyword name = V.Keyword {V.namespace = None; name}

let fields =
  ["backend"; "environments"; "grace-ms"; "limits"; "namespace"; "runner"; "runner-memory-bytes";
   "soft-deadline-ms"; "tests"]

(* An integer from 1. One that an OCaml integer does not hold is out of range. *)
let positive = function
  | V.Number (N.Integer n) -> Option.bind (N.Integer.to_int n) (fun n -> if n >= 1 then Some n else None)
  | _ -> None

(* The entries of a map whose keys are keywords without namespace, in canonical order, which is
   the bytewise order of the keys; nothing for another value. *)
let entries budget = function
  | V.Map (map, _) ->
      let entry = function
        | V.Keyword {namespace = None; name}, value -> Some (name, value)
        | _ -> None in
      let bindings = V.Map.bindings budget map in
      let entries = List.filter_map entry bindings in
      if List.compare_lengths entries bindings = 0 then entries else []
  | _ -> []

let strings budget = function
  | V.Vector (items, _) ->
      let items = V.Vector.to_list budget items in
      let texts = List.filter_map (function V.String text -> Some text | _ -> None) items in
      if List.compare_lengths texts items = 0 then texts else []
  | _ -> []

let quoted budget text = Sexp_printer.to_string budget (V.String text)

let content budget ~where value =
  let refuse text = invalid "%s%s" where text in
  let check accepts text what = if not (accepts text) then refuse (quoted budget text ^ what) in
  let is_target text = check is_label text " is not a label" in
  let is_directory text = check is_directory_path text " is not a path of a directory" in
  match entries budget value with
  | ["artifact", V.String artifact; "path", V.String path; "target", V.String target] ->
      check is_file_path path " is not a path of a file";
      is_target target;
      check is_artifact_name artifact " is not the name of an artifact";
      File {path; target; artifact}
  | ["directory", V.String directory; "target", V.String target] ->
      is_directory directory;
      is_target target;
      Directory {directory; target}
  | ["directory", V.String directory; "packages", packages; "platform", V.String platform] ->
      is_directory directory;
      let written = strings budget packages in
      let packages = List.sort_uniq String.compare written in
      if packages = [] || List.compare_lengths packages written <> 0 ||
         not (List.for_all is_label packages) then
        refuse "expected one or more labels of packages, each once";
      check is_platform platform " is not a platform";
      Root {directory; packages; platform}
  | _ ->
      refuse "expected :path, :target and :artifact; or :directory and :target; \
              or :directory, :packages and :platform"

let environments budget value =
  let written = match value with
    | V.Map (map, _) ->
        List.map (function
            | V.String name, V.Vector (contents, _) -> Some (name, contents)
            | _ -> None) (V.Map.bindings budget map)
    | _ -> [None] in
  if List.mem None written then
    invalid "field :environments: expected a map from names of environments to vectors of contents";
  List.map (fun (name, contents) ->
      let shown = quoted budget name in
      if not (is_name name) then
        invalid "field :environments: %s is not the name of an environment" shown;
      if name = "log" || name = "clock" then
        invalid "field :environments: %s is a name that the runner hands itself" shown;
      let alone = V.Vector.length contents = 1 in
      name, List.mapi (fun i value ->
          let where =
            Printf.sprintf "field :environments: environment %s: content %d: " shown (i + 1) in
          match content budget ~where value with
          | Root {directory = "."; _} when not alone ->
              invalid "%sa root at \".\" is the only content of its environment" where
          | content -> content) (V.Vector.to_list budget contents))
    (List.filter_map Fun.id written)

let limits budget value =
  let refuse () =
    invalid "field :limits: expected exactly :depth, :memory-bytes and :processor-ms, \
             integers from 1, the depth at most 10000" in
  match entries budget value with
  | ["depth", depth; "memory-bytes", memory; "processor-ms", processor] ->
      (match positive depth, positive memory, positive processor with
       | Some depth, Some memory_bytes, Some processor_ms when depth <= 10_000 ->
           {depth; memory_bytes; processor_ms}
       | _ -> refuse ())
  | _ -> refuse ()

let tests budget value =
  let tests = strings budget value in
  if tests = [] then invalid "field :tests: expected a vector of one or more names of tests";
  List.iter (fun test ->
      if not (is_test_name test) then
        invalid "field :tests: %s is not the name of a test" (quoted budget test)) tests;
  let seen = Hashtbl.create 16 in
  List.iter (fun test ->
      if Hashtbl.mem seen test then
        invalid "field :tests: %s is given twice" (quoted budget test);
      Hashtbl.add seen test ()) tests;
  tests

let max_declaration_length = 65_536

(* The length of the declaration of a run of a test (system/test-runner/docs/formats.md). *)
let declaration_length budget scenario =
  let map entries =
    V.Map (List.fold_left (fun map (name, value) -> V.Map.add budget (keyword name) value map)
             V.Map.empty entries, V.no_annotation) in
  let integer n = V.Number (N.of_int n) in
  let names = List.map (fun (name, _) -> V.String name) scenario.environments in
  let declaration test =
    map
      ["backend", V.String scenario.backend;
       "environments", V.Vector (V.Vector.of_list budget names, V.no_annotation);
       "grace-ms", integer scenario.grace_ms;
       "limits", map
         ["depth", integer scenario.limits.depth;
          "memory-bytes", integer scenario.limits.memory_bytes;
          "processor-ms", integer scenario.limits.processor_ms];
       "namespace", V.String scenario.namespace;
       "scenario", V.String scenario.label;
       "soft-deadline-ms", integer scenario.soft_deadline_ms;
       "test", V.String test] in
  let shared = String.length (Sexp_printer.document budget [declaration ""]) in
  (* The empty name is printed as two quotes. *)
  fun test -> shared - 2 + String.length (quoted budget test)

let check ~project ~name ~defined_at budget value =
  try
    let map = match value with
      | V.Map (map, _) -> map
      | _ -> invalid "expected a map of fields" in
    let field name = match V.Map.find budget (keyword name) map with
      | Some value -> value
      | None -> invalid "missing field :%s" name in
    List.iter (fun name -> ignore (field name)) fields;
    let known = List.map keyword fields in
    List.iter (fun (key, _) ->
        if not (List.exists (V.equal budget key) known) then
          invalid "unknown field %s" (Sexp_printer.to_string budget key))
      (V.Map.bindings budget map);
    let text name accepts what = match field name with
      | V.String text when accepts text -> text
      | _ -> invalid "field :%s: expected %s" name what in
    let integer name = match positive (field name) with
      | Some n -> n
      | None -> invalid "field :%s: expected an integer from 1" name in
    let backend = text "backend" is_name "a name" in
    let environments = environments budget (field "environments") in
    let grace_ms = integer "grace-ms" in
    let limits = limits budget (field "limits") in
    let namespace = text "namespace" is_namespace_name "a namespace name" in
    let runner = text "runner" is_label "a label" in
    let runner_memory_bytes = integer "runner-memory-bytes" in
    let soft_deadline_ms = integer "soft-deadline-ms" in
    let tests = tests budget (field "tests") in
    if soft_deadline_ms > max_int - grace_ms then
      invalid "field :soft-deadline-ms: the deadline with its grace is out of range";
    let scenario =
      {name; label = project ^ ":" ^ name; backend; environments; grace_ms; limits; namespace;
       runner; runner_memory_bytes; soft_deadline_ms; tests; defined_at} in
    let length = declaration_length budget scenario in
    List.iter (fun test ->
        if length test > max_declaration_length then
          invalid "the declaration of the test %s is longer than %d bytes"
            (quoted budget test) max_declaration_length) tests;
    Ok scenario
  with Invalid text -> Error text

(* Diagnostics *)

let limit file kind =
  let name = match kind with
    | B.Time -> "time"
    | B.Memory -> "memory"
    | B.Depth -> "depth"
    | B.Grace -> invalid_arg "Test_file: the host asks for no cancellation" in
  {P.code = "evaluation-" ^ name ^ "-limit"; file = Some file; location = None;
   message = Printf.sprintf "evaluation exceeded its %s limit" name; chain = []}

(* A chain follows a location only. *)
let located code file location message chain =
  let chain = match location with Some _ -> chain @ [P.Evaluating file] | None -> [] in
  {P.code; file = Some file; location; message; chain}

let index_refusal message =
  {P.code = "index"; file = None; location = None; message; chain = []}

let budget index =
  let limits : P.limits = P.limits index in
  B.start ~now:Test_linux.monotonic_time ~time_ms:limits.time_ms
    ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth

(* The language names a source LAYER/PROJECT/PATH, which does not say where the project lies; a
   diagnostic names the file. *)
let here index (at : V.location) =
  match String.split_on_char '/' at.source with
  | _ :: name :: path ->
      (match P.project index name with
       | Some project ->
           {at with source = Filename.concat project.directory (String.concat "/" path)}
       | None -> at)
  | _ -> at

let loaded = "test"

(* The chain is built under a budget of its own: that of the evaluation may be spent. *)

let frames budget here trace =
  List.map (fun (frame : V.frame) ->
      B.tick budget;
      let site = Option.map here frame.site in
      match frame.kind with
      | V.Call -> P.Call (frame.label, site)
      | V.Expansion -> P.Expansion (frame.label, site)) trace

let causes budget here (error : V.error) =
  let rec go links (error : V.error) =
    B.tick budget;
    match error.cause with
    | Some cause -> go (P.Cause (Option.map here cause.location, cause.message) :: links) cause
    | None -> List.rev links in
  go [] error

(* The requires by which the load of [test] first reached [failing], from it back to [test]. The
   resolver keeps no location of a require: the [ns] forms are read again, in the order of the
   load. *)
let requires budget here found failing =
  let seen = Hashtbl.create 16 in
  let declared namespace =
    match List.assoc_opt namespace found with
    | None -> None
    | Some ({source; bytes; _} : E.found) ->
        match Sexp_reader.next (Sexp_reader.start budget Sexp_reader.Code ~source bytes) with
        | Some (at, form) when M.is_ns form -> Some (M.declaration budget at form)
        | Some _ | None -> None
        (* The load went no further than this module, which is then the failing one. *)
        | exception (Sexp_reader.Error _ | M.Refused _) -> None in
  let rec visit namespace =
    B.tick budget;
    if Hashtbl.mem seen namespace then None
    else begin
      Hashtbl.add seen namespace ();
      match declared namespace with
      | None -> None
      | Some (declared : M.declaration) ->
          let implicit =
            if declared.implicit_core then
              [M.core, P.Required_implicitly_by (namespace, here declared.at)]
            else [] in
          let specs = List.map (fun (spec : M.spec) ->
              spec.required, P.Required_by (namespace, here spec.at)) declared.specs in
          List.find_map (fun (required, link) ->
              if String.equal required failing then Some [link]
              else Option.map (fun links -> links @ [link]) (visit required))
            (implicit @ specs)
    end in
  if String.equal failing loaded then [] else Option.value (visit loaded) ~default:[]

(* The module whose source holds a location. *)
let holding found (at : V.location) =
  match List.find_opt (fun (_, (source : E.found)) -> source.source = at.source) found with
  | Some (namespace, _) -> namespace
  | None -> loaded

(* The module being evaluated: the last whose evaluation started. *)
let current e = match List.rev (E.namespaces e) with
  | namespace :: _ :: _ -> namespace
  | [_] | [] -> loaded

(* The error that defscenario raises, in modules/core.sexp. *)
let is_malformed_scenario (error : V.error) =
  error.category = {V.namespace = None; name = "syntax"} &&
  error.message = "defscenario: expected (defscenario name fields)"

let failure index e found file (outcome : E.outcome) =
  let budget = budget index and here = here index in
  let requires = requires budget here found in
  let held location = match location with Some at -> requires (holding found at) | None -> [] in
  let located code location message chain =
    located code file (Option.map here location) message chain in
  match outcome with
  | E.Reader_refusal {location; message} ->
      located "evaluation-syntax" (Some location) message (held (Some location))
  | E.Load_refusal {location; message} ->
      located "evaluation-load" location message (held location)
  | E.Analysis_refusal {location; message; expansions} ->
      located "evaluation-analysis" (Some location) message
        (frames budget here expansions @ requires (current e))
  | E.Error error ->
      let code =
        if is_malformed_scenario error then "evaluation-invalid" else "evaluation-runtime" in
      located code error.location error.message
        (frames budget here error.trace @ causes budget here error @ requires (current e))
  | E.Limit kind -> limit file kind
  | E.Cancelled -> invalid_arg "Test_file: the host asks for no cancellation"
  | E.Value _ -> invalid_arg "Test_file: a value is no failure"

(* Evaluation *)

exception Refused of P.diagnostic

(* The content of the test file, of which at most the memory limit and one byte are read. *)
let read index (project : P.project) file =
  let memory = (P.limits index).memory_bytes in
  let bound =
    if memory >= float_of_int Sys.max_string_length then Sys.max_string_length
    else int_of_float memory + 1 in
  let refuse message = raise (Refused (index_refusal message)) in
  let irregular () =
    refuse (Filename.concat project.where "test.sexp" ^ ": test file is not a regular file") in
  let closing descriptor use =
    match use descriptor with
    | result -> Unix.close descriptor; result
    | exception cause ->
        (try Unix.close descriptor with Unix.Unix_error _ -> ());
        raise cause in
  let content descriptor =
    if (Unix.fstat descriptor).st_kind <> Unix.S_REG then irregular ();
    let data = Buffer.create 4096 in
    let rec go () =
      let offset = Buffer.length data in
      let length = min 65536 (bound - offset) in
      let chunk = Test_linux.read_at descriptor ~offset ~length in
      Buffer.add_string data chunk;
      if length > 0 && String.length chunk = length then go () in
    go ();
    if float_of_int (Buffer.length data) > memory then raise (Refused (limit file B.Memory));
    Buffer.contents data in
  try
    if (Unix.lstat file).st_kind <> Unix.S_REG then irregular ();
    let directory = Unix.openfile project.directory [Unix.O_RDONLY; Unix.O_CLOEXEC] 0 in
    let descriptor = closing directory (fun directory ->
        Test_linux.open_beneath directory (Filename.basename file) ~read:true) in
    closing descriptor content
  with Unix.Unix_error (code, _, _) -> refuse (file ^ ": " ^ Unix.error_message code)

let known_attributes = [keyword "doc"; V.Keyword {namespace = Some "sexp-lang"; name = "core"}]

let check_first_form index file bytes =
  let budget = budget index in
  let refuse at message =
    raise (Refused (located "evaluation-invalid" file (Some at) message [])) in
  let expected at = refuse at "a test file starts with (ns test (:require ...))" in
  B.check budget;
  (match Sexp_reader.next (Sexp_reader.start budget Sexp_reader.Code ~source:file bytes) with
   | None -> expected {source = file; line = 1; column = 1}
   | Some (at, V.List (V.Symbol ({namespace = None; name = "ns"}, _) ::
                       V.Symbol ({namespace = None; name = "test"}, _) :: parts, _)) ->
       (match (match parts with V.String _ :: parts -> parts | parts -> parts) with
        | V.Map (attributes, annotation) :: _ ->
            List.iter (fun (key, _) ->
                if not (List.exists (V.equal budget key) known_attributes) then
                  refuse (Option.value annotation.location ~default:at)
                    (Printf.sprintf "unknown attribute %s of a test file"
                       (Sexp_printer.to_string budget key)))
              (V.Map.bindings budget attributes)
        | _ -> ())
   | Some (at, _) -> expected at);
  B.check budget

(* The scenarios that the definitions of the test file are marked as, in definition order. *)
let collect index budget e (project : P.project) file =
  List.filter_map (fun (definition : E.definition) ->
      B.tick budget;
      match Option.bind definition.metadata (V.Map.find budget (keyword "scenario")) with
      | Some (V.Bool true) ->
          let defined_at = here index definition.defined_at in
          let value = Option.value definition.value ~default:V.Nil in
          (match check ~project:project.name ~name:definition.name ~defined_at budget value with
           | Ok scenario -> Some scenario
           | Error text ->
               let message = Printf.sprintf "scenario %s: %s" definition.name text in
               raise (Refused (located "evaluation-invalid" file (Some defined_at) message [])))
      | Some _ | None -> None) (E.definitions e ~namespace:loaded)

let load index modules project file bytes =
  let budget = budget index in
  let serving = P.of_test_file modules budget project bytes in
  let e = E.create budget ~namespace:"hlab-test"
      {resolver = P.resolver serving; interfaces = [Sexp_kernel.interface]} in
  match E.load e loaded with
  | E.Value _ ->
      B.check budget;
      let scenarios = collect index budget e project file in
      B.check budget;
      scenarios
  | outcome -> raise (Refused (failure index e (P.found serving) file outcome))

let evaluate index modules (project : P.project) =
  match project.test_file with
  | None -> invalid_arg ("Test_file.evaluate: no test file in project " ^ project.name)
  | Some file ->
      try
        let bytes = read index project file in
        check_first_form index file bytes;
        Ok (load index modules project file bytes)
      with
      | Refused diagnostic -> Error diagnostic
      | B.Exhausted kind -> Error (limit file kind)
      | Sexp_reader.Error {location; message} ->
          Error (located "evaluation-syntax" file (Some location) message [])
