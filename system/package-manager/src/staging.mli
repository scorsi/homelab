(** Private directories in which a command writes what is not finished yet. A failure of the
    system is [Unix.Unix_error], whose argument is the path. *)

(** [create parent ~prefix] creates a directory with mode [0700], whatever the umask, and gives
    its path: [parent] and [prefix] followed by a dot and six characters, a name that did not
    exist. *)
val create : string -> prefix:string -> string

(** The names of a directory, in bytewise order. *)
val children : string -> string list

(** Removes a directory and everything in it. A directory that may not be written is made
    writable first, and no symbolic link is followed. Paths longer than the system accepts are
    removed too, when the directory's own is not close to that length. *)
val remove : string -> unit
