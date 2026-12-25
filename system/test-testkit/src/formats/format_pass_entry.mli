(* A pass entry and the layout of the index of passes: test-engine/docs/reuse.md, "The index of
   passes". *)

type t = {
  key : string;  (* 64 hexadecimal digits *)
  files : (string * Format_binary.reference) list;  (* name and blob, sorted by name *)
}

(* The entry, or the message of the first check of "Pass entry" that fails. [digest] gives the
   32 bytes of the BLAKE3 digest of its argument, as for [Format_run_key.key]. *)
val read : digest:(string -> string) -> string -> (t, string) result

(* The length that the names of a pass give its entry. *)
val length : string list -> int

(* The bytes of PASSES/format. *)
val format : string

(* PASSES/entries/HH/KEY, for a key of 64 hexadecimal digits. *)
val entry_path : passes:string -> key:string -> string

(* What a path under PASSES, relative to it, is in the layout. *)
type place =
  | Format_file  (* format *)
  | Entries  (* entries *)
  | Shard of string  (* entries/HH *)
  | Entry of string  (* entries/HH/KEY: the key, whose first two digits are HH *)
  | Temporaries  (* tmp *)
  | Provisional of { key : string; number : int }  (* tmp/KEY.N *)
  | Stray  (* no place of the layout *)

val place : string -> place

(* The N of PARENT/NAME.init.N, the creation of the index NAME in progress. *)
val creation : name:string -> string -> int option
