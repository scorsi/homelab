(* The cases of docs/checks.md, "supervision", that no table gives. *)

(* Those that come before the traces of the phases: a run that lives, two commands on one
   directory, a mount and a deep tree. *)
val live : Supervision_tools.t -> Suite.case list

(* The wait for a supervisor that lives, and one that vanishes. *)
val waits : Supervision_tools.t -> Suite.case list

val deadlines : Supervision_tools.t -> Suite.case list

(* Every other, in the order of the document. *)
val others : Supervision_tools.t -> Suite.case list
