(** References to objects of the content-addressed store.

    The wire form is the 42-byte layout of the store's C ABI:
    [kind:u8 | size:u64 LE | algorithm:u8 | digest:32], where the kind tag is 1 for a blob, 2
    for a tree and 3 for a node, and the algorithm tag is 1 for BLAKE3-256. The text form is
    [KIND,SIZE,b3:HEX], where [KIND] is [blob], [tree] or [node]. A value of one of the three
    types below always has the kind that its type names. *)

type blob
type tree
type node

val wire_size : int

(** {1 Blob references} *)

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

(** {1 References of any kind}

    Trees and nodes have no functions of their own: wrap one in {!t} to convert or compare it,
    and match on the result of {!any_of_wire} or {!any_of_text} to obtain one. *)

type t = Blob of blob | Tree of tree | Node of node

(** Validate the length, the kind tag and the BLAKE3 algorithm tag. The constructor is the one
    of the kind tag. None for another length, kind tag or algorithm tag. *)
val any_of_wire : string -> t option

(** The 42 bytes. [any_wire (Blob b) = wire b], and [any_of_wire (any_wire r)] is [Some r]. *)
val any_wire : t -> string

(** Parse [KIND,SIZE,b3:HEX]. [KIND] is [blob], [tree] or [node]; the rest follows the rules of
    {!of_text}, which this function agrees with on every text that starts with [blob,]. *)
val any_of_text : string -> t option

(** [KIND,SIZE,b3:HEX], with the size in decimal without leading zeros and the digest as 64
    lowercase hexadecimal digits: the form that the store writes in its messages.
    [any_text (Blob b) = text b], and [any_of_text (any_text r)] is [Some r]. *)
val any_text : t -> string

(** Two references are equal when their wire forms are: same kind, size and digest. *)
val any_equal : t -> t -> bool

(** The order of the wire forms as byte strings, as [String.compare] gives it. It is zero exactly
    when {!any_equal} holds, and agrees with {!compare} on two blobs. *)
val any_compare : t -> t -> int
