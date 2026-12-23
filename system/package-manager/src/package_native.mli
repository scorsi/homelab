(** The native interface of package files, [package.native], and its host values
    ([docs/package-files.md], "The native interface").

    The interface has one native, [package], of arity 2. The fields are checked and normalized
    by {!Package_declaration.make}; this module makes the checks that depend on the type of a
    language value, in the order of the reference. *)

(** [interface ~project] is the interface for the evaluation of the package file of [project]:
    a target without a project and a package value belong to that project. Raises
    [Invalid_argument] when [project] is not a name. *)
val interface : project:string -> Sexp_eval.interface

(** A package value: its name and its checked, normalized fields. What follows is for the host,
    which collects the packages of a file; no native gives it to language code. *)
type package

(** The package value that a value of the language is, if it is one. *)
val package : Sexp_value.t -> package option

(** The declaration that the value holds. *)
val declaration : package -> Package_declaration.t

(** The package values that the fields require by value, each with its name, in the order
    written: for the host to check that the definitions of the file bind them. *)
val required : package -> (string * package) list

(** The [=] of the language on two package values: the same name and equal normalized
    fields. *)
val equal : package -> package -> bool
