(** The versioned summary of a resolved graph, specified in [docs/formats.md].
    Revisions are compared through it, each summarized by its own engine. *)

type project = {
  name : string;
  product : string;
  targets : string list;  (** Target names, sorted. *)
}

type target = {
  label : string;
  implementation : string;
  rule : string;
  fields : (string * Declaration.raw) list;  (** Normalized, sorted by name. *)
  dependencies : string list;  (** Resolved labels, in declared order. *)
  inputs : Action.file list;  (** Package-relative path, executable flag and reference, sorted by path. *)
}

type t = {
  projects : project list;  (** Sorted by name. *)
  targets : target list;  (** Sorted by label. *)
}
(** Contains no workspace path. Two targets are structurally equal exactly when
    the bytes of their entries are. *)

type decoded =
  | Current of t
  | Foreign of { version : int; projects : project list }
  (** Another version than {!version}: nothing after its projects was read. *)

(** The version that {!encode} writes. *)
val version : int

(** Every target label of the projects with its product, sorted by label. *)
val labels : project list -> (string * string) list

(** Order the graph with the checks made before a build, then hash every
    resolved input without storing it. Refusals are [graph] errors. *)
val of_graph : Graph.graph -> t

(** The canonical bytes. Raises [Formats.Invalid] on a value that {!decode}
    would refuse. *)
val encode : t -> string

(** Check the layout, not the schemas of the rules. The first invalid element in
    the order of the bytes ends the reading. *)
val decode : string -> (decoded, string) result

(** {!decode} on a file, which is read as it is decoded: up to the first invalid
    element, and for another version than {!version} not a byte after the
    projects. A length that exceeds what the file still has is refused without
    being allocated. The error is that of {!decode} or the message of the
    system, neither of which names the file. *)
val read : string -> (decoded, string) result

type comparison = {
  formats : (int * int) option;
  (** The versions of the base and of the head when either is not {!version}:
      nothing but their projects could be compared. *)
  affected : Common.Set.t;
}

(** [affected ~product base head] compares two summaries. A target is affected
    when its label is in one only, when its entries differ, or when it has an
    affected target among its dependencies in either. When either summary is
    [Foreign], every target of both is. With a product, the result has only the
    targets that belong to it in either summary; one that neither declares is
    the [graph] error [unknown product PRODUCT]. *)
val affected : product:string option -> decoded -> decoded -> comparison
