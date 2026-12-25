(** The key of a test run ([docs/reuse.md], "The key of a run"): the canonical encoding of what
    a run takes in, and its hash. Nothing here reads a file or a store. *)

(** An input of a run, by its path under the inputs. *)
type input =
  | File of { path : string; executable : bool; reference : Cas_ref.blob }
  | Root of { path : string; packages : Cas_ref.node list }
      (** the directory that a candidate is installed as, and its package nodes in the order
          in which the package manager gives them *)
  | Given of { path : string }
      (** a file that the request gives and whose bytes are the host's, as its build
          configuration: that it is there, and where, without what it holds *)

(** What a run takes in. [inputs] leaves out what is no part of the key: the host paths. The
    two numbers are at most [max_int], the largest of the product, which the [u64] of the
    format never passes. *)
type run = {
  program : string;
  arguments : string list;
  environment : (string * string) list;
  deadline_ms : int;
  memory_bytes : int;
  states_class : bool;
  result_files : string list;
  inputs : input list;
}

(** The key: 32 bytes, and its 64 lowercase hexadecimal digits. *)
type t

val hex : t -> string
val of_hex : string -> t option
val equal : t -> t -> bool

(** The canonical bytes of a run: the result files and the inputs are sorted here. Raises
    [Invalid_argument] for a run that the format refuses: two inputs of one path, an input of
    any kind under a root, a program that is not an executable file input, a negative
    number, a reference whose size is above the largest of the product, two result files of one
    name, a name of a result file that is not UTF-8. It judges neither the form of a path nor
    the count of the packages of a root. *)
val encode : run -> string

(** The run that canonical bytes are, or the message of the first check of the reference that
    fails ([docs/reuse.md], "Reading a run"): the bytes are read field by field, and what
    concerns the inputs as a whole is checked once they are all read. *)
val decode : string -> (run, string) result

(** [key (encode run)]: BLAKE3-256 of the prefix and the bytes. *)
val key : string -> t
