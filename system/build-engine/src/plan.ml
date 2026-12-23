open Common

type binding = { artifact : Artifact.t; source : Inputs.t option }

let produced artifact = {artifact; source = None}

let find_output outputs (origin : Artifact.origin) =
  Option.bind (Map.find_opt origin.producer outputs)
    (List.find_opt (fun bound -> (Artifact.spec bound.artifact).name = origin.output.name))

let bad (node : Graph.node) fmt =
  Printf.ksprintf (fun message -> fail "graph" "%s: %s" node.label message) fmt

let prepare ~platform ~libraries (node : Graph.node) =
  let dependencies = node.dependencies in
  let recipe = node.backend.recipe node.decl ~platform ~libraries
      ~sources:node.source_sets ~dependencies ~exports:node.exports in
  let inputs = List.map (fun (input : Inputs.t) -> input.rel, input) node.inputs |> Map.of_list in
  let mounts = Rule.Slot_map.of_list (List.map (fun (dep : Rule.dependency) ->
      dep.slot, {Artifact.producer = dep.producer; output = dep.spec}) dependencies) in
  recipe, inputs, mounts

let prepare_with_tools tools (node : Graph.node) =
  match node.backend.toolchain with
  | None -> prepare ~platform:None ~libraries:Map.empty node
  | Some name ->
      let tool : Toolchain.measured = Map.find name tools in
      prepare ~platform:(Some tool.target) ~libraries:tool.libraries node

type discovery = {
  action : Rule.action;
  spec : Artifact.spec;
  expand : string -> (Rule.stage, string) result;
}

type boundary = Finished of Rule.export list | Report of discovery

(* Validate all actions that are known up to the next discovery, including the
   promises at Finish. Carry the prior slots across discovery boundaries. *)
let stage node inputs mounts prior recipe =
  let bad fmt = bad node fmt in
  let add prior (action : Rule.action) =
      if Option.is_none node.Graph.backend.toolchain then bad "action recipe has no toolchain";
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
          (* The graph checked the lists of the promises, and no other list. An output that states
             requirements has the specification of one; whether its slot is exported is known at
             Finish only. *)
          if spec.requirements <> [] && not (List.mem spec node.exports) then
            bad "%s: output %s states requirements that the target does not promise" action.id spec.name;
          Map.add spec.name spec specs) Map.empty action.operation.outputs in
      Map.add action.id specs prior in
  let rec validate rev prior = function
    | Rule.Emit (actions, rest) ->
        validate (List.rev_append actions rev) (List.fold_left add prior actions) rest
    | Rule.Discover (action, name, expand) ->
        let prior = add prior action in
        let spec = match Map.find_opt name (Map.find action.id prior) with
          | Some spec when not spec.Artifact.executable -> spec
          | _ -> bad "%s: discovery report %s is not a declared non-executable output" action.id name in
        List.rev (action :: rev), prior, Report {action; spec; expand}
    | Rule.Finish exports ->
        if Map.is_empty prior && Option.is_some node.backend.toolchain then bad "actionless recipe selects a toolchain";
        if List.length exports <> List.length node.exports then bad "recipe exports differ from promised exports";
        List.iter2 (fun (spec : Artifact.spec) -> function
            | Rule.Output (id, name) ->
                (match Option.bind (Map.find_opt id prior) (Map.find_opt name) with
                 | None -> bad "unknown exported slot %s/%s" id name
                 | Some actual when spec <> actual -> bad "action outputs differ from promised exports"
                 | Some _ -> ())
            | Rule.Source path ->
                if not (Map.mem path inputs) then bad "unknown exported source %s" path)
          node.exports exports;
        (* The exported slots are known here, and here only: an output of any stage that states
           requirements is one of them. *)
        let exported = List.filter_map (function
            | Rule.Output slot -> Some slot
            | Rule.Source _ -> None) exports in
        Map.iter (fun id specs ->
            Map.iter (fun name (spec : Artifact.spec) ->
                if spec.requirements <> [] && not (List.mem (id, name) exported) then
                  bad "%s: internal output %s states requirements" id name) specs) prior;
        List.rev rev, prior, Finished exports
  in
  validate [] prior recipe

let find_slot results (id, name) =
  Option.bind (Map.find_opt id results)
    (List.find_opt (fun artifact -> (Artifact.spec artifact).name = name))

let bind_exports reference (node : Graph.node) exports inputs output =
  List.filter_map Fun.id (List.map2 (fun spec slot -> match slot with
      | Rule.Output slot -> output spec slot
      | Rule.Source path ->
          let input : Inputs.t = Map.find path inputs in
          Some {artifact = Artifact.bind spec (reference input.full); source = Some input})
    node.exports exports)

let expand ~check ~read_report (node : Graph.node) discovery reference =
  let reject message =
    fail "discovery" "%s %s/%s: %s" node.label discovery.action.id discovery.spec.name message in
  let size = Cas_ref.size reference in
  if Int64.unsigned_compare size 1048576L > 0 then reject "report exceeds 1 MiB";
  check ();
  let bytes = read_report reference (Int64.to_int size) in
  check ();
  match discovery.expand bytes with Ok stage -> stage | Error message -> reject message

let read_report ~directory store reference size =
  (* Materialize verifies the blob. Use a private path independent of the
     executor's action tree, and bound the read even after the size check. *)
  let temp = Platform.mkdtemp (directory / ".discovery.XXXXXX") in
  let file = temp / "report" in
  Fun.protect ~finally:(fun () ->
      if Sys.file_exists file then Unix.unlink file;
      Unix.rmdir temp) (fun () ->
      Action.store_call (fun () -> Store.materialize store reference file false);
      In_channel.with_open_bin file (fun channel ->
          let bytes =
            try really_input_string channel size with End_of_file ->
              fail "discovery" "report length changed after materialization" in
          if In_channel.input_char channel <> None then fail "discovery" "report length changed after materialization";
          bytes))

let resolve (cfg : Config.config) ~scratch_root tools reference (node : Graph.node)
    inputs mounts outputs earlier (action : Rule.action) =
  let name = Option.get node.backend.toolchain in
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
          ~platform:tool.target ~scratch_root ~environment:(Map.bindings cfg.environment)
          ~inputs ~consumed action.operation
      with Formats.Invalid message -> fail "graph" "%s %s: %s" node.label action.id message in
    Some (tool.launcher, closed, hashes @ List.filter_map Fun.id exported_sources)

let write ?(reports = Map.empty) ?read_report:read ~check ~scratch_root cfg tools graph nodes assumptions dir =
  let assumptions = Map.mapi (fun label outputs ->
      let node = match Map.find_opt label graph.Graph.nodes with
        | Some n -> n | None -> fail "graph" "unknown assumed target %s" label
      in
      List.map (fun (name, executable, reference) ->
          match List.find_opt (fun (spec : Artifact.spec) -> spec.name = name) node.Graph.exports with
          | Some spec -> produced (Artifact.bind_recorded spec ~executable reference)
          | None -> fail "graph" "%s: no declared output %s" label name) outputs) assumptions in
  let unused = ref reports in
  let _, actions = List.fold_left (fun (known, actions) (node : Graph.node) ->
      let recipe, inputs, mounts = prepare_with_tools tools node in
      let assumed = Option.value ~default:[] (Map.find_opt node.label assumptions) in
      let assumed_for spec =
        List.find_opt (fun bound -> (Artifact.spec bound.artifact).name = spec.Artifact.name) assumed in
      let rec plan prior earlier actions recipe =
        let discovered, prior, boundary = stage node inputs mounts prior recipe in
        let actions = List.fold_left (fun actions (action : Rule.action) ->
            let planned = resolve cfg ~scratch_root tools Graph.hash node inputs mounts known earlier action
              |> Option.map (fun (_, action, _) ->
                  let bytes = Action.encode action in
                  bytes, Action.store_call (fun () -> Action.key bytes)) in
            (node.label, action.id, planned) :: actions) actions discovered in
        match boundary with
        | Finished exports ->
            let exports = bind_exports Graph.hash node exports inputs (fun spec slot ->
                match find_slot earlier slot with
                | Some artifact -> Some (produced artifact)
                | None -> assumed_for spec) in
            List.iter (fun {artifact; source} ->
                if Option.is_some source && Option.is_some (assumed_for (Artifact.spec artifact)) then
                  bad node "cannot assume source export %s" (Artifact.spec artifact).name) exports;
            exports, actions
        | Report discovery ->
            let id = discovery.action.id in
            let assumed_reports = Option.value ~default:Map.empty (Map.find_opt node.label !unused) in
            match Map.find_opt id assumed_reports, read with
            | Some reference, Some read_report ->
                let rest = Map.remove id assumed_reports in
                unused := if Map.is_empty rest then Map.remove node.label !unused else Map.add node.label rest !unused;
                let recipe = expand ~check ~read_report node discovery reference in
                let earlier = Map.add id [Artifact.bind discovery.spec reference] earlier in
                plan prior earlier actions recipe
            | _ -> assumed, (node.label, id, None) :: actions
      in
      let exports, actions = plan Map.empty Map.empty actions recipe in
      Map.add node.label exports known, actions) (assumptions, []) nodes in
  (match Map.min_binding_opt !unused with
   | None -> ()
   | Some (label, reports) -> fail "graph" "unused discovery assumption %s %s" label (fst (Map.min_binding reports)));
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

let with_inputs ?product ?consumer registry backends (cfg : Config.config) root declarations labels use =
  Watch.with_coverage ~discover_manifests:(Option.is_none declarations) root (fun watch ->
      let texts = Workspace.texts () in
      let graph, labels, nodes =
        try
          let graph = Workspace.load_watched ~watch ~texts registry backends cfg root declarations in
          let labels = Graph.requested graph ~product labels in
          let nodes = Graph.covered ?consumer graph labels in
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
          let requests = List.filter_map (fun (node : Graph.node) -> node.backend.toolchain) nodes in
          let tools = match requests with
            | [] -> Map.empty
            | _ ->
                let catalog = Toolchain.catalog ~watch:toolchain_watch ~limits:(Workspace.limits cfg)
                    ~after_read:texts.record root in
                Toolchain.measure ~watch:toolchain_watch ~workspace:root ~roots:cfg.toolchain_roots ~catalog requests in
          let check () = watch.check (); toolchain_watch.check () in
          check ();
          try use ~check ~remeasure:texts.remeasure ~labels tools graph nodes with
          | Error (("inputs-changed" | "watch-coverage-lost"), _) as cause -> raise cause
          | cause -> check (); raise cause))
