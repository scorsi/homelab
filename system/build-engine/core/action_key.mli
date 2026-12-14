type t

(** Hash the canonical v1 action with its domain prefix. *)
val of_canonical : blake3:(string -> Blake3_digest.t) -> string -> t
val wire_size : int
val wire : t -> string
val hex : t -> string
