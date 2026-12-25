external entries : string -> string list = "hlab_testkit_entries"

let copy_file source destination mode =
  let input = Unix.openfile source [O_RDONLY; O_CLOEXEC] 0 in
  Fun.protect ~finally:(fun () -> Unix.close input) (fun () ->
    let output = Unix.openfile destination [O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC] 0o600 in
    Fun.protect ~finally:(fun () -> Unix.close output) (fun () ->
      let bytes = Bytes.create 65536 in
      let rec next () =
        match Unix.read input bytes 0 (Bytes.length bytes) with
        | 0 -> ()
        | count ->
            (* [Unix.write] writes everything or raises. *)
            ignore (Unix.write output bytes 0 count);
            next ()
      in
      next ();
      Unix.fchmod output mode))

let rec copy ~source ~destination =
  let stats = Unix.lstat source in
  match stats.st_kind with
  | S_DIR ->
      Unix.mkdir destination 0o700;
      List.iter (fun name ->
        copy ~source:(Filename.concat source name) ~destination:(Filename.concat destination name))
        (try entries source with Sys_error message -> raise (Sys_error (source ^ ": " ^ message)));
      Unix.chmod destination stats.st_perm
  | S_REG -> copy_file source destination stats.st_perm
  | S_LNK -> Unix.symlink (Unix.readlink source) destination
  | _ -> failwith (source ^ ": neither a directory, a regular file nor a link")

let copy ~source ~destination =
  if (Unix.lstat source).st_kind <> S_DIR then failwith (source ^ ": not a directory");
  copy ~source ~destination
