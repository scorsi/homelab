(** Modules (SEXP-LANG-ADR-0002): the [ns] form and the import graph of a
    load. Internal to the evaluator, which re-exports the resolver's types.

    Nothing here evaluates anything: the form is checked as it was read, and
    the graph is resolved from the first form of each source. The texts of the
    refusals are fixed by the language reference of the project. *)

(** What a resolver returns for a namespace name. *)
type found = { source : string; bytes : string; exports : Sexp_value.map }

(** One side of a require. *)
type info = { name : string; attributes : Sexp_value.map; exports : Sexp_value.map }

type resolver = {
  find : string -> (found, string) result;
  visible : requirer:info -> required:info -> (unit, string) result;
}

val kernel : string
val core : string

(** A spec of a [:require] clause: the namespace, where the spec is, the
    alias, and the referred names in order, each with the place of its
    symbol. *)
type spec = {
  required : string;
  at : Sexp_value.location;
  alias : string option;
  referred : (string * Sexp_value.location) list;
}

(** A checked [ns] form. [at] is the [ns] list; [attributes] has the docstring
    under [:doc]; [implicit_core] is false when the module states
    [{:sexp-lang/core false}]. *)
type declaration = {
  name : string;
  at : Sexp_value.location;
  attributes : Sexp_value.map;
  implicit_core : bool;
  specs : spec list;
}

(** A refusal found before anything is evaluated. [location] is the offending
    form, absent for the host's own request. *)
type refusal = { location : Sexp_value.location option; message : string }

exception Refused of refusal

(** Whether the form is a list headed by the symbol [ns]. *)
val is_ns : Sexp_value.t -> bool

(** [declaration budget at form] checks the [ns] form [form], read at [at].
    Raises {!Refused}. *)
val declaration : Sexp_budget.t -> Sexp_value.location -> Sexp_value.t -> declaration

(** A module of a load, read up to its [ns] form: [rest] gives the forms that
    follow it. *)
type pending = { declared : declaration; found : found; rest : Sexp_reader.t }

(** What an evaluation already has under a name: its root namespace, a native
    namespace of the host, or a module that was evaluated. *)
type known = Root | Native | Loaded of info * bool  (** its [implicit_core] *)

(** [plan budget resolver ~known ~read name] resolves the import graph of a
    load of [name]: each module that is not known yet is found, its first form
    is read and checked, and its requires are resolved in turn, depth-first,
    [sexp-lang.core] before the specs when the module implies it. [read] is
    called with each source, as soon as the resolver finds it. The result has
    the modules to evaluate, each after everything it needs; it is empty when
    [name] is already loaded.

    Raises {!Refused}; {!Sexp_reader.Error} for a first form that cannot be
    read; and what the budget raises. One nesting level is counted for each
    module on the path of requires being followed. *)
val plan :
  Sexp_budget.t ->
  resolver ->
  known:(string -> known option) ->
  read:(found -> unit) ->
  string ->
  pending list
