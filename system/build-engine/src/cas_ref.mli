type blob

val wire_size : int

(** Validate the length, blob kind and BLAKE3 algorithm tag. *)
val blob_of_wire : string -> blob option
val wire : blob -> string
val size : blob -> int64
(** Unsigned byte length as a 64-bit bit pattern. *)

(** Parse [blob,SIZE,b3:HEX], with a decimal u64 size and lowercase hex digest. *)
val of_text : string -> blob option
val text : blob -> string

(** The reference of a blob of [size] bytes, as an unsigned 64-bit bit pattern, whose raw
    BLAKE3-256 digest is the 32 bytes [digest]; none for another length. *)
val of_blake3 : size:int64 -> string -> blob option

val equal : blob -> blob -> bool
val compare : blob -> blob -> int
