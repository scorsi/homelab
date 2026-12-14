open Common

let find_output outputs (origin : Artifact.origin) =
  Option.bind (Map.find_opt origin.producer outputs)
    (List.find_opt (fun artifact -> (Artifact.spec artifact).name = origin.output.name))

let prepare (cfg : Config.config) tools reference (node : Graph.node) outputs =
  let tool : Toolchain.measured = Map.find node.tool tools in
  let inputs = Inputs.references reference node.inputs in
  let runner = tool.runner in
  let environment = Map.bindings cfg.environment in
  let context : Rule.context = {identity = tool.identity; runner; environment} in
  let consumed = List.map (fun (path, origin) ->
      path, Option.get (find_output outputs origin)) node.mounts in
  let operation = node.backend.action context node.decl ~inputs ~consumed ~exports:node.exports in
  if List.map fst operation.outputs <> node.exports then
    fail "graph" "%s: action outputs differ from promised exports" node.label;
  let action : Action.t = {operation; runner; inputs; environment;
    consumed = List.map Action.artifact_file consumed} in
  tool.launcher, action

let write ~check cfg tools graph nodes assumptions dir =
  let assumptions = Map.mapi (fun label outputs ->
      let node = match Map.find_opt label graph with
        | Some n -> n | None -> fail "graph" "unknown assumed target %s" label
      in
      List.map (fun (name, executable, reference) ->
          match List.find_opt (fun (spec : Artifact.spec) -> spec.name = name) node.Graph.exports with
          | Some spec -> Artifact.bind_recorded spec ~executable reference
          | None -> fail "graph" "%s: no declared output %s" label name) outputs) assumptions in
  let actions = List.map (fun node ->
      if List.for_all (fun (_, origin) -> Option.is_some (find_output assumptions origin)) node.Graph.mounts then begin
        let _, action = prepare cfg tools Graph.hash node assumptions in
        let bytes = Action.encode action in
        let key = Store.call (fun () -> Action.key bytes) in
        node.label, Some (bytes, key)
      end else node.label, None) nodes in
  check ();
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
  List.iter (function
      | label, Some (bytes, _) ->
          let project, target = split_label label in
          new_file (project_directory project / (target ^ ".action")) bytes
      | _, None -> ()) actions;
  check ();
  List.iter (function
      | label, Some (_, key) -> report "action %s %s" label (Action_key.hex key)
      | label, None -> report "pending %s" label) actions

let with_inputs registry backends (cfg : Config.config) root declarations labels use =
  Watch.with_coverage ~discover_manifests:(Option.is_none declarations) root (fun watch ->
      let graph, nodes =
        try
          let graph = Graph.load_watched ~before_read:watch.add_file registry backends cfg root declarations in
          let nodes = Graph.covered graph labels in
          List.iter (fun node ->
              List.iter (fun (input : Inputs.t) ->
                  watch.add_file input.full;
                  match stat_opt input.full with
                  | Some st when st.st_kind = Unix.S_REG &&
                      (st.st_perm land 0o100 <> 0) = input.executable -> ()
                  | _ -> fail "inputs-changed" "%s changed during discovery" input.full)
                node.Graph.inputs) nodes;
          graph, nodes
        with cause -> watch.check (); raise cause
      in
      watch.check ();
      Watch.with_precise (fun closure ->
          let catalog = Toolchain.catalog ~watch:closure root in
          let requests = List.map (fun (node : Graph.node) -> node.tool, node.platform) nodes in
          let tools = Toolchain.measure ~watch:closure ~workspace:root ~roots:cfg.toolchain_roots ~catalog requests in
          let check () = watch.check (); closure.check () in
          check ();
          try use ~check tools graph nodes with
          | Error (("inputs-changed" | "watch-coverage-lost"), _) as cause -> raise cause
          | cause -> check (); raise cause))
