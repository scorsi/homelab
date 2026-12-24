(** A request, end to end ([system/test-cli/docs/cli.md], "A request"): planning, then for each
    run a lookup in the index of passes and, on a miss, a run under supervision. *)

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
    the lock of the work directory to its release. It writes one line for each run on standard
    output and its diagnostics on standard error, and gives the exit status: [0] when every run
    is a hit or a pass, [1] otherwise.

    It never raises for what the system, the two programs or a test does. *)
val run :
  runner:Test_plan.runner ->
  configuration ->
  Test_plan.request ->
  places ->
  string list ->
  int

(** The line of a run, with its line feed: [VERB LABEL TEST KEY], and the capability after
    one more space for [unavailable]. *)
val line : outcome -> label:string -> test:string -> Test_key.t -> string
