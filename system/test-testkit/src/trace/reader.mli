(* The reader of the tracer's output and the form of a rule (docs/tracer.md, "Output" and
   "Rules"). Every function that refuses a text raises [Failure] with a located message. *)

(* The place of a process in the tree of creations: "0", "0.1", "0.1.2". *)
type place = string

type argument =
  | Number of int64  (* a number above the largest signed one is kept by its 64 bits *)
  | Descriptor of int * string option  (* N<TEXT>; [None] for N<> *)
  | Text of string  (* a path or a string, unescaped *)
  | Buffer of string * int  (* the recorded bytes and the length of the buffer *)
  (* FLAGS/MODE/RESOLVE, the third argument of openat2 *)
  | Open_how of { flags : int64; mode : int64; resolve : int64 }
  | Undecoded  (* - *)

type returned =
  | Value of int64  (* ok VALUE *)
  | Opened of int * string option  (* ok N<TEXT> *)
  | Failed of string  (* error ERRNO, by its name; the four restart codes included *)

type ending =
  | Exited of int
  | Signaled of string  (* the name of the signal, "SIGKILL" *)

type action =
  | Error of string  (* error=ERRNO *)
  | Result of int  (* result=N *)
  | Kill
  | Send of string  (* signal=NAME *)
  | Delay of int  (* delay=MS *)
  | Exit_with of int  (* exit=STATUS *)
  | Hold of string  (* hold=LABEL *)

type moment =
  | At_entry
  | At_exit  (* @exit *)

type rule = {
  place : place;
  call : string;
  occurrence : int;
  (* N, from 1, for that process and that call; for "N+" it is [onward N]. Whoever computes
     with it reads it by [first_occurrence] and [is_onward]. *)
  action : action;
  moment : moment;
}

(* The [occurrence] of a rule "N+": the [n]th call and every later one of its name. *)
val onward : int -> int
val is_onward : rule -> bool
val first_occurrence : rule -> int  (* N, of "N" and of "N+" *)

(* The text of a rule, as [--rule] takes it. Refuses what "Rules" does not allow. *)
val rule_text : rule -> string
val rule_of_text : string -> rule

type event =
  | Process of { place : place; pid : int }
  | Enter of { place : place; index : int; name : string; arguments : argument list }
  | Again of { place : place; index : int; name : string; arguments : argument list }
  (* an [again] line: the entry of an interrupted call once more, no new occurrence *)
  | Return of { place : place; index : int; returned : returned }  (* an [exit] line *)
  | Exec of { place : place; path : string }
  | Signal of { place : place; name : string }
  | Applied of { place : place; index : int; rule : rule }  (* a [rule] line *)
  | Held of { label : string; place : place; index : int }
  | End of { place : place; ending : ending }
  | Lost of place
  | Unused of rule

(* One line without its line feed, other than the first line "tracer 1". It is read alone: for
   whoever follows a trace while it is written. *)
val event_of_line : string -> event

(* The events of a whole trace, without its first line. Beyond each line it refuses: a first
   line that is not "tracer 1"; a last line without its line feed; a line of a place before its
   [process] line or after its [end] or [lost]; a second [process] line for a place; an [enter]
   or [again] whose index does not exceed the one before it; an [again] of a place that has no
   interrupted call; an [exit] that is not of the call that the process is in; anything but
   [unused] after [unused]. [file] is only named in messages. *)
val of_text : file:string -> string -> event list
val read : string -> event list

type call = {
  index : int;  (* of its [enter] line *)
  name : string;
  arguments : argument list;
  returned : returned option;  (* of its last entry; [None]: it did not return *)
}

(* The recorded calls of one process, in the order in which it made them. A call and the
   [again] lines that continue it are one call, the tracer saying which lines those are. *)
val calls : event list -> place -> call list
