(** The native interface of build files, [build.native], and its host values.

    [docs/build-files.md] specifies the natives, their checks and messages, and the values. The
    fields of a target are checked and normalized by {!Declaration.validate_unnamed}, the checker
    of declaration bundles. *)

(** One native for each registered rule, under the rule's name, with [glob] and [target]. *)
val interface : Declaration.registry -> Sexp_eval.interface

(** A target value: a rule, its checked and normalized fields, and a name once [target] gave it
    one. What follows is for the engine, which collects the targets of a build file; no native
    gives it to language code. *)
type target

(** The target value that a value of the language is, if it is one. *)
val target : Sexp_value.t -> target option

val rule : target -> string

(** [None] until the native [target] named the value. *)
val name : target -> string option

(** The declaration of a named target value, under its name; [None] for an unnamed one. A
    reference by value is the label [:NAME] in it. *)
val declaration : target -> Declaration.t option

(** The target values that the fields reference by value, each with its name: field by field in
    bytewise order, the items of a field as they were given. They are the values that the build
    file wrote, for the engine to check that its definitions bind them. *)
val references : target -> (string * target) list

(** The [=] of the language on two target values: the same rule, equal normalized fields, and the
    same name or none. Fields hold the label of a referenced target, so {!references} takes no
    part in it. *)
val equal : target -> target -> bool
