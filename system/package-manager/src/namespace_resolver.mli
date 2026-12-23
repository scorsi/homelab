(** The resolver of namespaces ([docs/package-files.md], "Resolver"): it finds the module of a
    namespace through the index of projects, and decides who may require it. *)

(** The modules found by one command. Every evaluation of the command shares it: a module is
    looked for and read once. *)
type t

val create : Project_index.t -> t

(** The use of the modules by one evaluation. *)
type evaluation

(** [evaluation modules budget project bytes] serves the evaluation of the package file of
    [project], whose content is [bytes], under [budget], the one given to [Sexp_eval.create]. *)
val evaluation : t -> Sexp_budget.t -> Project_index.project -> string -> evaluation

(** The resolver to give to [Sexp_eval.create]. A module longer than the memory limit raises
    [Sexp_budget.Exhausted Memory], which ends the evaluation, and so do the paths of a namespace
    of more names than the limit leaves room for. *)
val resolver : evaluation -> Sexp_eval.resolver

(** The namespaces that the evaluation found, each with its source, in the order of the first
    request, [package] first. *)
val found : evaluation -> (string * Sexp_eval.found) list
