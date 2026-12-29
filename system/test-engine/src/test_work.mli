(** The work directory and its run directory ([docs/runs.md], "The work directory", "The run
    directory", "Waiting for the supervisor", "Removal").

    A work directory is used by one command at a time and holds at most one run directory,
    [WORK/run]. Every error is a text of the reference, without anything before it; that of
    {!acquire} has its code beside it. Nothing here starts a process. *)

(** A work directory whose lock the command holds. *)
type t

(** [acquire ~check path] resolves and opens the work directory, takes its lock, waiting for it as
    long as another command holds it, calls [check] with {!directory} and {!path}, then removes
    the run directory that a command that was killed left there, after {!wait_for_supervisor}.
    That wait may be long: after it, and before anything is removed, the directory is looked at
    again and [check] is called again.

    The error is the first refusal of the reference, in its order: a path that is not absolute,
    a path that cannot be resolved or opened, a lock that cannot be taken, a directory that was
    replaced while the lock was waited for, what [check] refuses, a stale run directory that
    cannot be removed. It is a code and a text: those that [check] gave, or [work] and a text of
    the reference. After an error the lock is not held and nothing was created; after one of
    [check], nothing was removed either. *)
val acquire :
  check:(Unix.file_descr -> string -> (unit, string * string) result) -> string -> (t, string * string) result

(** [WORK]: the path given to {!acquire}, with its symbolic links resolved. *)
val path : t -> string

(** The work directory, open: what the lock is held on. What is removed or made there is so by this
    descriptor, and not by {!path}, at which another directory may have been put. *)
val directory : t -> Unix.file_descr

(** Whether {!path} still is that directory: for whoever gives the path to another program. The
    error is [WORK changed while its lock was held]. *)
val still_there : t -> (unit, string) result

(** Gives the lock back and closes the directory. Raises [Invalid_argument] while the work
    directory has a run directory that {!prepare} made, in whole or in part, and {!remove} did
    not remove, and for a work directory that was released already. *)
val release : t -> unit

(** A run directory that {!prepare} made, until {!remove}. *)
type run

(** [prepare work] creates [RUN], opens it, and creates [RUN/in], [RUN/work] and [RUN/out],
    empty.

    The error is [command: mkdirat PATH: MESSAGE] or [command: openat2 RUN: MESSAGE]. What was
    created is then removed, as {!remove} does; when that fails too its text follows, after
    [; ], and the work directory has a run directory, of which no {!run} was given: {!remove}
    tries again, and {!release} and a second [prepare] raise until it succeeded.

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

(** [remove work] removes the run directory of the work directory: it waits, for 10 seconds at
    most, for the supervisor that the record of [RUN/supervision] names, when that file is a
    regular file that can be read and holds a complete record of this version, then removes
    everything under [WORK/run], following no symbolic link, crossing no mount and reading
    every directory to its end, then the directory itself. With no run directory it does
    nothing; one that a failed {!prepare} left in part is a run directory. Nothing that a test
    program left in the run directory stops it.

    The error is the first failure of the reference; what was removed stays removed, and the
    work directory still has its run directory: a later {!remove}, or the next {!acquire},
    starts again. After [Ok ()] every value of {!run} of this work directory is invalid: a
    function given one raises [Invalid_argument]. *)
val remove : t -> (unit, string) result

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
  | Other_version of string
      (** the number after [test-supervision] and one space: no record to wait on *)

(** The bytes of a record, and what bytes read as. [read_supervision (print_supervision r)] is
    [Record r]. [print_supervision] raises [Invalid_argument] for a field that the format
    refuses. *)
val print_supervision : supervision -> string
val read_supervision : string -> supervision_file

(** [wait_for_supervisor record ~at_most_ms] waits for the end of the supervisor that a
    supervision record names: steps 2 to 5 of the reference. It kills nothing. It returns at
    once when the record is of another boot, or when its process no longer exists or is
    another. [at_most_ms] bounds the wait of step 5, after which it returns [Ok ()] as well:
    none for the record that a holder gave through the liveness pipe, [Some 10_000] for one
    that was read from [RUN/supervision], which a test program can have written.

    The error is the diagnostic of a failed call. *)
val wait_for_supervisor : supervision -> at_most_ms:int option -> (unit, string) result
