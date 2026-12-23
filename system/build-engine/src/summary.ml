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

let check_projects projects =
  List.iter (fun (project : project) ->
      require (Lexical.name project.name && Lexical.name project.product &&
               List.for_all Lexical.name project.targets) "invalid project, product or target name";
      ignore (sorted Fun.id project.targets)) projects;
  ignore (sorted (fun (project : project) -> project.name) projects)

let check summary =
  check_projects summary.projects;
  let known = Set.of_list (List.map fst (labels summary.projects)) in
  let targets = sorted (fun target -> target.label) summary.targets in
  require (List.equal String.equal (List.map (fun target -> target.label) targets) (Set.elements known))
    "targets differ from those of the projects";
  List.iter (fun target ->
      let require test message = require test (target.label ^ ": " ^ message) in
      require (Rule.valid_implementation target.implementation) "invalid implementation identity";
      require (Lexical.name target.rule) "invalid rule name";
      List.iter (fun (name, value) ->
          require (Lexical.name name) "invalid field name";
          match value with
          | Declaration.Scalar (Pattern _) -> require false "glob outside a list"
          | Scalar _ | Items _ -> ()) (sorted fst target.fields);
      require (List.for_all (fun label -> Set.mem label known) target.dependencies) "unknown dependency";
      require (Set.cardinal (Set.of_list target.dependencies) = List.length target.dependencies)
        "duplicate dependency";
      require (List.for_all (fun (path, _, _) -> relative path) (sorted (fun (path, _, _) -> path) target.inputs))
        "invalid input path") targets

let declared = function
  | Ok value -> value
  | Error (error : Declaration.error) -> raise (Invalid error.message)

let encode summary =
  let open Write in
  check summary;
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

let read_project r : project =
  let name = Read.str r in
  let product = Read.str r in
  let targets = Read.list r Read.str in
  {name; product; targets}

let read_target (r : Read.t) =
  let open Read in
  let label = str r in
  let implementation = str r in
  let rule = str r in
  let fields, pos = declared (Declaration.decode_fields r.data r.pos) in
  r.pos <- pos;
  let dependencies = list r str in
  let inputs = list r (fun r ->
      let path = str r in
      let executable = u8 r in
      require (executable <= 1) "invalid executable flag";
      match Cas_ref.blob_of_wire (bytes r Cas_ref.wire_size) with
      | Some reference -> path, executable = 1, reference
      | None -> raise (Invalid "invalid blob reference")) in
  {label; implementation; rule; fields; dependencies; inputs}

let decode data =
  try
    let r = Read.make data in
    require (String.starts_with ~prefix:magic data) "not a graph summary";
    ignore (Read.bytes r (String.length magic));
    let written = Read.u8 r in
    let projects = Read.list r read_project in
    if written <> version then begin
      check_projects projects;
      Ok (Foreign {version = written; projects})
    end else begin
      let targets = Read.list r read_target in
      Read.finish r;
      let summary = {projects; targets} in
      check summary;
      Ok (Current summary)
    end
  with Invalid message -> Error message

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
