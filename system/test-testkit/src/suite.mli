(* The frame of a suite (docs/checks.md, "The frame of a suite"). *)

type case = {
  name : string;  (* the name of the document, one line *)
  run : shared:string -> string -> unit;
  (* [shared] is WORK/shared, which every case of the run is given: empty before the first, it
     holds what several cases need and one of them makes. The second directory is the case's
     own. Both exist. The case passes when this returns; it fails when this raises anything. *)
}

type t = {
  name : string;  (* the word of the command line *)
  arguments : string list;  (* the names of the arguments before WORK, each an absolute path *)
  cases : string list -> case list;
  (* The cases, in the order of the document, given the arguments in the order of [arguments].
     It may read them and writes nothing. *)
}

(* The one way a case fails by design: its reason. [fail] raises it. Any other exception fails
   the case too, and is printed by its name. *)
exception Failed of string

(* Fail the running case: what was expected, what was seen, and the file that shows it. *)
val fail : expected:string -> seen:string -> evidence:string -> 'a

(* The entries of a directory, without "." and "..", read to the end. Raises [Sys_error] on any
   error, one that comes before the end included. *)
val entries : string -> string list

(* Run the command line that follows the program's name; the exit status. Each suite comes with
   the number of its cases: one that has another number fails whole, before any case runs. *)
val main : (t * int) list -> string list -> int
