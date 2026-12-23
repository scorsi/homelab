module Set = Set.Make (String)
module Map = Map.Make (String)

let directories path =
  let rec go found stop =
    match String.rindex_from_opt path stop '/' with
    | None -> found
    | Some 0 -> found
    | Some slash -> go (String.sub path 0 slash :: found) (slash - 1) in
  if path = "" then [] else go [] (String.length path - 1)

let file_and_directory files =
  let held = List.fold_left (fun held file ->
      List.fold_left (fun held directory -> Set.add directory held) held (directories file))
      Set.empty files in
  List.find_opt (fun file -> Set.mem file held) (List.sort String.compare files)

let collision packages =
  let provide label path providers =
    Map.update path (fun labels -> Some (Set.add label (Option.value labels ~default:Set.empty)))
      providers in
  let files, held = List.fold_left (fun providers (label, paths) ->
      List.fold_left (fun (files, held) path ->
          provide label path files,
          List.fold_left (fun held directory -> provide label directory held) held (directories path))
        providers paths) (Map.empty, Map.empty) packages in
  let pair path owners =
    let holders = Option.value (Map.find_opt path held) ~default:Set.empty in
    let pairs = Set.fold (fun owner pairs ->
        Set.fold (fun other pairs ->
            if String.equal owner other then pairs else (min owner other, max owner other) :: pairs)
          (Set.union owners holders) pairs) owners [] in
    match List.sort compare pairs with
    | [] -> None
    | (a, b) :: _ -> Some (a, b, path) in
  Seq.find_map (fun (path, owners) -> pair path owners) (Map.to_seq files)
