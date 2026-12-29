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
    the [evaluation-…] codes.

    - [location] is where the refusal or the error is, its source being the absolute path of
      its file, never a source name.
    - [file] is the absolute path of the file that the first line names when there is no
      location: the test file being evaluated, or the build file whose first form was being
      read, for a refusal of that form and for a limit. It is absent for the other refusals of
      the index, whose [message] holds the path that they name.
    - [chain] is empty when [location] is absent, and for every diagnostic of the code [test],
      which is one line, located or not. Any other located diagnostic has a chain: a refusal
      of the reader in the index has [Evaluating BUILD-FILE]. *)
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

(** The names of the directories of the root that hold projects, the lowest layer first. *)
val layers : string list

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
    The error is a refusal of the code [index], or a limit of the reading of a first form.

    Raises [Invalid_argument] for a [root] that is not an absolute path. *)
val create :
  limits:limits ->
  root:string ->
  language_library:string ->
  namespace_projects:string list ->
  (t, diagnostic) result

val limits : t -> limits

(** Every project, in index order, and the project of a name.
    [project t NAME] gives the project named [NAME], or the directory of that name that holds a
    test file and no build file; [projects] lists the projects, which have a build file, and no
    other directory.
    A directory with a test file and no build file has the empty string as its product, which is
    no name, and [system] as its layer: a file of the system (HOMELAB-ADR-0010). *)
val projects : t -> project list
val project : t -> string -> project option

(** What holds a test file, project or not, in bytewise order of names. *)
val test_files : t -> project list

(** {1 Files and sources} *)

(** Why a file was not read: it is longer than the memory limit of the index, it is not a
    regular file, or a call failed, with the system's message. *)
type unreadable = Too_long | Not_regular | System of string

(** [read index path] is the content of the regular file at an absolute path. The file is
    opened by its name in its directory without following a symbolic link, whatever it is
    mounted on, and at most the memory limit of the index and one byte are read. *)
val read : t -> string -> (string, unreadable) result

(** The source name of a file of a project, which does not say where the project lies:
    [LAYER/PROJECT/PATH], [PATH] being [test.sexp], [modules/a/b.sexp] or
    [tests/modules/a/b.sexp]. It is the source of every location that [Sexp_eval] gives for an
    evaluation of this index. *)
val source : project -> string -> string

(** [absolute index location] is the location with the absolute path of its file for source:
    under the workspace root as it was given, or under the directory that an external project
    resolved to. A location whose source is no source name of the index is given back. *)
val absolute : t -> Sexp_value.location -> Sexp_value.location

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
    longer than the memory limit of the index raises [Sexp_budget.Exhausted Memory]. The name
    [test.native] is reserved: no file is ever read for it. *)
val resolver : evaluation -> Sexp_eval.resolver

(** The namespaces that the evaluation found, each with its source, which is a source name,
    and its bytes, in the order of the first request. *)
val found : evaluation -> (string * Sexp_eval.found) list

(** Where a namespace that the evaluation found lies: its project, whether under
    [tests/modules], and the absolute path of its file. None for a namespace that it did not
    find, and for [test]. *)
type origin = { owner : project; local : bool; path : string }

val origin : evaluation -> string -> origin option

(** [states_export evaluation namespace] is the place of the [ns] form of a namespace that the
    evaluation found, when the attribute map of that form states an [:export]; none when it
    states none. The first form is read again, under the budget of the evaluation. The place
    has the absolute path of its file.

    It serves the namespace that a host loads itself, about which the language asks the
    resolver nothing ([docs/planning.md], "Loading a scenario namespace"). It is none as well
    for a namespace that the evaluation did not find, and for one whose first form does not
    read as an [ns] form: a load that ended with a value has read it. *)
val states_export : evaluation -> string -> Sexp_value.location option

(** {1 The diagnostic of an evaluation} *)

(** [failure index evaluation e ~loaded ~file ~unlocated ~last outcome] is the diagnostic of an
    evaluation [e], served by [evaluation], that loaded the namespace [loaded] and did not end
    with a value ([docs/test-files.md], "Diagnostics"): its code, its first line and its
    chain, with the absolute path of its file in every location.

    - [file] is the file that a limit and a refusal without location name.
    - [unlocated], when given, is the location that a refusal, an error or a limit takes when
      it has none of its own, with an absolute path: the place of a [defscenario], for the
      load of the namespace of a scenario. The diagnostic then has a chain.
    - [last] is the last line of a chain: [Evaluating file] for a test file,
      [Loading (namespace, label)] for the namespace of a scenario.

    The chain is built under a budget of its own, with the limits of the index: exceeding one
    is that limit failure, given instead.

    Raises [Invalid_argument] for an outcome that is a value or a cancellation. *)
val failure :
  t ->
  evaluation ->
  Sexp_eval.t ->
  loaded:string ->
  file:string ->
  unlocated:Sexp_value.location option ->
  last:link ->
  Sexp_eval.outcome ->
  diagnostic
