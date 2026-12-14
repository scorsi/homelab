type t

val open_index : string -> t
val lookup : t -> Store.store -> Action_key.t -> Artifact.spec list -> Artifact.t list option
val publish : t -> Action_key.t -> Action.file list -> (string -> unit) -> unit
