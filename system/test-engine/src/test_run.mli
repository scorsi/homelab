(** A test run: one test program, run once under supervision, and its class ([docs/runs.md]).

    This module knows nothing of what a test program is or tests, of the store or of the
    common language. The scenario runner is one test program; an executable of a test native to
    a language may be another. *)

(** {1 The run} *)

(** A file that the caller places in [RUN/in]: its path there and whether its owner may execute
    it. *)
type input = { path : string; executable : bool }

(** The fields of a run. None has a default. *)
type fields = {
  program : string;  (** the path of the input that is started *)
  arguments : string list;  (** after the name under which the program is started *)
  inputs : input list;
  environment : (string * string) list;  (** names and values, in this order *)
  deadline_ms : int;
  memory_bytes : int;  (** the soft limit of the data size of the program's process *)
  states_class : bool;  (** whether the program writes a result statement *)
  result_files : string list;  (** names in [RUN/out], besides [statement] *)
}

(** A run whose fields were checked. *)
type t

(** [make fields] checks the fields in the order of the reference ("The test run") and gives
    the first refusal, a text of its table. It reads no file. *)
val make : fields -> (t, string) result

val fields : t -> fields

(** {1 What was observed} *)

(** How supervision ended. A signal is its number on the system. *)
type ending =
  | Refused of string  (** a step of the command failed before the holder existed *)
  | Lost of string
      (** there is no outcome that counts: the holder did not end as it must, or a step of the
          command failed once the holder existed *)
  | Failed of string  (** a call of the holder or of the supervisor failed *)
  | Not_started of string
      (** a call made for the program failed, or the program ended before its [execve] *)
  | Deadline
  | Exited of int
  | Signaled of int

(** The statement of a program that states its class. *)
type statement =
  | Not_read  (** the run does not say that the program states its class, or the ending is
                  neither [Exited] nor [Signaled] *)
  | Missing
  | Unreadable of string
  | Malformed of string  (** the message of [Test_statement.parse] *)
  | Stated of Test_statement.t

(** A declared result file. *)
type result_file =
  | Present of string
      (** a regular file, at this absolute path, reached without a link and opened to read *)
  | Absent  (** also every result file of a run that was refused before it started *)
  | Not_regular  (** something else, or a symbolic link in the way *)
  | Unreadable of string  (** the diagnostic of the call that could not look at it *)

(** {1 Classification} *)

(** The classes of a run that existed. [unavailable] is decided before a run exists. *)
type class_ = Pass | Failure | Infrastructure_error | Timeout

(** [classify run ending statement result_files] is the class of the run and its reason, by the
    first row of the table of the reference that applies. It is a function of its arguments: it
    reads nothing. [result_files] has one element for each name of the run, in order, the name
    first.

    Raises [Invalid_argument] when [result_files] does not have the names of the run in their
    order; when [statement] is not [Not_read] although the run does not say that the program
    states its class, or although the ending is neither [Exited] nor [Signaled]; and when it is
    [Not_read] for a program that states its class and whose ending is [Exited] or
    [Signaled]. *)
val classify :
  t -> ending -> statement -> (string * result_file) list -> class_ * string option

(** {1 Running} *)

(** The result of a run. The paths are absolute and lie in the run directory: they are valid
    until [Test_work.remove]. [stdout] and [stderr] are absent when the file was not created,
    is no longer at its name when the run has ended, or could not be given its mode back. *)
type result = {
  class_ : class_;
  reason : string option;
  ending : ending;
  statement : statement;
  stdout : string option;
  stderr : string option;
  result_files : (string * result_file) list;
}

(** [run directory run] runs the program of [run] in [directory], whose inputs the caller has
    placed, under a holder and a supervisor, and returns once no process of the run is left:
    the sequence C1 to C17 of the reference.

    It never raises for what the system or the program does: every failure is the
    [Infrastructure_error] of the result, with the diagnostic of the reference as its reason.
    The run directory is left for the caller, which takes what it wants from the paths of the
    result and then calls [Test_work.remove].

    The calling process forks: it must be one thread that never spawned a domain, and it must
    not ignore [SIGCHLD]. Its buffered output is not flushed here; the holder and the supervisor
    end with [Unix._exit], write nothing to its streams and run no handler of its signals.

    Raises [Invalid_argument] for a run directory that was removed, or that [run] was already
    called on, whatever that call returned.

    {b An exception that a signal handler of the caller raises during the call leaves [run]
    only once the run is ended}: the holder is killed, every process of the run is waited for
    and what was opened is closed, with every signal blocked, then the exception is raised
    again. Nothing is classified; the run directory is left for [Test_work.remove]. One
    descriptor may stay open until the caller ends: that of a call that had just returned when
    the handler raised. {b A handler must not raise [Unix.Unix_error]}, which is taken for the
    failure of the call during which it ran. *)
val run : Test_work.run -> t -> result
