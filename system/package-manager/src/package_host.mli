(** The package host ([docs/package-files.md]): the index of projects, the resolver of
    namespaces, the evaluation of a package file, the collection of its packages and the
    diagnostics.

    It reads no configuration: the limits, the language library and the namespace projects are
    arguments. It writes nothing and starts no process. *)

(** {1 Diagnostics} *)

(** A line of the chain of a diagnostic, as the engine's chain has them
    ([system/build-engine/docs/build-files.md], "The chain"). *)
type link =
  | Call of string * Sexp_value.location option
      (** [in LABEL (LOCATION)], [in LABEL] for a call without site *)
  | Expansion of string * Sexp_value.location option  (** [expanding LABEL (LOCATION)] *)
  | Cause of Sexp_value.location option * string
      (** [caused by LOCATION: MESSAGE], [caused by MESSAGE] without location *)
  | Required_by of string * Sexp_value.location  (** [required by NAMESPACE (LOCATION)] *)
  | Required_implicitly_by of string * Sexp_value.location
      (** [required implicitly by NAMESPACE (LOCATION)] *)
  | Evaluating of string  (** [evaluating PACKAGE-FILE] *)

(** A diagnostic of the reference.

    - [code] is what follows [error ]: [index], [evaluation-syntax], [evaluation-analysis],
      [evaluation-load], [evaluation-invalid], [evaluation-runtime], [evaluation-time-limit],
      [evaluation-memory-limit] or [evaluation-depth-limit].
    - [file] is the absolute path of the package file being evaluated, or of the build file or
      package file whose first form was being read. It is absent for an [index] refusal, whose
      message names its paths itself.
    - [location] is where the refusal or the error is. Its source, as that of every location
      of the chain, is the absolute path of the file, not the name that the language has for
      it. A limit, an [index] refusal that is not a reader refusal and the refusal of a
      package file that declares nothing have none.
    - [message] is the text of the language or of the host, with its line feeds.
    - [chain] is in the order of the reference and ends with [Evaluating]. It is empty exactly
      when [location] is absent, and for a reader refusal of a build file's first form, which
      is an [index] refusal. *)
type diagnostic = {
  code : string;
  file : string option;
  location : Sexp_value.location option;
  message : string;
  chain : link list;
}

(** The diagnostic as the command line writes it, every line with its line feed:
    [error CODE LOCATION: MESSAGE], [error CODE FILE: MESSAGE] or [error CODE MESSAGE], then
    each line of the chain after two spaces. A line feed inside a line is written as the two
    characters [\n]. *)
val render : diagnostic -> string

(** {1 The index of projects} *)

(** The limits of one evaluation and of the reading of one first form, as
    [Sexp_budget.start] takes them. There is no default. *)
type limits = { time_ms : float; memory_bytes : float; max_depth : int }

type kind = Workspace | External

(** A project of the index.

    - [layer] is the name of the layer's directory.
    - [where] is the directory of a workspace project relative to the workspace root, and the
      directory of an external one as the configuration writes it.
    - [directory] is absolute; for an external project, the directory that [where] resolved
      to.
    - [package_file] is the absolute path of the entry [package.sexp] of a workspace project
      that has one, whatever its file type; it is absent for an external project. *)
type project = private {
  name : string;
  product : string;
  layer : string;
  kind : kind;
  where : string;
  directory : string;
  package_file : string option;
}

type index

(** [index ~limits ~root ~language_library ~namespace_projects] discovers the project
    directories of the workspace [root], reads the first form of every build file and checks
    the index ("Projects and the index"). [language_library] and [namespace_projects] are the
    values of the configuration lines: a [language_library] that starts with [/] is an
    external project, any other a project directory of the workspace.

    The error is the first refusal, in the order of the reference. Raises [Invalid_argument]
    for a relative [root]. *)
val index :
  limits:limits ->
  root:string ->
  language_library:string ->
  namespace_projects:string list ->
  (index, diagnostic) result

(** Every project, in index order. *)
val projects : index -> project list

val find_project : index -> string -> project option

(** {1 Evaluation} *)

(** The use of an index by one command: a package file and a module are read once. *)
type session

val session : index -> session

(** [evaluate session ~project] evaluates the package file of the workspace project [project]
    and collects its packages ("Evaluation", "Collection"): the first form, then one
    evaluation under a budget of its own on the monotonic clock, with the root namespace
    [hlab-package], the kernel and [package.native] as the only interfaces, and a load of
    [package]. A second call for the same project returns the first result.

    The error is the diagnostic of the reference. A project whose [package.sexp] is not a
    regular file, or cannot be read, is an [index] refusal. Raises [Invalid_argument] when
    [project] is not a workspace project of the index that has a package file: the caller
    reports an unknown project and a project without package file itself
    ([docs/candidates.md], "The package graph").

    A defect of a native and an error of the system that is not a refusal of the reference
    pass through as the exceptions they are. *)
val evaluate : session -> project:string -> (Package_declaration.project, diagnostic) result

(** The absolute paths of the sources that the evaluation of the package file of [project]
    read, in the order of first reading: the package file, then each module, those of a
    refused load included. Empty before {!evaluate} was called for it. *)
val sources : session -> project:string -> string list
