exception Failed of string * string
exception Failed_as of string * string * string

external names : string -> string list = "hlab_testkit_names"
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

let entries path = List.sort String.compare (on path (fun () -> names path))

(* The stub's error names a path when it is that of a directory below the one that was given. *)
let remove_tree path =
  try remove (Filename.dirname path) (Filename.basename path)
  with Unix.Unix_error (error, _, below) -> refuse (if below = "" then path else below) error
