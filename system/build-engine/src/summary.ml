open Common
open Formats

(* The rule that builds this file resolves module names without expanding opens. *)
module Read = Formats.Read
module Write = Formats.Write

type project = { name : string; product : string; targets : string list }

type target = {
  label : string;
  implementation : string;
  rule : string;
  fields : (string * Declaration.raw) list;
  dependencies : string list;
  inputs : Action.file list;
}

type t = { projects : project list; targets : target list }
type decoded = Current of t | Foreign of { version : int; projects : project list }

let version = 1
let magic = "HBLD\006"

let labels projects =
  List.concat_map (fun (project : project) ->
      List.map (fun target -> project.name ^ ":" ^ target, project.product) project.targets) projects
  |> List.sort compare

let of_graph (graph : Graph.graph) =
  ignore (Graph.order graph);
  let memo = Hashtbl.create 256 in
  let reference path =
    match Hashtbl.find_opt memo path with
    | Some reference -> reference
    | None ->
        let reference = Graph.hash path in
        Hashtbl.add memo path reference;
        reference in
  let project (project : Graph.project) =
    {name = project.name; product = project.product; targets = List.map fst (Map.bindings project.targets)} in
  let target (node : Graph.node) =
    {label = node.label; implementation = node.backend.implementation; rule = Declaration.rule node.decl;
     fields = Declaration.declared_fields node.decl; dependencies = node.deps;
     inputs = Inputs.references reference node.inputs} in
  let values map = List.map snd (Map.bindings map) in
  {projects = List.map project (values graph.projects); targets = List.map target (values graph.nodes)}

let declared = function
  | Ok value -> value
  | Error (error : Declaration.error) -> raise (Invalid error.message)

let write summary =
  let open Write in
  let b = Buffer.create 65536 in
  bytes b magic;
  u8 b version;
  list b (fun b (project : project) ->
      sized b project.name;
      sized b project.product;
      list b sized project.targets) summary.projects;
  list b (fun b target ->
      sized b target.label;
      sized b target.implementation;
      sized b target.rule;
      bytes b (declared (Declaration.encode_fields target.fields));
      list b sized target.dependencies;
      list b write_file target.inputs) summary.targets;
  Buffer.contents b

(* Every element is checked as soon as it is read, its name and its order before what follows them:
   the first invalid one ends the reading, whatever the lengths of the lists. *)

let read_project ascend r : project =
  let name r =
    let name = Read.str r in
    require (Lexical.name name) "invalid project, product or target name";
    name in
  let project = name r in
  ascend project;
  let product = name r in
  let ascend = Read.ascending () in
  let targets = Read.list r (fun r -> let target = name r in ascend target; target) in
  {name = project; product; targets}

let read_field require ascend (r : Read.t) =
  let name = Read.str r in
  require (Lexical.name name) "invalid field name";
  ascend name;
  let value = declared (Declaration.decode_value ~bytes:(Read.bytes r)
                          ~remaining:(fun () -> Read.remaining r)) in
  (match value with
   | Declaration.Scalar (Pattern _) -> require false "glob outside a list"
   | Scalar _ | Items _ -> ());
  name, value

let read_input require ascend r : Action.file =
  let path = Read.str r in
  require (relative path) "invalid input path";
  ascend path;
  let executable = Read.u8 r in
  require (executable <= 1) "invalid executable flag";
  match Cas_ref.blob_of_wire (Read.bytes r Cas_ref.wire_size) with
  | Some reference -> path, executable = 1, reference
  | None -> raise (Invalid "invalid blob reference")

(* [expected] has the labels of the projects whose entries were not read yet. *)
let read_target ~known expected r =
  let label = Read.str r in
  (match !expected with
   | next :: rest when String.equal next label -> expected := rest
   | _ -> raise (Invalid "targets differ from those of the projects"));
  let require test message = require test (label ^ ": " ^ message) in
  let implementation = Read.str r in
  require (Rule.valid_implementation implementation) "invalid implementation identity";
  let rule = Read.str r in
  require (Lexical.name rule) "invalid rule name";
  let fields = Read.list r (read_field require (Read.ascending ())) in
  let seen = ref Set.empty in
  let dependencies = Read.list r (fun r ->
      let dependency = Read.str r in
      require (Set.mem dependency known) "unknown dependency";
      require (not (Set.mem dependency !seen)) "duplicate dependency";
      seen := Set.add dependency !seen;
      dependency) in
  let inputs = Read.list r (read_input require (Read.ascending ())) in
  {label; implementation; rule; fields; dependencies; inputs}

(* The kind, the version and the count of the projects, which every version has. *)
let least = String.length magic + 1 + 4

let decode_from r =
  try
    Read.fetch r least;
    require (Read.starts_with r magic) "not a graph summary";
    ignore (Read.bytes r (String.length magic));
    let written = Read.u8 r in
    (* Nothing is asked for after the projects of another version. *)
    if written = version then Read.read_ahead r;
    let projects = Read.list r (read_project (Read.ascending ())) in
    if written <> version then Ok (Foreign {version = written; projects})
    else begin
      let labels = List.map fst (labels projects) in
      let expected = ref labels in
      let targets = Read.list r (read_target ~known:(Set.of_list labels) expected) in
      require (!expected = []) "targets differ from those of the projects";
      Read.finish r;
      Ok (Current {projects; targets})
    end
  with Invalid message -> Error message

let decode data = decode_from (Read.make data)

let read file =
  try with_fd file [Unix.O_RDONLY] 0 (fun fd ->
      let st = Unix.fstat fd in
      let size = if st.st_kind = Unix.S_REG then Some st.st_size else None in
      decode_from (Read.stream ~size (Unix.read fd)))
  with Unix.Unix_error (code, _, _) -> Error (Unix.error_message code)

(* The reader has the only checks of a summary: one that it refuses is not written. *)
let encode summary =
  let bytes = write summary in
  match decode bytes with
  | Ok _ -> bytes
  | Error message -> raise (Invalid message)

type comparison = { formats : (int * int) option; affected : Set.t }

let affected ~product base head =
  let version_of = function Current _ -> version | Foreign {version; _} -> version in
  let projects = function Current {projects; _} | Foreign {projects; _} -> projects in
  let all = List.rev_append (labels (projects base)) (labels (projects head)) in
  let formats, affected = match base, head with
    | Current base, Current head ->
        let targets summary = Map.of_list (List.map (fun target -> target.label, target) summary.targets) in
        let base = targets base and head = targets head in
        let changed = Map.merge (fun _ (a : target option) b -> if a = b then None else Some ()) base head in
        let dependents targets = Graph.reverse (Map.map (fun target -> target.dependencies) targets) in
        None, Graph.with_dependents ~base:(dependents base) ~head:(dependents head)
          (List.map fst (Map.bindings changed))
    | (Current _ | Foreign _), (Current _ | Foreign _) ->
        Some (version_of base, version_of head), Set.of_list (List.map fst all) in
  match product with
  | None -> {formats; affected}
  | Some product ->
      let declares summary =
        List.exists (fun (project : project) -> String.equal project.product product) (projects summary) in
      if not (declares base || declares head) then Graph.unknown_product product;
      let member (label, owner) = if String.equal owner product then Some label else None in
      {formats; affected = Set.inter affected (Set.of_list (List.filter_map member all))}
