(** The declaration of a run and the host paths ([docs/formats.md]): what the runner is given
    to read. Nothing here opens a file. *)

(** The limits of the evaluation. *)
type limits = { depth : int; memory_bytes : int; processor_ms : int }

(** A declaration. Every field is as the format constrains it. An integer of the format is at
    most [max_int], 4,611,686,018,427,387,903: what an [int] holds. *)
type t = {
  backend : string;
  environments : string list;  (** strictly ascending bytewise *)
  grace_ms : int;
  limits : limits;
  namespace : string;
  scenario : string;  (** [PROJECT:SCENARIO] *)
  soft_deadline_ms : int;
  test : string;
}

(** The most bytes of a declaration, 65,536, and of a list of host paths, 1,048,576. *)
val max_length : int
val max_host_paths_length : int

(** Whether a text is a name, an environment name (a name other than [log] and [clock]), a
    namespace name or an environment path of the format. *)
val is_name : string -> bool
val is_environment_name : string -> bool
val is_namespace_name : string -> bool
val is_environment_path : string -> bool

(** [read bytes] is the declaration that the bytes are, or the message of the first check of
    the reference that fails, in its order. It reads them with the data profile of the common
    language, under limits of its own that a file of {!max_length} bytes cannot exhaust. *)
val read : string -> (t, string) result

(** The bytes of a declaration: the canonical printing of its map and one line feed.
    [read (print d)] is [Ok d], and [print d] is [b] whenever [read b] is [Ok d]. Raises
    [Invalid_argument] for a value that the format refuses. *)
val print : t -> string

(** [read_host_paths bytes] is the paths of the file, in order, or the message of the first
    check that fails. *)
val read_host_paths : string -> (string list, string) result

(** The bytes of a list of host paths. Raises [Invalid_argument] for paths that are not
    absolute paths of the format in strictly ascending order. *)
val print_host_paths : string list -> string

(** The path, relative to the inputs of a run, of the source of a namespace:
    [modules/build/acceptance/distribution.sexp] for [build.acceptance.distribution]. Raises
    [Invalid_argument] for a text that is no namespace name. *)
val module_path : string -> string
