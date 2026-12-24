(** Directory-backed test double. Call overrides may return a scripted answer or
    call the supplied continuation for the ordinary directory behavior. *)
type call =
  | Open of Test_backend.context
  | Start of { name : string; directories : (string * string) list; root : string; until : float }
  | Run of { root : string; command : Test_backend.command; stdout : Unix.file_descr;
             stderr : Unix.file_descr; until : float }
  | Read of { root : string; path : string; max : int; until : float }
  | Export of { root : string; path : string; into : string; until : float }
  | Stop of { root : string; until : float }

type script = {
  open_ : Test_backend.context -> (unit, string) result;
  start : call -> (unit -> (unit, Test_backend.failure) result) -> (unit, Test_backend.failure) result;
  run : call -> (Test_backend.ending, Test_backend.failure) result;
  read : call -> (unit -> (string, Test_backend.failure) result) -> (string, Test_backend.failure) result;
  export : call -> (unit -> (unit, Test_backend.failure) result) -> (unit, Test_backend.failure) result;
  stop : call -> (unit -> (unit, Test_backend.failure) result) -> (unit, Test_backend.failure) result;
}

(** Ordinary filesystem behavior; [run] fails loudly until scripted. *)
val script : script

val create : ?name:string -> script -> Test_backend.t * (unit -> call list)
