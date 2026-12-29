(* The byte layouts of test-engine/docs/reuse.md, "Conventions": the fields of a run key and
   of a pass entry, read one by one. *)

type kind = Blob | Tree | Node

(* A store reference. The algorithm is BLAKE3, the only one there is. *)
type reference = {
  kind : kind;
  size : int;
  digest : string;  (* 32 bytes *)
}

(* "blob,SIZE,b3:HEX" *)
val reference_text : reference -> string

(* The 42 bytes of a reference as it is read, not yet judged. *)
type raw_reference = { kind_tag : int; wide_size : int64; algorithm : int; raw_digest : string }

(* A decoder stops at its first failing check by raising this with the message. *)
exception Refused of string

val refuse : string -> 'a

type cursor

val cursor : string -> cursor

(* The bytes read so far. *)
val position : cursor -> int

val remaining : cursor -> int

(* Each reads one field, and refuses with "truncated" when the field lacks bytes. *)
val bytes : cursor -> int -> string
val u8 : cursor -> int
val u64 : cursor -> int64
val bstr : cursor -> string
val raw_reference : cursor -> raw_reference

(* A count, refused with "truncated" when it is larger than the bytes that remain. *)
val count : cursor -> int

val list : cursor -> (cursor -> 'a) -> 'a list

val run_version : int
val pass_entry_version : int

(* The header "HTST", kind, version; [wrong] for other bytes or another kind, [unknown]
   before the version for another version. *)
val header : cursor -> kind:int -> version:int -> wrong:string -> unknown:string -> unit

(* A number of a u64, or "number too large" above the largest. *)
val number : int64 -> int option

(* A reference of kind [kind]: its size first, "number too large" or what [large] says, then
   its kind and algorithm, "invalid reference". *)
val reference : kind -> large:string -> invalid:string -> raw_reference -> reference

(* The writers, for a run key. *)
val add_u8 : Buffer.t -> int -> unit
val add_u64 : Buffer.t -> int -> unit
val add_bstr : Buffer.t -> string -> unit
val add_list : Buffer.t -> (Buffer.t -> 'a -> unit) -> 'a list -> unit
val add_header : Buffer.t -> kind:int -> version:int -> unit
val add_reference : Buffer.t -> reference -> unit
