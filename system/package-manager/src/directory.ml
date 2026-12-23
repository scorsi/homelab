type t = { fd : Unix.file_descr; path : string }

let ( / ) = Filename.concat

(* The system calls know a name only: an error is given the path. *)
let located path call =
  try call () with Unix.Unix_error (code, name, _) -> raise (Unix.Unix_error (code, name, path))

let open_path path = {fd = located path (fun () -> Linux_calls.open_directory path); path}
let close directory = try Unix.close directory.fd with Unix.Unix_error _ -> ()
let path directory = directory.path

let inside directory name use =
  let path = directory.path / name in
  let opened = {fd = located path (fun () -> Linux_calls.open_directory_at directory.fd name); path} in
  Fun.protect ~finally:(fun () -> close opened) (fun () -> use opened)

let names directory =
  List.sort String.compare (located directory.path (fun () -> Linux_calls.names directory.fd))

type entry = File of { executable : bool } | Subdirectory | Other

let entry directory name =
  match located (directory.path / name) (fun () -> Linux_calls.mode_at directory.fd name) with
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None
  | mode ->
      Some (match mode land 0o170000 with
          | 0o100000 -> File {executable = mode land 0o100 <> 0}
          | 0o040000 -> Subdirectory
          | _ -> Other)

let set_mode_of directory name mode =
  located (directory.path / name) (fun () -> Linux_calls.chmod_at directory.fd name mode)

let set_mode directory mode = located directory.path (fun () -> Unix.fchmod directory.fd mode)

let move_new source name target =
  match located (target.path / name) (fun () -> Linux_calls.move_new source.fd name target.fd name) with
  | () -> true
  | exception Unix.Unix_error (Unix.EEXIST, _, _) -> false

let unlink directory name ~is_directory =
  located (directory.path / name) (fun () ->
      Linux_calls.unlink_at directory.fd name ~directory:is_directory)

(* A directory below another is first moved to the top, under a name that the top does not have:
   the depth is then of no consequence, neither for the open files nor for the paths. The system
   asks to write a directory that changes its parent. *)
let empty top =
  let moved = ref 0 in
  let rec free () =
    incr moved;
    let name = string_of_int !moved in
    if Option.is_none (entry top name) then name else free () in
  let remove directory name ~subdirectory =
    match entry directory name with
    | Some Subdirectory -> set_mode_of directory name 0o700; subdirectory name
    | Some (File _ | Other) -> unlink directory name ~is_directory:false
    | None -> () in
  let raise_to_top directory name =
    let target = free () in
    located (directory.path / name) (fun () -> Linux_calls.move directory.fd name top.fd target) in
  let flatten name =
    inside top name (fun directory ->
        List.iter (remove directory ~subdirectory:(raise_to_top directory)) (names directory));
    unlink top name ~is_directory:true in
  let rec go = function
    | [] -> ()
    | names_left -> List.iter (remove top ~subdirectory:flatten) names_left; go (names top) in
  set_mode top 0o700;
  go (names top)

let is_at_its_path directory =
  let opened = located directory.path (fun () -> Unix.fstat directory.fd) in
  let there = Unix.lstat directory.path in
  there.st_dev = opened.st_dev && there.st_ino = opened.st_ino
