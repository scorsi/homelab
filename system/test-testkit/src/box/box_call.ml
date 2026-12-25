exception Failed of string * string

external names : string -> string list = "hlab_testkit_entries"
external remove : string -> string -> unit = "hlab_testkit_remove"

let refuse path error = raise (Failed (path, Unix.error_message error))
let on path f = try f () with Unix.Unix_error (error, _, _) -> refuse path error

let rec last path =
  let length = String.length path in
  if length > 1 && path.[length - 1] = '/' then last (String.sub path 0 (length - 1)) else path

let lstat path =
  match Unix.LargeFile.lstat path with
  | stats -> Some stats
  | exception Unix.Unix_error ((ENOENT | ENOTDIR), _, _) -> None
  | exception Unix.Unix_error (error, _, _) -> refuse path error

(* The stubs raise [Sys_error] with "CALL: MESSAGE", or "CALL PATH: MESSAGE" when the call was on
   a directory below the one that was given. *)
let stub path f =
  try f () with Sys_error text ->
    let colon = String.rindex text ':' in
    let call = String.sub text 0 colon in
    let message = String.sub text (colon + 2) (String.length text - colon - 2) in
    let named prefix =
      let length = String.length prefix in
      if String.starts_with ~prefix call then
        Some (String.sub call length (String.length call - length))
      else None
    in
    let below = List.find_map named ["openat2 "; "fchmodat "; "fstat "; "fchmod "] in
    raise (Failed (Option.value ~default:path below, message))

let entries path = List.sort String.compare (stub path (fun () -> names path))

let remove_tree path =
  stub path (fun () -> remove (Filename.dirname path) (Filename.basename path))
