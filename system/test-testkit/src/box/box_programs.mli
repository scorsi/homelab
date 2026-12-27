(* The verbs that run something beside the box (docs/box.md, "Programs beside the box"). Each
   raises [Box_call.Failed] or [Box_call.Failed_as]. The file mode mask of the process must be
   0. *)

(* The programs that one start of the box has started. *)
type t

(* [mask] is the file mode mask that the programs are given, until [set_mask]. *)
val create : mask:int -> t

(* What the standard output of a program is. *)
type output =
  | File  (* [NAME.out]: [start] *)
  | Blocked  (* a pipe that is full: [start-blocked] *)
  | Full  (* [/dev/full]: [start-full] *)
  | Closed  (* a pipe whose other end is closed: [start-closed] *)

(* NAME, then the program and its arguments. *)
val start : t -> output:output -> string -> string list -> unit
val drain : t -> string -> unit
val wait : t -> string -> int -> unit  (* NAME MS *)
val signal : t -> string -> int -> unit  (* NAME, then [Sys.sigterm] or [Sys.sigkill] *)
val await_file : string -> int -> unit  (* PATH MS *)
val await_blocked : t -> string -> int -> unit  (* NAME MS *)
val limit_address_space : t -> int -> unit
val limit_data : t -> int -> unit
val set_mask : t -> int -> unit  (* MODE, as a number *)

(* Bind FROM onto ONTO in each program started from now on. Any failure is that of its start. *)
val bound : t -> string -> string -> unit

(* End and collect every program that no [wait] collected. *)
val finish : t -> unit
