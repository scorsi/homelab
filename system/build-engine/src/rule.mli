type selection = {
  sources : (string * Declaration.source list) list;
  (** Named source sets, resolved separately within the package. *)
  dependencies : Declaration.target_ref list;
  (** Declared order. If different references resolve to the same target, its
      first occurrence wins. *)
}

type slot
(** Opaque graph-assigned dependency mount. *)

type relation = Direct | Inherited
type dependency = {
  slot : slot;
  spec : Artifact.spec;
  (** The promise of [producer], runtime requirements included, for a direct
      artifact and for an inherited one alike. A [Beside] requirement names an
      export of [producer]. *)
  relation : relation;
  producer : string;
  (** Resolved target label, for diagnostics. *)
}

(** Allocate a slot for a promised output in a core-assigned action-relative directory. *)
val slot : directory:string -> Artifact.origin -> slot
val mount_path : slot -> string
val mount_directory : slot -> string
module Slot_map : Map.S with type key = slot

type output_slot = string * string
(** An action ID and one of that action's output names. *)

type input = Dependency of slot | Produced of string * output_slot
(** A graph-assigned dependency mount or an explicitly mounted output of a
    strictly earlier action of this target. *)

type export = Output of output_slot | Source of string
(** A produced artifact or a selected package-relative source bound to its blob. *)

type action = {
  id : string;
  trace_name : string;
  source_paths : string list;
  (** Selected package-relative sources, mounted under [work/]. *)
  consumed : input list;
  operation : Action.operation;
}

type stage =
  | Emit of action list * stage
  | Discover of action * string * (string -> (stage, string) result)
  (** Run or reuse an ordinary action, then pass the verified bytes of its
      named output (at most 1 MiB) to a pure continuation. The continuation
      may extend this target's actions only, not its inputs, links or promises. *)
  | Finish of export list
  (** Slots for the promised exports, in their declared order. Unlisted outputs
      are internal but are still validated and cached independently. The
      specification of an exported output is its promise, runtime requirements
      included. An output is one output name of one action: only an output
      that [Finish] lists states requirements, and an internal output states
      none, even under the name and with the specification of a promise. The
      planner refuses an output that states requirements without the
      specification of the promise of its name when its action is validated,
      before it runs, and one that [Finish] does not list at [Finish], where
      the exported slots are known; an action that precedes a [Discover] may
      have run by then ([docs/rules.md], "Runtime requirements"). *)

val static : action list -> export list -> stage

type t = {
  implementation : string;
  (** Identity of the implementation of the backend's rules, [NAME VERSION].
      Graph summaries record it; action keys do not. Raise the version with
      any change to what the backend derives from a declaration: selected
      sources and dependencies, exports with their runtime requirements,
      checks, actions or discovery. *)
  schemas : Declaration.schema list;
  toolchain : string option;
  (** Fixed toolchain of the backend's rules. Absent exactly for actionless recipes. *)
  select : Declaration.t -> selection;
  exports : Declaration.t -> sources:(string * string list) list -> Artifact.spec list;
  (** Promise outputs from the declaration and resolved source paths. Output names
      must be distinct leaf names, in bytewise order. Each specification states
      its runtime requirements, an empty list included: the backend is their
      only source, and derives them from the declaration and from this
      implementation. The graph refuses a list that
      {!Artifact.check_requirements} refuses against these same exports. *)
  forward : Declaration.t -> Artifact.spec -> bool;
  (** Select consumed artifacts that must accompany this target's outputs
      into its consumers' actions. They keep their original producers and
      their specifications, runtime requirements included; they are not extra
      outputs of this target. The selection does not depend on the runtime
      requirements of the artifact: see [recipe]. *)
  check : Declaration.t -> sources:(string * string list) list ->
    dependencies:dependency list -> (unit, string) result;
  (** Check selected sources and dependency artifacts before cache lookup or execution.
      Both hooks get direct artifacts in declared dependency order (export name order
      within each dependency), followed by inherited artifacts. The latter come in
      first-appearance order across the direct dependencies' ordered forwarded lists.
      A check encodes nothing: it may read the runtime requirements of a dependency. *)
  recipe : Declaration.t -> platform:string option -> libraries:Common.Set.t Common.Map.t ->
    sources:(string * string list) list ->
    dependencies:dependency list -> exports:Artifact.spec list -> stage;
  (** Produce ordered stages using the selected toolchain's declared target
      platform and library module sets, without using content references.
      The platform is absent when the backend has no toolchain.
      Use the slot's mount accessors when constructing command arguments;
      the path spelling does not define the artifact's relation or kind.
      The planner resolves slots before encoding each action.
      The stages do not depend on the runtime requirements that the
      dependency specifications state: no step, argument, path, consumed slot,
      output or exported slot is derived from them, so that no key of a
      consumer changes with what its producers state. The engine does not
      enforce this obligation, nor the same one on [forward]: a hook is code
      of the binary, and the engine cannot tell what an argument was computed
      from. *)
}

(** Whether the text is a name, one space and a positive decimal number
    without leading zero. *)
val valid_implementation : string -> bool

(** Validate the implementation identities and the schemas, and build both the
    evaluator registry and the rule dispatch table from the same explicit list
    of backends. A rule is a native of [build.native]: a rule whose name the
    language accepts for no native ([Sexp_eval.native_name]) is refused, as one
    named [glob] or [target] is. *)
val register : t list -> (Declaration.registry * t Common.Map.t, string) result
