open Common

type tree = Dir of tree Map.t | File of bool | Other

let graph_io fn =
  try fn () with
  | Unix.Unix_error (code, _, p) -> fail "graph" "%s: %s" p (Unix.error_message code)
  | Sys_error msg -> fail "graph" "%s" msg
  | Formats.Invalid msg -> fail "graph" "%s" msg

let scan root = graph_io (fun () ->
    let rec walk full =
      let st = Unix.lstat full in
      match st.st_kind with
      | Unix.S_DIR ->
          Dir (children full |> List.fold_left (fun acc child ->
              Map.add child (walk (full / child)) acc) Map.empty)
      | Unix.S_REG -> File (st.st_perm land 0o100 <> 0)
      | _ -> Other
    in
    match walk root with Dir _ as tree -> tree | _ -> fail "graph" "%s is not a directory" root)

let discover tree =
  let rec walk rel tree acc =
    match tree with
    | Dir nodes ->
        let acc = match Map.find_opt "BUILD" nodes with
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
          let relative = path rel child in
          match (Unix.lstat (dir / child)).st_kind with
          | Unix.S_DIR -> walk relative acc
          | Unix.S_REG when child = "BUILD" -> rel :: acc
          | _ -> acc)
        acc (children dir)
    in
    walk "" [] |> List.sort String.compare)

let evaluate_paths ?(before_read = fun _ -> ()) (config : Config.config) root packages =
  let time, memory = match config.time, config.memory with
    | Some time, Some memory -> time, memory
    | _ -> fail "evaluation-limit-missing" "configuration requires both evaluation limits"
  in
  let run file fn =
    try fn () with Budget.Error (code, msg) ->
      fail ("evaluation-" ^ code) "%s: %s" file msg
  in
  let evaluate package =
    let file = path root package / "BUILD" in
    before_read file;
    let source = graph_io (fun () ->
        let channel = Unix.in_channel_of_descr (Platform.open_regular file) in
        Fun.protect ~finally:(fun () -> close_in_noerr channel)
          (fun () -> In_channel.input_all channel)) in
    package, run file (fun () -> Evaluator.evaluate source time memory)
  in
  List.map evaluate packages

let evaluate_all ?before_read config workspaces =
  List.map (fun (root, tree) -> evaluate_paths ?before_read config root (discover tree)) workspaces

let evaluate ?before_read config root tree =
  evaluate_paths ?before_read config root (discover tree)
