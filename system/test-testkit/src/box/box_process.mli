(* Processes and time, for the programs beside the box and for the plan lines that wait. *)

(* Look at once, then every 10 ms, until [look] is true or that many milliseconds of the
   monotonic clock have passed; whether it was. *)
val await : int -> (unit -> bool) -> bool

(* Wait this many microseconds on the monotonic clock. *)
val pause : int -> unit

(* Start the program, by its path, with these arguments, itself first, the environment of the
   caller, these three descriptors and no other of the caller's that closes on execution, the file
   mode mask [mask] and, when they are given, [address_space] bytes of address space
   ([RLIMIT_AS]) and [data] bytes of data ([RLIMIT_DATA]). When [bindings] holds
   [(from, onto)] pairs, apply them in order in private user and mount namespaces. Raises
   [Unix_error] when it could not be started. The result is its number. *)
val spawn :
  program:string -> string list -> input:Unix.file_descr -> output:Unix.file_descr ->
  error:Unix.file_descr -> mask:int -> address_space:int option -> data:int option ->
  bindings:(string * string) list -> int

(* How a child ended; a signal by its number for Linux. *)
type ending = Exited of int | Signaled of int

(* Collect the child: wait for its end. *)
val wait : int -> ending

(* Collect the child if it has ended, without waiting. *)
val poll : int -> ending option

(* The name of a signal of Linux, as "SIGKILL". *)
val signal_name : int -> string

(* Whether the process of that number exists and has not ended. *)
val alive : int -> bool

(* Whether the process sleeps in a write on its standard output. *)
val writing : int -> bool
