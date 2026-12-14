open Common
open Arguments

let run args =
  let get x = Map.find x args.options in
  let cfg = Config.read (get "config") in
  let root key = Discovery.graph_io (fun () -> Unix.realpath (get key)) in
  match args.command with
  | Build -> Build_command.run args cfg (root "workspace") get
  | Evaluate ->
      let dir = root "workspace" and emit = get "emit" in
      must_be_new emit;
      let declarations = Discovery.evaluate cfg dir (Discovery.scan ~discover_manifests:true dir) in
      ignore (Graph.packages declarations);
      new_file emit (Formats.encode_bundle declarations);
      0
  | Plan ->
      let dir = root "workspace" and emit = get "emit-actions" in
      must_be_new emit;
      let graph = Graph.load cfg dir (Map.find_opt "declarations" args.options) in
      let nodes = Graph.covered graph args.labels in
      Plan.write cfg graph nodes args.assumptions emit;
      0
  | Affected ->
      let base_dir = root "base" and head_dir = root "head" in
      let scan = Discovery.scan ~discover_manifests:true in
      let base = scan base_dir and head = scan head_dir in
      match Discovery.evaluate_all cfg [base_dir, base; head_dir, head] with
      | [a; b] ->
          let base = Graph.resolve cfg base_dir base a and head = Graph.resolve cfg head_dir head b in
          Graph.affected base head |> Set.iter (report "affected %s");
          0
      | _ -> assert false

let () =
  let status =
    try run (parse (List.tl (Array.to_list Sys.argv))) with
    | Error (code, message) -> diagnostic code message; if code = "usage" || code = "config" then 2 else 1
    | Unix.Unix_error (code, op, name) ->
        diagnostic "execution" (Printf.sprintf "%s %s: %s" op name (Unix.error_message code)); 1
    | Sys_error msg | Failure msg | Formats.Invalid msg -> diagnostic "execution" msg; 1
  in
  exit status
