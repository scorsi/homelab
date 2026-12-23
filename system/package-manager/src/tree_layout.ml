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

(* The directory that holds a path; the root is the empty path. *)
let holder path = match String.rindex_opt path '/' with
  | Some slash -> String.sub path 0 slash
  | None -> ""

let crowded ~most files =
  let counts = Hashtbl.create 64 in
  (* An entry is counted in its directory, which is an entry of its own once it holds one. *)
  let rec add path =
    let directory = holder path in
    match Hashtbl.find_opt counts directory with
    | Some count -> Hashtbl.replace counts directory (count + 1)
    | None ->
        Hashtbl.add counts directory 1;
        if directory <> "" then add directory in
  List.iter add files;
  let first directory count found = match found with
    | Some (other, _) when String.compare other directory < 0 -> found
    | Some _ | None -> if count > most then Some (directory, count) else found in
  (* The empty path comes before every other. *)
  Option.map (fun (directory, count) -> (if directory = "" then "." else directory), count)
    (Hashtbl.fold first counts None)

let exceeds ~most files =
  let known = Hashtbl.create 64 in
  (* The directories that hold a path and that were not counted yet: those above a known one are
     known. *)
  let rec add count path =
    match holder path with
    | "" -> count
    | directory when Hashtbl.mem known directory -> count
    | directory -> Hashtbl.add known directory (); add (count + 1) directory in
  let rec go count = function
    | _ when count > most -> true
    | [] -> false
    | file :: rest -> go (add (count + 1) file) rest in
  go 0 files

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
