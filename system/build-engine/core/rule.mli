type selection = {
  toolchain : string;
  sources : Declaration.source list;
  dependencies : Declaration.target_ref list;
}

type context = {
  identity : string;
  runner : Cas_ref.blob;
  environment : (string * string) list;
}

type t = {
  schemas : Declaration.schema list;
  select : Declaration.t -> selection;
  exports : Declaration.t -> Artifact.spec list;
  (** Output names must be distinct leaf names, in bytewise order. *)
  check : Declaration.t -> sources:string list -> (string * Artifact.spec list) list ->
    (unit, string) result;
  (** Check the selected source paths and each resolved dependency's label
      and promised exports, before looking up or executing any action. *)
  action : context -> Declaration.t -> inputs:Action.file list ->
    consumed:(string * Artifact.t) list -> exports:Artifact.spec list -> Action.operation;
  (** Produce one closed operation from sorted, resolved inputs and mounted
      artifacts. Its output specs must match the promised exports.
      Multi-action targets and discovery will extend this boundary later. *)
}

(** Validate the schemas and build both the evaluator registry and the rule
    dispatch table from the same explicit list of backends. *)
val register : t list -> (Declaration.registry * t Common.Map.t, string) result
