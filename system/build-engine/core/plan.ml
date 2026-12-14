open Common

let write cfg graph nodes assumptions dir =
  Map.iter (fun label outputs ->
      let node = match Map.find_opt label graph with
        | Some n -> n | None -> fail "graph" "unknown assumed target %s" label
      in
      List.iter (fun (n, _, _) ->
          if not (List.mem n node.Graph.decl.outputs) then
            fail "graph" "%s: no declared output %s" label n) outputs) assumptions;
  let known label =
    match Map.find_opt label assumptions with
    | Some outputs -> List.length outputs = List.length (Map.find label graph).Graph.decl.outputs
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
        let _, action = Action.prepare cfg Graph.hash node assumptions in
        let bytes = Action.encode action in
        let key = Store.call (fun () -> Action.key bytes) in
        new_file (project_directory project / (target ^ ".action")) bytes;
        report "action %s %s" node.label (Action_key.hex key)
      end else report "pending %s" node.label) nodes
