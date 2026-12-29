module B = Sexp_budget
module E = Sexp_eval
module N = Sexp_number
module P = Test_projects
module V = Sexp_value

type content =
  | File of { path : string; target : string; artifact : string }
  | Directory of { directory : string; target : string }
  | Root of { directory : string; packages : string list; platform : string }
  | Workspace of {
      directory : string;
      projects : string list;
      entries : string list;
      fixtures : string list;
    }
  | Toolchains of { directory : string }
  | Build_config of { path : string }

type asked = With_workspace | By_name

type limits = { depth : int; memory_bytes : int; processor_ms : int }

type scenario = {
  name : string;
  label : string;
  asked : asked;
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

(* What a copy names in the root of the workspace or in [fixtures]: what Git keeps is in no copy. *)
let is_entry_name text = is_test_name text && text <> ".git"

let test_field test =
  let escaped = Buffer.create (String.length test) in
  String.iter (function
      | ' ' -> Buffer.add_string escaped "\\ "
      | '\n' -> Buffer.add_string escaped "\\n"
      | '\\' -> Buffer.add_string escaped "\\\\"
      | c -> Buffer.add_char escaped c) test;
  Buffer.contents escaped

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
  ["asked"; "backend"; "environments"; "grace-ms"; "limits"; "namespace"; "runner";
   "runner-memory-bytes"; "soft-deadline-ms"; "tests"]

(* An integer from 1 to the largest of the product, which is that of OCaml; [Error] has an integer
   above it, in decimal. *)
let positive budget = function
  | V.Number (N.Integer n) when N.Integer.sign n > 0 ->
      Some (Option.to_result (N.Integer.to_int n) ~none:(N.Integer.to_decimal budget n))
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

(* The strings of a vector that holds nothing else; nothing for another value. *)
let strings budget = function
  | V.Vector (items, _) ->
      let items = V.Vector.to_list budget items in
      let texts = List.filter_map (function V.String text -> Some text | _ -> None) items in
      if List.compare_lengths texts items = 0 then Some texts else None
  | _ -> None

let is_each_once texts =
  List.compare_lengths (List.sort_uniq String.compare texts) texts = 0

let quoted budget text = Sexp_printer.to_string budget (V.String text)

let content budget ~where value =
  let refuse text = invalid "%s%s" where text in
  let check accepts text what = if not (accepts text) then refuse (quoted budget text ^ what) in
  let is_target text = check is_label text " is not a label" in
  let is_directory text = check is_directory_path text " is not a path of a directory" in
  let is_requested request name =
    if not (V.equal budget request (keyword name)) then
      refuse "expected :request :workspace with :directory and its three lists, \
              :request :toolchains with :directory, or :request :build-config with :path" in
  let names key value = match strings budget value with
    | Some names when is_each_once names -> names
    | Some _ | None -> refuse (Printf.sprintf ":%s: expected a vector of names, each once" key) in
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
  | ["directory", V.String directory; "entries", entries; "fixtures", fixtures;
     "projects", projects; "request", request] ->
      is_requested request "workspace";
      let projects = names "projects" projects in
      let entries = names "entries" entries in
      let fixtures = names "fixtures" fixtures in
      List.iter (fun name -> check is_name name " is not the name of a project") projects;
      List.iter (fun name -> check is_entry_name name " is not the name of an entry of the root")
        entries;
      List.iter (fun name -> check is_entry_name name " is not the name of a fixture") fixtures;
      if projects = [] && entries = [] && fixtures = [] then
        refuse "a copy of the workspace names nothing";
      is_directory directory;
      Workspace {directory; projects; entries; fixtures}
  | ["directory", V.String directory; "request", request] ->
      is_requested request "toolchains";
      is_directory directory;
      Toolchains {directory}
  | ["path", V.String path; "request", request] ->
      is_requested request "build-config";
      check is_file_path path " is not a path of a file";
      Build_config {path}
  | ["directory", V.String directory; "packages", packages; "platform", V.String platform] ->
      is_directory directory;
      let written = Option.value (strings budget packages) ~default:[] in
      if written = [] || not (is_each_once written && List.for_all is_label written) then
        refuse "expected one or more labels of packages, each once";
      let packages = List.sort String.compare written in
      check is_platform platform " is not a platform";
      Root {directory; packages; platform}
  | _ ->
      refuse "expected :path, :target and :artifact; or :directory and :target; \
              or :directory, :packages and :platform; \
              or :directory, :request, :projects, :entries and :fixtures; \
              or :directory and :request; \
              or :path and :request"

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
      (match positive budget depth, positive budget memory, positive budget processor with
       | Some (Ok depth), Some (Ok memory_bytes), Some (Ok processor_ms) when depth <= 10_000 ->
           {depth; memory_bytes; processor_ms}
       | _ -> refuse ())
  | _ -> refuse ()

let tests budget value =
  let tests = Option.value (strings budget value) ~default:[] in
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
    if not (is_name name) then invalid "this is not the name of a scenario";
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
    let integer name = match positive budget (field name) with
      | Some (Ok n) -> n
      | Some (Error n) -> invalid "field :%s: %s is above %d" name n max_int
      | None -> invalid "field :%s: expected an integer from 1" name in
    let asked = match field "asked" with
      | V.Keyword {namespace = None; name = "with-workspace"} -> With_workspace
      | V.Keyword {namespace = None; name = "by-name"} -> By_name
      | _ -> invalid "field :asked: expected :with-workspace or :by-name" in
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
      {name; label = project ^ ":" ^ name; asked; backend; environments; grace_ms; limits;
       namespace; runner; runner_memory_bytes; soft_deadline_ms; tests; defined_at} in
    let length = declaration_length budget scenario in
    List.iter (fun test ->
        if length test > max_declaration_length then
          invalid "the declaration of the test %s is longer than %d bytes"
            (quoted budget test) max_declaration_length) tests;
    Ok scenario
  with Invalid text -> Error text

(* Diagnostics *)

exception Refused of P.diagnostic
let refuse ?file ?location ?(chain = []) code message =
  raise (Refused {P.code; file; location; message; chain})

(* A refusal of the first form or of a check: its chain is its last line alone. *)
let refuse_form file location message =
  refuse ~file ~location ~chain:[P.Evaluating file] "evaluation-invalid" message

(* A limit exceeded before there is an evaluation. *)
let refuse_limit file kind =
  let name = match kind with
    | B.Time -> "time"
    | B.Memory -> "memory"
    | B.Depth -> "depth"
    | B.Grace -> invalid_arg "Test_file: the host asks for no cancellation" in
  refuse ~file ("evaluation-" ^ name ^ "-limit")
    (Printf.sprintf "evaluation exceeded its %s limit" name)

(* Evaluation *)

let budget index =
  let limits : P.limits = P.limits index in
  B.start ~now:Test_linux.monotonic_time ~time_ms:limits.time_ms
    ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth

let loaded = "test"

let read index (project : P.project) file =
  match P.read index file with
  | Ok bytes -> bytes
  | Error Too_long -> refuse_limit file B.Memory
  | Error Not_regular ->
      refuse "index"
        (Filename.concat project.where "test.sexp" ^ ": test file is not a regular file")
  | Error (System message) -> refuse "index" (file ^ ": " ^ message)

let known_attributes = [keyword "doc"; V.Keyword {namespace = Some "sexp-lang"; name = "core"}]

(* The content of the test file, whose first form is checked. One budget covers both. *)
let read_checked index project file =
  let expected at = refuse_form file at "a test file starts with (ns test (:require ...))" in
  try
    let budget = budget index in
    let bytes = read index project file in
    B.check budget;
    (match Sexp_reader.next (Sexp_reader.start budget Sexp_reader.Code ~source:file bytes) with
     | None -> expected {source = file; line = 1; column = 1}
     | Some (at, V.List (V.Symbol ({namespace = None; name = "ns"}, _) ::
                         V.Symbol ({namespace = None; name = "test"}, _) :: parts, _)) ->
         (match (match parts with V.String _ :: parts -> parts | parts -> parts) with
          | V.Map (attributes, annotation) :: _ ->
              List.iter (fun (key, _) ->
                  if not (List.exists (V.equal budget key) known_attributes) then
                    refuse_form file (Option.value annotation.location ~default:at)
                      (Printf.sprintf "unknown attribute %s of a test file"
                         (Sexp_printer.to_string budget key)))
                (V.Map.bindings budget attributes)
          | _ -> ())
     | Some (at, _) -> expected at);
    B.check budget;
    bytes
  with
  | B.Exhausted kind -> refuse_limit file kind
  | Sexp_reader.Error {location; message} ->
      refuse ~file ~location ~chain:[P.Evaluating file] "evaluation-syntax" message

(* The scenarios that the definitions of the test file are marked as, in definition order. *)
let collect index budget e (project : P.project) file =
  List.filter_map (fun (definition : E.definition) ->
      B.tick budget;
      match Option.bind definition.metadata (V.Map.find budget (keyword "scenario")) with
      | Some (V.Bool true) ->
          let defined_at = P.absolute index definition.defined_at in
          let value = Option.value definition.value ~default:V.Nil in
           (match check ~project:project.name ~name:definition.name ~defined_at budget value with
           | Ok scenario -> Some scenario
           | Error text ->
               refuse_form file defined_at
                 (Printf.sprintf "scenario %s: %s" definition.name text))
      | Some _ | None -> None) (E.definitions e ~namespace:loaded)

let load index modules project file bytes =
  let budget = budget index in
  let serving = P.of_test_file modules budget project bytes in
  let e = E.create budget ~namespace:"test-command"
      {resolver = P.resolver serving; interfaces = [Sexp_kernel.interface]} in
  let failure outcome =
    raise (Refused (P.failure index serving e ~loaded ~file ~unlocated:None
                      ~last:(P.Evaluating file) outcome)) in
  match E.load e loaded with
  | E.Value _ ->
      (try
         B.check budget;
         let scenarios = collect index budget e project file in
         B.check budget;
         scenarios
       with B.Exhausted kind -> failure (E.Limit kind))
  | outcome -> failure outcome

let evaluate index modules (project : P.project) =
  match project.test_file with
  | None -> invalid_arg ("Test_file.evaluate: no test file in project " ^ project.name)
  | Some file ->
      try
        Ok (load index modules project file (read_checked index project file))
      with Refused diagnostic -> Error diagnostic
