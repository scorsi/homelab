(** The package node and the candidate node ([docs/formats.md]): payloads and references.

    The encoders and the decoders are strict and inverse of each other: a payload that a
    decoder accepts re-encodes to the same bytes, and an encoder refuses every value whose
    bytes its decoder would refuse, with the decoder's message. The messages, and the order in
    which the faults are found, are those of the format document. Nothing here reads a store. *)

(** {1 Values} *)

(** What an artifact needs where it runs, as its rule backend stated it. [Beside name]: an
    entry named [name] in the directory that holds the file. [Capability]: the platform
    provides, at the absolute path [path], what [name] denotes. *)
type requirement = Beside of string | Capability of { name : string; path : string }

(** The canonical order: [Beside] before [Capability]; two [Beside] by name, bytewise; two
    [Capability] by name, then by path, bytewise. It returns [0] exactly for equal
    requirements. *)
val compare_requirement : requirement -> requirement -> int

(** Whether a text is a capability path: [/] followed by a relative path, valid UTF-8 without
    NUL, with no empty, [.] or [..] component. *)
val capability_path : string -> bool

(** A regular file of a package tree: its tree path, whether its entry is an executable file,
    and its requirements, strictly ascending under {!compare_requirement}. *)
type file = { path : string; executable : bool; requirements : requirement list }

(** Where the files of a package come from. This version has one origin. *)
type origin = Built

(** The payload of a package node.

    - [name] is the label [PROJECT:PACKAGE].
    - [requires] are labels, strictly ascending bytewise.
    - [files] are strictly ascending by path, bytewise.
    - [commands] are paths of executable files of [files], strictly ascending bytewise. *)
type package = {
  name : string;
  origin : origin;
  platform : string;
  requires : string list;
  files : file list;
  commands : string list;
}

(** The payload of a candidate node. [packages] are labels, strictly ascending bytewise, at
    least one. *)
type candidate = { platform : string; revision : string; packages : string list }

(** {1 Payloads} *)

(** The bytes of a package payload. The error is the message that {!decode_package} gives for
    the bytes that the value would have, written without sorting anything: a value whose lists
    are not in canonical order is refused. A value whose bytes would exceed 65,536 is
    [payload exceeds 65536 bytes]. *)
val encode_package : package -> (string, string) result

(** The value of a package payload, or the message of the first fault in the order of
    "Decoding a package payload". *)
val decode_package : string -> (package, string) result

val encode_candidate : candidate -> (string, string) result

(** The value of a candidate payload, or the message of the first fault in the order of
    "Decoding a candidate payload". *)
val decode_candidate : string -> (candidate, string) result

(** 65,536: the most bytes that a payload may have. *)
val max_payload : int

(** The count of bytes that the payload of a value has, whether or not it is a valid one: what a
    payload that exceeds 65,536 bytes is refused with. *)
val package_size : package -> int
val candidate_size : candidate -> int

(** {1 References} *)

(** [package_references package refs] checks the references of a package node against its
    payload and gives its tree and the node of each required package, in the order of
    [package.requires]. The error is the message of "References of a package node". *)
val package_references :
  package -> Cas_ref.t list -> (Cas_ref.tree * Cas_ref.node list, string) result

(** The references of a package node, in order: its tree, then the nodes of its required
    packages. The inverse of {!package_references}. Raises [Invalid_argument] when the count
    of nodes is not that of [package.requires]. *)
val references_of_package : package -> Cas_ref.tree -> Cas_ref.node list -> Cas_ref.t list

(** [candidate_references candidate refs] checks the references of a candidate node and gives
    the node of each named package, in the order of [candidate.packages]. The error is the
    message of "References of a candidate node". *)
val candidate_references : candidate -> Cas_ref.t list -> (Cas_ref.node list, string) result
