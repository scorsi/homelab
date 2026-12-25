(* A fault at each call of the tables, and a kill at each step of a run. *)

(* The cases of the sites of the seven phases, in the order of the phases and of their tables. *)
val faults : Supervision_tools.t -> Suite.case list

(* The kills at each step, and those that a second process waits for. *)
val kills : Supervision_tools.t -> Suite.case list

(* What the other cases of a run share. *)

type ran = {
  dir : string;
  work : string;
  out : string;
  trace : string;
  status : int;
  events : Reader.event list;
}

(* A run under the tracer, held as it returns to its caller, where no process of it may live.
   [during] is given the session once the drive has started; [writes] is that of
   [Supervision_phases.returned_hold], 0 without it. *)
val run :
  Supervision_tools.t -> shared:string -> dir:string -> ?writes:int ->
  ?during:(Supervision_tools.session -> unit) -> Reader.rule list -> string -> ran

(* The class, the ending and the reason of a run. *)
val verdict : ran -> string * string * string option -> unit

(* The bytes of WORK/run/outcome. *)
val outcome : ran -> string -> unit

(* No program was started. *)
val not_started : ran -> unit

(* Nothing is left of the run, and the next command acquires the directory. *)
val finish : Supervision_tools.t -> ran -> unit

(* The command returned: what lives now is no process of the run. *)
val nothing_lives : Supervision_tools.session -> unit

(* A removal that fails at the site and keeps its run directory; the result is WORK, before
   anything looks at it again. *)
val removal_fault : Supervision_tools.t -> dir:string -> Sites.site -> string

(* A run of the fixture "matrix" in which two processes are held, under the labels "first" and
   "second" of the rules. The process [first] is given the command [by], and the other is let go
   once it has ended. *)
val pair :
  Supervision_tools.t -> shared:string -> dir:string -> Reader.rule list -> first:Reader.place ->
  by:string -> ran

val hold : string -> Reader.moment -> Sites.site -> Reader.rule
val error : Sites.site -> Reader.rule
