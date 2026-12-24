external monotonic_time : unit -> float = "hte_monotonic_time"
external signal_number : int -> int = "hte_signal_number"
external reset_signals : unit -> unit = "hte_reset_signals"
external die_with_parent : unit -> unit = "hte_die_with_parent"
external unshare_namespaces : unit -> unit = "hte_unshare_namespaces"
external pidfd_open : int -> Unix.file_descr = "hte_pidfd_open"
external pidfd_kill : Unix.file_descr -> unit = "hte_pidfd_kill"
external kill_all : unit -> unit = "hte_kill_all"
external close_from : int -> unit = "hte_close_from"
external duplicate_closing : Unix.file_descr -> int -> unit = "hte_duplicate_closing"
external set_data_limit : int -> unit = "hte_set_data_limit"
external flock_exclusive : Unix.file_descr -> unit = "hte_flock_exclusive"
external open_directory : string -> Unix.file_descr = "hte_open_directory"
external open_directory_at : Unix.file_descr -> string -> Unix.file_descr = "hte_open_directory_at"
external names : Unix.file_descr -> string list = "hte_names"
external identity : Unix.file_descr -> int * int = "hte_identity"
external mode_at : Unix.file_descr -> string -> int = "hte_mode_at"
external chmod_at : Unix.file_descr -> string -> int -> unit = "hte_chmod_at"
external make_directory_at : Unix.file_descr -> string -> int -> unit = "hte_make_directory_at"
external create_at : Unix.file_descr -> string -> int -> Unix.file_descr = "hte_create_at"
external open_regular_at : Unix.file_descr -> string -> Unix.file_descr = "hte_open_regular_at"
external pread : Unix.file_descr -> bytes -> int -> int -> int -> int = "hte_pread"
external unlink_at : Unix.file_descr -> string -> directory:bool -> unit = "hte_unlink_at"

(* Again from here and not from the stub: the program's own signal handlers run in between. *)
let rec lock_exclusive descriptor =
  try flock_exclusive descriptor
  with Unix.Unix_error (Unix.EINTR, _, _) -> lock_exclusive descriptor

let read_at descriptor ~offset ~length =
  let bytes = Bytes.create length in
  let rec fill filled =
    if filled = length then filled
    else
      match pread descriptor bytes filled (length - filled) (offset + filled) with
      | 0 -> filled
      | count -> fill (filled + count) in
  Bytes.sub_string bytes 0 (fill 0)
