(* What the verbs share: how a failed call names what it worked on, and the calls of the
   project's stubs that OCaml's library lacks. *)

(* A call failed on a path: the path, and the system's message. *)
exception Failed of string * string

(* Fail on the path with the message of the error. *)
val refuse : string -> Unix.error -> 'a

(* [on path f] is [f ()]; a [Unix_error] that it raises becomes [Failed] on [path]. *)
val on : string -> (unit -> 'a) -> 'a

(* The path without the "/" that end it, so that a link is not followed at the last name. *)
val last : string -> string

(* What has the name, a link not followed; [None] when nothing has it. *)
val lstat : string -> Unix.LargeFile.stats option

(* The names in a directory, without "." and "..", read to the end by getdents64, in bytewise
   order. *)
val entries : string -> string list

(* Remove the directory and what it holds. No link is followed and no mount is crossed. *)
val remove_tree : string -> unit

(* Atomically exchange the two directory entries. A failed call raises [Unix.Unix_error]. *)
val exchange : string -> string -> unit

(* The same, for a diagnostic that names another verb than the one that was given, as [start]
   within [run]: the verb, the path, the message. *)
exception Failed_as of string * string * string
