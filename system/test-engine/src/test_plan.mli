(** Planning and materialization ([docs/planning.md]): from the scenarios that a request names
    to the runs that it makes, each with what it takes in and its key; then the writing of what
    a run takes in into its run directory.

    Planning starts [hlab-build] and [hlab-package] and nothing else: it makes no run
    directory. A failure is a diagnostic of the reference, which the command writes. *)

(** {1 What planning is given} *)

(** The declaration of a run, as the runner reads it
    ([system/test-runner/docs/formats.md], "Declaration of a run"). *)
type declaration = {
  backend : string;
  environments : string list;
  grace_ms : int;
  limits : Test_file.limits;
  namespace : string;
  scenario : string;
  soft_deadline_ms : int;
  test : string;
}

(** The runner's side ([docs/planning.md], "The runner's side"): what the program that
    assembles the test command gives of the runner that it is linked with. *)
type runner = {
  interface : Sexp_eval.interface;  (** the natives that scenario namespaces are loaded with *)
  handed : string list;  (** the parameter names that the runner hands itself *)
  backends : (string * string) list;  (** each backend: its name, its host capability *)
  declaration : declaration -> string;  (** the bytes of [declaration.sexp] *)
  host_paths : string list -> string;  (** the bytes of [host-paths] *)
  module_path : string -> string;  (** the path, under the inputs, of a namespace's source *)
}

(** The paths of a request: the workspace, and what the lines of the configuration name. Planning
    passes them on, unchanged, to the two programs, but [configuration], which it only names
    in a diagnostic. *)
type request = {
  configuration : string;
      (** the configuration of the test command: named by a [config] diagnostic, never read *)
  workspace : string;
  hlab_build : string;
  build_config : string;
  hlab_package : string;
  package_config : string;
  store : string;
  index : string;  (** the engine's action index: never opened here *)
  scratch : string;
  work : string;  (** [WORK], which the command holds *)
}

(** The execution trace that the two programs are given: [WORK/trace]. *)
val trace : request -> string

(** {1 What planning gives} *)

(** What a file of the inputs is written from. *)
type source = Artifact of Cas_ref.blob | Bytes of string

(** A file of the inputs of a run: its path under the inputs, its executable flag and its
    content. *)
type file = { path : string; executable : bool; source : source }

(** A root of the inputs of a run: the directory, under the inputs, that a candidate is
    installed as, the candidate and its package nodes. *)
type root = { directory : string; candidate : Cas_ref.node; packages : Cas_ref.node list }

(** A run that the request may make: the test of a scenario.

    - [capability] is the host capability of the scenario's backend.
    - [program], [deadline_ms], [memory_bytes] and [result_files] are those of the run
      ([docs/test-files.md], "From a scenario to its runs"); its arguments and its environment
      are empty, and its program states its class.
    - [files] and [roots] are what it takes in, but the host paths; [files] is in bytewise
      order of paths.
    - [key] is the key of the run: none for a scenario [By_name], whose runs are never kept. *)
type planned = {
  scenario : Test_file.scenario;
  test : string;
  capability : string;
  program : string;
  deadline_ms : int;
  memory_bytes : int;
  result_files : string list;
  files : file list;
  roots : root list;
  key : Test_key.t option;
}

(** [plan ~runner ~capabilities ~work index request labels] plans the scenarios of the labels: the
    steps P2 to P7 of the reference. Without a label it plans every scenario [With_workspace] of
    every test file, and writes the line [by-name LABEL] of each other one. [capabilities] is the host capabilities that the
    configuration states, each present or absent. The runs are in the order in which they are
    made: the scenarios in bytewise order of labels, the tests of each in its order.

    Every namespace is loaded before any scenario is checked, and every scenario is checked
    before any test is looked for that no scenario holds. A diagnostic of the code [config]
    has the configuration of the request as its file: nothing is left for the caller to add.

    It writes the lines of the two programs on standard output as they come, creates
    [WORK/requests] and [WORK/package], runs the engine again to locate a refusal of labels at
    its scenario, and opens neither the engine's index nor its scratch directory.

    Raises [Invalid_argument] for a text that is not a label, and [Unix.Unix_error] when the
    wait for one of the two programs fails, which happens to a process that ignores
    [SIGCHLD]: the caller reports it as a failure of the system. *)
val plan :
  runner:runner ->
  capabilities:(string * bool) list ->
  work:Test_work.t ->
  Test_projects.t ->
  request ->
  string list ->
  (planned list, Test_projects.diagnostic) result

(** [remove_directory work name] removes the directory [name] of a work directory, with what it
    holds, when there is one: no link is followed. The error, of the code [system], is a call that
    failed, or an entry that is no directory. *)
val remove_directory : Test_work.t -> string -> (unit, Test_projects.diagnostic) result

(** {1 Materialization} *)

(** [materialize ~runner request store run planned ~host_paths] writes what a run takes in
    under the inputs of a run directory that [Test_work.prepare] made, the host paths among
    them, and gives the run to hand to [Test_run.run]. A root is installed by [hlab-package]
    and then walked.

    The error is [code, text] of the reference: [store], [store-corrupt], [package], [system] or
    [test]. The run directory is left for the caller to remove.

    [host_paths] is the caller's to check: absolute paths of the format of the runner, in
    strictly ascending order, whose file is within its bound. Raises [Invalid_argument]
    otherwise, as the writer of the runner's side does. *)
val materialize :
  runner:runner ->
  request ->
  Store.store ->
  Test_work.run ->
  planned ->
  host_paths:string list ->
  (Test_run.t, string * string) result
