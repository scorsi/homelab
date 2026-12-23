(** The index of projects (docs/build-files.md, "Build file" and "Projects and
    the index"): built from the first form of each build file, before anything
    is evaluated. It also holds the bytes of the build files, which are the
    bytes evaluated later: a build file is read once. *)

(** The limits of one evaluation, as {!Sexp_budget.start} takes them. The first
    form of each build file is read under a budget of its own with these
    limits, on the monotonic clock. *)
type limits = { time_ms : float; memory_bytes : float; max_depth : int }

(** A project of the workspace is evaluated; only the modules of an external
    one are served. *)
type kind = Workspace | External

type project = private {
  name : string;
  product : string;
  layer : Graph.layer;
  kind : kind;
  where : string;
      (** the package path of a workspace project, the directory of an external
          one as the configuration writes it *)
  directory : string;
      (** absolute when the workspace root is; for an external project, the
          directory that [where] resolved to when the index read it, under
          which everything of the project is looked at and read *)
  file : string;  (** the path of the build file, under [directory] *)
  source : string;
      (** the name of the build file in the language, [LAYER/NAME/build.sexp]: see {!source} *)
  bytes : string;  (** the whole build file *)
}

(** A refusal. [code] is the diagnostic code: [graph], [evaluation-syntax],
    [evaluation-invalid] or [evaluation-KIND-limit]. [build_file] is the build
    file being indexed, absent for a [graph] refusal, whose message names the
    paths itself. [location] is absent for a limit and for [graph]. *)
type refusal = {
  code : string;
  build_file : string option;
  location : Sexp_value.location option;
  message : string;
}

exception Refused of refusal

(** What follows [error CODE ] in the diagnostic: [SOURCE:LINE:COLUMN: MESSAGE],
    [BUILD-FILE: MESSAGE] or [MESSAGE]. Line feeds are not escaped. *)
val describe : refusal -> string

type t

(** [create ~before_external ~before_read ~after_read ~limits ~root ~packages
    ~language_library ~namespace_projects] reads the build files and checks
    the index.

    - [root] is the absolute path of the workspace and [packages] its package
      paths, as {!Discovery} gives them, in any order.
    - [language_library] and [namespace_projects] are the values of the
      configuration lines; a [language_library] that starts with [/] is an
      external project, any other a package path.
    - [before_read] is called with the path of each build file before it is
      opened, so that a watch covers the bytes read. What it raises passes
      through.
    - [after_read] is called with the path of each build file and the bytes
      read from it, which are the bytes evaluated later, so that they can be
      compared with the file afterwards. What it raises passes through.
    - [before_external] is called with the resolved directory of each external
      project before anything of it is looked at, so that a watch covers the
      directory that is read: the index resolves an external directory once
      and uses no other path to it afterwards. What it raises passes through.

    The build files are read in index order: the packages in bytewise order,
    the external language library, the namespace projects in order. An external
    directory is resolved first ([Unix.realpath], as [root] is): one that lies
    inside the workspace without being one of [packages] is refused, and one
    whose build file was already read, as a package or as an external project,
    is a duplicate project before the file is opened again. The layer and the
    name of an external project are those of the directory as the
    configuration writes it; a refusal of the index names that path. The first
    that cannot be read, or whose first form is refused, ends the reading; the
    other [graph] refusals come after, in the order of the reference.
    Raises {!Refused}. *)
val create :
  before_external:(string -> unit) ->
  before_read:(string -> unit) ->
  after_read:(string -> string -> unit) ->
  limits:limits ->
  root:string ->
  packages:string list ->
  language_library:string ->
  namespace_projects:string list ->
  t

val limits : t -> limits

(** Every project, in index order. *)
val projects : t -> project list

val project : t -> string -> project option

(** The projects of a product, in bytewise order of names; none when the index
    has no such product. *)
val of_product : t -> string -> project list

(** The name of a layer, as its directory is named. *)
val layer_name : Graph.layer -> string

(** [source project relative] is the name in the language of the file [relative] of the
    project: [LAYER/NAME/RELATIVE], with the layer and the name of the project. It is the
    source of the locations that the language makes, which a program may read: it does not
    depend on where the workspace or an external project lies, so that what a build file
    declares does not either. The names of the projects of an index are distinct, and so are
    the names of their files. *)
val source : project -> string -> string

(** [file index source] is the path of the file that {!source} named, in the directory of its
    project; none when the name is not one of a project of the index. A diagnostic names the
    files by these paths. *)
val file : t -> string -> string option

(** Why a file could not be read: longer than the memory limit, or the
    system's message. *)
type unreadable = Too_long | System of string

(** [read_file limits path] is the content of the regular file [path], of which
    at most the memory limit and one byte are read. A symbolic link is not
    followed. For the resolver, which reads modules under the same bound. *)
val read_file : limits -> string -> (string, unreadable) result
