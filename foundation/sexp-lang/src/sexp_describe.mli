(** Descriptions of native interfaces and namespaces, as values of the
    language: plain data, built from what is registered and defined. *)

(** [interface i] is the map
    [{:namespace "NAME" :natives [{:name "n" :arities [A ...]} ...]}], the
    natives sorted by name. An arity is the integer [N] for exactly [N]
    arguments and the vector [[N :more]] for at least [N], in the order the
    interface declares them. *)
val interface : Sexp_eval.interface -> Sexp_value.t

(** [namespace e name] is the map [{:namespace "NAME" :definitions [D ...]}]
    with one [D] for each public definition of the namespace that has a value,
    in definition order:
    [{:name "n" :macro BOOLEAN :doc "..." :arglists (...) :source "S" :line L
    :column C}]. [:doc] and [:arglists] are the values of these keys in the metadata of
    the definition, as they are, and are absent when it has none: the
    description is plain data when they are. Private definitions and names
    only declared are absent: language code could not refer them. Raises
    [Invalid_argument] if [name] is not one of {!Sexp_eval.namespaces}. *)
val namespace : Sexp_eval.t -> string -> Sexp_value.t
