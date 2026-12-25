(* The verbs that change files (docs/box.md, "Verbs that change files"). Each raises
   [Box_call.Failed]. The file mode mask of the process must be 0. *)

val write : string -> string -> unit  (* PATH TEXT *)
val append : string -> string -> int -> unit  (* PATH TEXT COUNT *)
val mkdir : string -> unit  (* one PATH *)
val copy : string -> string -> unit  (* FROM TO *)
val overlay : string -> string -> unit  (* FROM TO *)
val rename : string -> string -> unit  (* FROM TO *)
val remove : string -> unit  (* one PATH *)
val link : string -> string -> unit  (* TARGET PATH *)
val fifo : string -> unit  (* PATH *)
val mode : int -> string -> unit  (* MODE, as a number, PATH *)
