(** Where paths lead, to compare the places that a command writes to with those that it must
    not write to. *)

(** The path with its symbolic links followed; none when it cannot be resolved. *)
val resolved : string -> string option

(** [inside parent path] tells whether [path] is [parent] or lies in it. Both are resolved. *)
val inside : string -> string -> bool
