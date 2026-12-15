open Common
type node = {
  label : string;
  decl : Declaration.t;
  backend : Rule.t;
  tool : string;
  platform : string;
  exports : Artifact.spec list;
  inputs : Inputs.t list;
  source_sets : (string * string list) list;
  deps : string list;
  mounts : (string * Artifact.origin) list;
}
type graph = node Map.t

let packages declarations =
  let _, packages = List.fold_left (fun (projects, packages) (relative, (project : Declaration.project)) ->
      if Set.mem project.name projects then fail "graph" "duplicate project %s" project.name;
      Set.add project.name projects, Map.add relative project packages)
      (Set.empty, Map.empty) declarations in
  packages

let resolve backends root tree declarations =
  let packages = packages declarations in
  Map.fold (fun package (project : Declaration.project) graph ->
      let select_inputs = Inputs.resolver ~root ~tree ~package ~is_package:(fun p -> Map.mem p packages) in
      List.fold_left (fun graph decl ->
          let qualify name = project.name ^ ":" ^ name in
          let label = qualify (Declaration.name decl) in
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
          let exports = backend.exports decl in
          let names = List.map (fun (spec : Artifact.spec) -> spec.name) exports in
          if names <> List.sort_uniq String.compare names || not (List.for_all Lexical.leaf names) then
            fail "graph" "%s: invalid output names from rule %s" label rule;
          let deps = List.map (function
              | Declaration.Local name -> qualify name
              | Qualified (owner, name) when owner = project.name -> qualify name
              | Qualified (owner, name) -> fail "graph" "%s: cross-project link %s:%s" label owner name)
              selection.dependencies |> List.sort_uniq String.compare in
          Map.add label {label; decl; backend; tool = selection.toolchain; platform = selection.platform;
                         exports; inputs; source_sets; deps; mounts = []} graph)
        graph project.targets) packages Map.empty

let dependents graph =
  Map.fold (fun label node acc ->
      List.fold_left (fun acc dep ->
          if not (Map.mem dep graph) then fail "graph" "%s: unknown target %s" label dep;
          Map.update dep (function None -> Some [label] | Some ls -> Some (label :: ls)) acc)
        acc node.deps) graph Map.empty

let resolve_mounts graph nodes =
  let forwarded = Hashtbl.create (List.length nodes) in
  List.map (fun node ->
      let dependencies = List.map (fun label -> label, (Map.find label graph).exports) node.deps in
      let direct = List.concat_map (fun (producer, outputs) ->
          List.map (fun output -> {Artifact.producer; output}) outputs) dependencies in
      let direct_labels = Set.of_list node.deps in
      let inherited = List.concat_map (Hashtbl.find forwarded) node.deps
        |> List.filter (fun (origin : Artifact.origin) -> not (Set.mem origin.producer direct_labels))
        |> List.sort_uniq Artifact.compare_origin in
      (match node.backend.check node.decl ~sources:node.source_sets ~inherited dependencies with
       | Ok () -> ()
       | Error message -> fail "graph" "%s: %s" node.label message);
      Hashtbl.add forwarded node.label
        (List.filter (fun (origin : Artifact.origin) -> node.backend.forward node.decl origin.output)
           (direct @ inherited));
      let mounts inherited origins =
        List.map (fun origin -> Artifact.mount_path ~inherited origin, origin) origins in
      let mounts = List.sort (fun (a, _) (b, _) -> String.compare a b)
          (mounts false direct @ mounts true inherited) in
      {node with mounts}) nodes

let order graph =
  let reverse = dependents graph in
  let remaining = Hashtbl.create (Map.cardinal graph) in
  let ready = Map.fold (fun label node ready ->
      match node.deps with
      | [] -> Set.add label ready
      | deps -> Hashtbl.add remaining label (List.length deps); ready) graph Set.empty in
  let rec loop ready acc count =
    if Set.is_empty ready then
      if count = Map.cardinal graph then List.rev acc
      else fail "graph" "cycle in target graph"
    else
      let label = Set.min_elt ready in
      let ready = List.fold_left (fun ready child ->
          let pending = Hashtbl.find remaining child - 1 in
          if pending = 0 then Set.add child ready
          else (Hashtbl.replace remaining child pending; ready))
          (Set.remove label ready) (Option.value ~default:[] (Map.find_opt label reverse)) in
      loop ready (Map.find label graph :: acc) (count+1)
  in
  resolve_mounts graph (loop ready [] 0)

let covered graph labels =
  let rec loop acc = function
    | [] -> acc
    | label :: rest when Set.mem label acc -> loop acc rest
    | label :: rest ->
        match Map.find_opt label graph with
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
      | Some a, Some b when Declaration.equal a.decl b.decl &&
          List.equal equal_input (Inputs.references reference a.inputs) (Inputs.references reference b.inputs) -> None
      | _ -> Some ()) base head in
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
