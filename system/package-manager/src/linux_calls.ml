external monotonic_time : unit -> float = "hp_monotonic_time"
external open_regular : string -> Unix.file_descr = "hp_open_regular"
external rename_new : string -> string -> unit = "hp_rename_new"
external signal_number : int -> int = "hp_signal_number"
