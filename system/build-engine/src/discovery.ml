open Common

type tree = Dir of tree Map.t | File of bool | Other

let manifest_name = "build.sexp"

let graph_io fn =
  try fn () with
  | Unix.Unix_error (code, _, p) -> fail "graph" "%s: %s" p (Unix.error_message code)
  | Sys_error msg -> fail "graph" "%s" msg

let require_regular_manifest full kind =
  if kind <> Unix.S_REG then fail "graph" "%s: build file is not a regular file" full

let scan ~discover_manifests root = graph_io (fun () ->
    let rec walk full (st : Unix.stats) =
      match st.st_kind with
      | Unix.S_DIR ->
          Dir (children full |> List.fold_left (fun acc child ->
              let file = full / child in
              let st = Unix.lstat file in
              (* Reject a directory at the manifest path before traversing it. *)
              if discover_manifests && child = manifest_name then require_regular_manifest file st.st_kind;
              Map.add child (walk file st) acc) Map.empty)
      | Unix.S_REG -> File (st.st_perm land 0o100 <> 0)
      | _ -> Other
    in
    match walk root (Unix.lstat root) with Dir _ as tree -> tree | _ -> fail "graph" "%s is not a directory" root)

let discover tree =
  let rec walk rel tree acc =
    match tree with
    | Dir nodes ->
        let acc = match Map.find_opt manifest_name nodes with
          | Some (File _) -> rel :: acc
          | _ -> acc
        in
        Map.fold (fun name child acc -> walk (path rel name) child acc) nodes acc
    | _ -> acc
  in
  List.sort String.compare (walk "" tree [])

let discover_paths root = graph_io (fun () ->
    let rec walk rel acc =
      let dir = path root rel in
      List.fold_left (fun acc child ->
          let full = dir / child in
          let kind = (Unix.lstat full).st_kind in
          if child = manifest_name then begin
            require_regular_manifest full kind;
            rel :: acc
          end else if kind = Unix.S_DIR then walk (path rel child) acc
          else acc)
        acc (children dir)
    in
    walk "" [] |> List.sort String.compare)

