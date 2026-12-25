(* The reaper under which the harness starts every request (system/test-cli/docs/verification.md,
   "The listing after a request"): a process of the harness that is the child subreaper of what it
   starts. A process that a command left is then a descendant of the reaper, whatever session or
   group it made and whichever of its parents have ended. *)

type command = {
  program : string;  (* started by this path, which is absolute *)
  arguments : string list;  (* those after the program *)
  environment : string list;  (* "NAME=VALUE", the whole of it *)
  directory : string;
  stdin : Unix.file_descr;
  stdout : Unix.file_descr;
  stderr : Unix.file_descr;
  ignored : int list;
  (* The signals that it inherits ignored, as [Sys.sigchld]. Every other has its default action,
     and none is blocked. *)
}

type t

(* Start the command, or the tracer of the command, in a process group of its own and with no
   descriptor but the three. Raises [Unix_error] with the call that failed and its argument when
   the program could not be started; nothing is then left. The caller closes its own copies of the
   descriptors. The program is killed if the harness ends before [release]; what it left is not. *)
val start : command -> t

(* The process that [start] started: the command, or its tracer. *)
val started : t -> Host_process.identity

(* The command under a tracer that was started: the first process that the started one creates,
   looked for every 20 ms. [None] when it has none at [until]. *)
val traced : t -> until:Host_clock.instant -> Host_process.identity option

type ending = {
  status : Unix.process_status;
  at : Host_clock.instant;  (* when the reaper collected it *)
}

(* How the started process ended; [None] when it has not at [until]. It may be asked again. *)
val wait : t -> until:Host_clock.instant -> ending option

(* The descendants of the reaper that live, the started process included while it does. When the
   process of the command has ended: what it left, and its tracer. *)
val descendants : t -> Host_process.t list

(* The same without the started process: what lives beside the command or beside its tracer. *)
val others : t -> Host_process.t list

(* End every descendant with SIGKILL, each by a descriptor after its identity was checked, until
   none lives; the result is each process that was sent the signal. Fails when one still lives at
   [until]. *)
val end_descendants : t -> until:Host_clock.instant -> Host_process.t list

(* End the reaper. Fails, and leaves it, while it has a descendant that lives: what a request left
   is looked at before it is let go. After it, no function of this file but [started] is of use. *)
val release : t -> unit

(* [run command ~grace_ms f] starts the command and applies [f]. Whatever [f] does, what is left is
   ended, within [grace_ms], and the reaper released. When [f] returned, anything left is a
   failure, which describes each process; when [f] raised, that exception is raised again. *)
val run : command -> grace_ms:int -> (t -> 'a) -> 'a
