external monotonic_time : unit -> float = "hte_monotonic_time"
external signal_number : int -> int = "hte_signal_number"
external reset_signals : ignore_pipe:bool -> unit = "hte_reset_signals"

(* The bytes of the mask, as the system takes them. *)
type signal_mask = string

external block_signals : unit -> signal_mask = "hte_block_signals"
external restore_signals : signal_mask -> unit = "hte_restore_signals"
external run_noted_handlers : unit -> unit = "hte_run_noted_handlers"
external die_with_parent : unit -> unit = "hte_die_with_parent"
external leave_process_group : unit -> unit = "hte_leave_process_group"
external unshare_namespaces : unit -> unit = "hte_unshare_namespaces"
external pidfd_open : int -> Unix.file_descr = "hte_pidfd_open"
external kill_all : unit -> unit = "hte_kill_all"
external close_from : int -> unit = "hte_close_from"
external duplicate_closing : Unix.file_descr -> int -> unit = "hte_duplicate_closing"
external set_data_limit : int -> unit = "hte_set_data_limit"
(* The address of the copy, which is out of the heap. *)
type execution = nativeint

external prepare_execution : string -> string array -> string array -> execution
  = "hte_prepare_execution"
external execute : execution -> unit = "hte_execute"
external flock_exclusive : Unix.file_descr -> unit = "hte_flock_exclusive"
external open_directory : string -> Unix.file_descr = "hte_open_directory"
external open_directory_at : Unix.file_descr -> string -> Unix.file_descr = "hte_open_directory_at"
external open_directory_path_at : Unix.file_descr -> string -> Unix.file_descr
  = "hte_open_directory_path_at"
external open_beneath : Unix.file_descr -> string -> read:bool -> Unix.file_descr
  = "hte_open_beneath"
external open_entry_at : Unix.file_descr -> string -> directory:bool -> Unix.file_descr
  = "hte_open_entry_at"
external open_no_follow : string -> Unix.file_descr = "hte_open_no_follow"
external rename_at : Unix.file_descr -> string -> Unix.file_descr -> string -> unit
  = "hte_rename_at"
external names : Unix.file_descr -> string list = "hte_names"
external identity : Unix.file_descr -> int * int = "hte_identity"
external identity_at : Unix.file_descr -> string -> int * int = "hte_identity_at"
external look_at : Unix.file_descr -> string -> int * int * int = "hte_look_at"
external mode_at : Unix.file_descr -> string -> int = "hte_mode_at"
external chmod_at : Unix.file_descr -> string -> int -> unit = "hte_chmod_at"
external make_directory_at : Unix.file_descr -> string -> int -> unit = "hte_make_directory_at"
external create_at : Unix.file_descr -> string -> int -> Unix.file_descr = "hte_create_at"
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
