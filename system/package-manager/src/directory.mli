(** An open directory and what it holds. An entry is named in its directory and not by a path,
    whose length the system bounds. A failure of the system is [Unix.Unix_error], whose argument
    is the path of the directory or of the entry, for a diagnostic only. *)

type t

(** Opens the directory at a path, which is not followed when it is a symbolic link. *)
val open_path : string -> t

(** Closing cannot lose anything: a failure is ignored. *)
val close : t -> unit

val path : t -> string

(** Runs the function on the directory [name] of a directory, open meanwhile. *)
val inside : t -> string -> (t -> 'a) -> 'a

(** Every name, in bytewise order. An error of the system before the end is raised. *)
val names : t -> string list

type entry = File of { executable : bool } | Subdirectory | Other

(** What is at a name; none when nothing is. A symbolic link is [Other]. [executable] is the
    execute bit of the owner. *)
val entry : t -> string -> entry option

(** Sets the permission bits of a regular file or of a directory that the directory holds. *)
val set_mode_of : t -> string -> int -> unit

(** Sets those of the directory itself. *)
val set_mode : t -> int -> unit

(** [move_new source name target] moves an entry to the same name of [target], and gives [false],
    having changed nothing, when [target] has an entry of that name. *)
val move_new : t -> string -> t -> bool

(** Removes all that the directory holds, whatever its depth and the permissions of its
    directories. It opens one directory at a time beside this one. *)
val empty : t -> unit

(** Whether what is at the path, itself and not what a link leads to, is this directory. *)
val is_at_its_path : t -> bool
