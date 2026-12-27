(* The verbs that look (docs/box.md, "Verbs that look"). Each writes on [stdout] and raises
   [Box_call.Failed]. *)

val root : unit -> unit
val list : string -> unit  (* one PATH *)
val modes : string -> unit  (* one PATH, in [list] order *)
val same_tree : string -> string -> unit  (* A B *)
val alive : string -> unit  (* FILE *)
