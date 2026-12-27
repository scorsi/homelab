open Common
open Arguments

let read_summary file =
  match Summary.read file with
  | Ok summary -> summary
  | Error message -> fail "graph" "%s: %s" file message

let compare_summaries ~product base head =
  let base = read_summary base in
  let {Summary.formats; affected} = Summary.affected ~product base (read_summary head) in
  Option.iter (fun (base, head) -> report "reason summary-format %d %d" base head) formats;
  Set.iter (report "affected %s") affected

let run_configured args get =
  let registry, backends = match Rule.register [
      Files_rules.backend; Rust_rules.backend; Ocaml_rules.backend; C_rules.backend;
    ] with
    | Ok registries -> registries
    | Error message -> fail "graph" "%s" message
  in
  let cfg = Config.read (get "config") in
  let root key = Discovery.graph_io (fun () -> Unix.realpath (get key)) in
  match args.command with
  | Store_create | Affected_summaries -> assert false
  | Build ->
      Build_command.run ?product:(Map.find_opt "product" args.options)
        ~declarations:(Map.find_opt "declarations" args.options) ~labels:args.labels ~faults:args.faults
        ~store:(get "store") ~index:(get "index") ~scratch:(get "scratch") ~trace:(get "trace") ~out:(get "out")
        registry backends cfg (root "workspace")
  | Artifacts ->
      Build_command.artifacts ~consumer:(Option.get args.consumer) ~labels:args.labels
        ~store:(get "store") ~index:(get "index") ~scratch:(get "scratch") ~trace:(get "trace") ~emit:(get "emit")
        registry backends cfg (root "workspace")
  | Evaluate ->
      let dir = root "workspace" and emit = get "emit" in
      Build_paths.must_be_new emit;
      ignore (Workspace.limits cfg);
      let tree = Discovery.scan ~discover_manifests:true dir in
      let declarations = Workspace.evaluate registry cfg dir (Discovery.discover tree) in
      ignore (Graph.index declarations);
      (match Declaration.encode_bundle declarations with
       | Ok bundle -> new_file emit bundle
       | Error error -> fail "graph" "%s: %s" emit error.message);
      0
  | Summarize ->
      let dir = root "workspace" and emit = get "emit" in
      Build_paths.must_be_new emit;
      let emit = Build_paths.build_path dir emit in
      let graph = Workspace.load registry backends cfg dir (Map.find_opt "declarations" args.options) in
      new_file emit (Summary.encode (Summary.of_graph graph));
      0
  | Plan ->
      let dir = root "workspace" and emit = get "emit-actions" in
      let scratch_root = Build_paths.resolve "usage" (get "scratch") in
      Build_paths.must_be_new emit;
      Plan.with_inputs ?product:(Map.find_opt "product" args.options)
        registry backends cfg dir (Map.find_opt "declarations" args.options) args.labels
        (fun ~check ~remeasure:_ ~labels:_ tools graph nodes ->
          let write ?read_report emit =
            Plan.write ~reports:args.reports ?read_report ~check ~scratch_root cfg tools graph nodes args.assumptions emit in
          match Map.find_opt "store" args.options with
          | None -> write emit
          | Some store ->
              let store = Build_paths.build_path dir store and emit = Build_paths.build_path dir emit in
              Action.store_call (fun () -> Store.with_store store (fun handle ->
                  write ~read_report:(Plan.read_report ~directory:(Filename.dirname emit) handle) emit)));
      0
  | Affected ->
      let base_dir = root "base" and head_dir = root "head" in
      ignore (Workspace.limits cfg);
      let scan = Discovery.scan ~discover_manifests:true in
      let base = scan base_dir and head = scan head_dir in
      (* Each workspace is evaluated with the language library and the modules of its own tree. *)
      let evaluate root tree = Workspace.evaluate registry cfg root (Discovery.discover tree) in
      let a = evaluate base_dir base in
      let b = evaluate head_dir head in
      let base = Graph.resolve backends base_dir base a in
      let head = Graph.resolve backends head_dir head b in
      let changed = Graph.affected base head in
      let selected = match Map.find_opt "product" args.options with
        | None -> changed
        | Some product ->
            match Graph.product_targets base product, Graph.product_targets head product with
            | None, None -> Graph.unknown_product product
            | before, after ->
                let members = function None -> [] | Some labels -> labels in
                Set.inter changed (Set.of_list (List.rev_append (members before) (members after))) in
      Set.iter (report "affected %s") selected;
      0
  | Describe ->
      let dir = root "workspace" in
      ignore (Workspace.limits cfg);
      let vocabulary = Workspace.vocabulary registry cfg dir (Discovery.discover_paths dir) in
      List.iter (report "%s") (Build_describe.lines registry backends @ vocabulary);
      0

let run args =
  let get x = Map.find x args.options in
  match args.command with
  | Store_create ->
      let layout_version = layout_version (get "layout-version") in
      Action.store_call (fun () -> Store.create (get "store") ~layout_version
          ~algorithm:(get "algorithm") ~encoding:(get "encoding"));
      0
  | Affected_summaries ->
      compare_summaries ~product:(Map.find_opt "product" args.options)
        (get "base-summary") (get "head-summary");
      0
  | Build | Artifacts | Evaluate | Summarize | Plan | Affected | Describe -> run_configured args get

let () =
  let status =
    try run (parse (List.tl (Array.to_list Sys.argv))) with
    | Error (code, message) -> diagnostic code message; if code = "usage" || code = "config" then 2 else 1
    | Build_host.Failed failure -> Build_host.report failure; 1
    | Unix.Unix_error (code, op, name) ->
        diagnostic "execution" (Printf.sprintf "%s %s: %s" op name (Unix.error_message code)); 1
    | Sys_error msg | Failure msg | Formats.Invalid msg -> diagnostic "execution" msg; 1
  in
  exit status
