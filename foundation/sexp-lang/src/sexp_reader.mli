(** The reader (SEXP-LANG-ADR-0001): one hand-written reader with two profiles.

    The code profile reads forms: values in which every symbol and collection
    carries its location and metadata, and every map or set literal keeps its
    forms in source order. The data profile accepts literal values only and
    refuses every code notation; its symbols and collections carry their
    location, no metadata and no literal forms. The reader evaluates, expands
    and resolves nothing.

    The notations, their refusals and the exact message of each are fixed by
    the language reference of the project. *)

type profile = Code | Data

(** A refusal: where, and the documented message. *)
type error = { location : Sexp_value.location; message : string }

exception Error of error

type t

(** [start budget profile ~source bytes] checks that [bytes] is valid UTF-8,
    which raises {!Error} at the first invalid byte, and returns a reader
    positioned before the first form. [source] names the bytes in locations.
    The budget bounds the time, memory and nesting depth of every later call;
    exhausting it raises {!Sexp_budget.Exhausted}, never {!Error}. One nesting
    level is counted per collection and per prefix. *)
val start : Sexp_budget.t -> profile -> source:string -> string -> t

(** The next top-level form with its location, or [None] at the end of the
    input, and [None] again when called after the end. Raises {!Error} on a
    refusal; the reader must not be used after. In the data profile it may
    refuse as soon as it is called: only {!all} validates a whole input. *)
val next : t -> (Sexp_value.location * Sexp_value.t) option

(** Every top-level form, in order. The whole input is validated: an invalid
    last form refuses it all. Hosts read data files with this function. *)
val all :
  Sexp_budget.t -> profile -> source:string -> string -> (Sexp_value.location * Sexp_value.t) list
