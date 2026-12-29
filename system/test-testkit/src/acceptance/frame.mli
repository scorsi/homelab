(* What every case of the suite `acceptance` needs (docs/checks.md, "acceptance"): the directories
   and the configurations of a request, the request itself under the reaper, what is looked at
   after each one (system/test-cli/docs/verification.md, "What the harness observes by itself"),
   a live run, and the program that stands between the command and the engine.

   Everything here that finds what it does not expect fails the running case ([Suite.fail]). *)

(* The arguments of the suite, in the order of its command line. *)
type inputs = {
  hlab_build : string;
  hlab_package : string;
  test_command : string;
  toolchains : string;
  cas_test_tool : string;
  tracer : string;
  source : string;  (* WORKSPACE, only read *)
}

val inputs : string list -> inputs

(* What the harness remembers of each index of passes: the keys that were published there. *)
type ledger

(* A case, and what its next request is given. A case changes a field for the requests that
   follow with [{ c with ... }]. *)
type case = {
  inputs : inputs;
  directory : string;  (* the case's own, its links followed; everything below is in it *)
  evidence : string;  (* what the harness writes: TAG.out, TAG.err, TAG.syscalls, listings *)
  project : string;  (* corpus-systemtest, in the copy of the workspace *)
  valid_settings : string;  (* the text of the settings that [setup] wrote *)
  ledger : ledger;
  workspace : string;  (* the working directory of the command *)
  settings : string;
  (* The file of the lines of the configuration that name no file and no directory of the case: a
     case edits it. *)
  configuration : string;  (* written by each request: the settings and the lines below *)
  build_config : string;
  package_config : string;
  builder : string;
  packager : string;
  store : string;  (* created; the index and the scratch directory are the case's own too *)
  index : string;
  scratch : string;
  passes : string;
  work : string;  (* made empty *)
  replaced : (string * string) list;  (* the keyword of a line, and its path in place of the above *)
  omitted : string list;  (* the lines that are left out *)
  (* How the command is started. *)
  traced : bool;
  ignored : int list;  (* the signals that it inherits ignored *)
  closed_output : bool;  (* its standard output is a pipe that nobody reads *)
}

(* Lay out the case: a copy of the workspace with the fixture project of
   WORKSPACE/system/test-cli/tests/acceptance/fixtures/ added, the three configurations, a store.
   The settings state the capability present and hide the toolchains. *)
val setup : inputs -> string -> case

(* The settings without the line that hides the toolchains, for a scenario that builds. *)
val show_toolchains : case -> unit

(* The configuration of the next request: the settings, the nine lines, and a line [hidden-path] for
   the directory of its own files and for that of each program. *)
val configuration_text : case -> string

(* Files. *)

val read : string -> string
val write : string -> string -> unit  (* creates or replaces *)
val append : string -> string -> unit
val lines : string -> string list  (* of a text whose last line ends with LF *)
val text : string list -> string

(* Replace, in the file, the one place where [from] is. *)
val edit : string -> from:string -> into:string -> unit

(* "FILE:LINE:COLUMN" of the one line of the file that holds the text, as diagnostics have it. *)
val site : string -> string -> string

(* A line for everything under a directory and for itself: kind, mode, path, and the digest of the
   bytes or the target. Two trees that hold the same have the same lines. *)
val tree : string -> string list

(* Expectations. [evidence] is the file that shows what was seen. *)

val same : string -> expected:string -> string -> evidence:string -> unit
val same_lines : string -> expected:string list -> string list -> evidence:string -> unit
val same_file : expected:string -> string -> unit  (* the bytes of a file *)
val absent : string -> unit
val present : string -> unit  (* a regular file *)

(* Other programs, each under a reaper, in the case's directory with an empty environment. *)

type finished = {
  tag : string;
  status : int;  (* 128 plus the number of the signal that ended it *)
  out : string;
  err : string;
  out_file : string;
  err_file : string;
}

val execute : case -> string -> program:string -> stdin:string -> string list -> finished

(* [execute] that must exit with 0 and an empty standard error. *)
val succeed : case -> string -> program:string -> stdin:string -> string list -> finished

(* `hlab-build build` of targets, without the test command; the directory of the outputs. *)
val build : case -> string -> string list -> string

(* "b3:HEX" of the bytes of a file, and "blob,SIZE,b3:HEX". *)
val digest : case -> string -> string
val reference : case -> string -> string

(* The object of the store that holds the bytes of a file; it may be absent. *)
val object_of : case -> string -> string

(* Requests. The tag names a request within its case, once. *)

type result = {
  finished : finished;
  arguments : string list;  (* of the command *)
  output : string;  (* a copy of WORK/out; absent when the request took no work directory *)
  trace : string;  (* a copy of WORK/trace, when there is one *)
  planned : int option;  (* the N of the line [planned N] *)
  runs : Format_command.output list;  (* the lines of the runs that were asked, in order *)
  events : Reader.event list;  (* the trace of its system calls; none when it was not traced *)
  elapsed_ms : int;  (* from its start to its end *)
}

(* The request of these labels, started in the workspace with the configuration of the case, which it
   writes. Before it starts, every line of the configuration under which something is locked, made
   or removed is resolved, and one that is not below the case's directory fails the case: the
   command is not started. After it, whatever its ending: no process that it left, no mount or
   namespace added, exactly the files that its lines account for in the work directory, in the index
   of passes, its parent and the case's directory, and, when it was traced, nothing that the
   command, the holder or the supervisor created elsewhere. *)
val request : case -> string -> string list -> result

(* The same with these arguments as they are, from the first, and the files as they are. *)
val raw : case -> string -> string list -> result

val expect_status : result -> int -> unit

(* The exact lines of the standard error. *)
val diagnostics : result -> string list -> unit

(* The exact runs, each "VERB LABEL TEST" or "unavailable LABEL TEST CAPABILITY", and their keys. *)
val runs : result -> string list -> unit
val keys : result -> string list

(* OUT/PROJECT/SCENARIO/TEST, in the copy. *)
val directory_of_run : result -> label:string -> test:string -> string

(* The exact files of the directory of a run; its exact statement. *)
val result_files : string -> string list -> unit
val statement : string -> class_:string -> reason:string option -> unit

(* The report of the directory of a run. *)
val report : string -> Format_report.t

(* That the report holds the log message. *)
val logged : string -> string -> unit

(* Refused before anything was removed: status 2, the one line "error DIAGNOSTIC", nothing on
   standard output, the work directory as it was and nothing of a run. *)
val refused : case -> result -> string -> unit

(* Refused by planning, or after it: no run in the output, no index of passes made. *)
val nothing_planned : case -> result -> unit

(* No build action was run: neither a line of one nor a record in the engine's trace. *)
val no_actions : result -> unit

type step =
  | Child of string  (* "build", "package", "holder", or the path of another program *)
  | Made_run_directory
  | Executed_runner

(* What a traced request started, in the order in which the command did it, and the runners last.
   It fails when the command opened anything of the engine's index, scratch directory or trace. *)
val steps : case -> result -> step list -> unit

(* A live run. *)

type live

(* [during c tag labels ~killed f]: the request, with [f] applied while it runs; what is left is
   ended if [f] fails. [killed] says that [f] ends the command itself: the run directory then may
   stay, and [f] is what judges the processes that live after it. *)
val during : case -> string -> string list -> killed:bool -> (live -> 'a) -> result * 'a

(* The process of the command; an instant by which the harness gives the request up. *)
val command : live -> Host_process.identity
val limit : live -> Host_clock.instant

(* What lives now of the request, in whatever session or group: every descendant of the reaper but
   the tracer, the command included while it lives. For [f] only. *)
val beside : live -> Host_process.t list

(* The files of the live run: WORK/run. *)
val run_directory : live -> string

type role = Cli | Holder | Supervisor | Runner | Helper | First | Command | Background

type snapshot = {
  processes : (role * Host_process.identity) list;
  record : string;  (* the bytes of WORK/run/supervision *)
  namespaces : string list;  (* those that are not the harness's own; held until [gone] *)
  held : Unix.file_descr list;
}

(* Wait until the runner calls the procedure of the test; the processes down to the runner. *)
val at_runner : live -> snapshot

(* Wait until the command of the fixture `gate-command` waits, with its two lines written, and
   make its two pipes; every process, [Background] being the shell that it leaves behind.
   [after] is the record of an earlier run of the same work directory, which is not this one. *)
val at_gate : live -> after:string option -> snapshot

(* Let the fixture's command go on. *)
val release_gate : live -> unit

val process : snapshot -> role -> Host_process.identity

(* Kill it, by a descriptor, once its identity is checked; the instant just before. *)
val kill : snapshot -> role -> Host_clock.instant

(* No process of the snapshot lives and none is in a namespace of it. The namespaces are let go. *)
val gone : snapshot -> unit

(* After a request: the lock of the work directory is free, WORK/run is not there, WORK/package is
   empty and nothing is mounted. [request] has looked at the rest. *)
val nothing_left : case -> unit

(* Whether a process holds a lock on the directory, as flock(2) takes it: /proc/locks. *)
val locked : string -> bool

(* The program between the command and hlab-build: this executable under another name. *)

type proxy

type change =
  | Quiet  (* the engine's standard output goes to a file *)
  | Trace of string  (* the engine is given this --trace *)
  | Refuse of string  (* the engine is not started: this line on standard error, and status 1 *)
  | Replace_source of { file : string; from : string; into : string }
  | Remove_object of string
  | Corrupt_object of string
  | Replace_artifact of { label : string; artifact : string; reference : string }

(* A directory of the case with a copy of this program's distribution, the launcher being named
   `hlab-build-proxy`. *)
val proxy : case -> string -> proxy

(* The path to give as [builder]. *)
val program : proxy -> string

(* What the next starts do: all but the first three once the engine exited with 0. *)
val plan : proxy -> change list -> unit

(* What it was given since [plan], one line for each: "argument TEXT", "environment NAME=VALUE",
   "stdin PATH", as OCaml writes a string. *)
val recorded : proxy -> string list

(* The same for a start by the harness with these arguments, an empty environment and /dev/null:
   the launcher is a script, whose shell adds variables of its own to an empty environment. *)
val recorded_of_nothing : case -> proxy -> string list -> string list

(* The program itself, started by a path whose last name is `hlab-build-proxy`, with the arguments
   that follow; its exit status. *)
val proxy_main : string list -> int
