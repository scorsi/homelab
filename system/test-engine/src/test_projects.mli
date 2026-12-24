(** The index of projects and the resolver of namespaces of the test product
    ([docs/test-files.md], "Projects and the index", "Resolver"), and the diagnostics that
    every evaluation of the product has.

    It reads no configuration: the limits, the language library and the namespace projects are
    arguments. It writes nothing and starts no process. *)

(** {1 Diagnostics} *)

(** A line of the chain of a diagnostic, as the engine's chain has them
    ([system/build-engine/docs/build-files.md], "The chain"). *)
type link =
  | Call of string * Sexp_value.location option
  | Expansion of string * Sexp_value.location option
  | Cause of Sexp_value.location option * string
  | Required_by of string * Sexp_value.location
  | Required_implicitly_by of string * Sexp_value.location
  | Evaluating of string  (** [evaluating TEST-FILE] *)
  | Loading of string * string
      (** [loading NAMESPACE for the scenario LABEL]: the namespace, then the label *)

(** A diagnostic of the reference. [code] is what follows [error ]: [index], [test] or one of
    the [evaluation-…] codes. [file] is the absolute path of the test file being evaluated, or
    of the build file whose first form was being read; [location] is where the refusal or the
    error is, its source being the absolute path of its file. [chain] is empty exactly when
    [location] is absent. *)
type diagnostic = {
  code : string;
  file : string option;
  location : Sexp_value.location option;
  message : string;
  chain : link list;
}

(** The diagnostic as the command writes it, every line with its line feed:
    [error CODE LOCATION: MESSAGE], [error CODE FILE: MESSAGE] or [error CODE MESSAGE], then
    each line of the chain after two spaces. A line feed inside a line is written as the two
    characters [\n]. *)
val render : diagnostic -> string

(** {1 The index of projects} *)

(** The limits of one evaluation and of the reading of one first form. There is no default. *)
type limits = { time_ms : float; memory_bytes : float; max_depth : int }

type kind = Workspace | External

(** A project of the index. [where] is its directory as the index names it, [directory] its
    absolute path, and [test_file] the absolute path of its [test.sexp], for a workspace
    project that has one. *)
type project = {
  name : string;
  product : string;
  layer : string;
  kind : kind;
  where : string;
  directory : string;
  test_file : string option;
}

type t

(** [create ~limits ~root ~language_library ~namespace_projects] builds the index from the
    first form of every build file under the workspace [root] and of the external projects.
    The error is a refusal of the code [index], or a limit of the reading of a first form. *)
val create :
  limits:limits ->
  root:string ->
  language_library:string ->
  namespace_projects:string list ->
  (t, diagnostic) result

val limits : t -> limits

(** Every project, in index order, and the project of a name. *)
val projects : t -> project list
val project : t -> string -> project option

(** {1 The resolver} *)

(** The modules found by one command. Every evaluation of the command shares it: a module is
    looked for and read once, and has one content for the whole command. *)
type modules

val modules : t -> modules

(** The use of the modules by one evaluation. *)
type evaluation

(** [of_test_file modules budget project bytes] serves the evaluation of the test file of
    [project], whose content is [bytes]: [test] is that file, and nothing under
    [tests/modules] is found. *)
val of_test_file : modules -> Sexp_budget.t -> project -> string -> evaluation

(** [of_scenario modules budget project] serves the load of a scenario namespace of [project]:
    a namespace of its product is also found under its [tests/modules]. *)
val of_scenario : modules -> Sexp_budget.t -> project -> evaluation

(** The resolver to give to [Sexp_eval.create], with the refusals of the reference. A module
    longer than the memory limit raises [Sexp_budget.Exhausted Memory]. *)
val resolver : evaluation -> Sexp_eval.resolver

(** The namespaces that the evaluation found, each with its source and its bytes, in the order
    of the first request. *)
val found : evaluation -> (string * Sexp_eval.found) list
