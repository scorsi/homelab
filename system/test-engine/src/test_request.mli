(** A request, end to end ([system/test-cli/docs/cli.md], "A request"): planning, then for each
    run a lookup in the index of passes and, on a miss, a run under supervision. A run of a
    scenario by name is made without a lookup and is not kept. *)

(** What the configuration of the test command states
    ([system/test-cli/docs/cli.md], "Configuration"). *)
type configuration = {
  limits : Test_projects.limits;
  language_library : string;
  namespace_projects : string list;
  capabilities : (string * bool) list;  (** each stated capability: its name, whether present *)
  hidden_paths : string list;
}

(** The options of a request beyond those that {!Test_plan.request} holds: the index of passes
    and the output directory, both absolute paths. *)
type places = { passes : string; out : string }

(** What became of a run of the request. *)
type outcome =
  | Hit
  | Ran of Test_run.class_ * string option  (** the class and its reason *)
  | Unavailable of string  (** the capability that is stated absent *)

(** [run ~runner configuration request places labels] makes the request of the reference, from
    the lock of the work directory to its release: the steps 2 to 7. It writes one line for
    each run on standard output and its diagnostics on standard error, and gives the exit
    status: [0] when every run is a hit or a pass; [2] when it refuses the request with the
    code [usage] or [config], for [--out], a capability that is not stated or a host path; [1]
    otherwise.

    The caller has read the command line and the configuration, and checked what the reference
    gives to the command: the form of each option and of each label, and the paths that must
    be outside one another. It must be one thread that never spawned a domain, leave [SIGCHLD]
    at its default action, and have flushed what it buffered for its two streams.

    When a run directory could not be removed, the work directory is not released: its lock
    lasts until the process ends. The request removes the run directory once when it ends,
    whatever ended it, and releases only when it then finds nothing at [WORK/run].

    {b It refuses by itself, before the lock and before anything is created or removed}, a
    [work], a [passes] or an [out] that leads to [/], and a work directory that holds an entry
    other than [run], [requests] and [package]: the request removes whatever is at [WORK/run].
    Both are [usage] refusals, status [2]. No caller needs to make these checks.

    It never raises for what the system, the two programs or a test does. *)
val run :
  runner:Test_plan.runner ->
  configuration ->
  Test_plan.request ->
  places ->
  string list ->
  int

(** The line of a run, with its line feed: [VERB LABEL TEST KEY], and the capability after
    one more space for [unavailable]. A run without a key, of a scenario by name, has the word
    [by-name] in its place. *)
val line : outcome -> label:string -> test:string -> Test_key.t option -> string
