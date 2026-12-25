(* The stand-in (docs/box.md, "Standing for another program"). *)

(* [run argv0 arguments] reads the plan beside [argv0] and does what it says. It returns the
   status with which to exit, unless the process has become another or was ended by a signal. *)
val run : string -> string list -> int
