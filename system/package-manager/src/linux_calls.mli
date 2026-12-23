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
