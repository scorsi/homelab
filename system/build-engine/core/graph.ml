open Common
type node = {
  label : string;
  decl : Declaration.t;
  rust : Rust_schema.transitional_target;
  inputs : Inputs.t list;
  deps : string list;
}
type graph = node Map.t

let packages declarations =
  let _, packages = List.fold_left (fun (projects, packages) (relative, (project : Declaration.project)) ->
      if Set.mem project.name projects then fail "graph" "duplicate project %s" project.name;
      Set.add project.name projects, Map.add relative project packages)
      (Set.empty, Map.empty) declarations in
  packages

let resolve (cfg : Config.config) root tree declarations =
  let packages = packages declarations in
  Map.fold (fun package (project : Declaration.project) graph ->
      let select_inputs = Inputs.resolver ~root ~tree ~package ~is_package:(fun p -> Map.mem p packages) in
      List.fold_left (fun graph decl ->
          let rust = Rust_schema.lower_transitional decl in
          let qualify name = project.name ^ ":" ^ name in
          let label = qualify (Declaration.name decl) in
          if not (Map.mem rust.toolchain cfg.tools) then
            fail "graph" "%s: unknown toolchain %s" label rust.toolchain;
          let inputs = select_inputs rust.srcs in
          if not (Map.mem rust.root inputs) then
            fail "graph" "%s: required source not selected: %s" label rust.root;
          let deps = List.map (function
              | Declaration.Local name -> qualify name
              | Qualified (owner, name) when owner = project.name -> qualify name
              | Qualified (owner, name) -> fail "graph" "%s: cross-project link %s:%s" label owner name)
              rust.links |> List.sort_uniq String.compare in
          Map.add label {label; decl; rust; inputs = List.map snd (Map.bindings inputs); deps} graph)
        graph project.targets) packages Map.empty

let dependents graph =
  Map.fold (fun label node acc ->
      List.fold_left (fun acc dep ->
          match Map.find_opt dep graph with
          | None -> fail "graph" "%s: unknown target %s" label dep
          | Some target when Rule.links node.rust.rule target.rust.rule ->
              Map.update dep (function None -> Some [label] | Some ls -> Some (label :: ls)) acc
          | Some target -> fail "graph" "%s (%s) cannot link %s (%s)"
              label (Rule.command node.rust.rule) dep (Rule.command target.rust.rule))
        acc node.deps) graph Map.empty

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
  loop ready [] 0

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

let load registry cfg root declarations =
  let tree = Discovery.scan ~discover_manifests:(Option.is_none declarations) root in
  let declarations = match declarations with
    | None -> Discovery.evaluate registry cfg root tree
    | Some file -> read_bundle registry file
  in
  resolve cfg root tree declarations

let load_watched ~before_read registry cfg root declarations =
  (* Holding the full input tree across evaluation makes each per-file
     memory baseline scan that same tree. Coverage already guards both
     passes, so interpret just the package paths before snapshotting inputs. *)
  match declarations with
  | Some _ -> load registry cfg root declarations
  | None ->
      let declarations = Discovery.evaluate_paths ~before_read registry cfg root (Discovery.discover_paths root) in
      resolve cfg root (Discovery.scan ~discover_manifests:false root) declarations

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
