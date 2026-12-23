(** The build host (docs/build-files.md): it evaluates the build files of a workspace in the
    common language, collects the targets that [deftarget] declared and reports the first
    failure as a diagnostic.

    It ties the index of projects ({!Build_index}), the resolver of namespaces
    ({!Build_resolver}) and the native interface ({!Build_native}). It reads no configuration:
    the limits, the language library and the namespace projects are arguments. *)

(** {1 Diagnostics} *)

(** A line of the chain of a diagnostic ("The chain"). *)
type link =
  | Call of string * Sexp_value.location option
      (** [in LABEL (LOCATION)], [in LABEL] for a call without site *)
  | Expansion of string * Sexp_value.location option
      (** [expanding LABEL (LOCATION)] *)
  | Cause of Sexp_value.location option * string
      (** [caused by LOCATION: MESSAGE], [caused by MESSAGE] without location *)
  | Required_by of string * Sexp_value.location
      (** [required by NAMESPACE (LOCATION)]: the requiring namespace and its spec *)
  | Required_implicitly_by of string * Sexp_value.location
      (** [required implicitly by NAMESPACE (LOCATION)]: the namespace that implies
          [sexp-lang.core] and its [ns] form *)
  | Evaluating of string  (** [evaluating BUILD-FILE] *)

(** A diagnostic of the reference ("Diagnostics").

    - [code] is what follows [error ]: [evaluation-syntax], [evaluation-analysis],
      [evaluation-load], [evaluation-invalid], [evaluation-runtime], [evaluation-time-limit],
      [evaluation-memory-limit], [evaluation-depth-limit], [evaluation-limit-missing], or
      [graph] for a refusal of the index that is not about one first form.
    - [build_file] is the absolute path of the build file being indexed or evaluated, or of the
      module that {!vocabulary} loads; it is absent for [graph] and [evaluation-limit-missing].
    - [location] is where the refusal or the error is; a limit, a [graph] refusal and
      [evaluation-limit-missing] have none. Its source, as that of every location of the chain,
      is the absolute path of the file, not the name that the language has for it
      ([Build_index.source]).
    - [message] is the text of the language or of the engine, with its line feeds.
    - [chain] is in the order of the reference: frames innermost first, causes outermost first,
      requires from the failing module back to the one that the engine loads, then [Evaluating]. It is empty exactly
      when [location] is absent. *)
type diagnostic = {
  code : string;
  build_file : string option;
  location : Sexp_value.location option;
  message : string;
  chain : link list;
}

(** The diagnostic as the command line writes it, every line with its line feed:
    [error CODE LOCATION: MESSAGE], [error CODE BUILD-FILE: MESSAGE] or [error CODE MESSAGE],
    then each line of the chain after two spaces. A line feed inside a line is written as the
    two characters [\n]. *)
val render : diagnostic -> string

(** Writes the lines of {!render} to standard error, one at a time: a chain may be long, and
    the whole text is not built. *)
val report : diagnostic -> unit

(** [evaluation-limit-missing]: [configuration requires every evaluation limit]. The host takes
    its limits as arguments; this is for the code that reads them from a configuration. *)
val limit_missing : diagnostic

(** How a diagnostic leaves the engine: a command line catches it, writes it with {!report} and
    exits with status 1. It is not a [Common.Error], whose message is written on one line. *)
exception Failed of diagnostic

(** {1 Evaluation} *)

(** What was read, for diagnostics and watch coverage ("Provenance, watch coverage and
    effects").

    - [sources] has, for each build file whose evaluation started, in the order of the
      evaluations, its package path and the absolute paths of the sources that the language
      read for it ([Sexp_eval.sources], each name given back its path by [Build_index.file]): the build file first, then each module in the order of
      first reading, those of a refused load included. After a failure the failed evaluation is
      the last. A build file whose first form the index refused has no evaluation.
    - [candidates] is {!Build_resolver.candidates}: for each namespace looked for, the file
      that would hold it in every project of its product, and its directories.

    An external project is covered through [before_external], which {!evaluate} calls with its
    directory before anything of it is looked at: the paths of its sources and of its
    candidates are under that directory. *)
type provenance = {
  sources : (string * string list) list;
  candidates : Build_resolver.candidate list;
}

(** The projects of a workspace, each under its package path, in the bytewise order of package
    paths. *)
type declarations = (string * Declaration.project) list

(** [evaluate ?before_external ?after_read ~before_read ~before_look registry ~limits ~root
    ~packages ~language_library ~namespace_projects] indexes the projects, then evaluates each
    build file of the workspace
    and collects its targets. The first refusal, error or limit ends everything: the result is
    then the diagnostic, and no declaration.

    - [registry] has the schemas of the rules, of which {!Build_native.interface} makes the
      natives.
    - [limits] are the limits of each evaluation and of the reading of each first form. There
      is no default.
    - [root] is the absolute path of the workspace, [packages] its package paths as
      {!Discovery} gives them, in any order. Raises [Invalid_argument] for a relative [root].
    - [language_library] and [namespace_projects] are the values of the configuration lines, as
      {!Build_index.create} takes them.
    - [before_read] is called with the path of each build file, of the workspace or external,
      before it is opened. [before_look] is called with the path of each directory and of each
      module file before the resolver looks at it; a module is read after it was looked at.
      What they raise passes through.
    - [before_external], which does nothing by default, is called with the directory of each
      external project, as {!Build_index.create} resolved it, before anything of the project is
      looked at: its build file, its modules and its candidates are then looked for and read
      under that directory only.
    - [after_read], which does nothing by default, is called with the path of each build file
      and of each module read and the bytes read from it. A file is read once, and these are
      the bytes evaluated: a caller that keeps their digest can tell later whether the file
      still has them.

    Each build file has one evaluation: a budget of its own on the monotonic clock, the root
    namespace [hlab-build], the kernel and [build.native] as the only interfaces, and a load of
    [build]. The collection runs under the same budget.

    A defect of a native and an error of the system that is not a refusal of the reference
    pass through as the exceptions they are. *)
val evaluate :
  ?before_external:(string -> unit) ->
  ?after_read:(string -> string -> unit) ->
  before_read:(string -> unit) ->
  before_look:(string -> unit) ->
  Declaration.registry ->
  limits:Build_index.limits ->
  root:string ->
  packages:string list ->
  language_library:string ->
  namespace_projects:string list ->
  (declarations * provenance, diagnostic * provenance) result

(** {1 Description} *)

(** The namespaces of the product [build], for [hlab-build describe]: the regular files
    [modules/**/*.sexp] of its projects in the index, the external ones included, in bytewise
    order of namespace names. Each is described as [Sexp_describe.namespace] does, printed
    canonically on one line without its line feed. The lines hold no path of the workspace nor
    of an external project.

    The arguments are those of {!evaluate}. No build file is evaluated beyond the first forms of
    the index. Each namespace is loaded as the request of the engine, in an evaluation of its own
    under [limits], with the native interfaces of {!evaluate}; [build] names nothing there. A
    module is read once.

    The first failure ends everything. Its diagnostic is that of an evaluation, in which the
    module file takes the place of the build file. A [:doc] or an [:arglists] of a public
    definition that would not read back as data is [evaluation-invalid],
    [NAME: :doc must be data], at the definition. A directory that cannot be read is [graph]. *)
val vocabulary :
  Declaration.registry ->
  limits:Build_index.limits ->
  root:string ->
  packages:string list ->
  language_library:string ->
  namespace_projects:string list ->
  (string list, diagnostic) result
