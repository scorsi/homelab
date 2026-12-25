(* What the readers of the text formats share: the conventions of the formats of
   test-engine (docs/formats.md, "Conventions") and the names of its test files. *)

(* The largest integer of the product, 2^62 - 1. *)
val largest : int

(* A decimal number as the documents write it, of any count of digits: "0", or a digit from 1
   to 9 followed by digits. *)
val is_decimal : string -> bool

(* [is_decimal], and at most [largest]. *)
val number : string -> int option

(* The text before the first [c] and the text after it. *)
val cut : char -> string -> (string * string) option

(* The bytes before the first LF and the bytes after it; [None] without any LF. *)
val line : string -> (string * string) option

(* The lines of bytes that are empty or end with LF, without their LF; [None] otherwise. *)
val lines : string -> string list option

(* A lowercase letter, then lowercase letters, digits and "-": 1 to 64 bytes. *)
val is_name : string -> bool

(* PROJECT:SCENARIO, two names. *)
val is_label : string -> bool

(* Two lowercase hexadecimal digits for each byte. *)
val hex : string -> string

(* The bytes of an even count of lowercase hexadecimal digits. *)
val of_hex : string -> string option
