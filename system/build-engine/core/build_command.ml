open Common
open Arguments

let restore store out labels results =
  Unix.mkdir out 0o700;
  List.sort_uniq String.compare labels |> List.iter (fun label ->
      let project, target = split_label label in
      ignore (mkdir (out / project));
      let dir = out / project / target in
      Unix.mkdir dir 0o700;
      List.iter (fun artifact ->
          let spec = Artifact.spec artifact and reference = Artifact.reference artifact in
          Store.materialize store reference (dir / spec.name) spec.executable;
          report "output %s %s %s" label spec.name (Cas_ref.text reference))
        (Map.find label results))

let watch_inputs (watch : Watch.watch) nodes =
  List.iter (fun node ->
      List.iter (fun input ->
          watch.add_file input.Inputs.full;
          match stat_opt input.full with
          | Some st when st.st_kind = Unix.S_REG &&
              (st.st_perm land 0o100 <> 0) = input.executable -> ()
          | _ -> fail "inputs-changed" "%s changed during discovery" input.full)
        node.Graph.inputs) nodes;
  watch.check ()

let run_actions ~cfg ~store ~index ~trace ~scratch ~check ~faults nodes =
  let results = ref Map.empty and failed = ref false and requests = ref 0 and publications = ref 0 in
  let hash p = Store.call (fun () -> Store.hash_file p) in
  let validate_watch () =
    if List.mem (Watch_loss !requests) faults then
      fail "watch-coverage-lost" "injected loss after request %d" !requests;
    check ()
  in
  let checkpoint step =
    if List.mem (Index_kill (step, !publications)) faults then
      Unix.kill (Unix.getpid ()) Sys.sigkill
  in
  let visit (node : Graph.node) =
    check ();
    let label = node.label in
    if List.exists (fun dep -> not (Map.mem dep !results)) node.deps then
      report "skipped %s" label
    else begin
      let launcher, action =
        try Plan.prepare cfg hash node !results with Error _ as cause -> check (); raise cause
      in
      let key = Action.key (Action.encode action) in
      let key_text = Action_key.hex key in
      check ();
      match Index.lookup index store key node.exports with
      | Some outputs ->
          check ();
          results := Map.add label outputs !results;
          report "hit %s %s" label key_text
      | None ->
          check ();
          (* Plan.prepare records inputs in the same order as node.inputs. *)
          (try List.iter2 (fun (input : Inputs.t) (_, _, expected) ->
               let published = Store.call (fun () -> Store.put_file store input.full) in
               if not (Cas_ref.equal published expected) then
                 fail "inputs-changed" "%s changed between hashing and publication" input.full)
               node.inputs action.inputs
           with Error _ as cause -> check (); raise cause);
          check ();
          incr requests;
          match Execution.run ~store ~scratch ~trace ~launcher ~key action with
          | Error err ->
              report "failed %s %s" label key_text;
              validate_watch ();
              if err.code = Execution.Corrupt then fail "store-corrupt" "%s: %s" label err.message;
              diagnostic "execution" (label ^ ": " ^ err.message);
              failed := true
          | Ok outputs ->
              Formats.require
                (List.map (fun (name, _, _) -> name) outputs = Action.output_names action)
                "execution output names differ from the action";
              (try validate_watch () with Error _ as e ->
                  let fields = List.concat_map (fun (n, _, r) -> [n; Cas_ref.text r]) outputs in
                  report "rejected %s %s %s" label key_text (String.concat " " fields);
                  raise e);
              report "executed %s %s" label key_text;
              incr publications;
              Index.publish index key outputs checkpoint;
              let bound = List.map2 (fun spec (_, executable, reference) ->
                  Artifact.bind_recorded spec ~executable reference) node.exports outputs in
              results := Map.add label bound !results
    end
  in
  List.iter visit nodes;
  if !failed then None else (check (); Some !results)

let run registry backends args cfg root get =
  let external_path option = Build_paths.build_path root (get option) in
  let store_dir = external_path "store" and index_dir = external_path "index" in
  let scratch_dir = Build_paths.resolve "usage" (get "scratch") in
  let trace = external_path "trace" and out = external_path "out" in
  let protected = ["--workspace", root; "--store", store_dir; "--index", index_dir; "--out", out] in
  let check_paths code () = Build_paths.check_scratch code scratch_dir protected trace in
  check_paths "usage" ();
  must_be_new out;
  let declarations = Map.find_opt "declarations" args.options in
  Scratch.with_directory ~check_paths:(check_paths "execution") scratch_dir (fun scratch ->
      Watch.with_coverage ~discover_manifests:(Option.is_none declarations) root (fun watch ->
          let nodes =
            try Graph.load_watched ~before_read:watch.add_file registry backends cfg root declarations
                |> fun graph -> Graph.covered graph args.labels
            with Error _ as cause -> watch.check (); raise cause
          in
          watch.check ();
          watch_inputs watch nodes;
          Store.call (fun () -> Store.with_store store_dir (fun store ->
              let index = Index.open_index index_dir in
              match run_actions ~cfg ~store ~index ~trace ~scratch ~check:watch.check ~faults:args.faults nodes with
              | None -> 1
              | Some results -> restore store out args.labels results; 0))))
