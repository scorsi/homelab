open Common

type fault = Watch_loss of int | Index_kill of string * int

let publish_source store ((input : Inputs.t), expected) =
  let published = Action.store_call (fun () -> Store.put_file store input.full) in
  if not (Cas_ref.equal published expected) then
    fail "inputs-changed" "%s changed between hashing and publication" input.full

(* The exports of the requested targets, sorted by label, all of them in the store. *)
let published store labels results =
  let requested = List.sort_uniq String.compare labels |> List.map (fun label -> label, Map.find label results) in
  (* A source export is published only when the store lacks it: a warm result
     must not republish an input. *)
  List.iter (fun (_, exports) ->
      List.iter (fun ({artifact; source} : Plan.binding) ->
          let reference = Artifact.reference artifact in
          Option.iter (fun input ->
              if not (Action.store_call (fun () -> Store.contains store reference)) then
                publish_source store (input, reference)) source) exports)
    requested;
  requested

let restore ~check store out labels results =
  let requested = published store labels results in
  check ();
  Unix.mkdir out 0o700;
  List.iter (fun (label, exports) ->
      let project, target = split_label label in
      ignore (mkdir (out / project));
      let dir = out / project / target in
      Unix.mkdir dir 0o700;
      List.iter (fun ({artifact; _} : Plan.binding) ->
          let spec = Artifact.spec artifact and reference = Artifact.reference artifact in
          Store.materialize store reference (dir / spec.name) spec.executable;
          report "output %s %s %s" label spec.name (Cas_ref.text reference))
        exports) requested

let run_actions ~cfg ~tools ~store ~index ~trace ~scratch ~check ~remeasure ~faults nodes =
  let results = ref Map.empty and failed = ref false and requests = ref 0 and publications = ref 0 in
  let hash p = Action.store_call (fun () -> Store.hash_file p) in
  let validate_watch () =
    if List.mem (Watch_loss !requests) faults then
      fail "watch-coverage-lost" "injected loss after request %d" !requests;
    check ()
  in
  let validate_inputs (action : Action.t) hashes =
    validate_watch ();
    (* An existing writable shared mapping can change bytes without inotify
       events. Re-measure this action's sources and its toolchain's glue and
       pin records, not the installer-owned payloads, and the files that the
       graph and the toolchains were read from: each once for this validation. *)
    Toolchain.validate action.toolchain (Map.find action.toolchain tools);
    remeasure ();
    List.iter (fun ((input : Inputs.t), expected) ->
        if not (Cas_ref.equal (hash input.full) expected) then
          fail "inputs-changed" "%s changed during execution" input.full) hashes;
    check ()
  in
  let checkpoint step =
    if List.mem (Index_kill (step, !publications)) faults then
      Unix.kill (Unix.getpid ()) Sys.sigkill
  in
  let run_one label (stage : Rule.action) launcher action hashes =
    let key = Action.key (Action.encode action) in
    let key_text = Action_key.hex key in
    let specs = Action.specs action in
    check ();
    match Index.lookup index store key specs with
    | Some outputs ->
        check ();
        report "hit %s %s %s" label stage.id key_text;
        Some outputs
    | None ->
        check ();
        (try List.iter (publish_source store) hashes
         with Error _ as cause -> check (); raise cause);
        check ();
        incr requests;
        match Execution.run ~store ~scratch ~trace ~trace_name:stage.trace_name ~launcher ~key action with
        | Error err ->
            report "failed %s %s %s" label stage.id key_text;
            validate_watch ();
            if err.code = Execution.Corrupt then fail "store-corrupt" "%s: %s" label err.message;
            diagnostic "execution" (label ^ ": " ^ err.message);
            None
        | Ok outputs ->
            incr publications;
            (try Index.publish index key outputs ~validate:(fun () -> validate_inputs action hashes) checkpoint
             with Error (("inputs-changed" | "watch-coverage-lost"), _) as e ->
                let fields = List.concat_map (fun (n, _, r) -> [n; Cas_ref.text r]) outputs in
                report "rejected %s %s %s %s" label stage.id key_text (String.concat " " fields);
                raise e);
            report "executed %s %s %s" label stage.id key_text;
            Some (List.map2 (fun spec (_, _, reference) -> Artifact.bind spec reference) specs outputs)
  in
  let visit (node : Graph.node) =
    check ();
    let label = node.label in
    if List.exists (fun dep -> not (Map.mem dep !results)) node.deps then report "skipped %s" label
    else
      let recipe, inputs, mounts = Plan.prepare_with_tools tools node in
      let read_report = Plan.read_report ~directory:(Platform.fd_path scratch.Scratch.fd) store in
      let rec run prior earlier recipe =
        let actions, prior, boundary = Plan.stage node inputs mounts prior recipe in
        let rec run_batch earlier = function
          | [] ->
              (match boundary with
               | Plan.Finished exports ->
                   let exports = Plan.bind_exports hash node exports inputs (fun _ slot ->
                       Some (Plan.produced (Option.get (Plan.find_slot earlier slot)))) in
                   results := Map.add label exports !results
               | Plan.Report discovery ->
                   let artifact = Option.get (Plan.find_slot earlier (discovery.action.id, discovery.spec.name)) in
                   let next = Plan.expand ~check ~read_report node discovery (Artifact.reference artifact) in
                   run prior earlier next)
          | (action_stage : Rule.action) :: rest ->
              let launcher, action, hashes =
                match Plan.resolve cfg ~scratch_root:scratch.Scratch.path tools hash node inputs mounts !results earlier action_stage with
                | Some resolved -> resolved
                | None -> fail "graph" "%s %s: unresolved action input" label action_stage.id
                | exception (Error _ as cause) -> check (); raise cause in
              match run_one label action_stage launcher action hashes with
              | Some outputs -> run_batch (Map.add action_stage.id outputs earlier) rest
              | None -> failed := true
        in
        run_batch earlier actions
      in
      try run Map.empty Map.empty recipe with
      | Error ("discovery", message) ->
          check ();
          diagnostic "discovery" message;
          failed := true
  in
  List.iter visit nodes;
  if !failed then None else (check (); Some !results)

let report_artifacts ~check ~tools ~consumer store graph emit labels results =
  let requested = published store labels results in
  let targets = List.map (fun (label, exports) ->
      let node : Graph.node = Map.find label graph.Graph.nodes in
      let producer = Option.map (fun name ->
          let tool : Toolchain.measured = Map.find name tools in
          name, tool.target) node.backend.toolchain in
      label, producer, List.map (fun (bound : Plan.binding) -> bound.artifact) exports) requested in
  let bytes = Formats.artifact_report ~consumer targets in
  check ();
  new_file emit bytes

(* Build the labels, then hand their results to [finish], which writes [output], the path given
   with [option]. Returns the exit status. *)
let build ?product ?consumer ~declarations ~labels ~faults ~store ~index ~scratch ~trace ~option ~output
    registry backends cfg root finish =
  let resolve = Build_paths.resolve "usage" and separate = Build_paths.separate in
  (* An absent index is created, objects are published and the trace is appended to before the
     output is written: that nothing is at a path yet does not say that nothing will be. The
     order of the checks is that of the command line reference. *)
  let output_path = resolve output in
  let trace_path = resolve trace in
  separate (option, output_path) ("--trace", trace_path);
  let store_dir = resolve store in
  separate (option, output_path) ("--store", store_dir);
  let index_dir = resolve index in
  separate (option, output_path) ("--index", index_dir);
  separate ("--trace", trace_path) ("--store", store_dir);
  separate ("--trace", trace_path) ("--index", index_dir);
  List.iter (fun (given, path) -> Build_paths.outside root given path)
    [store, store_dir; index, index_dir; trace, trace_path; output, output_path];
  let scratch_dir = resolve scratch in
  let protected = ["--workspace", root; "--store", store_dir; "--index", index_dir; option, output_path] in
  let check_paths code () = Build_paths.check_scratch code scratch_dir protected trace_path in
  check_paths "usage" ();
  Build_paths.must_be_new output_path;
  Scratch.with_directory ~check_paths:(check_paths "execution") scratch_dir (fun scratch ->
      Plan.with_inputs ?product ?consumer registry backends cfg root declarations labels
        (fun ~check ~remeasure ~labels tools graph nodes ->
          Action.store_call (fun () -> Store.with_store store_dir (fun store ->
              let index = Index.open_index index_dir in
              match run_actions ~cfg ~tools ~store ~index ~trace:trace_path ~scratch ~check ~remeasure ~faults nodes with
              | None -> 1
              | Some results -> finish ~check ~tools store graph output_path labels results; 0))))

let run ?product ~declarations ~labels ~faults ~store ~index ~scratch ~trace ~out registry backends cfg root =
  build ?product ~declarations ~labels ~faults ~store ~index ~scratch ~trace ~option:"--out" ~output:out
    registry backends cfg root (fun ~check ~tools:_ store _ -> restore ~check store)

let artifacts ~consumer ~labels ~store ~index ~scratch ~trace ~emit registry backends cfg root =
  let resolve = Build_paths.resolve "usage" in
  let path = resolve emit in
  if path = resolve trace then fail "usage" "--emit %s is the file of --trace" emit;
  build ~consumer ~declarations:None ~labels ~faults:[] ~store ~index ~scratch ~trace ~option:"--emit" ~output:emit
    registry backends cfg root (report_artifacts ~consumer:(Graph.consumer_name consumer))
