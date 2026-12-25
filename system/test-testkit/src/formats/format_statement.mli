(* The result statement: test-engine/docs/formats.md, "Result statement". *)

(* The class that a test program, or the runner, states. *)
type class_ = Pass | Failure | Infrastructure_error | Timeout

(* The class of a word of the formats: "pass", "failure", "infrastructure-error", "timeout". *)
val class_of_word : string -> class_ option

val class_word : class_ -> string

type t = { class_ : class_; reason : string option }

(* The statement, or the message of the first check of "Reading a statement" that fails. *)
val read : string -> (t, string) result
