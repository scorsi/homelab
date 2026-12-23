(** The preparation of a candidate ([docs/candidates.md]): the evaluation of package files,
    the runs of [hlab-build], the checks and the writes into the store.

    {b Memory.} [Out_of_memory] never leaves {!prepare}: at every step it is the failure
    [system], [out of memory], and the removal of the private directory is attempted as after
    any other failure. It is not the memory limit of an evaluation, which has a diagnostic of its own.
    An allocation failure that the store reports is a failure [store], with the store's
    message. {!write} and {!run_hlab_build}, called on their own, let [Out_of_memory] through.
    Nothing more is promised: some allocation failures end the process at once, inside the
    store ([hlab-cas.h], CONTENT-ADDRESSED-STORE-ADR-0003) or in the OCaml runtime, which
    raises no exception when a minor collection finds no memory. There is then no result, and
    the private directory may remain, as after a kill. *)

(** What [hlab-package candidate] is asked. Every path is absolute; the limits, the language
    library and the namespace projects are those of the configuration. *)
type request = {
  limits : Package_host.limits;
  language_library : string;
  namespace_projects : string list;
  workspace : string;
  revision : string;
  platform : string;
  hlab_build : string;
  build_config : string;
  store : string;
  index : string;
  scratch : string;
  trace : string;
  work : string;
  labels : string list;
}

(** A failure: the diagnostic of the index or of an evaluation, or [error CODE MESSAGE] with
    one of the codes [package], [build], [store] and [store-corrupt], with [usage] for a [work]
    directory that lies where it may not, or with [system] when the private directory cannot be
    created or removed, for [Out_of_memory], and for a defect of this program that is met while
    the private directory exists. [Unremoved]: a failure, after which the private directory could
    not be removed either: [message] is a second line, with the code [system]. *)
type failure =
  | Diagnostic of Package_host.diagnostic
  | Failed of { code : string; message : string }
  | Unremoved of { failure : failure; message : string }

(** The candidate that is now in the store: the node of each of its packages, the required
    ones included, in bytewise order of labels, and the candidate node. *)
type prepared = { packages : (string * Cas_ref.node) list; candidate : Cas_ref.node }

(** How the engine is run for one consumer: [run ~consumer ~labels ~report] writes the
    artifact report of [labels], asked on behalf of [consumer], to the new file [report]. The
    error is the text of a [build] refusal. *)
type run = consumer:string -> labels:string list -> report:string -> (unit, string) result

(** The run of the reference ("Running the engine"): [hlab-build artifacts] started by its
    path, with exactly the arguments of the reference, an empty environment, [/dev/null] as
    standard input and the standard output and error of this process. *)
val run_hlab_build : request -> run

(** [prepare ?run request] follows the sequence of the reference. [run] defaults to
    [run_hlab_build request]; a test gives another to prepare a candidate from reports that it
    wrote itself.

    Nothing is written into the store before every check has passed. The private directory
    under [request.work] is removed before the function returns, whatever the result, with two
    reserves: a removal that fails is reported, and a process that is killed may leave the
    directory. *)
val prepare : ?run:run -> request -> (prepared, failure) result

(** [write store ~platform ~revision ~named planned] publishes the tree and the node of each
    package of [planned], in its order, then the candidate node of the [named] labels
    ("Writing"). The blobs of the files are in the store already. Raises [Store.Error]. *)
val write :
  Store.store ->
  platform:string ->
  revision:string ->
  named:string list ->
  Candidate_plan.planned list ->
  prepared
