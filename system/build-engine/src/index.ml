open Common

type t = string

let format = "build-engine-action-index 1\n"
let corrupt file msg = fail "index-corrupt" "%s: %s" file msg

let read_regular file expected =
  match stat_opt file with
  | None -> None
  | Some st when st.st_kind = Unix.S_REG ->
      (match Platform.open_regular file with
       | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None
       | exception Unix.Unix_error (Unix.ELOOP, _, _)
       | exception Unix.Unix_error (Unix.EINVAL, "open regular file", _) ->
           corrupt file "not a regular file"
       | fd ->
           Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
               let bytes = Bytes.create (expected + 1) in
               let rec read offset =
                 if offset > expected then corrupt file "file is longer than expected";
                 match Unix.read fd bytes offset (Bytes.length bytes - offset) with
                 | 0 when offset = expected -> Some (Bytes.sub_string bytes 0 expected)
                 | 0 -> corrupt file "file is shorter than expected"
                 | n -> read (offset + n)
                 | exception Unix.Unix_error (Unix.EINTR, _, _) -> read offset
                 | exception Unix.Unix_error (err, op, _) -> raise (Unix.Unix_error (err, op, file))
               in
               read 0))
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
  if read_regular fmt (String.length format) <> Some format then corrupt fmt "missing or wrong index format";
  List.iter (fun dir -> ignore (directory dir); ignore (mkdir dir)) [index / "entries"; index / "tmp"];
  index

let location index key =
  let key_hex = Action_key.hex key in
  let dir = index / "entries" / String.sub key_hex 0 2 in
  dir, dir / key_hex

let lookup index store key specs =
  let dir, file = location index key in
  if not (directory dir) then None else
  let expected = List.map (fun (spec : Artifact.spec) -> spec.name) specs in
  (* Index entry v1: header, key, output count, named references, checksum. *)
  let length = List.fold_left (fun total name ->
      total + 4 + String.length name + 1 + Cas_ref.wire_size)
      (6 + Action_key.wire_size + 4 + Blake3_digest.wire_size) expected in
  match read_regular file length with
  | None -> None
  | Some data ->
      let outputs =
        try Formats.entry_outputs ~digest:Store.blake3 key expected data with
        | Formats.Invalid msg -> corrupt file msg
      in
      if not (List.for_all2 (fun (spec : Artifact.spec) (_, executable, _) ->
          spec.executable = executable) specs outputs) then corrupt file "wrong output executable flag";
      (* Do not let a missing output hide corruption of another output. *)
      let present = List.fold_left (fun all (_, _, r) ->
          Action.store_call (fun () -> Store.contains store r) && all) true outputs in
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
