open Common

let consumed dependencies outputs =
  let files = List.concat_map (fun label ->
      let project, target = split_label label in
      List.map (fun artifact ->
          let name = (Artifact.spec artifact).name in
          "_outputs" / project / target / name, artifact) (Map.find label outputs)) dependencies in
  List.sort (fun (a, _) (b, _) -> String.compare a b) files

let prepare (cfg : Config.config) reference (node : Graph.node) outputs =
  let tool = node.tool in
  let inputs = Inputs.references reference node.inputs in
  let runner = Graph.hash tool.launcher in
  let environment = Map.bindings cfg.environment in
  let context : Rule.context = {identity = tool.identity; runner; environment} in
  let consumed = consumed node.deps outputs in
  let operation = node.backend.action context node.decl ~inputs ~consumed ~exports:node.exports in
  if List.map fst operation.outputs <> node.exports then
    fail "graph" "%s: action outputs differ from promised exports" node.label;
  let action : Action.t = {operation; runner; inputs; environment;
    consumed = List.map Action.artifact_file consumed} in
  tool.launcher, action

let write cfg graph nodes assumptions dir =
  let assumptions = Map.mapi (fun label outputs ->
      let node = match Map.find_opt label graph with
        | Some n -> n | None -> fail "graph" "unknown assumed target %s" label
      in
      List.map (fun (name, executable, reference) ->
          match List.find_opt (fun (spec : Artifact.spec) -> spec.name = name) node.Graph.exports with
          | Some spec -> Artifact.bind_recorded spec ~executable reference
          | None -> fail "graph" "%s: no declared output %s" label name) outputs) assumptions in
  let known label =
    match Map.find_opt label assumptions with
    | Some outputs -> List.length outputs = List.length (Map.find label graph).Graph.exports
    | None -> false
  in
  Unix.mkdir dir 0o700;
  let project_directories = Hashtbl.create 32 in
  let project_directory project =
    match Hashtbl.find_opt project_directories project with
    | Some path -> path
    | None ->
        let path = dir / project in
        Unix.mkdir path 0o700;
        Hashtbl.add project_directories project path;
        path
  in
  List.iter (fun node ->
      if List.for_all known node.Graph.deps then begin
        let project, target = split_label node.label in
        let _, action = prepare cfg Graph.hash node assumptions in
        let bytes = Action.encode action in
        let key = Store.call (fun () -> Action.key bytes) in
        new_file (project_directory project / (target ^ ".action")) bytes;
        report "action %s %s" node.label (Action_key.hex key)
      end else report "pending %s" node.label) nodes
