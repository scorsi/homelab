let ( / ) = Filename.concat

type t = {
  path : string;
  mutable opened : Directory.t option;  (* none while the directory is being created *)
  mutable present : bool;
}

type create = prefix:string -> t

let path staging = staging.path

let directory staging = match staging.opened with
  | Some directory -> directory
  | None -> invalid_arg "Staging.directory: not created"

let random = lazy (Random.State.make_self_init ())
let characters = "abcdefghijklmnopqrstuvwxyz0123456789"
let suffix_length = 7

(* The umask is the only thing that could take a permission away: the mode is the one asked for
   from the start, with no second call that could fail. *)
let make_private path =
  let umask = Unix.umask 0o077 in
  Fun.protect ~finally:(fun () -> ignore (Unix.umask umask)) (fun () -> Unix.mkdir path 0o700)

let rec new_directory parent ~prefix =
  let character _ = characters.[Random.State.int (Lazy.force random) (String.length characters)] in
  let path = parent / (prefix ^ "." ^ String.init (suffix_length - 1) character) in
  match make_private path with
  | () -> path
  | exception Unix.Unix_error (Unix.EEXIST, _, _) -> new_directory parent ~prefix

let remove staging =
  let refuse reason = Error (Printf.sprintf "cannot remove %s: %s" staging.path reason) in
  let remove_path () = Unix.rmdir staging.path; staging.present <- false; Ok () in
  if not staging.present then Ok ()
  else
    try match staging.opened with
      (* Nothing was written in it: an empty directory is all that may be removed. *)
      | None -> remove_path ()
      | Some directory ->
          Directory.empty directory;
          if Directory.is_at_its_path directory then remove_path ()
          else refuse "it is no longer the directory that was created"
    with
    | Unix.Unix_error (code, _, _) -> refuse (Unix.error_message code)
    (* The other directories are still to be removed. *)
    | Out_of_memory -> refuse "out of memory"

let keep staging = staging.present <- false

let run parent use =
  let created = ref [] in
  let create ~prefix =
    let path = new_directory parent ~prefix in
    let staging = {path; opened = None; present = true} in
    created := staging :: !created;
    staging.opened <- Some (Directory.open_path path);
    staging in
  let result = match use create with value -> Ok value | exception failure -> Error failure in
  let remove staging = match remove staging with Ok () -> None | Error line -> Some line in
  let left = List.filter_map remove (List.rev !created) in
  List.iter (fun staging -> Option.iter Directory.close staging.opened) !created;
  result, left
