(** The runner ([docs/runner.md]): the test program that executes one test of a scenario. *)

(** [main ~backends arguments] is the whole program: it reads its inputs under [../in], runs
    the test that the declaration names with the backend that it names, writes the report, the
    stream files and the statement under [../out], and exits: with status [0] when it stated
    [pass], [1] when it stated another class, [2] when it was given an argument or could not
    report.

    [arguments] is the argument vector after the name of the program. [backends] is the
    backends that the executable contains; it raises [Invalid_argument] when
    [Test_backend.check] refuses them.

    The process must be one thread that never spawned a domain: a backend forks. *)
val main : backends:Test_backend.t list -> string list -> 'a

(** {1 Parts of the program, for its tests} *)

(** The resolver of the runner: [find] gives the file of a namespace under the directory
    given, the inputs of the run, as [Test_declaration.module_path] names it, with that path as
    its source; a namespace without its file is the error
    [no file PATH among the inputs of the run]. [visible] accepts every require. A source
    longer than the memory limit of the budget raises [Sexp_budget.Exhausted Memory]. *)
val resolver : inputs:string -> Sexp_budget.t -> Sexp_eval.resolver

(** The parameters of a test, from the metadata of its definition: the names of the items of
    the first item of [:arglists] when that item is a vector, and none otherwise. *)
val parameters : Sexp_eval.definition -> string list

(** What a statement can hold of a reason: the text with each control character replaced by one
    space, cut to its longest prefix of whole characters within 3,997 bytes followed by
    [U+2026] when it has more than 4,000 bytes. *)
val reason : string -> string
