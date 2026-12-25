(* A run whose program lives until it is told to finish, its command asleep in the wait of C10,
   and the listing of its processes from its supervision record. *)

type t = {
  session : Supervision_tools.session;
  work : string;
  out : string;
  record : string;  (* the bytes of RUN/supervision *)
  command : Host_process.identity;
  holder : Host_process.identity;
  supervisor : Host_process.identity;
  program : Host_process.identity;
  listing : string;  (* one line for each process of the run *)
}

(* Starts the driver on [dir]/work, which exists, with the fixture [kind], waits until the whole
   run lives, requires that the listing finds each process where runs.md says and with the
   signals that it says, and applies the function, which ends the run and calls [ended_with] or
   [Supervision_tools.join]. *)
val with_run :
  Supervision_tools.t -> dir:string -> kind:string -> ?rules:Reader.rule list ->
  (t -> 'a) -> 'a

(* The listing made again. *)
val list_again : t -> string

(* Tell the program to finish; [work] when the directory was renamed. *)
val finish : ?work:string -> t -> unit

(* Wait for the driver: its status and the class that it printed. *)
val ended_with : t -> int -> string option -> unit

(* Send a signal to one of the processes, by its descriptor. *)
val signal : Host_process.identity -> int -> unit

(* A mask of signals of /proc/PID/status: "SigBlk" and the like. *)
val mask : int -> string -> int
