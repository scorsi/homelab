open Common

type t = string

let format = "build-engine-action-index 1\n"
let corrupt file msg = fail "index-corrupt" "%s: %s" file msg

let read_regular file =
  match stat_opt file with
  | None -> None
  | Some st when st.st_kind = Unix.S_REG -> Some (read file)
  | Some _ -> corrupt file "not a regular file"

let directory dir =
  match stat_opt dir with
  | None -> false
  | Some st when st.st_kind = Unix.S_DIR -> true
  | Some _ -> corrupt dir "not a directory"

let open_index index : t =
  let fmt = index / "format" in
  if not (directory index) then begin
    (* Stage the format before making the new index visible. *)
    let staging = Platform.mkdtemp (index ^ ".init.XXXXXX") in
    Fun.protect ~finally:(fun () ->
        if Sys.file_exists staging then begin
          if Sys.file_exists (staging / "format") then Unix.unlink (staging / "format");
          Unix.rmdir staging
        end) (fun () ->
        with_fd (staging / "format") [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL] 0o600
          (fun fd -> write fd format; Unix.fsync fd);
        fsync_dir staging;
        if not (directory index) then
          (try Unix.rename staging index with
           | Unix.Unix_error ((Unix.ENOTEMPTY | Unix.EEXIST), _, _) -> ());
        fsync_dir (Filename.dirname index))
  end;
  if read_regular fmt <> Some format then corrupt fmt "missing or wrong index format";
  List.iter (fun dir -> ignore (directory dir); ignore (mkdir dir)) [index / "entries"; index / "tmp"];
  index

let location index key =
  let key_hex = Action_key.hex key in
  let dir = index / "entries" / String.sub key_hex 0 2 in
  dir, dir / key_hex

let lookup index store key specs =
  let dir, file = location index key in
  if not (directory dir) then None else
  match read_regular file with
  | None -> None
  | Some data ->
      let expected = List.map (fun (spec : Artifact.spec) -> spec.name) specs in
      let outputs =
        try Formats.entry_outputs ~digest:Store.blake3 key expected data with
        | Formats.Invalid msg -> corrupt file msg
      in
      if not (List.for_all2 (fun (spec : Artifact.spec) (_, executable, _) ->
          spec.executable = executable) specs outputs) then corrupt file "wrong output executable flag";
      (* Do not let a missing output hide corruption of another output. *)
      let present = List.fold_left (fun all (_, _, r) ->
          Store.call (fun () -> Store.contains store r) && all) true outputs in
      if present then Some (List.map2 (fun spec (_, _, reference) ->
          Artifact.bind spec reference) specs outputs)
      else None

let publish index key outputs ~validate checkpoint =
  let dir, file = location index key in
  let temp, channel = Filename.open_temp_file ~temp_dir:(index / "tmp") "entry." "" in
  let fd = Unix.descr_of_out_channel channel in
  Fun.protect ~finally:(fun () ->
      close_out_noerr channel;
      if Sys.file_exists temp then Unix.unlink temp) (fun () ->
      write fd (Formats.entry ~digest:Store.blake3 key outputs);
      checkpoint "written";
      Unix.fsync fd;
      checkpoint "synced";
      close_out channel;
      ignore (directory dir);
      let created = mkdir dir in
      validate ();
      Unix.rename temp file;
      checkpoint "renamed";
      fsync_dir dir;
      if created then fsync_dir (Filename.dirname dir))
