(** The native interface [test.native] ([docs/native-interface.md]) and the capabilities that
    its operations work on.

    The interface holds no state: an operation finds what it needs in the capability that it
    is given. A host that makes no {!session} hands no capability, and every operation of the
    interface is then unreachable: that is how the test command loads a scenario namespace
    while it plans. *)

(** The namespace [test.native] with its eleven natives. *)
val interface : Sexp_eval.interface

(** {1 A session}

    What the capabilities of one run share: the backend, the report and the clock. *)

type session

(** What ended an evaluation that is not an outcome of the language: an environment that was
    lost. The exception passes through the evaluator as a defect of a native does: no [catch]
    sees it and no [finally] runs. *)
exception Lost of { environment : string; start : int; diagnostic : string }

(** [session ~budget ~opened ~report ~now ~soft_deadline_ms ~staging ~streams] is a session.

    - [budget] is the budget of the evaluation, which the operations ask for the cancellation
      when the soft deadline ends one of them.
    - [opened] is the backend of the run.
    - [now] is the runner's clock, in milliseconds.
    - [staging] is an absolute path under [RUN/work]: an empty directory in which the session
      stages the directories that a [start] receives.
    - [streams name] is the two descriptors, opened to append, of the stream files of an
      environment: standard output, then standard error. *)
val session :
  budget:Sexp_budget.t ->
  opened:Test_backend.opened ->
  report:Test_report.writer ->
  now:(unit -> int) ->
  soft_deadline_ms:int ->
  staging:string ->
  streams:(string -> Unix.file_descr * Unix.file_descr) ->
  session

(** The capability of an environment of the scenario, of the log and of the clock. Each call
    makes a new capability. *)
val environment : session -> string -> Sexp_value.t
val log : session -> Sexp_value.t
val clock : session -> Sexp_value.t

(** Tells the session that the soft deadline came: it writes the [soft-deadline] event, once,
    and asks the budget for the cancellation with the grace given. A signal handler may call
    it. *)
val soft_deadline : session -> grace_ms:int -> unit

(** Whether the soft deadline came. *)
val soft_deadline_came : session -> bool

(** Revokes every capability that the session made or that its operations gave. *)
val revoke_all : session -> unit
