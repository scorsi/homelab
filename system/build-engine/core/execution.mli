type code = Runner | Execution | Store | Corrupt
type failure = { code : code; message : string }

(** Run an action and return provisional outputs, before workspace validation. *)
val run :
  store:Store.store -> scratch:Scratch.t -> trace:string -> launcher:string ->
  key:Action_key.t -> Action.t -> (Action.file list, failure) result
