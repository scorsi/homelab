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

(* [shown] is the path of the directory for a diagnostic. *)
let rec empty shown directory =
  let path = Platform.fd_path directory in
  List.iter (fun name ->
      let child = path / name in
      match stat_opt child with
      | None -> ()
      | Some st when st.st_kind = Unix.S_DIR ->
          with_child directory name (empty (shown / name));
          Unix.rmdir child
      | Some _ -> Unix.unlink child) (names_of shown directory)

let clean_action scratch =
  let pinned = Unix.fstat scratch.fd in
  let current = Unix.lstat scratch.path in
  if current.st_kind <> Unix.S_DIR || current.st_dev <> pinned.st_dev ||
     current.st_ino <> pinned.st_ino || Unix.realpath scratch.path <> scratch.path then
    fail "execution" "--scratch %s no longer names the original directory" scratch.path;
  scratch.check_paths ();
  let action = scratch.path / "action" in
  let child = Platform.fd_path scratch.fd / "action" in
  let unsafe () = fail "execution" "%s must be a real directory owned by the build user" action in
  match stat_opt child with
  | None -> ()
  | Some st when st.st_kind = Unix.S_DIR ->
      with_child scratch.fd "action" (fun fd ->
          if (Unix.fstat fd).st_uid <> Unix.geteuid () then unsafe ();
          empty action fd);
      Unix.rmdir child
  | Some _ -> unsafe ()

let fresh_action scratch =
  clean_action scratch;
  Unix.mkdir (Platform.fd_path scratch.fd / "action") 0o700;
  scratch.path / "action"

(* Pin the directory at build start, without locking or touching its action tree. *)
let with_directory ~check_paths path fn =
  let fd =
    try
      ignore (mkdir path);
      open_directory path
    with Unix.Unix_error (err, _, _) ->
      fail "usage" "--scratch %s: %s" path (Unix.error_message err)
  in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> fn {path; fd; check_paths})

(* An engine holds at most one scratch lock. While holding it, it waits only
   for this action's I/O and children, not for another lock or build phase. *)
let with_action_lock scratch fn =
  Platform.flock_exclusive scratch.fd;
  Fun.protect ~finally:(fun () -> Platform.flock_unlock scratch.fd) fn
