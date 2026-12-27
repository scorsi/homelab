exception Failed of string * string
exception Failed_as of string * string * string

external names : string -> string list = "hlab_testkit_names"
external remove : string -> string -> unit = "hlab_testkit_remove"
external exchange : string -> string -> unit = "hlab_box_exchange"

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
  let parent = Filename.dirname path and name = Filename.basename path in
  try remove parent name
  with Unix.Unix_error (error, _, below) ->
    (* The stub builds its path from the parent and the name: the diagnostic has the path as it
       was given, with the names below it added. *)
    let top = String.length (Filename.concat parent name) in
    let added = if below = "" then "" else String.sub below top (String.length below - top) in
    refuse (path ^ added) error
