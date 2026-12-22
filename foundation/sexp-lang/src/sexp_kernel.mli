(** The kernel's native namespace, [sexp-lang.kernel] (SEXP-LANG-ADR-0002). Its
    natives and their behaviour are fixed by the kernel reference of the
    project and its conformance tests. *)
val interface : Sexp_eval.interface
