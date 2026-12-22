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

(** Check the layout, not the schemas of the rules. *)
val decode : string -> (decoded, string) result
