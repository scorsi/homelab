(** A request, end to end ([system/test-cli/docs/cli.md], "A request"): planning, then for each
    run a lookup in the index of passes and, on a miss, a run under supervision. A run of a
    scenario by name is made without a lookup and is not kept. *)

(** What became of a run of the request. *)
type outcome =
  | Hit
  | Ran of Test_run.class_ * string option  (** the class and its reason *)
  | Unavailable of string  (** the capability that is stated absent *)

(** [run ~runner configuration ~workspace labels] makes the request of the reference: the steps 2 to
    7. [workspace] is the absolute path of the root, in which no link is left; without a label the
    request asks every scenario that is asked with the workspace. It writes the lines and the
    diagnostics of the request on the two streams, and gives the exit status: [0] when every run
    is a hit or a pass; [2] when it refuses the request with the code [config]; [1] otherwise.

    The caller has read the command line and the configuration, and checked the form of each label
    and of each line. It must be one thread that never spawned a domain, leave [SIGCHLD] at its
    default action, and have flushed what it buffered for its two streams.

    {b The request removes what is at [run], [out] and [trace] in the work directory.} It looks by
    itself at the rules of the paths and at what the work directory holds, before it takes the
    lock, and again once it holds it and before it removes anything. After a refusal of either
    look, what was there is as it was found. No caller needs to make these checks.

    When a run directory could not be removed, the work directory is not released: its lock
    lasts until the process ends. The request removes the run directory once when it ends,
    whatever ended it, and releases only when it then finds nothing at [WORK/run].

    It never raises for what the system, the two programs or a test does. *)
val run :
  runner:Test_plan.runner -> Test_configuration.t -> workspace:string -> string list -> int

(** The line of a run, with its line feed: [VERB LABEL TEST KEY], and the capability after
    one more space for [unavailable]. A run without a key, of a scenario by name, has the word
    [by-name] in its place. *)
val line : outcome -> label:string -> test:string -> Test_key.t option -> string
