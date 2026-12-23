let ( / ) = Filename.concat

let random = lazy (Random.State.make_self_init ())
let characters = "abcdefghijklmnopqrstuvwxyz0123456789"

let rec create parent ~prefix =
  let character _ = characters.[Random.State.int (Lazy.force random) (String.length characters)] in
  let path = parent / (prefix ^ "." ^ String.init 6 character) in
  match Unix.mkdir path 0o700 with
  | () -> Unix.chmod path 0o700; path
  | exception Unix.Unix_error (Unix.EEXIST, _, _) -> create parent ~prefix

let children directory =
  let handle = Unix.opendir directory in
  let rec read names = match Unix.readdir handle with
    | "." | ".." -> read names
    | name -> read (name :: names)
    | exception End_of_file -> names in
  List.sort String.compare (Fun.protect ~finally:(fun () -> Unix.closedir handle) (fun () -> read []))

(* A directory deep under the root is first moved to the root, so that the paths used stay short
   whatever the depth. *)
let max_depth = 1024

let remove root =
  let moved = ref 0 in
  let rec empty directory =
    Unix.chmod directory 0o700;
    List.iter (fun name ->
        let path = directory / name in
        match (Unix.lstat path).st_kind with
        | Unix.S_DIR when String.length path > String.length root + max_depth ->
            (* The system asks to write a directory that changes its parent. *)
            Unix.chmod path 0o700;
            incr moved;
            let short = root / Printf.sprintf ".moved.%d" !moved in
            Unix.rename path short;
            empty short;
            Unix.rmdir short
        | Unix.S_DIR -> empty path; Unix.rmdir path
        | _ -> Unix.unlink path) (children directory) in
  empty root;
  Unix.rmdir root
