type t

(** Hash canonical action bytes with the action-key domain prefix. *)
val of_canonical : blake3:(string -> Blake3_digest.t) -> string -> t
val wire_size : int
val wire : t -> string
val hex : t -> string
