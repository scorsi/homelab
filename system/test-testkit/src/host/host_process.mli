(* The processes of the host, read from /proc. A process that ends while it is read is not a
   failure: it is absent from what is returned. *)

(* A process: its number and its start time (field 22 of /proc/PID/stat, in clock ticks since the
   boot). The kernel gives a number again; the two together name one process. *)
type identity = { pid : int; start : int }

type t = {
  identity : identity;
  parent : int;  (* 0 when it has none that this harness can see *)
  group : int;
  session : int;
  name : string;  (* the kernel's short name of the program *)
  state : char;
  ended : bool;  (* terminated and not collected by its parent: it no longer lives *)
}

(* The process that has this number now, ended or not. *)
val read : int -> t option

(* The process of this identity, while the kernel still knows it. *)
val find : identity -> t option

(* Whether it exists and has not ended. *)
val lives : identity -> bool

(* Look every 20 ms, until [until], for the end of the process. *)
val wait_end : identity -> until:Host_clock.instant -> unit Host_clock.seen option

(* Every process of /proc, in the order of their numbers, those that have ended included. *)
val all : unit -> t list

(* The processes that live and that this one created, directly or not, by their parent numbers;
   without itself. The listing is made again until two in a row agree, so that a process whose
   parent ended meanwhile is not missed; of a tree that keeps changing the tenth is given. An
   empty listing is always one of two. Fails when the process does not exist: its listing would
   be empty for no reason. *)
val descendants : identity -> t list

(* Those of them whose parent is this process. *)
val children : identity -> t list

(* The arguments of the process, the program first; none when it has ended or is of the kernel. *)
val command_line : identity -> string list

(* One line for a diagnostic: its number, start time, parent, session, state and arguments. *)
val describe : t -> string

type signalled =
  | Sent
  | Ended  (* no process has the number, or the process has ended: nothing was sent *)
  | Another of identity  (* the number is now that of this process: nothing was sent *)

(* Send a signal ([Sys.sigkill] and the like) to the process: a descriptor of the number is opened,
   then the start time is checked, then the signal is sent through the descriptor. *)
val signal : identity -> int -> signalled
