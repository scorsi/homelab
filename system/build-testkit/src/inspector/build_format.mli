type reader

val lines : (reader -> Buffer.t -> unit) -> string -> unit
(** Read the file, print buffered lines only on acceptance, and report a refusal as
    [Files.Failed]. *)

val refuse : string -> 'a
val position : reader -> int
val u8 : reader -> int
val u32 : reader -> int
val text : reader -> string
val header : reader -> string -> string -> unit
val subreader : reader -> reader
(** Read a u32 length and bound a new reader to that many bytes. *)

val finish : reader -> string -> unit
val executable : reader -> int
val blob : reader -> string
val quoted : string -> string

val count : reader -> Buffer.t -> string -> int
(** Read a count and print it on a line with the given label. *)

val increasing : string -> 'a -> unit
(** Create a check for strictly increasing keys, with the given refusal reason. *)

val rule_and_fields : reader -> Buffer.t -> string -> unit
