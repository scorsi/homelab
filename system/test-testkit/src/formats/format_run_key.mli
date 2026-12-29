(* The key of a run: test-engine/docs/reuse.md, "The key of a run". *)

type input =
  | File of { path : string; executable : bool; reference : Format_binary.reference }
  | Root of { path : string; packages : Format_binary.reference list }
  | Given of { path : string; reference : Format_binary.reference }

type t = {
  program : string;
  arguments : string list;
  environment : (string * string) list;  (* in the order of the run *)
  deadline_ms : int;
  memory_bytes : int;
  states_class : bool;
  result_files : string list;  (* sorted *)
  inputs : input list;  (* sorted by path *)
}

(* The run, or the message of the first check of "Reading a run" that fails. *)
val read : string -> (t, string) result

(* The bytes of a run. Raises [Invalid_argument] for a run that [read] would refuse, or whose
   digest is not 32 bytes. *)
val write : t -> string

(* The 64 hexadecimal digits of the key of the run of [bytes]. [digest] gives the 32 bytes of
   the BLAKE3 digest of its argument: the store's test tool has them. *)
val key : digest:(string -> string) -> string -> string
