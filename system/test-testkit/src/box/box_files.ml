open Box_call

let existing path = match lstat path with Some stats -> stats | None -> refuse path ENOENT
let absent path = if lstat path <> None then refuse path EEXIST

(* [f] works on the path without its final "/"; a refusal of that path names it as it was given. *)
let as_given given f =
  let path = last given in
  try f path with Failed (failed, message) when failed = path -> raise (Failed (given, message))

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

let write given text =
  as_given given @@ fun path ->
  let flags : Unix.open_flag list =
    match lstat path with
    | None -> [O_WRONLY; O_CREAT; O_EXCL]
    | Some stats -> regular path stats; [O_WRONLY; O_TRUNC]
  in
  with_file path flags 0o644 (fun fd -> put path fd text)

let append given text count =
  as_given given @@ fun path ->
  regular path (existing path);
  (* Many copies to a write, so that a large count is not as many calls. *)
  let length = String.length text in
  let per_block = if length = 0 then count else max 1 (min count (65536 / length)) in
  let block = String.concat "" (List.init (if length = 0 then 0 else per_block) (fun _ -> text)) in
  with_file path [O_WRONLY; O_APPEND] 0 (fun fd ->
    for _ = 1 to count / per_block do put path fd block done;
    put path fd (String.sub block 0 (count mod per_block * length)))

(* Over bytes that the file has: it keeps its length. *)
let patch given offset bytes =
  as_given given @@ fun path ->
  let stats = existing path in
  regular path stats;
  (* Written so that no offset overflows. *)
  if offset > Int64.sub stats.st_size (Int64.of_int (String.length bytes)) then refuse path EINVAL;
  with_file path [O_WRONLY] 0 (fun fd ->
    ignore (Unix.LargeFile.lseek fd offset SEEK_SET);
    put path fd bytes)

(* A name that leads to the path may be a link to a directory; the last name may not. Whatever
   name is in the way, the refusal names the path as it was given. *)
let mkdir given =
  let blocked () = refuse given ENOTDIR in
  let failed path : Unix.error -> 'a = function
    | ENOTDIR | ELOOP -> blocked ()
    | error -> refuse (if path = last given then given else path) error
  in
  let rec directory ~final path =
    match Unix.mkdir path 0o755 with
    | () -> ()
    | exception Unix.Unix_error (ENOENT, _, _) when Filename.dirname path <> path ->
        directory ~final:false (Filename.dirname path);
        (try Unix.mkdir path 0o755 with Unix.Unix_error (error, _, _) -> failed path error)
    | exception Unix.Unix_error (EEXIST, _, _) ->
        (match if final then Unix.LargeFile.lstat path else Unix.LargeFile.stat path with
         | { st_kind = S_DIR; _ } -> ()
         | _ -> blocked ()
         (* A link that leads nowhere. *)
         | exception Unix.Unix_error (ENOENT, _, _) -> blocked ()
         | exception Unix.Unix_error (error, _, _) -> failed path error)
    | exception Unix.Unix_error (error, _, _) -> failed path error
  in
  directory ~final:true (last given)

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

(* A tree copied into itself, or below itself, would not end. The links that lead to the
   destination are followed, not one at its last name. *)
let outside source destination =
  let source = on source (fun () -> Unix.realpath source) in
  let parent = on destination (fun () -> Unix.realpath (Filename.dirname destination)) in
  let resolved = Filename.concat parent (Filename.basename destination) in
  if resolved = source || String.starts_with ~prefix:(Filename.concat source "") resolved then
    refuse destination EINVAL

let copy source given =
  let destination = last given in
  let stats = existing source in
  if stats.st_kind = S_DIR then as_given given (outside source);
  as_given given absent;
  entry ~verb_overlays:false source destination stats

let overlay source given =
  let destination = last given in
  if (existing source).st_kind <> S_DIR then refuse source ENOTDIR;
  if (as_given given existing).st_kind <> S_DIR then refuse given ENOTDIR;
  outside source (Filename.concat destination "_");
  List.iter (below ~verb_overlays:true source destination) (entries source)

let rename source destination =
  as_given destination absent;
  on source (fun () -> Unix.rename source destination)

let remove given =
  as_given given @@ fun path ->
  (* These name a directory by what is in it or above it, not by its own name. *)
  if List.mem (Filename.basename path) ["."; ".."; "/"] then refuse path EINVAL;
  if (existing path).st_kind = S_DIR then remove_tree path
  else on path (fun () -> Unix.unlink path)

let link target path = on path (fun () -> Unix.symlink target path)
let fifo path = on path (fun () -> Unix.mkfifo path 0o644)

(* The call that changes a mode follows a link. *)
let mode permissions given =
  as_given given @@ fun path ->
  if (existing path).st_kind = S_LNK then refuse path ELOOP;
  on path (fun () -> Unix.chmod path permissions)

let resize given size =
  as_given given @@ fun path ->
  regular path (existing path);
  on path (fun () -> Unix.LargeFile.truncate path size)

let replace source given =
  as_given given (fun destination ->
    if (existing destination).st_kind <> S_REG then refuse destination EINVAL);
  on source (fun () -> Unix.rename source (last given))
