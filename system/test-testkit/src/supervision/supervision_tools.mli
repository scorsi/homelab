(* What the cases of the suite `supervision` are written with: a drive of the product under the
   tracer, or without it, whose trace is followed while it runs, and what is checked after it. *)

type t = {
  tracer : string;
  driver : string;
  outside : string list;  (* tables/outside *)
  table : string -> Sites.table;  (* of a phase *)
}

val ( / ) : string -> string -> string
val read : string -> string
val write : string -> string -> unit
val mkdir : string -> unit
val absent : string -> bool
val in_ms : int -> Host_clock.instant

(* What a case says when it fails, as [Suite.fail] takes it. [judged] makes it the frame's; until
   then the reason may be added to, and leave a process set [apart]. *)
val fail : expected:string -> seen:string -> evidence:string -> 'a
val within : string -> (unit -> 'a) -> 'a
val judged : Suite.case -> Suite.case

(* Fail when the two differ. *)
val equal : what:string -> evidence:string -> string -> string -> unit
val holds : what:string -> evidence:string -> bool -> unit

(* The value of the first line "KEY<tab>VALUE" of the driver's output. *)
val field : string -> string -> string option

(* [field] of the file [out] is the value, or is absent. *)
val has : out:string -> string -> string option -> unit

(* A drive under the tracer. *)
type session

(* [traced tools ~dir ~name rules arguments f] starts "DRIVER drive ARGUMENT..." under the
   tracer with standard input held open, writing [dir]/[name].trace, .out and .err, and applies
   [f]. Whatever is left when [f] returns is a failure; [f] calls [join] before. *)
val traced :
  t -> dir:string -> name:string -> Reader.rule list -> string list -> (session -> 'a) -> 'a

(* The end of the commands to the tracer, then its end: the status of the driver, 128 plus the
   number of the signal that ended it. *)
val join : session -> int

val out : session -> string
val trace : session -> string

(* Every event so far, in order. *)
val events : session -> Reader.event list

(* The first event for which the function gives a value, looked for every millisecond. A failure
   when the driver ends or 30 seconds pass before it; [what] says what was waited for. *)
val await : session -> string -> (Reader.event -> 'a option) -> 'a Host_clock.seen

(* A command of "Holding": "release LABEL". *)
val command : session -> string -> unit

val held : session -> string -> unit Host_clock.seen  (* the process of the label is held *)
val ended : session -> Reader.place -> Reader.ending Host_clock.seen
val pid : session -> Reader.place -> int

(* The process of the place is asleep in the call, which it entered and which did not return;
   the arguments of that call as the trace has them. *)
val blocked : session -> Reader.place -> string -> Reader.argument list

(* The processes that live under the reaper, without the tracer. *)
val living : session -> Host_process.t list

(* The six arguments of the call that a process is held or asleep in, and 64-bit words of its
   memory: what the trace does not decode. *)
val registers : int -> int array
val words : int -> address:int -> count:int -> int array

(* Everything at once, for a drive that nothing is done to while it runs: its status and its
   events. *)
val drive : t -> dir:string -> name:string -> Reader.rule list -> string list ->
  int * Reader.event list

(* A drive without a tracer, its standard input empty; .out and .err as above. The status, a
   signal being 128 plus its number. *)
val untraced : t -> dir:string -> name:string -> string list -> int

(* The same with a gate: the function is given what writes on its standard input, and what waits
   for its status. *)
val gated :
  t -> dir:string -> name:string -> string list ->
  (go:(string -> unit) -> join:(unit -> int) -> 'a) -> 'a

(* The files of a drive. *)
val out_of : dir:string -> name:string -> string
val trace_of : dir:string -> name:string -> string

(* Runs the function in a process made by fork, for what a process does to itself for good (a
   filter, a namespace, a limit). Its failure is raised here. *)
val apart : (unit -> unit) -> unit

val fail_one_byte_reads : int -> unit
val unshare_mounts : unit -> unit  (* the user and the group stay the same *)
val bind : source:string -> destination:string -> unit
val unmount : string -> unit
val limit_descriptors : int -> unit
val terminate_group : Host_process.identity -> unit  (* the process leads its group *)

(* A process of the suite itself, that a forged record names. *)
val with_subject : live:bool -> (Host_process.identity -> string -> 'a) -> 'a
(* The function is given the subject and a supervision record that names it. A live subject must
   be alive, and never stopped, when the function returns; the other has ended and is not
   collected before. *)

(* What is left after a run. *)

val no_mounts : string -> unit  (* of the host, under the directory *)

(* The supervisor that the record names has ended; bytes that are empty name none. *)
val supervisor_ended : evidence:string -> string -> unit

(* Both, for the record of WORK/run. *)
val nothing_left : string -> unit

(* Another command acquires the work directory, whose run directory is then absent. *)
val reacquire : ?name:string -> t -> dir:string -> string -> unit

(* Reading a trace. *)

val rule : ?moment:Reader.moment -> Reader.place -> string -> int -> Reader.action -> Reader.rule

(* The index of the driver's writes of "phase<tab>NAME" and of "phase<tab>returned" after it. *)
val marks : trace:string -> Reader.call list -> string -> int * int

(* The index of the write of "phase<tab>NAME" alone. *)
val mark : trace:string -> string -> Reader.call list -> int

(* The rank among the writes of the command of its write of "phase<tab>NAME". *)
val mark_rank : trace:string -> Reader.call list -> string -> int

(* The path of what a call works on, as runs.md, "Failed calls", gives it: that which the open
   that gave the descriptor was given. The list holds every call of the process. *)
val paths : Reader.call list -> Reader.call -> string option

(* The diagnostic of the call failed with EIO. *)
val diagnostic : who:string -> Reader.call list -> Reader.call -> string

(* The rule was applied to one call, once, which is returned. *)
val injected : trace:string -> Reader.event list -> Reader.rule -> Reader.call
