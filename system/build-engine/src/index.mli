type t

val open_index : string -> t
val lookup : t -> Store.store -> Action_key.t -> Artifact.spec list -> Artifact.t list option

(** Stage and fsync the provisional entry, then call [validate] immediately
    before the commit rename. If validation raises, leave no new entry. *)
val publish : t -> Action_key.t -> Action.file list -> validate:(unit -> unit) -> (string -> unit) -> unit
