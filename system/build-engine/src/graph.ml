open Common

type layer = Foundation | System | Infrastructure | Applications
type project = {
  name : string;
  product : string;
  package : string;
  layer : layer;
  targets : Declaration.t Map.t;
  aliases : string Map.t;
}

type node = {
  label : string;
  owner : project;
  decl : Declaration.t;
  backend : Rule.t;
  toolchain : (string * string) option;
  exports : Artifact.spec list;
  inputs : Inputs.t list;
  source_sets : (string * string list) list;
  deps : string list;
  dependencies : Rule.dependency list;
}
type graph = { nodes : node Map.t; products : string list Map.t }

let qualify project name = project.name ^ ":" ^ name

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
      let aliases = Map.of_list decl.aliases in
      Map.iter (fun alias target ->
          if not (Map.mem target targets) then
            if Map.mem target aliases then fail "graph" "%s:%s: alias points to alias :%s" name alias target
            else fail "graph" "%s:%s: alias points to unknown target :%s" name alias target) aliases;
      {name; product = decl.product; package; layer; targets; aliases}) declared in
  let products = Map.fold (fun _ project products ->
      let labels = List.map (fun (name, _) -> qualify project name) (Map.bindings project.targets) in
      Map.update project.product (function
          | None -> Some (project, labels)
          | Some (first, prior) ->
              if first.layer <> project.layer then
                fail "graph" "product %s spans layers: %s and %s" project.product first.package project.package;
              Some (first, List.rev_append labels prior)) products) projects Map.empty in
  projects, Map.map (fun (_, labels) -> List.sort String.compare labels) products

let check_edge ~consumer ~label ~producer ~target ~visibility =
  if producer.layer > consumer.layer then
    fail "graph" "%s: dependency %s is in a higher layer (%s)" label target producer.package;
  if producer.name <> consumer.name then
    match visibility with
    | Declaration.Public -> ()
    | Product when consumer.product = producer.product -> ()
    | Product -> fail "graph" "%s: dependency %s has product visibility (%s, not %s)"
                   label target producer.product consumer.product
    | Project -> fail "graph" "%s: dependency %s has project visibility" label target

let dependency projects consumer label reference =
  let producer, name = match reference with
    | Declaration.Local name -> consumer, name
    | Qualified (owner, name) when owner = consumer.name -> consumer, name
    | Qualified (owner, alias) ->
        let producer = match Map.find_opt owner projects with
          | Some project -> project
          | None -> fail "graph" "%s: unknown project %s in %s:%s" label owner owner alias in
        let name = match Map.find_opt alias producer.aliases with
          | Some target -> target
          | None when Map.mem alias producer.targets ->
              fail "graph" "%s: cross-project reference %s:%s must use an exported alias" label owner alias
          | None -> fail "graph" "%s: unknown alias %s:%s" label owner alias in
        producer, name in
  let target = qualify producer name in
  let decl = match Map.find_opt name producer.targets with
    | Some decl -> decl
    | None -> fail "graph" "%s: unknown target %s" label target in
  check_edge ~consumer ~label ~producer ~target ~visibility:(Declaration.visibility decl);
  target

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
          let deps = List.map (dependency projects project label)
              selection.dependencies |> first_occurrences Fun.id in
          Map.add label {label; owner = project; decl; backend; toolchain = selection.toolchain;
                         exports; inputs; source_sets; deps; dependencies = []} nodes)
        project.targets nodes) projects Map.empty in
  {nodes; products}

let dependents graph =
  Map.fold (fun label node acc ->
      List.fold_left (fun acc dep ->
          Map.update dep (function None -> Some [label] | Some ls -> Some (label :: ls)) acc)
        acc node.deps) graph.nodes Map.empty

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
          check_edge ~consumer:node.owner ~label:node.label ~producer:producer.owner
            ~target:producer.label ~visibility:(Declaration.visibility producer.decl)) inherited;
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

let covered graph labels =
  let rec loop acc = function
    | [] -> acc
    | label :: rest when Set.mem label acc -> loop acc rest
    | label :: rest ->
        match Map.find_opt label graph.nodes with
        | None -> fail "graph" "unknown target %s" label
        | Some node -> loop (Set.add label acc) (List.rev_append node.deps rest)
  in
  let ordered = order graph in
  let labels = loop Set.empty labels in
  List.filter (fun node -> Set.mem node.label labels) ordered

let read_bundle registry file = Discovery.graph_io (fun () ->
    match Declaration.decode_bundle registry (read file) with
    | Ok declarations -> declarations
    | Error error -> fail "graph" "%s: %s" file error.message)

let load registry backends cfg root declarations =
  let tree = Discovery.scan ~discover_manifests:(Option.is_none declarations) root in
  let declarations = match declarations with
    | None -> Discovery.evaluate registry cfg root tree
    | Some file -> read_bundle registry file
  in
  resolve backends root tree declarations

let load_watched ~before_read registry backends cfg root declarations =
  (* Holding the full input tree across evaluation makes each per-file
     memory baseline scan that same tree. Coverage already guards both
     passes, so interpret just the package paths before snapshotting inputs. *)
  match declarations with
  | Some _ -> load registry backends cfg root declarations
  | None ->
      let declarations = Discovery.evaluate_paths ~before_read registry cfg root (Discovery.discover_paths root) in
      resolve backends root (Discovery.scan ~discover_manifests:false root) declarations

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
  let base_users = dependents base and head_users = dependents head in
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
  let rec propagate seen = function
    | [] -> seen
    | x :: rest when Set.mem x seen -> propagate seen rest
    | x :: rest ->
        let enqueue users rest = match Map.find_opt x users with
          | None -> rest | Some xs -> List.rev_append xs rest
        in
        propagate (Set.add x seen) (enqueue base_users (enqueue head_users rest))
  in
  propagate Set.empty (List.map fst (Map.bindings changed))
