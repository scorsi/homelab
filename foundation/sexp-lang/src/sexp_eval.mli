(** Analyzer and evaluator (SEXP-LANG-ADR-0001).

    One top-level form at a time is analyzed, then evaluated. The special
    forms, their refusals and the exact message of each are fixed by the
    language reference of the project.

    An evaluation has a root namespace, made by the host, and the modules it
    loads through the host's resolver (SEXP-LANG-ADR-0002). *)

(** An analysis error: where, and the documented message. Nothing of the form
    was evaluated. *)
type refusal = {
  location : Sexp_value.location;
  message : string;
  expansions : Sexp_value.frame list;
      (** the macro expansions the refused form comes from, innermost first *)
}

exception Refused of refusal

(** An ordinary error that no [try] caught. Natives raise it too, to signal
    an ordinary error to language code. *)
exception Raised of Sexp_value.error

(** An evaluation: its budget, its namespaces and their definitions. It is
    used by one thread, and for one evaluation. *)
type t

(** What a resolver returns for a namespace name: [source] names the bytes in
    locations, and [exports] is the host's own metadata about the module. *)
type found = { source : string; bytes : string; exports : Sexp_value.map }

(** One side of a require: the name of the module, the attribute map of its
    [ns] form (its docstring under [:doc]) and its exports. *)
type module_info = { name : string; attributes : Sexp_value.map; exports : Sexp_value.map }

(** How a host maps namespace names to sources and decides who may require
    what. [find] returns the reason when there is no such module. [visible]
    is asked once for every require written in a module, after both [ns]
    forms are read and before anything is evaluated; it returns the reason
    when the require is not allowed. The core gives visibility no meaning. *)
type resolver = {
  find : string -> (found, string) result;
  visible : requirer:module_info -> required:module_info -> (unit, string) result;
}

(** An argument count a native accepts. *)
type arity = Exactly of int | At_least of int

(** A native of an interface: its name, the counts it accepts, which the
    evaluator checks before calling it, and its implementation. *)
type native_definition = {
  name : string;
  arities : arity list;
  call : t -> Sexp_value.t list -> Sexp_value.t;
}

(** A native namespace of the host. The kernel is the one named
    [sexp-lang.kernel]. *)
type interface = { namespace : string; natives : native_definition list }

type host = { resolver : resolver; interfaces : interface list }

(** [native_name budget name] tells whether a native of an interface may bear [name]: a symbol
    name without namespace that is no special form name and does not end in [#]. [nil], [true]
    and [false] are no symbol names. The name is read under [budget]. A host whose natives are
    named by others checks their names with it before it creates an evaluation. *)
val native_name : Sexp_budget.t -> string -> bool

(** [create budget ~namespace host] starts an evaluation whose root namespace
    is [namespace]. The root namespace has no [ns] form and no implicit name:
    it uses what the host refers into it and the loaded namespaces under
    their full names. Raises [Invalid_argument] if [namespace] is not a valid
    namespace name (a symbol name without [/] or [#]), if an interface has
    an invalid or repeated namespace or native name or an empty or invalid
    arity list, or if [namespace] is the name of an interface. *)
val create : Sexp_budget.t -> namespace:string -> host -> t

(** The root namespace. *)
val namespace : t -> string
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

(** [refer e ~namespace name value] makes [name] resolve to [value] in the
    evaluation's namespace, as a name it refers from [namespace], its home:
    language code cannot define it again, and [namespace/name] resolves to it
    too.
    Raises [Invalid_argument] if [name] is already referred or defined, or is
    not a valid symbol name without namespace, or if [namespace] is not a valid
    namespace name or is the evaluation's own. *)
val refer : t -> namespace:string -> string -> Sexp_value.t -> unit

(** [gensym e base] is a new generated symbol of the namespace being evaluated
    (the root namespace outside any load):
    [NAMESPACE/BASE#N], N being the next value of the namespace's counter.
    Raises [Invalid_argument] if [base] is not a valid symbol name without
    [/] or [#]. *)
val gensym : t -> string -> Sexp_value.t

(** [apply e f args] calls a function value, as a call in language code does.
    Raises {!Raised} with a [not-callable] error for anything else. A native
    uses it to call back into language code. *)
val apply : t -> Sexp_value.t -> Sexp_value.t list -> Sexp_value.t

(** Analyze and evaluate one top-level form, as returned by the reader's code
    profile. Raises {!Refused}, {!Raised}, {!Sexp_budget.Exhausted} or
    {!Sexp_budget.Cancelled}; after any of them the evaluation has failed and
    must not be continued. *)
val eval : t -> Sexp_value.location * Sexp_value.t -> Sexp_value.t

(** As {!eval}, and also returns the expansion that was evaluated: the form
    with every macro call replaced, at any depth, by its final expansion.
    The result is [(expansion, value)]. *)
val eval_expanded : t -> Sexp_value.location * Sexp_value.t -> Sexp_value.t * Sexp_value.t

(** [macroexpand_1 e form]: when [form] is a list whose head resolves, in the
    namespace being evaluated and ignoring locals, to a macro, its expansion,
    once; otherwise [form] itself. Raises as a macro call does during
    analysis. *)
val macroexpand_1 : t -> Sexp_value.t -> Sexp_value.t

(** A definition of a namespace: its name, its metadata, its value, which is
    absent while the name is only declared, and whether it is a macro and
    private to its namespace. *)
type definition = {
  name : string;
  metadata : Sexp_value.map option;
  value : Sexp_value.t option;
  defined_at : Sexp_value.location;
  macro : bool;
  private_ : bool;
}

(** The namespaces that language code defined: the root namespace, then the
    loaded modules in the order their evaluation started. *)
val namespaces : t -> string list

(** The definitions made by language code in a namespace, in definition
    order. Raises [Invalid_argument] if it is not one of {!namespaces}. *)
val definitions : t -> namespace:string -> definition list

val definition : t -> namespace:string -> string -> definition option

(** Every source the evaluation read through the resolver, in the order of
    their first reading, those of a refused load included. *)
val sources : t -> found list

(** A refusal while resolving the modules of a load, before anything of it
    is evaluated. [location] is the offending form, absent for the host's own
    request. *)
type load_refusal = { location : Sexp_value.location option; message : string }

(** How an evaluation ended. *)
type outcome =
  | Value of Sexp_value.t  (** the value of the last top-level form; nil for none *)
  | Error of Sexp_value.error
  | Cancelled
  | Limit of Sexp_budget.kind
  | Reader_refusal of Sexp_reader.error
  | Analysis_refusal of refusal
  | Load_refusal of load_refusal

(** [run e ~source bytes] reads [bytes] with the code profile and evaluates
    each top-level form in turn, stopping at the first failure. It raises
    nothing of the exceptions above. *)
val run : t -> source:string -> string -> outcome

(** [load e name] loads the module [name] and those it requires, each once:
    the whole import graph is resolved and checked first, then each module is
    evaluated after those it requires. The value of a successful load is nil.
    Loading a module that is already loaded does nothing. It raises nothing of
    the exceptions above; after a failure the evaluation must not be
    continued. *)
val load : t -> string -> outcome

(** Capabilities (SEXP-LANG-ADR-0002): values that only a host creates and
    that it may revoke at any time. A capability prints as
    [#<capability NAME>], equals only itself and is not orderable. No
    definition and no expansion may hold one. *)
module Capability : sig
  type evaluation := t
  type t

  (** What the host attaches to its capabilities. *)
  type resource = ..

  val create : name:string -> resource -> t
  val value : t -> Sexp_value.t
  val revoke : t -> unit
  val revoked : t -> bool

  (** [check e v] is the resource of the capability [v], for a native that
      was given it. Raises {!Raised} with a [capability] error
      [capability NAME is revoked] once it is revoked, and with a [type] error
      [expected a capability, not a TYPE] when [v] is not one. *)
  val check : evaluation -> Sexp_value.t -> resource
end
