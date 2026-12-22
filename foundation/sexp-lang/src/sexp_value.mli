(** Values of the common language (SEXP-LANG-ADR-0001): data, structural
    equality and the canonical total order of maps and sets.

    Functions, opaque host values and capabilities join [t] with the evaluator
    and the host interface. They are never orderable, except an opaque value
    whose host defines an order, which ranks after sets. *)

(** A place in a source. [source] is the name the host gave to the bytes.
    Lines and columns start at 1; a column counts Unicode scalar values. *)
type location = { source : string; line : int; column : int }

(** The name of a symbol or keyword, with its optional namespace. *)
type name = { namespace : string option; name : string }

type t =
  | Nil
  | Bool of bool
  | Number of Sexp_number.t
  | String of string  (** valid UTF-8 *)
  | Keyword of name
  | Symbol of name * annotation
  | List of t list * annotation
  | Vector of vector * annotation
  | Map of map * annotation
  | Set of set * annotation

(** What a symbol or collection carries besides its value. An annotation never
    takes part in equality, order or canonical printing.
    - [location]: where the reader found the form;
    - [metadata]: the metadata map, absent when there is none;
    - [literal]: for a map or set literal read by the code profile, its forms
      in source order (for a map: key, value, key, value, …).
    A NaN inside an annotation does not make a value non-orderable. *)
and annotation = { location : location option; metadata : map option; literal : t list option }

and vector
and map
and set

val no_annotation : annotation

(** The annotation of a symbol or collection; [no_annotation] for other values. *)
val annotation : t -> annotation

(** Replace the annotation of a symbol or collection; other values are returned
    unchanged. *)
val annotate : annotation -> t -> t

(** Raised with the innermost offending value when a value that is not
    orderable is compared, or used as a map key or set item. In this version
    of [t], only a NaN is not orderable. *)
exception Not_orderable of t

(** [equal], [compare] and [check_orderable] count one nesting level of the
    budget per collection they enter, and tick it in every loop. *)

(** Structural equality, the language's [=].
    - Numbers: an exact and a double are never equal; exact numbers are equal
      when they have the same value; doubles when they have the same bits,
      except that a NaN equals nothing: [0.0] and [-0.0] are different.
    - A list and a vector with equal items in the same order are equal.
    - Maps are equal when they have equal keys with equal values; sets when
      they have equal items.
    - Any value that contains a NaN is equal to nothing, itself included. *)
val equal : Sexp_budget.t -> t -> t -> bool

(** The canonical total order. Raises {!Not_orderable} when either value is not
    orderable, even if the order could be decided without reaching the
    offending value. For orderable values, [compare b x y = 0] exactly when
    [equal b x y]. Values compare by rank first, then inside their rank:
    + nil;
    + booleans: false, then true;
    + numbers: by mathematical value, exact numbers and doubles together; when
      the values are equal, an exact comes before a double and [-0.0] before
      [0.0];
    + strings: by UTF-8 bytes;
    + keywords: those without a namespace first, then by namespace bytes, then
      by name bytes;
    + symbols: as keywords;
    + lists and vectors, one rank: item by item; a strict prefix comes first;
    + maps: entry by entry in canonical order, the key then the value; a strict
      prefix comes first;
    + sets: item by item in canonical order; a strict prefix comes first. *)
val compare : Sexp_budget.t -> t -> t -> int

(** Raises {!Not_orderable} unless the value is orderable at every depth. *)
val check_orderable : Sexp_budget.t -> t -> unit

(** Persistent vectors. [get], [push], [set] and [pop] cost O(log n). *)
module Vector : sig
  type value := t
  type t = vector

  val empty : t
  val length : t -> int

  (** Raises [Invalid_argument] unless [0 <= i < length v]. *)
  val get : t -> int -> value

  (** Add at the end. *)
  val push : t -> value -> t

  (** Raises [Invalid_argument] unless [0 <= i < length v]. *)
  val set : t -> int -> value -> t

  (** Remove the last item. Raises [Invalid_argument] on the empty vector. *)
  val pop : t -> t

  val of_list : Sexp_budget.t -> value list -> t
  val to_list : Sexp_budget.t -> t -> value list
  val fold : Sexp_budget.t -> ('a -> value -> 'a) -> 'a -> t -> 'a
end

(** Persistent maps whose keys are orderable values, kept in canonical order.
    [add], [find], [mem] and [remove] cost O(log n) key comparisons and raise
    {!Not_orderable} when the key is not orderable. Two keys are the same key
    exactly when they are [equal]. Stored keys keep their annotations. *)
module Map : sig
  type value := t
  type t = map

  val empty : t
  val cardinal : t -> int

  (** Add or replace. The key kept is the one already present, if any.
      Raises {!Not_orderable} when the key is not orderable. *)
  val add : Sexp_budget.t -> value -> value -> t -> t

  (** [None] when absent. Raises {!Not_orderable} when the key is not orderable. *)
  val find : Sexp_budget.t -> value -> t -> value option

  val mem : Sexp_budget.t -> value -> t -> bool
  val remove : Sexp_budget.t -> value -> t -> t

  (** Entries in canonical order of their keys. *)
  val bindings : Sexp_budget.t -> t -> (value * value) list

  val fold : Sexp_budget.t -> ('a -> value -> value -> 'a) -> 'a -> t -> 'a
end

(** Persistent sets of orderable values, kept in canonical order. [add], [mem]
    and [remove] raise {!Not_orderable} when the item is not orderable. Stored
    items keep their annotations. *)
module Set : sig
  type value := t
  type t = set

  val empty : t
  val cardinal : t -> int

  (** Raises {!Not_orderable} when the item is not orderable. The item kept is
      the one already present, if any. *)
  val add : Sexp_budget.t -> value -> t -> t

  val mem : Sexp_budget.t -> value -> t -> bool
  val remove : Sexp_budget.t -> value -> t -> t

  (** Items in canonical order. *)
  val elements : Sexp_budget.t -> t -> value list

  val fold : Sexp_budget.t -> ('a -> value -> 'a) -> 'a -> t -> 'a
end
