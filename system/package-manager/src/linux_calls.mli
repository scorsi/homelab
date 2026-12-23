(** What the OCaml standard library does not give. A failure of the system is
    [Unix.Unix_error]. *)

(** Seconds on the monotonic clock. *)
val monotonic_time : unit -> float

(** [open_regular path] opens a regular file for reading. A symbolic link is not followed, and
    a file of another type is refused without blocking. *)
val open_regular : string -> Unix.file_descr

(** [rename_new source target] is [renameat2] with [RENAME_NOREPLACE]: when [target] exists, it
    fails with [EEXIST] and changes nothing. *)
val rename_new : string -> string -> unit

(** The system's number of a signal that [Unix] or [Sys] names. *)
val signal_number : int -> int

(** {1 Directories}

    Calls that name an entry by the directory that holds it, an open descriptor, and by its name
    there: they reach an entry whatever the length of its path, and whatever that path names
    since the directory was opened. {!Directory} is their only user. *)

(** [open_directory path] opens a directory to read it, not through a symbolic link. *)
val open_directory : string -> Unix.file_descr

(** As {!open_directory}, for the entry [name] of a directory ([openat]). *)
val open_directory_at : Unix.file_descr -> string -> Unix.file_descr

(** Every name of a directory but [.] and [..], in no order, from its start whatever was read
    before ([getdents64]). An error while reading is raised, never taken for the end. *)
val names : Unix.file_descr -> string list

(** What is at an entry, a symbolic link being looked at itself ([fstatat]): the mode, with the
    type of the file. *)
val mode_at : Unix.file_descr -> string -> int

(** [chmod_at directory name mode] ([fchmodat]). It follows a symbolic link. *)
val chmod_at : Unix.file_descr -> string -> int -> unit

(** [unlink_at directory name ~directory:is_directory] removes an entry, an empty directory when
    [is_directory], anything else otherwise ([unlinkat]). *)
val unlink_at : Unix.file_descr -> string -> directory:bool -> unit

(** [move_new source name target name'] is [renameat2] with [RENAME_NOREPLACE], as
    {!rename_new}. *)
val move_new : Unix.file_descr -> string -> Unix.file_descr -> string -> unit

(** The same without the flag: every filesystem has it, and it may replace what is there. *)
val move : Unix.file_descr -> string -> Unix.file_descr -> string -> unit
