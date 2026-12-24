(** The work directory and its run directory ([docs/runs.md], "The work directory", "The run
    directory", "Waiting for the supervisor", "Removal").

    A work directory is used by one command at a time and holds at most one run directory,
    [WORK/run]. Every error is a text of the reference, without anything before it. Nothing
    here starts a process. *)

(** A work directory whose lock the command holds. *)
type t

(** [acquire path] resolves and opens the work directory, takes its lock, waiting for it as
    long as another command holds it, then removes the run directory that a command that was
    killed left there, after {!wait_for_supervisor}.

    The error is the first refusal of the reference, in its order: a path that is not absolute,
    a path that cannot be resolved or opened, a lock that cannot be taken, a directory that was
    replaced while the lock was waited for, a stale run directory that cannot be removed. After
    an error the lock is not held and nothing was created. *)
val acquire : string -> (t, string) result

(** [WORK]: the path given to {!acquire}, with its symbolic links resolved. *)
val path : t -> string

(** Gives the lock back and closes the directory. Raises [Invalid_argument] while the work
    directory has a run directory that {!prepare} made and {!remove} did not remove, and for a
    work directory that was released already. *)
val release : t -> unit

(** A run directory that {!prepare} made, until {!remove}. *)
type run

(** [prepare work] creates [RUN] with [RUN/in], [RUN/work] and [RUN/out], empty.

    The error is [command: mkdir PATH: MESSAGE]. What was created is then removed, as {!remove}
    does; when that fails too its text follows, after [; ], and the work directory has no run
    directory for this module, although [WORK/run] exists.

    Raises [Invalid_argument] when the work directory has a run directory already, or was
    released. *)
val prepare : t -> (run, string) result

(** The work directory of a run directory. *)
val work : run -> t

(** [RUN], an absolute path. *)
val run_path : run -> string

(** [RUN/in], an absolute path: where the caller places the inputs of a run before
    [Test_run.run]. *)
val inputs : run -> string

(** [RUN], open, for [Test_run]. The descriptor is closed by {!remove}. *)
val descriptor : run -> Unix.file_descr

(** [remove work] removes the run directory of the work directory: it waits for the supervisor
    that its supervision record names, then removes everything under [WORK/run], following no
    symbolic link, crossing no mount and reading every directory to its end, then the directory
    itself. With no run directory it does nothing.

    The error is the first failure of the reference; what was removed stays removed, and the
    work directory still has its run directory: a later {!remove}, or the next {!acquire},
    starts again. After [Ok ()] every value of {!run} of this work directory is invalid: a
    function given one raises [Invalid_argument]. *)
val remove : t -> (unit, string) result

(** [wait_for_supervisor directory] is given an open run directory and waits for the end of the
    supervisor that its supervision record names, which it kills first: steps 1 to 6 of the
    reference. It returns at once when the file is no complete record, when the record is of
    another boot, or when its process no longer exists or is another.

    The error is [RUN/supervision: unknown supervision version V], or the diagnostic of a
    failed call. *)
val wait_for_supervisor : Unix.file_descr -> run_path:string -> (unit, string) result

(** A supervision record ([docs/formats.md], "Supervision record"). The numbers of the
    namespaces are those of the texts [pid:[N]], [user:[N]] and [ipc:[N]]. *)
type supervision = {
  boot : string;
  holder : int;
  supervisor : int;
  supervisor_start : string;
  pid_namespace : string;
  user_namespace : string;
  ipc_namespace : string;
}

(** How the bytes of [RUN/supervision] read. *)
type supervision_file =
  | Record of supervision
  | No_record  (** empty, cut short, or anything else that is not a record *)
  | Other_version of string  (** the number after [test-supervision] and one space *)

(** The bytes of a record, and what bytes read as. [read_supervision (print_supervision r)] is
    [Record r]. [print_supervision] raises [Invalid_argument] for a field that the format
    refuses. *)
val print_supervision : supervision -> string
val read_supervision : string -> supervision_file
