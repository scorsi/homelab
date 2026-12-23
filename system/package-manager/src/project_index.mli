(** The index of projects ([docs/package-files.md], "Projects and the index"), built from the
    first form of each build file before anything is evaluated. {!Package_host} gives it to its
    callers. *)

type limits = { time_ms : float; memory_bytes : float; max_depth : int }

(** A budget with these limits, on the monotonic clock. *)
val budget : limits -> Sexp_budget.t

type kind = Workspace | External

(** See {!Package_host.project}. *)
type project = {
  name : string;
  product : string;
  layer : string;
  kind : kind;
  where : string;
  directory : string;
  package_file : string option;
}

(** [code] is [index], or [evaluation-KIND-limit] with the build file whose first form was being
    read. *)
type refusal = {
  code : string;
  file : string option;
  location : Sexp_value.location option;
  message : string;
}

type t

val create :
  limits:limits ->
  root:string ->
  language_library:string ->
  namespace_projects:string list ->
  (t, refusal) result

val limits : t -> limits

(** Every project, in index order. *)
val projects : t -> project list

val project : t -> string -> project option

(** The projects of a product, in bytewise order of names. *)
val of_product : t -> string -> project list

(** [source project relative] is the name in the language of the file [relative] of the project:
    [LAYER/NAME/RELATIVE]. *)
val source : project -> string -> string

(** The path of the file that {!source} named; none when the name is not one of a project of the
    index. *)
val file : t -> string -> string option

(** The name of a limit, as the codes and the messages have it. Raises [Invalid_argument] for the
    grace period: the host asks for no cancellation. *)
val limit_name : Sexp_budget.kind -> string

(** Why a file could not be read: longer than the memory limit, or the system's message. *)
type unreadable = Too_long | System of string

(** The content of a regular file, of which at most the memory limit and one byte are read. A
    symbolic link is not followed. *)
val read_file : limits -> string -> (string, unreadable) result
