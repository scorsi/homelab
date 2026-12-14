type selection = {
  toolchain : string;
  platform : string;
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
  forward : Declaration.t -> Artifact.spec -> bool;
  (** Select consumed artifacts that must accompany this target's outputs
      into its consumers' actions. They keep their original producers;
      they are not extra outputs of this target. *)
  check : Declaration.t -> sources:string list -> inherited:Artifact.origin list ->
    (string * Artifact.spec list) list ->
    (unit, string) result;
  (** Check selected sources, directly linked targets' exports, and inherited
      artifacts not already directly consumed, before cache lookup or execution. *)
  action : context -> Declaration.t -> inputs:Action.file list ->
    consumed:(string * Artifact.t) list -> exports:Artifact.spec list -> Action.operation;
  (** Produce one closed operation from sorted, resolved inputs and mounted
      artifacts. Its output specs must match the promised exports.
      Multi-action targets and discovery will extend this boundary later. *)
}

(** Validate the schemas and build both the evaluator registry and the rule
    dispatch table from the same explicit list of backends. *)
val register : t list -> (Declaration.registry * t Common.Map.t, string) result
