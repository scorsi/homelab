type selection = {
  toolchain : string;
  platform : string;
  sources : (string * Declaration.source list) list;
  (** Named source sets, resolved separately within the package. *)
  dependencies : Declaration.target_ref list;
}

type slot = string * string
(** An action ID and one of that action's output names. *)

type input = Dependency of string | Produced of slot
(** A graph-assigned dependency slot or an output of a strictly earlier action
    of this target. Neither a producer key nor a provisional result is usable. *)

type action = {
  id : string;
  trace_name : string;
  source_paths : string list;
  (** Selected package-relative sources, mounted under [work/]. *)
  consumed : (string * input) list;
  (** Action-relative mount paths for artifact references. *)
  operation : Action.operation;
}

type recipe = {
  actions : action list;
  exports : slot list;
  (** Slots for the promised exports, in their declared order. Unlisted outputs
      are internal but are still validated and cached independently. *)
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
  check : Declaration.t -> sources:(string * string list) list -> inherited:Artifact.origin list ->
    (string * Artifact.spec list) list ->
    (unit, string) result;
  (** Check selected sources, directly linked targets' exports, and inherited
      artifacts not already directly consumed, before cache lookup or execution. *)
  recipe : Declaration.t -> sources:(string * string list) list ->
    dependencies:(string * Artifact.spec) list -> exports:Artifact.spec list -> recipe;
  (** Produce the ordered static actions without using content references.
      Dependency slots identify graph edges; use them to select inputs, not
      as physical paths or argv. The
      planner resolves slots before encoding each action. A future discovery
      stage may extend this boundary to emit actions after reading a validated
      output; no such stage is present now. *)
}

(** Validate the schemas and build both the evaluator registry and the rule
    dispatch table from the same explicit list of backends. *)
val register : t list -> (Declaration.registry * t Common.Map.t, string) result
