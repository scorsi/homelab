(* The verbs that run something beside the box (docs/box.md, "Programs beside the box"). Each
   raises [Box_call.Failed] or [Box_call.Failed_as]. The file mode mask of the process must be
   0. *)

(* The programs that one start of the box has started. *)
type t

(* [mask] is the file mode mask that the programs are given. *)
val create : mask:int -> t

(* NAME, then the program and its arguments. [blocked] is [start-blocked]. *)
val start : t -> blocked:bool -> string -> string list -> unit
val drain : t -> string -> unit
val wait : t -> string -> int -> unit  (* NAME MS *)
val signal : t -> string -> int -> unit  (* NAME, then [Sys.sigterm] or [Sys.sigkill] *)
val await_file : string -> int -> unit  (* PATH MS *)
val await_blocked : t -> string -> int -> unit  (* NAME MS *)
val limit_address_space : t -> int -> unit
val limit_data : t -> int -> unit

(* End and collect every program that no [wait] collected. *)
val finish : t -> unit
