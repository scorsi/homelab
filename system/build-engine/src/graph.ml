open Common

type layer = Foundation | System | Infrastructure | Applications
type consumer =
  | Project_consumer of string
  | System_consumer of string
  | Outside_consumer of string

type project = {
  name : string;
  product : string;
  package : string;
  layer : layer;
  targets : Declaration.t Map.t;
  visibility : Declaration.visibility Map.t;
}

type node = {
  label : string;
  owner : project;
  decl : Declaration.t;
  backend : Rule.t;
  exports : Artifact.spec list;
  inputs : Inputs.t list;
  source_sets : (string * string list) list;
  deps : string list;
  dependencies : Rule.dependency list;
}
type graph = { projects : project Map.t; nodes : node Map.t; products : string list Map.t }

let qualify project name = project.name ^ ":" ^ name

let consumer_name = function
  | Project_consumer name | System_consumer name | Outside_consumer name -> name

let layer = function
  | "foundation" -> Some Foundation
  | "system" -> Some System
  | "infrastructure" -> Some Infrastructure
  | "applications" -> Some Applications
  | _ -> None

let index declarations =
  let declared = List.fold_left (fun projects (package, (decl : Declaration.project)) ->
      match Map.find_opt decl.name projects with
      | Some (first, _) -> fail "graph" "duplicate project %s at %s and %s" decl.name first package
      | None -> Map.add decl.name (package, decl) projects) Map.empty declarations in
  let projects = Map.mapi (fun name (package, (decl : Declaration.project)) ->
      let actual_layer = match components package with
        | [prefix; dir] when dir = name -> layer prefix
        | _ -> None in
      let layer = match actual_layer with
        | Some layer -> layer
        | None -> fail "graph" "%s: project %s must be at <layer>/%s" (path package "build.sexp") name name in
      let targets = List.map (fun target -> Declaration.name target, target) decl.targets |> Map.of_list in
      let visibility = Map.of_list decl.exports in
      {name; product = decl.product; package; layer; targets; visibility}) declared in
  let products = Map.fold (fun _ project products ->
      let labels = List.map (fun (name, _) -> qualify project name) (Map.bindings project.targets) in
      Map.update project.product (function
          | None -> Some (project, labels)
          | Some (first, prior) ->
              if first.layer <> project.layer then
                fail "graph" "product %s spans layers: %s and %s" project.product first.package project.package;
              Some (first, List.rev_append labels prior)) products) projects Map.empty in
  projects, Map.map (fun (_, labels) -> List.sort String.compare labels) products

let check_edge ~consumer ~max_layer ~label ~producer ~name =
  let target = qualify producer name in
  if producer.layer > max_layer then
    fail "graph" "%s: dependency %s is in a higher layer (%s)" label target producer.package;
  match consumer, Map.find_opt name producer.visibility with
  | Some project, _ when project.name = producer.name -> ()
  | _, Some Declaration.Public -> ()
  | Some project, Some Product when project.product = producer.product -> ()
  | Some project, Some Product -> fail "graph" "%s: dependency %s has product visibility (%s, not %s)"
                                    label target producer.product project.product
  | None, Some Product -> fail "graph" "%s: dependency %s has product visibility (%s)"
                            label target producer.product
  | _, None -> fail "graph" "%s: dependency %s is not exported" label target

let dependency_project projects label owner name =
  match Map.find_opt owner projects with
  | Some project -> project
  | None -> fail "graph" "%s: unknown project %s in %s:%s" label owner owner name

let dependency ~consumer ~max_layer label producer name =
  let target = qualify producer name in
  if not (Map.mem name producer.targets) then fail "graph" "%s: unknown target %s" label target;
  check_edge ~consumer ~max_layer ~label ~producer ~name;
  target

let target_dependency projects consumer label reference =
  let producer, name = match reference with
    | Declaration.Local name -> consumer, name
    | Qualified (owner, name) -> dependency_project projects label owner name, name in
  dependency ~consumer:(Some consumer) ~max_layer:consumer.layer label producer name

let first_occurrences key items =
  let seen = Hashtbl.create (List.length items) in
  List.filter (fun item ->
      let key = key item in
      if Hashtbl.mem seen key then false
      else (Hashtbl.add seen key (); true)) items

let resolve backends root tree declarations =
  let projects, products = index declarations in
  let packages = Map.fold (fun _ project packages -> Set.add project.package packages) projects Set.empty in
  let nodes = Map.fold (fun _ project nodes ->
      let select_inputs = Inputs.resolver ~root ~tree ~package:project.package ~is_package:(fun p -> Set.mem p packages) in
      Map.fold (fun name decl nodes ->
          let label = qualify project name in
          let rule = Declaration.rule decl in
          let backend = match Map.find_opt rule backends with
            | Some backend -> backend
            | None -> fail "graph" "%s: no backend for rule %s" label rule
          in
          let selection = backend.Rule.select decl in
          let groups = List.map fst selection.sources in
          if not (List.for_all Lexical.name groups) ||
             Set.cardinal (Set.of_list groups) <> List.length groups then
            fail "graph" "%s: invalid or duplicate source sets from rule %s" label rule;
          let source_sets = List.map (fun (name, sources) -> name, select_inputs sources) selection.sources in
          let inputs = List.fold_left (fun all (_, inputs) ->
              Map.union (fun _ a _ -> Some a) all inputs) Map.empty source_sets
            |> Map.bindings |> List.map snd in
          let source_sets = List.map (fun (name, inputs) ->
              name, List.map fst (Map.bindings inputs)) source_sets in
          let exports = backend.exports decl ~sources:source_sets in
          let names = List.map (fun (spec : Artifact.spec) -> spec.name) exports in
          if names <> List.sort_uniq String.compare names || not (List.for_all Lexical.leaf names) then
            fail "graph" "%s: invalid output names from rule %s" label rule;
          List.iter (fun (spec : Artifact.spec) ->
              match Artifact.check_requirements ~outputs:names spec with
              | Ok () -> ()
              | Error reason ->
                  fail "graph" "%s: invalid requirements of %s from rule %s: %s" label spec.name rule reason)
            exports;
          let deps = List.map (target_dependency projects project label)
              selection.dependencies |> first_occurrences Fun.id in
          Map.add label {label; owner = project; decl; backend;
                         exports; inputs; source_sets; deps; dependencies = []} nodes)
        project.targets nodes) projects Map.empty in
  {projects; nodes; products}

(* The direct dependents of each label, from the dependencies of each. *)
let reverse dependencies =
  Map.fold (fun label deps acc ->
      List.fold_left (fun acc dep ->
          Map.update dep (function None -> Some [label] | Some ls -> Some (label :: ls)) acc)
        acc deps) dependencies Map.empty

let dependents graph = reverse (Map.map (fun node -> node.deps) graph.nodes)

(* The labels and all that depend on them in either revision. *)
let with_dependents ~base ~head labels =
  let rec propagate seen = function
    | [] -> seen
    | x :: rest when Set.mem x seen -> propagate seen rest
    | x :: rest ->
        let enqueue users rest = match Map.find_opt x users with
          | None -> rest | Some xs -> List.rev_append xs rest
        in
        propagate (Set.add x seen) (enqueue base (enqueue head rest))
  in
  propagate Set.empty labels

let resolve_mounts graph ordered =
  let origin_key (origin : Artifact.origin) = origin.producer, origin.output.name in
  let forwarded = Hashtbl.create (List.length ordered) in
  List.map (fun node ->
      let dependencies = List.map (fun label -> label, (Map.find label graph.nodes).exports) node.deps in
      let direct = List.concat_map (fun (producer, outputs) ->
          if outputs = [] then fail "graph" "%s: cannot link %s: no exported artifacts" node.label producer;
          List.map (fun output -> {Artifact.producer; output}) outputs) dependencies in
      let direct_labels = Set.of_list node.deps in
      (* Each producer's forwarded list already has its declared order.
         Visit those lists in declaration order, keeping the first origin. *)
      let inherited = List.concat_map (Hashtbl.find forwarded) node.deps
        |> List.filter (fun (origin : Artifact.origin) -> not (Set.mem origin.producer direct_labels))
        |> first_occurrences origin_key in
      List.iter (fun (origin : Artifact.origin) ->
          let producer = Map.find origin.producer graph.nodes in
          check_edge ~consumer:(Some node.owner) ~max_layer:node.owner.layer
            ~label:node.label ~producer:producer.owner
            ~name:(Declaration.name producer.decl)) inherited;
      let mount relation (origin : Artifact.origin) : Rule.dependency =
        let spec = origin.output in
        if not (Lexical.leaf spec.role) then
          fail "graph" "%s: invalid dependency mount role %S from %s" node.label spec.role origin.producer;
        let base = match relation with Rule.Direct -> "work/_outputs" | Inherited -> "work/_outputs/_transitive" in
        {slot = Rule.slot ~directory:(path base spec.role) origin; spec; relation; producer = origin.producer} in
      let dependencies = List.map (mount Rule.Direct) direct @ List.map (mount Rule.Inherited) inherited in
      (match node.backend.check node.decl ~sources:node.source_sets ~dependencies with
       | Ok () -> ()
       | Error message -> fail "graph" "%s: %s" node.label message);
      Hashtbl.add forwarded node.label
        (List.filter (fun (origin : Artifact.origin) -> node.backend.forward node.decl origin.output)
           (direct @ inherited));
      {node with dependencies}) ordered

let order graph =
  let reverse = dependents graph in
  let size = Map.cardinal graph.nodes in
  let remaining = Hashtbl.create size in
  let ready = Map.fold (fun label node ready ->
      match node.deps with
      | [] -> Set.add label ready
      | deps -> Hashtbl.add remaining label (List.length deps); ready) graph.nodes Set.empty in
  let rec loop ready acc count =
    if Set.is_empty ready then
      if count = size then List.rev acc
      else fail "graph" "cycle in target graph"
    else
      let label = Set.min_elt ready in
      let ready = List.fold_left (fun ready child ->
          let pending = Hashtbl.find remaining child - 1 in
          if pending = 0 then Set.add child ready
          else (Hashtbl.replace remaining child pending; ready))
          (Set.remove label ready) (Option.value ~default:[] (Map.find_opt label reverse)) in
      loop ready (Map.find label graph.nodes :: acc) (count+1)
  in
  resolve_mounts graph (loop ready [] 0)

(* Only the requested labels use the consumer's permissions; their dependencies use their own. *)
let check_consumer graph consumer labels =
  let name = consumer_name consumer in
  let project, max_layer =
    match consumer, Map.find_opt name graph.projects with
    | Project_consumer _, Some project -> Some project, project.layer
    | System_consumer _, Some project -> Some project, max System project.layer
    | (Project_consumer _ | System_consumer _), None -> fail "graph" "unknown consumer project %s" name
    | Outside_consumer _, Some _ -> fail "graph" "outside consumer %s is a project" name
    | Outside_consumer _, None -> None, System in
  let label = "consumer " ^ name in
  List.iter (fun requested ->
      let owner, target = split_label requested in
      let producer = dependency_project graph.projects label owner target in
      ignore (dependency ~consumer:project ~max_layer label producer target))
    labels

let covered ?consumer graph labels =
  let rec loop acc = function
    | [] -> acc
    | label :: rest when Set.mem label acc -> loop acc rest
    | label :: rest ->
        match Map.find_opt label graph.nodes with
        | None -> fail "graph" "unknown target %s" label
        | Some node -> loop (Set.add label acc) (List.rev_append node.deps rest)
  in
  let ordered = order graph in
  Option.iter (fun consumer -> check_consumer graph consumer labels) consumer;
  let labels = loop Set.empty labels in
  List.filter (fun node -> Set.mem node.label labels) ordered

let hash input =
  try Store.hash_file input with Store.Error (_, msg) -> fail "graph" "%s: %s" input msg

let product_targets graph product = Map.find_opt product graph.products

let unknown_product product = fail "graph" "unknown product %s" product

let requested graph ~product labels =
  let members = match product with
    | None -> []
    | Some product ->
        match product_targets graph product with
        | Some members -> members
        | None -> unknown_product product in
  List.sort_uniq String.compare (List.rev_append members labels)

let affected base head =
  ignore (order base);
  ignore (order head);
  let memo = Hashtbl.create 256 in
  let reference path =
    match Hashtbl.find_opt memo path with
    | Some r -> r
    | None -> let r = hash path in Hashtbl.add memo path r; r
  in
  let equal_input (path, executable, blob) (other_path, other_executable, other_blob) =
    path = other_path && executable = other_executable && Cas_ref.equal blob other_blob
  in
  let changed = Map.merge (fun _ a b -> match a, b with
      | Some a, Some b when Declaration.equal a.decl b.decl && a.deps = b.deps &&
          List.equal equal_input (Inputs.references reference a.inputs) (Inputs.references reference b.inputs) -> None
      | _ -> Some ()) base.nodes head.nodes in
  with_dependents ~base:(dependents base) ~head:(dependents head) (List.map fst (Map.bindings changed))
