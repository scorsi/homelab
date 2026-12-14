open Common

type t = {
  path : string;
  fd : Unix.file_descr;
  check_paths : unit -> unit;
}

(* Walk through pinned parent directories, never a pathname that an entry in
   the old tree can redirect. Opening a child directory also refuses mounts. *)
let with_child parent name fn =
  let fd = Platform.open_child_directory parent name in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> fn fd)

let rec empty directory =
  let path = Platform.fd_path directory in
  Array.iter (fun name ->
      let child = path / name in
      match stat_opt child with
      | None -> ()
      | Some st when st.st_kind = Unix.S_DIR ->
          with_child directory name empty;
          Unix.rmdir child
      | Some _ -> Unix.unlink child) (Sys.readdir path)

let clean_action scratch =
  let reserved = Unix.fstat scratch.fd in
  let current = Unix.lstat scratch.path in
  if current.st_kind <> Unix.S_DIR || current.st_dev <> reserved.st_dev ||
     current.st_ino <> reserved.st_ino || Unix.realpath scratch.path <> scratch.path then
    fail "execution" "--scratch %s no longer names the reserved directory" scratch.path;
  scratch.check_paths ();
  let action = scratch.path / "action" in
  let child = Platform.fd_path scratch.fd / "action" in
  let unsafe () = fail "execution" "%s must be a real directory owned by the build user" action in
  match stat_opt child with
  | None -> ()
  | Some st when st.st_kind = Unix.S_DIR ->
      with_child scratch.fd "action" (fun fd ->
          if (Unix.fstat fd).st_uid <> Unix.geteuid () then unsafe ();
          empty fd);
      Unix.rmdir child
  | Some _ -> unsafe ()

let fresh_action scratch =
  clean_action scratch;
  Unix.mkdir (Platform.fd_path scratch.fd / "action") 0o700;
  scratch.path / "action"

let with_reservation ~check_paths path fn =
  let fd =
    try
      ignore (mkdir path);
      Platform.open_directory path
    with Unix.Unix_error (err, _, _) ->
      fail "usage" "--scratch %s: %s" path (Unix.error_message err)
  in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
      if not (Platform.try_flock fd) then
        fail "usage" "--scratch %s is already reserved" path;
      let scratch = {path; fd; check_paths} in
      clean_action scratch;
      fn scratch)
