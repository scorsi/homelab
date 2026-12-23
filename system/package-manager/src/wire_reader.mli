(** Reading of the binary layouts that the package manager decodes: its own nodes
    ([docs/formats.md]) and the engine's artifact report. Both have the same integers, texts and
    lists; their messages differ. *)

(** The message of the first fault. {!decode} turns it into a result. *)
exception Refused of string

val refuse : ('a, unit, string, 'b) format4 -> 'a

(** [require test message] refuses with [message] unless [test] holds. *)
val require : bool -> string -> unit

type t

(** [start data ~pos ~truncated ~invalid_text] reads [data] from [pos]. The two messages are
    those of a fault of {!u8}, {!bytes}, {!str} and {!list}, until {!messages} changes them. *)
val start : string -> pos:int -> truncated:string -> invalid_text:string -> t

val messages : t -> truncated:string -> invalid_text:string -> unit

val u8 : t -> int

(** That many bytes. *)
val bytes : t -> int -> string

(** [length:u32 | bytes], valid UTF-8. The length is checked before the bytes are read. *)
val str : t -> string

(** [count:u32 | items], read in order. Every item has a byte at least: a count greater than the
    number of bytes that remain is a truncation, found before any item is read. *)
val list : t -> (t -> 'a) -> 'a list

(** Refuses with [trailing bytes] when bytes remain. *)
val finish : t -> unit

(** [ascending compare message] is a function to call on each item of a list in turn: it refuses
    with [message] an item that does not follow the one before it. *)
val ascending : ('a -> 'a -> int) -> string -> 'a -> unit

(** The value that the function reads, or the message of its refusal. *)
val decode : (string -> 'a) -> string -> ('a, string) result
