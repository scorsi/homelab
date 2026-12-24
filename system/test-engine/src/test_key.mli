(** The key of a test run ([docs/reuse.md], "The key of a run"): the canonical encoding of what
    a run takes in, and its hash. Nothing here reads a file or a store. *)

(** An input of a run, by its path under the inputs. *)
type input =
  | File of { path : string; executable : bool; reference : Cas_ref.blob }
  | Root of { path : string; packages : Cas_ref.node list }
      (** the directory that a candidate is installed as, and its package nodes in the order
          in which the package manager gives them *)

(** What a run takes in. [inputs] leaves out what is no part of the key: the host paths. *)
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
    [Invalid_argument] for a run that the format refuses: two inputs of one path, an input
    under a root, a program that is not an executable file input, a negative number, two
    result files of one name. *)
val encode : run -> string

(** The run that canonical bytes are, or the message of the reference. *)
val decode : string -> (run, string) result

(** [key (encode run)]: BLAKE3-256 of the prefix and the bytes. *)
val key : string -> t
