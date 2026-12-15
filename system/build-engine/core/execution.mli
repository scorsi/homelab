type code = Runner | Execution | Store | Corrupt
type failure = { code : code; message : string }

(** Run the action's closed operation and return provisional outputs, before
    workspace validation. Trace one request and one result for the whole action. *)
val run :
  store:Store.store -> scratch:Scratch.t -> trace:string -> trace_name:string -> launcher:string ->
  key:Action_key.t -> Action.t -> (Action.file list, failure) result
