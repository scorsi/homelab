let ( / ) = Filename.concat

(* The path of the directory. Nothing stays open: the index may be removed at any time. *)
type t = string

type files = (string * Cas_ref.blob) list
type lookup = Hit of files | Miss

(* The entry *)

let magic = "HTST"
let entry_kind = 2
let entry_version = 1

let rec is_ascending = function
  | a :: (b :: _ as rest) -> String.compare a b < 0 && is_ascending rest
  | [_] | [] -> true

let are_names names = is_ascending names && List.for_all String.is_valid_utf_8 names

let raw_key key =
  let text = Test_key.hex key in
  String.init Blake3_digest.wire_size (fun i ->
      Char.chr (int_of_string ("0x" ^ String.sub text (2 * i) 2)))

let key_of_raw raw =
  let digits c = Printf.sprintf "%02x" (Char.code c) in
  let text = String.concat "" (List.map digits (List.of_seq (String.to_seq raw))) in
  Option.get (Test_key.of_hex text)

let checksum bytes = Blake3_digest.wire (Store.blake3 bytes)

(* Whether the size of a reference is a number of the product. *)
let has_size reference = Option.is_some (Int64.unsigned_to_int (Cas_ref.size reference))

let encode key files =
  if not (are_names (List.map fst files)) then
    invalid_arg "Test_passes.encode: names are not UTF-8 in strictly ascending order";
  if not (List.for_all (fun (_, reference) -> has_size reference) files) then
    invalid_arg "Test_passes.encode: a size is above the largest number";
  let out = Buffer.create 512 in
  let u32 n = Buffer.add_int32_le out (Int32.of_int n) in
  Buffer.add_string out magic;
  Buffer.add_uint8 out entry_kind;
  Buffer.add_uint8 out entry_version;
  Buffer.add_string out (raw_key key);
  u32 (List.length files);
  List.iter (fun (name, reference) ->
      u32 (String.length name);
      Buffer.add_string out name;
      Buffer.add_string out (Cas_ref.wire reference)) files;
  let bytes = Buffer.contents out in
  bytes ^ checksum bytes

exception Refused of string
let require test message = if not test then raise (Refused message)

let foreign = "not a pass entry"

let read_entry data =
  let pos = ref 0 in
  let take count =
    require (count <= String.length data - !pos) "truncated";
    let start = !pos in
    pos := start + count;
    start in
  let bytes count = let start = take count in String.sub data start count in
  let u8 () = Char.code data.[take 1] in
  let u32 () = Int32.to_int (String.get_int32_le data (take 4)) land 0xffffffff in
  require (String.equal (bytes (String.length magic)) magic) foreign;
  require (u8 () = entry_kind) foreign;
  let version = u8 () in
  require (version = entry_version) (Printf.sprintf "unknown pass entry version %d" version);
  let key = key_of_raw (bytes Blake3_digest.wire_size) in
  let rec read_files files = function
    | 0 -> List.rev files
    | left ->
        let name = bytes (u32 ()) in
        let reference = bytes Cas_ref.wire_size in
        read_files ((name, reference) :: files) (left - 1) in
  let count = u32 () in
  require (count <= String.length data - !pos) "truncated";
  let files = read_files [] count in
  let summed = String.sub data 0 !pos in
  require (String.equal (bytes Blake3_digest.wire_size) (checksum summed)) "checksum mismatch";
  require (!pos = String.length data) "trailing bytes";
  (* The names and the references last, whose sizes are numbers of the product: whatever was
     altered since the entry was written is a mismatch of the checksum, and only an entry that was
     written wrong comes here. *)
  require (are_names (List.map fst files)) foreign;
  let files = List.map (fun (name, reference) ->
      match Cas_ref.blob_of_wire reference with
      | Some blob when has_size blob -> name, blob
      | Some _ | None -> raise (Refused foreign)) files in
  key, files

let decode data = match read_entry data with
  | entry -> Ok entry
  | exception Refused message -> Error message

(* Failures *)

exception Failed of string * string

(* The file mode mask of the command while [with_exact_modes] has replaced it. It is the
   process's, and so is this. *)
let replaced_mask = ref None

let give_mask_back () =
  Option.iter (fun mask -> replaced_mask := None; ignore (Unix.umask mask)) !replaced_mask

(* Runs [create] under a mask that takes nothing from the modes 0700 and 0600. The command has its
   mask back when it ends, or as soon as a call has failed: before anything is cleaned up. *)
let with_exact_modes create =
  replaced_mask := Some (Unix.umask 0o077);
  Fun.protect ~finally:give_mask_back create

let fail path message =
  give_mask_back ();
  raise (Failed ("pass-index", path ^ ": " ^ message))

let corrupt path message = raise (Failed ("pass-index-corrupt", path ^ ": " ^ message))

let guard use = match use () with
  | value -> Ok value
  | exception Failed (code, text) -> Error (code, text)
  | exception Store.Error (code, message) ->
      Error ((if code = Store.err_corrupt then "store-corrupt" else "store"), message)

(* Makes a system call, again as long as a signal interrupts it: any call but a [close]. *)
let rec retry call = try call () with Unix.Unix_error (Unix.EINTR, _, _) -> retry call

(* The same, whose failure is reported: [path] is the one that the diagnostic names. *)
let attempt path call =
  try retry call with Unix.Unix_error (code, _, _) -> fail path (Unix.error_message code)

(* Makes a call whose failure is not reported, because another one is. *)
let quietly call = try retry call with Unix.Unix_error _ -> ()
let close_quietly descriptor = try Unix.close descriptor with Unix.Unix_error _ -> ()

(* Runs [undo] when [act] raises, whatever it raises. *)
let or_undo undo act = try act () with failure -> undo (); raise failure

(* Closes a descriptor. It is never made again: the descriptor is gone even when a signal
   interrupted the call, which is then no failure. Any other error is a failure, also for what was
   only read or synced: the call belongs to its step. *)
let close ~report descriptor =
  try Unix.close descriptor with
  | Unix.Unix_error (Unix.EINTR, _, _) -> ()
  | Unix.Unix_error (code, _, _) -> fail report (Unix.error_message code)

(* [use descriptor], which is then closed. When [use] fails, its failure is the one reported. *)
let using ~report descriptor use =
  let result =
    or_undo (fun () -> close_quietly descriptor) (fun () -> use descriptor) in
  close ~report descriptor;
  result

(* Files and directories. [report] is the path that a diagnostic names. *)

(* Makes a directory; false when something has that name. *)
let make_directory ~report path =
  attempt report (fun () ->
      try Unix.mkdir path 0o700; true with Unix.Unix_error (Unix.EEXIST, _, _) -> false)

let sync_directory ~report path =
  using ~report (attempt report (fun () -> Unix.openfile path [Unix.O_RDONLY; Unix.O_CLOEXEC] 0))
    (fun directory -> attempt report (fun () -> Unix.fsync directory))

(* Creates a file and opens it; none when something has that name. *)
let create_file ~report path =
  attempt report (fun () ->
      let flags = [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL; Unix.O_CLOEXEC] in
      try Some (Unix.openfile path flags 0o600)
      with Unix.Unix_error (Unix.EEXIST, _, _) -> None)

(* Writes a new file whole, syncs it and closes it. *)
let fill ~report file bytes =
  using ~report file (fun file ->
      let rec write from =
        let left = String.length bytes - from in
        if left > 0 then
          write (from + attempt report (fun () ->
              Unix.single_write_substring file bytes from left)) in
      write 0;
      attempt report (fun () -> Unix.fsync file))

(* What is found at a name of the index. [Not_directory] has the path of the first directory on
   the way, the index itself or one below it, that is something else. *)
type found = Absent | Not_directory of string | Not_regular | Bytes of string

let is_directory (found : Unix.stats) = found.st_kind = Unix.S_DIR

(* Why the file [name] of the index was not opened, by what is there, looked at from the index
   down: none when nothing there explains it, and the failure of the call is then the answer. *)
let inspect index directory name =
  let kind_at name = retry (fun () -> Test_linux.mode_at directory name) land 0o170000 in
  let rec below path = function
    | [] -> None
    | [last] -> if kind_at (path ^ last) = 0o100000 then None else Some Not_regular
    | component :: rest ->
        let path = path ^ component in
        if kind_at path = 0o040000 then below (path ^ "/") rest
        else Some (Not_directory (index / path)) in
  try
    if is_directory (retry (fun () -> Unix.fstat directory)) then
      below "" (String.split_on_char '/' name)
    else Some (Not_directory index)
  with Unix.Unix_error _ -> None

(* At most [limit] bytes of an open file. The size that it has says where it ends: one read is
   enough, unless the system gives a part. *)
let read_start path file ~size ~limit =
  let buffer = Bytes.create limit in
  let rec go filled =
    let count = attempt path (fun () -> Unix.read file buffer filled (limit - filled)) in
    let filled = filled + count in
    if count = 0 || filled = limit || filled >= size then Bytes.sub_string buffer 0 filled
    else go filled in
  go 0

(* The first bytes, [limit] at most, of a file of the index, reached from the index without a
   symbolic link. The index itself may be reached by one. *)
let read_file index name ~limit =
  let path = index / name in
  let read file =
    let found = attempt path (fun () -> Unix.fstat file) in
    if found.st_kind = Unix.S_REG then Bytes (read_start path file ~size:found.st_size ~limit)
    else Not_regular in
  (* In [open_], a name that is not there or not what it must be ends the sequence: the mask is
     given back after the call that failed, before the calls that look for the reason. *)
  let open_index () =
    try Ok (Unix.openfile index [Unix.O_RDONLY; Unix.O_NONBLOCK; Unix.O_CLOEXEC] 0) with
    | Unix.Unix_error (Unix.ENOENT, _, _) -> give_mask_back (); Error Absent
    | Unix.Unix_error (code, _, _) as failure when code <> Unix.EINTR ->
        give_mask_back ();
        (match retry (fun () -> Unix.stat index) with
         | found when not (is_directory found) -> Error (Not_directory index)
         | _ | exception Unix.Unix_error _ -> raise failure) in
  let open_file directory () =
    try Ok (Test_linux.open_beneath directory name ~read:true) with
    | Unix.Unix_error (Unix.ENOENT, _, _) -> give_mask_back (); Error Absent
    (* What is mounted is not looked at: a mount is no corruption of the index. *)
    | Unix.Unix_error (Unix.EXDEV, _, _) as failure -> raise failure
    | Unix.Unix_error (code, _, _) as failure when code <> Unix.EINTR ->
        give_mask_back ();
        (match inspect index directory name with
         | Some found -> Error found
         | None -> raise failure) in
  match attempt index open_index with
  | Error found -> found
  | Ok directory ->
      using ~report:index directory (fun directory ->
          match attempt path (open_file directory) with
          | Error found -> found
          | Ok file -> using ~report:path file read)

(* The directory *)

let format = "test-engine-pass-index 1\n"
let format_name = "format"
let entries = "entries"
let provisional = "tmp"

let is_absent path =
  attempt path (fun () ->
      try ignore (Unix.lstat path); false with Unix.Unix_error (Unix.ENOENT, _, _) -> true)

(* The index is made whole beside its place, then renamed: a creation that is interrupted leaves
   no directory that would be refused as another's. Its failures name the index, not the
   directory beside it, which is removed. *)
let create index =
  let report = index in
  let parent = Filename.dirname index in
  let rec make_staging number =
    let path = parent / Printf.sprintf "%s.init.%d" (Filename.basename index) number in
    if make_directory ~report path then path else make_staging (number + 1) in
  let staging = make_staging 0 in
  let remove () =
    quietly (fun () -> Unix.unlink (staging / format_name));
    List.iter (fun path -> quietly (fun () -> Unix.rmdir path))
      [staging / entries; staging / provisional; staging] in
  let renamed = or_undo remove (fun () ->
      (* Nothing else writes there: a name that is taken is a failure here. *)
      let taken () = fail report (Unix.error_message Unix.EEXIST) in
      (match create_file ~report (staging / format_name) with
       | Some file -> fill ~report file format
       | None -> taken ());
      List.iter (fun name -> if not (make_directory ~report (staging / name)) then taken ())
        [entries; provisional];
      sync_directory ~report staging;
      attempt report (fun () ->
          try Unix.rename staging index; true
          with Unix.Unix_error ((Unix.ENOTEMPTY | Unix.EEXIST), _, _) -> false)) in
  (* Another command made the index in the meantime: it is read like any other. *)
  if renamed then sync_directory ~report parent else remove ()

let open_ index =
  guard (fun () ->
      let absent = is_absent index in
      let made = with_exact_modes (fun () ->
          if absent then create index;
          (match read_file index format_name ~limit:(String.length format + 1) with
           | Bytes bytes when String.equal bytes format -> ()
           | Bytes _ | Absent | Not_directory _ | Not_regular ->
               fail index "not an index of passes");
          (* Either may have been removed, with what it held. *)
          let make name = let path = index / name in make_directory ~report:path path in
          List.map make [entries; provisional]) in
      if List.mem true made then sync_directory ~report:index index;
      index)

(* The name of an entry under the index. *)
let entry_name key =
  let name = Test_key.hex key in
  entries / String.sub name 0 2 / name

(* The length of the entry that has these names. *)
let entry_length names =
  let around = String.length magic + 2 + Blake3_digest.wire_size + 4 + Blake3_digest.wire_size in
  List.fold_left (fun length name -> length + 4 + String.length name + Cas_ref.wire_size)
    around names

let lookup index store key ~names =
  guard (fun () ->
      let name = entry_name key in
      let refuse message = corrupt (index / name) message in
      match read_file index name ~limit:(entry_length names + 1) with
      | Absent -> Miss
      | Not_directory path when String.equal path index ->
          fail index (Unix.error_message Unix.ENOTDIR)
      | Not_directory path -> corrupt path "not a directory"
      | Not_regular -> refuse "not a regular file"
      | Bytes bytes ->
          let found, files = match decode bytes with
            | Ok entry -> entry
            | Error message -> refuse message in
          if not (Test_key.equal found key) then refuse "key differs from the file name";
          if not (List.equal String.equal (List.map fst files) (List.sort String.compare names))
          then refuse "files differ from those of the run";
          (* Each blob is asked for: one that is absent does not hide an error on another. *)
          let present = List.map (fun (_, reference) -> Store.contains store reference) files in
          if List.for_all Fun.id present then Hit files else Miss)

let publish index store key files =
  let files = List.sort (fun (a, _) (b, _) -> String.compare a b) files in
  if not (are_names (List.map fst files)) then
    invalid_arg "Test_passes.publish: two files of one name, or a name that is not UTF-8";
  guard (fun () ->
      let files = List.map (fun (name, path) -> name, Store.put_file store path) files in
      let bytes = encode key files in
      let name = Test_key.hex key in
      let shard_name = String.sub name 0 2 in
      let shard_path = index / entries / shard_name in
      (* Every name below is reached from an open directory: a link is never written through. *)
      let open_below directory name path =
        attempt path (fun () -> Test_linux.open_directory_at directory name) in
      let in_directory directory name use =
        let path = index / name in
        using ~report:path (open_below directory name path) use in
      let opened =
        attempt index (fun () ->
            Unix.openfile index [Unix.O_RDONLY; Unix.O_NONBLOCK; Unix.O_CLOEXEC] 0) in
      using ~report:index opened (fun opened ->
          in_directory opened provisional (fun staging ->
              in_directory opened entries (fun shards ->
                  let rec create number =
                    let staged = Printf.sprintf "%s.%d" name number in
                    let path = index / provisional / staged in
                    match attempt path (fun () ->
                        try Some (Test_linux.create_at staging staged 0o600)
                        with Unix.Unix_error (Unix.EEXIST, _, _) -> None) with
                    | Some file -> staged, path, file
                    | None -> create (number + 1) in
                  let remove staged () =
                    quietly (fun () -> Test_linux.unlink_at staging staged ~directory:false) in
                  let staged, made, shard = with_exact_modes (fun () ->
                      let staged, path, file = create 0 in
                      or_undo (remove staged) (fun () ->
                          fill ~report:path file bytes;
                          let made =
                            attempt shard_path (fun () ->
                                try Test_linux.make_directory_at shards shard_name 0o700; true
                                with Unix.Unix_error (Unix.EEXIST, _, _) -> false) in
                          staged, made, open_below shards shard_name shard_path)) in
                  (* Once renamed, the name is free for another command: it is removed only
                     before. *)
                  or_undo (remove staged) (fun () ->
                      or_undo (fun () -> close_quietly shard) (fun () ->
                          attempt (shard_path / name) (fun () ->
                              Test_linux.rename_at staging staged shard name)));
                  using ~report:shard_path shard (fun shard ->
                      attempt shard_path (fun () -> Unix.fsync shard);
                      if made then attempt (index / entries) (fun () -> Unix.fsync shards)))));
      files)

let restore store files ~into =
  guard (fun () ->
      List.iter (fun (name, reference) ->
          Store.materialize store reference (into / name) false) files)
