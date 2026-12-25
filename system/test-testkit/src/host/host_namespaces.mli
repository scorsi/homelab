(* The namespaces of processes, read from /proc/PID/ns. A namespace is named by the text that the
   kernel gives, as "pid:[4026531836]"; the kernel gives a number again once a namespace ended. *)

type t = { user : string; pid : string; ipc : string; mnt : string }

type reading =
  | Namespaces of t
  | Ended  (* the process has ended *)
  | Refused  (* the kernel does not let this harness read them *)

val read : Host_process.identity -> reading

(* Those of the harness itself. *)
val own : unit -> t

(* Those that are not the harness's own: what a run made, when they are of a process of a run. *)
val foreign : t -> string list

(* Every process that lives, that the harness can read and that is in one of the namespaces, with
   those that it is in. *)
val members : string list -> (Host_process.t * string list) list
