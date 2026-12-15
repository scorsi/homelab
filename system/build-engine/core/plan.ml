open Common

type binding = { artifact : Artifact.t; source : Inputs.t option }

let produced artifact = {artifact; source = None}

let find_output outputs (origin : Artifact.origin) =
  Option.bind (Map.find_opt origin.producer outputs)
    (List.find_opt (fun bound -> (Artifact.spec bound.artifact).name = origin.output.name))

let prepare (node : Graph.node) =
  let bad fmt = Printf.ksprintf (fun message -> fail "graph" "%s: %s" node.label message) fmt in
  let dependencies = node.dependencies in
  let recipe = node.backend.recipe node.decl ~sources:node.source_sets ~dependencies ~exports:node.exports in
  let inputs = List.map (fun (input : Inputs.t) -> input.rel, input) node.inputs |> Map.of_list in
  let mounts = Rule.Slot_map.of_list (List.map (fun (dep : Rule.dependency) ->
      dep.slot, {Artifact.producer = dep.producer; output = dep.spec}) dependencies) in
  (match node.toolchain, recipe.actions with
   | None, _ :: _ -> bad "action recipe has no toolchain"
   | Some _, [] -> bad "actionless recipe selects a toolchain"
   | _ -> ());
  let prior = List.fold_left (fun prior (action : Rule.action) ->
      if not (Lexical.name action.id) || Map.mem action.id prior then bad "invalid or duplicate action ID %s" action.id;
      if not (Lexical.name action.trace_name) then bad "invalid trace name %s" action.trace_name;
      List.iter (fun source ->
          if not (Map.mem source inputs) then bad "%s: unknown source %s" action.id source) action.source_paths;
      List.iter (function
          | Rule.Dependency slot ->
              if not (Rule.Slot_map.mem slot mounts) then
                bad "%s: unknown dependency mount %s" action.id (Rule.mount_path slot)
          | Rule.Produced (_, (producer, name)) ->
              if not (Option.fold ~none:false ~some:(Map.mem name) (Map.find_opt producer prior)) then
                bad "%s: unknown earlier output %s/%s" action.id producer name) action.consumed;
      let specs = List.fold_left (fun specs ((spec : Artifact.spec), _) ->
          if Map.mem spec.name specs then bad "%s: duplicate output %s" action.id spec.name;
          Map.add spec.name spec specs) Map.empty action.operation.outputs in
      Map.add action.id specs prior) Map.empty recipe.actions in
  if List.length recipe.exports <> List.length node.exports then bad "recipe exports differ from promised exports";
  List.iter2 (fun (spec : Artifact.spec) -> function
      | Rule.Output (id, name) ->
          (match Option.bind (Map.find_opt id prior) (Map.find_opt name) with
           | None -> bad "unknown exported slot %s/%s" id name
           | Some actual when spec <> actual -> bad "action outputs differ from promised exports"
           | Some _ -> ())
      | Rule.Source path ->
          if not (Map.mem path inputs) then bad "unknown exported source %s" path)
    node.exports recipe.exports;
  recipe, inputs, mounts

let find_slot results (id, name) =
  Option.bind (Map.find_opt id results)
    (List.find_opt (fun artifact -> (Artifact.spec artifact).name = name))

let bind_exports reference (node : Graph.node) (recipe : Rule.recipe) inputs output =
  List.filter_map Fun.id (List.map2 (fun spec slot -> match slot with
      | Rule.Output slot -> output spec slot
      | Rule.Source path ->
          let input : Inputs.t = Map.find path inputs in
          Some {artifact = Artifact.bind spec (reference input.full); source = Some input})
    node.exports recipe.exports)

let resolve (cfg : Config.config) ~scratch_root tools reference (node : Graph.node)
    inputs mounts outputs earlier (action : Rule.action) =
  let name, platform = Option.get node.toolchain in
  let tool : Toolchain.measured = Map.find name tools in
  let consumed = List.map (fun input ->
      let path, artifact = match input with
        | Rule.Dependency slot -> Rule.mount_path slot, find_output outputs (Rule.Slot_map.find slot mounts)
        | Rule.Produced (path, slot) -> path, Option.map produced (find_slot earlier slot) in
      Option.map (fun bound ->
          Action.artifact_file (path, bound.artifact),
          Option.map (fun input -> input, Artifact.reference bound.artifact) bound.source) artifact)
    action.consumed in
  if List.exists Option.is_none consumed then None
  else
    let consumed, exported_sources = List.map Option.get consumed |> List.split in
    let tracked = List.map (fun path -> Map.find path inputs) action.source_paths in
    let hashes = List.map (fun (input : Inputs.t) ->
        input, reference input.full) tracked in
    let inputs = List.map (fun ((input : Inputs.t), reference) ->
        "work/" ^ input.rel, input.executable, reference) hashes in
    let closed =
      try Action.make ~toolchain:name ~identity:tool.identity ~runner:tool.runner
          ~platform ~scratch_root ~environment:(Map.bindings cfg.environment)
          ~inputs ~consumed action.operation
      with Formats.Invalid message -> fail "graph" "%s %s: %s" node.label action.id message in
    Some (tool.launcher, closed, hashes @ List.filter_map Fun.id exported_sources)

let write ~check ~scratch_root cfg tools graph nodes assumptions dir =
  let assumptions = Map.mapi (fun label outputs ->
      let node = match Map.find_opt label graph.Graph.nodes with
        | Some n -> n | None -> fail "graph" "unknown assumed target %s" label
      in
      List.map (fun (name, executable, reference) ->
          match List.find_opt (fun (spec : Artifact.spec) -> spec.name = name) node.Graph.exports with
          | Some spec -> produced (Artifact.bind_recorded spec ~executable reference)
          | None -> fail "graph" "%s: no declared output %s" label name) outputs) assumptions in
  let _, actions = List.fold_left (fun (known, actions) (node : Graph.node) ->
      let recipe, inputs, mounts = prepare node in
      let assumed = Option.value ~default:[] (Map.find_opt node.label assumptions) in
      let assumed_for spec =
        List.find_opt (fun bound -> (Artifact.spec bound.artifact).name = spec.Artifact.name) assumed in
      let exports = bind_exports Graph.hash node recipe inputs (fun spec _ -> assumed_for spec) in
      List.iter (fun {artifact; source} ->
          if Option.is_some source && Option.is_some (assumed_for (Artifact.spec artifact)) then
            fail "graph" "%s: cannot assume source export %s" node.label (Artifact.spec artifact).name) exports;
      let actions = List.fold_left (fun actions (stage : Rule.action) ->
          let planned = resolve cfg ~scratch_root tools Graph.hash node inputs mounts known Map.empty stage
            |> Option.map (fun (_, action, _) ->
                let bytes = Action.encode action in
                bytes, Store.call (fun () -> Action.key bytes)) in
          (node.label, stage.id, planned) :: actions) actions recipe.actions in
      Map.add node.label exports known, actions) (assumptions, []) nodes in
  let actions = List.rev actions in
  check ();
  Unix.mkdir dir 0o700;
  List.iter (function
      | label, id, Some (bytes, _) ->
          let project, target = split_label label in
          let project = dir / project in
          ignore (mkdir project);
          let target = project / target in
          ignore (mkdir target);
          new_file (target / (id ^ ".action")) bytes
      | _, _, None -> ()) actions;
  List.iter (function
      | label, id, Some (_, key) -> report "action %s %s %s" label id (Action_key.hex key)
      | label, id, None -> report "pending %s %s" label id) actions

let with_inputs ?product registry backends (cfg : Config.config) root declarations labels use =
  Watch.with_coverage ~discover_manifests:(Option.is_none declarations) root (fun watch ->
      let graph, labels, nodes =
        try
          let graph = Graph.load_watched ~before_read:watch.add_file registry backends cfg root declarations in
          let labels = Graph.requested graph ~product labels in
          let nodes = Graph.covered graph labels in
          List.iter (fun node ->
              List.iter (fun (input : Inputs.t) ->
                  watch.add_file input.full;
                  match stat_opt input.full with
                  | Some st when st.st_kind = Unix.S_REG &&
                      (st.st_perm land 0o100 <> 0) = input.executable -> ()
                  | _ -> fail "inputs-changed" "%s changed during discovery" input.full)
                node.Graph.inputs) nodes;
          graph, labels, nodes
        with cause -> watch.check (); raise cause
      in
      watch.check ();
      Watch.with_precise (fun toolchain_watch ->
          let requests = List.filter_map (fun (node : Graph.node) -> node.toolchain) nodes in
          let tools = match requests with
            | [] -> Map.empty
            | _ ->
                let catalog = Toolchain.catalog ~watch:toolchain_watch root in
                Toolchain.measure ~watch:toolchain_watch ~workspace:root ~roots:cfg.toolchain_roots ~catalog requests in
          let check () = watch.check (); toolchain_watch.check () in
          check ();
          try use ~check ~labels tools graph nodes with
          | Error (("inputs-changed" | "watch-coverage-lost"), _) as cause -> raise cause
          | cause -> check (); raise cause))
