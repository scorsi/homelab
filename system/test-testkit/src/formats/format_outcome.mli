(* The outcome record: test-engine/docs/formats.md, "Outcome record". *)

type t =
  | Exited of int  (* 0 to 255 *)
  | Signaled of int  (* 1 to 64 *)
  | Deadline
  | Not_started of string
  | Failed of string

(* [None] for bytes that are not exactly a record: they are no outcome. *)
val read : string -> t option
