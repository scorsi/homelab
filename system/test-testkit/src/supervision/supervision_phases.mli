(* The seven phases of the matrix: the fixture that shows each, its trace without a rule, and
   what is required of that trace beyond the names of its calls. *)

type baseline = {
  work : string;
  trace : string;
  events : Reader.event list;
  command : Reader.call list;  (* every call of the process 0 *)
  sites : Sites.site list;
  (* Of every role, in the order of the roles. The calls of the table that tables/outside names
     are among them, with the effect "outside". *)
}

(* In the order of the document. *)
val names : string list

(* The arguments of the drive that shows the phase, for a work directory. *)
val arguments : phase:string -> work:string -> string list

(* The phase in the words of the driver's mark. *)
val mark_of : string -> string

(* Runs the fixture under the tracer, once for a [shared] directory, and requires what it gives.
   Raises the failure of that one run each time. *)
val fixture : Supervision_tools.t -> shared:string -> string -> unit

(* The same, then compares its trace with the table and with the paths and the bytes that runs.md
   gives; once likewise. *)
val baseline : Supervision_tools.t -> shared:string -> string -> baseline

(* The first site of the step, of that call when it is given. *)
val site : baseline -> ?call:string -> string -> Sites.site

(* The hold of the command at its write of "phase<tab>returned", where the processes that a run
   left are looked at. [writes]: how many writes the command makes during the run: those of its
   signal handler. *)
val returned_hold : baseline -> writes:int -> Reader.rule

(* What a removal walks. *)
type tree =
  | File
  | Directory of (string * tree) list
  | Closed of (string * tree) list  (* a directory whose mode is 000 *)

(* What the removal finds at RUN/supervision. *)
type record =
  | No_file
  | Refused  (* a file that its permissions close *)
  | Ignored  (* bytes that are no record *)
  | Named of int  (* a record of a living process *)

(* The calls of a removal between its two marks are those of runs.md, "Removal", for the tree,
   each on its path, the order among the entries of one directory being free. *)
val removal :
  Supervision_tools.t -> trace:string -> Reader.call list -> work:string -> record -> tree -> unit

(* The run directory of the driver's own runs, with these entries more. *)
val run_tree : tree
