(** The resolver of namespaces (docs/build-files.md, "Resolver"): it finds the
    module file of a namespace through the index of projects, and decides who
    may require it. *)

(** The modules found for one command and one workspace. Every evaluation of
    the command shares it: a module is looked for and read once. *)
type t

(** [create ~before_look ~after_read index] opens nothing. [after_read] is
    called with the path of each module read and its bytes, which are the
    bytes evaluated. [before_look] is called with the
    absolute path of each directory under a project and of each module file
    just before the engine looks at it, the outer directories first, so that a
    watch covers what the answer depends on. The path may not exist; nothing
    is then looked at below it. What it raises passes through. *)
val create :
  before_look:(string -> unit) -> after_read:(string -> string -> unit) -> Build_index.t -> t

(** Where a project would hold the file of a namespace. *)
type candidate = {
  namespace : string;
  project : Build_index.project;
  directories : string list;  (** [modules] and those below it, the outer first *)
  file : string;
}

(** For each namespace looked for so far, in the order of the first request,
    its candidate in every project of its product, in bytewise order of project
    names; the paths are absolute and may not exist. A watch covers them: a
    file that appears, disappears or moves changes the answer. *)
val candidates : t -> candidate list

(** The use of the modules by one evaluation. *)
type evaluation

(** [evaluation modules budget project] serves the evaluation of the build file
    of [project] under [budget], the one given to [Sexp_eval.create]. *)
val evaluation : t -> Sexp_budget.t -> Build_index.project -> evaluation

(** [request modules budget project] serves an evaluation that loads a module
    of [project] as the request of the engine, without a build file: [build]
    is then a name that no file holds, and the layer of the language library
    is checked for [project]. *)
val request : t -> Sexp_budget.t -> Build_index.project -> evaluation

(** The resolver to give to [Sexp_eval.create].

    [find "build"] is the build file, with the bytes that the index read;
    [find "PRODUCT.a.b"] the file [modules/a/b.sexp] of the one project of the
    product that holds it, or the reason of the reference. A source is named
    as {!Build_index.source} names it, not by its path. A module longer than
    the memory limit raises [Sexp_budget.Exhausted Memory], which ends the
    evaluation. The paths of the candidates of a namespace are asked of the
    budget before they are built, the first time the namespace is looked for:
    a namespace of more names than the memory limit leaves room for raises it
    too, and nothing is kept. The exports of what it finds are
    [{:project NAME, :product NAME, :layer NAME}], strings, the project that
    owns the namespace.

    [visible] reads these exports and the [:export] attribute of the required
    namespace.

    The language asks about no implicit require, so the layer of the language
    library is checked here: [find "sexp-lang.core"], which the language first
    asks for the build file that implies the core, gives the reason of the
    layer rule when the project of the build file may not require it; and
    [visible] refuses, after its own checks, a required namespace that implies
    the core when its project may not require it. It raises [Invalid_argument] for exports that [find] did not
    make. *)
val resolver : evaluation -> Sexp_eval.resolver

(** The namespaces that the evaluation found, each with its source, in the
    order of the first request, the one that the engine loads first.

    The chain of a diagnostic needs it: a source names a location but not the
    namespace that it was found for, which the [ns] form does not always tell
    (a first form that is not [ns]). The resolver knows neither the locations
    of the requires nor the implicit ones: the path from [build] to a failing
    module is found by reading the [ns] forms of these sources again, depth
    first, [sexp-lang.core] before the specs, the specs in order. *)
val found : evaluation -> (string * Sexp_eval.found) list
