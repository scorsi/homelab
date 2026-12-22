(** Analyzer and evaluator (SEXP-LANG-ADR-0001).

    One top-level form at a time is analyzed, then evaluated. The special
    forms, their refusals and the exact message of each are fixed by the
    language reference of the project. This interface serves one unnamed
    namespace; modules and native interfaces come with the host interface. *)

(** An analysis error: where, and the documented message. Nothing of the form
    was evaluated. *)
type refusal = { location : Sexp_value.location; message : string }

exception Refused of refusal

(** An ordinary error that no [try] caught. Natives raise it too, to signal
    an ordinary error to language code. *)
exception Raised of Sexp_value.error

(** An evaluation: its budget and the definitions made so far. It is used by
    one thread, and for one evaluation. *)
type t

val create : Sexp_budget.t -> t
val budget : t -> Sexp_budget.t

(** [error ~category ?data ?cause message] builds an error value for a native
    to raise. [category] is the keyword name without colon, with an optional
    namespace before a [/] (["type"], ["build/missing"]). The location and
    trace are filled in by the evaluator where the native was called. *)
val error :
  category:string -> ?data:Sexp_value.map -> ?cause:Sexp_value.error -> string -> Sexp_value.error

(** [native ~name f] is a function value implemented by [f], which receives
    the evaluation and the evaluated arguments. [f] may raise {!Raised}, and
    must let {!Sexp_budget.Exhausted} and {!Sexp_budget.Cancelled} through. *)
val native : name:string -> (t -> Sexp_value.t list -> Sexp_value.t) -> Sexp_value.t

(** [refer e name value] makes [name] resolve to [value] in the namespace, as
    a name it refers: language code cannot define it again.
    Raises [Invalid_argument] if [name] is already referred or defined, or is
    not a valid symbol name without namespace. *)
val refer : t -> string -> Sexp_value.t -> unit

(** [apply e f args] calls a function value, as a call in language code does.
    Raises {!Raised} with a [not-callable] error for anything else. A native
    uses it to call back into language code. *)
val apply : t -> Sexp_value.t -> Sexp_value.t list -> Sexp_value.t

(** Analyze and evaluate one top-level form, as returned by the reader's code
    profile. Raises {!Refused}, {!Raised}, {!Sexp_budget.Exhausted} or
    {!Sexp_budget.Cancelled}; after any of them the evaluation has failed and
    must not be continued. *)
val eval : t -> Sexp_value.location * Sexp_value.t -> Sexp_value.t

(** A definition of the namespace: its name, its metadata and its value,
    which is absent while the name is only declared. *)
type definition = {
  name : string;
  metadata : Sexp_value.map option;
  value : Sexp_value.t option;
  defined_at : Sexp_value.location;
}

(** The definitions made by language code, in definition order. *)
val definitions : t -> definition list

val definition : t -> string -> definition option

(** How an evaluation ended. *)
type outcome =
  | Value of Sexp_value.t  (** the value of the last top-level form; nil for none *)
  | Error of Sexp_value.error
  | Cancelled
  | Limit of Sexp_budget.kind
  | Reader_refusal of Sexp_reader.error
  | Analysis_refusal of refusal

(** [run e ~source bytes] reads [bytes] with the code profile and evaluates
    each top-level form in turn, stopping at the first failure. It raises
    nothing of the exceptions above. *)
val run : t -> source:string -> string -> outcome
