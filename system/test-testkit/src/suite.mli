(* The frame of a suite (docs/checks.md, "The frame of a suite"). *)

type case = {
  name : string;  (* the name of the document, one line *)
  run : string -> unit;
  (* Run with the case's own directory, which exists and is empty. The case passes when this
     returns; it fails when this raises anything. *)
}

type t = {
  name : string;  (* the word of the command line *)
  arguments : string list;  (* the names of the arguments before WORK, each an absolute path *)
  cases : string list -> case list;
  (* The cases, in the order of the document, given the arguments in the order of [arguments].
     It may read them and writes nothing. *)
}

(* Fail the running case: what was expected, what was seen, and the file that shows it. *)
val fail : expected:string -> seen:string -> evidence:string -> 'a

(* The entries of a directory, without "." and "..", read to the end. Raises [Sys_error] on any
   error, one that comes before the end included. *)
val entries : string -> string list

(* Run the command line that follows the program's name; the exit status. *)
val main : t list -> string list -> int
