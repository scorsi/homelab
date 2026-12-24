(** The contract of a backend ([docs/backends.md]): what provides environments to the runner.

    A backend is a value of {!t}. The runner is linked with the list of those it contains; the
    declaration of a run names one. Every function is called by one thread, one call at a
    time, and never raises for what the system or a command does: it returns a {!failure}. *)

(** {1 What a backend is given} *)

(** What a backend is opened on, for one run. *)
type context = {
  run : string;
      (** the absolute path of the run directory, with no symbolic link in any component, of
          which a command sees nothing but its environment *)
  directory : string;
      (** an absolute path under [RUN/work], likewise: an empty directory that is the
          backend's own *)
  contents : string -> string option;
      (** for an environment name, the absolute path of the directory of its contents; none for
          an environment without any *)
  hidden : string list;  (** the host paths, strictly ascending bytewise *)
}

(** A command, as [run] of the native interface checked it. *)
type command = {
  arguments : string list;  (** one or more; the first is also the path of the program *)
  directory : string;  (** an environment path *)
  environment : (string * string) list;  (** exactly this, in bytewise order of names *)
  input : string;  (** the bytes of standard input, possibly none *)
}

(** {1 What a backend answers} *)

(** How a command ended. A signal is its number on the system. *)
type ending = Exited of int | Signaled of int

(** A call that cannot be done as asked; the environment is as it was. *)
type refusal =
  | Exists of string
      (** [start]: the path given for a staged directory is in the contents, or below a file
          of them *)
  | No_directory  (** [export] *)
  | Not_copied of string  (** [export]: the path, inside the directory, of what is no file,
                              directory or symbolic link *)
  | No_access of string
      (** [read], [export]: permissions close what is to be read. For [read], the path asked;
          for [export], the path inside the directory, [.] for the directory itself and for
          what leads to it *)
  | Not_started of string  (** [run]: the system's message *)
  | No_file  (** [read]: nothing there, or a component that is no directory *)
  | Not_a_file  (** [read] *)
  | Too_large of int  (** [read]: the size of the file *)

type failure =
  | Refused of refusal
  | Expired  (** [until] came; what the call had started is ended *)
  | Lost of string
      (** the environment cannot be used any more: a diagnostic, on one line. Never for what
          a command did to the files of its environment: that is a refusal *)

(** {1 The contract} *)

(** A started environment. [until] is a time of [Test_linux.monotonic_time]: a function does
    not go on past it, and returns [Expired] when it is not done, once it has ended what it
    had started. Called with [until] in the past, each of the five functions that take it
    returns [Expired] and starts nothing. {b A result says that [until] had not come when the
    work was done}: [start], [run], [read] and [export] look at the time a last time, after
    everything else, and return [Expired] when it has come, although the work is whole. A call
    of the system that a signal interrupts is made again. *)
type environment = {
  run :
    command ->
    stdout:Unix.file_descr ->
    stderr:Unix.file_descr ->
    until:float ->
    (ending, failure) result;
      (** runs the command to its end. The backend writes the two streams of the command to
          the two descriptors, which the command never holds; it neither reads nor closes
          them. Every process that the command started is ended before the function
          returns *)
  read : string -> max:int -> until:float -> (string, failure) result;
      (** the bytes of the regular file at an environment path, of at most [max] bytes *)
  export : string -> into:string -> until:float -> (unit, failure) result;
      (** copies the directory at an environment path to the new host directory [into] *)
  stop : until:float -> (unit, failure) result;
      (** ends the environment; nothing is called on it afterwards, whatever this returns *)
}

(** A backend opened for one run. *)
type opened = {
  start :
    name:string ->
    directories:(string * string) list ->
    until:float ->
    (environment, failure) result;
      (** a new environment of the contents of [name], with each staged directory, an absolute
          host path, at its environment path; the staged directories are the backend's from
          the call on *)
}

(** A backend. [name] and [capability] are names of the formats. [open_] prepares one run,
    starts nothing and waits for nothing; its error is a diagnostic, on one line. *)
type t = { name : string; capability : string; open_ : context -> (opened, string) result }

(** Whether the names of the backends are names and differ: the error names the first backend
    at fault, [invalid backend name "NAME"], [invalid capability name "NAME" of backend NAME]
    or [backend NAME is given twice], ["NAME"] being the text as OCaml's [%S] prints it. *)
val check : t list -> (unit, string) result
