(** A raw BLAKE3-256 digest, not a CAS reference or an action key. *)
type t

val wire_size : int
val of_wire : string -> t option
val wire : t -> string
