type store
exception Error of int * string

(** The handle is valid only during the callback. *)
val with_store : string -> (store -> 'a) -> 'a
val call : (unit -> 'a) -> 'a

val blake3 : string -> Blake3_digest.t
val hash_file : string -> Cas_ref.blob
val put_file : store -> string -> Cas_ref.blob
val contains : store -> Cas_ref.blob -> bool
val materialize : store -> Cas_ref.blob -> string -> bool -> unit
