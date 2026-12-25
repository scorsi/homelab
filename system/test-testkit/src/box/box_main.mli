(* The box, whole (docs/box.md). The executable is [exit (main Sys.argv)]; a test program is the
   box by the same line, in a process of its own: [main] may replace the process by another, end
   it by a signal, and changes its file mode mask. *)

(* [main argv], the program first, as the process was started. When the last name of [argv.(0)]
   is [box], the arguments are verbs and their own, separated by ";"; otherwise the program is a
   stand-in, whose plan
   is [NAME.plan] beside [argv.(0)], [NAME] being that last name. The result is the exit status:
   0, 1 or 2 for a verb; 125 or that of an [exit] line for a stand-in. Everything written on the
   two outputs is flushed when it returns. *)
val main : string array -> int
