val read : string -> string
val lines : string -> string list
val write : string -> string -> unit
val until : (unit -> 'a option) -> 'a
val with_pidfd : int -> (Unix.file_descr -> 'a) -> 'a
val kill : Unix.file_descr -> unit
val interrupt : Unix.file_descr -> unit
val wait : int -> Unix.process_status
val status : Unix.process_status -> string
