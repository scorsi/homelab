open Box_call

let existing path = match lstat path with Some stats -> stats | None -> refuse path ENOENT
let absent path = if lstat path <> None then refuse path EEXIST

(* The descriptor is closed whatever [f] does, and a failure to close is one of the path. *)
let with_file path flags permissions f =
  on path (fun () ->
    let fd = Unix.openfile path (Unix.O_CLOEXEC :: flags) permissions in
    match f fd with
    | value -> Unix.close fd; value
    | exception error -> (try Unix.close fd with Unix.Unix_error _ -> ()); raise error)

(* Refuse what is no regular file, before anything opens it: a pipe would wait for a reader. *)
let regular path (stats : Unix.LargeFile.stats) =
  match stats.st_kind with
  | S_REG -> ()
  | S_DIR -> refuse path EISDIR
  | S_LNK -> refuse path ELOOP
  | S_CHR | S_BLK | S_FIFO | S_SOCK -> refuse path EINVAL

let put path fd text = on path (fun () -> ignore (Unix.write_substring fd text 0 (String.length text)))

let write path text =
  let path = last path in
  let flags : Unix.open_flag list =
    match lstat path with
    | None -> [O_WRONLY; O_CREAT; O_EXCL]
    | Some stats -> regular path stats; [O_WRONLY; O_TRUNC]
  in
  with_file path flags 0o644 (fun fd -> put path fd text)

let append path text count =
  let path = last path in
  regular path (existing path);
  (* Many copies to a write, so that a large count is not as many calls. *)
  let length = String.length text in
  let per_block = if length = 0 then count else max 1 (min count (65536 / length)) in
  let block = String.concat "" (List.init (if length = 0 then 0 else per_block) (fun _ -> text)) in
  with_file path [O_WRONLY; O_APPEND] 0 (fun fd ->
    for _ = 1 to count / per_block do put path fd block done;
    put path fd (String.sub block 0 (count mod per_block * length)))

(* A name that leads to the path may be a link to a directory; the last name may not. *)
let rec directory ~final path =
  match Unix.mkdir path 0o755 with
  | () -> ()
  | exception Unix.Unix_error (ENOENT, _, _) when Filename.dirname path <> path ->
      directory ~final:false (Filename.dirname path);
      on path (fun () -> Unix.mkdir path 0o755)
  | exception Unix.Unix_error (EEXIST, _, _) ->
      let stats =
        on path (fun () -> if final then Unix.LargeFile.lstat path else Unix.LargeFile.stat path)
      in
      if stats.st_kind <> S_DIR then refuse path ENOTDIR
  | exception Unix.Unix_error (error, _, _) -> refuse path error

let mkdir path = directory ~final:true (last path)

let copy_bytes source destination permissions =
  with_file source [O_RDONLY] 0 (fun input ->
    with_file destination [O_WRONLY; O_CREAT; O_EXCL] permissions (fun output ->
      let buffer = Bytes.create 65536 in
      let rec next () =
        match on source (fun () -> Unix.read input buffer 0 (Bytes.length buffer)) with
        | 0 -> ()
        | count -> on destination (fun () -> ignore (Unix.write output buffer 0 count)); next ()
      in
      next ()))

(* [destination] does not exist, unless it is a directory that an overlay goes into. *)
let rec entry ~verb_overlays source destination (stats : Unix.LargeFile.stats) =
  match stats.st_kind with
  | S_DIR ->
      (* Listed before the destination is made. *)
      let names = entries source in
      (match lstat destination with
       | None -> on destination (fun () -> Unix.mkdir destination 0o755)
       | Some found ->
           if not (verb_overlays && found.st_kind = S_DIR) then refuse destination EEXIST);
      List.iter (fun name -> below ~verb_overlays source destination name) names
  | S_REG ->
      absent destination;
      copy_bytes source destination (if stats.st_perm land 0o100 <> 0 then 0o755 else 0o644)
  | S_LNK ->
      let target = on source (fun () -> Unix.readlink source) in
      on destination (fun () -> Unix.symlink target destination)
  | S_CHR | S_BLK | S_FIFO | S_SOCK ->
      raise (Failed (source, "neither a file, a directory nor a link"))

and below ~verb_overlays source destination name =
  let source = Filename.concat source name in
  entry ~verb_overlays source (Filename.concat destination name) (existing source)

(* A tree copied into itself would not end. *)
let outside source destination =
  let parent = Filename.dirname destination in
  let source = on source (fun () -> Unix.realpath source) in
  let parent = on parent (fun () -> Unix.realpath parent) in
  if parent = source || String.starts_with ~prefix:(Filename.concat source "") parent then
    refuse destination EINVAL

let copy source destination =
  let destination = last destination in
  let stats = existing source in
  absent destination;
  if stats.st_kind = S_DIR then outside source destination;
  entry ~verb_overlays:false source destination stats

let overlay source destination =
  let destination = last destination in
  if (existing source).st_kind <> S_DIR then refuse source ENOTDIR;
  if (existing destination).st_kind <> S_DIR then refuse destination ENOTDIR;
  outside source (Filename.concat destination "_");
  List.iter (below ~verb_overlays:true source destination) (entries source)

let rename source destination =
  absent (last destination);
  on source (fun () -> Unix.rename source destination)

let remove path =
  let path = last path in
  (* These name a directory by what is in it or above it, not by its own name. *)
  if List.mem (Filename.basename path) ["."; ".."; "/"] then refuse path EINVAL;
  if (existing path).st_kind = S_DIR then remove_tree path
  else on path (fun () -> Unix.unlink path)

let link target path = on path (fun () -> Unix.symlink target path)
let fifo path = on path (fun () -> Unix.mkfifo path 0o644)

(* The call that changes a mode follows a link. *)
let mode permissions path =
  let path = last path in
  if (existing path).st_kind = S_LNK then refuse path ELOOP;
  on path (fun () -> Unix.chmod path permissions)
