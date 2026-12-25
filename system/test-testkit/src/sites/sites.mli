(* The tables of sites and what a matrix makes of them (docs/checks.md, "The tables of
   sites"). Every function that refuses a file raises [Failure] with "FILE:LINE: " first. *)

type expectation =
  | Fails
  | Ignored
  | Outside

type count =
  | Times of int  (* at least 1 *)
  | Many  (* [*]: at least once, as often as the baseline shows *)

type line = {
  number : int;  (* in the file, from 1 *)
  phase : string;
  step : string;
  role : string;
  call : string;
  count : count;
  expectation : expectation;
}

type table = {
  file : string;
  roles : (string * Reader.place) list;  (* in the order of the file *)
  lines : line list;  (* in the order of the file *)
}

val of_text : file:string -> string -> table

(* The table of one sequence, "NAME.sites" of [tables]: the directory of the tables, which the
   suite is given as its argument TABLES. [name] is "run", "passes", "process" and the like. *)
val read : tables:string -> name:string -> table

(* The form of the file "outside": one name of a call on each line; blank lines and lines that
   start with "#" are skipped. *)
val outside_of_text : file:string -> string -> string list
(* [tables/outside]. *)
val read_outside : tables:string -> string list

(* The phases, in the order in which the table first names them. *)
val phases : table -> string list

(* The roles that have a line in the phase, in the order of the [role] lines. *)
val roles : table -> phase:string -> (string * Reader.place) list

(* Where the sequence lies among the calls of the process. *)
type span =
  | Whole
  | Between of { first : int; last : int }  (* the [index] of its first and last call *)

(* One call of the baseline that a line of the table names. *)
type site = {
  phase : string;
  step : string;
  role : string;
  call : string;
  occurrence : int;  (* within the step, from 1 *)
  expectation : expectation;
  place : Reader.place;  (* of the role *)
  rank : int;  (* among the calls of this name that the process made, from 1 *)
  index : int;  (* of the call in the baseline *)
}

type difference = {
  expected : string;
  seen : string;
}

(* Compare the calls of one role in the baseline with the lines of the table for the phase, in
   order, and give the sites in that order, those of effect "outside" included.

   [calls] are all the recorded calls of the process ([Reader.calls]): the rank is counted over
   all of them, also over those before the span. A call of [outside] is skipped, and so is a
   line of effect "outside" that names one; a line of another effect that names one is refused
   ([Failure]), as is a role that the table does not declare or that has no line in the phase.
   Consecutive [*] lines of one step are the calls of one loop: they may come in any order, each
   name at least as often as it has lines there. *)
val align :
  table ->
  outside:string list ->
  phase:string ->
  role:string ->
  span:span ->
  calls:Reader.call list ->
  (site list, difference) result

(* "PHASE STEP ROLE CALL OCCURRENCE". *)
val name : site -> string

(* The rule of the tracer that does [action] at the site. *)
val rule : site -> Reader.action -> Reader.moment -> Reader.rule
