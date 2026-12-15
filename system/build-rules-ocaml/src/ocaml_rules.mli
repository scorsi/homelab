val backend : Rule.t

(** The source-level graph accepted by discovery: prerequisites sorted by
    path, sources in dependency order. Local consumers use the source defining
    the interface, and implementations also depend on their explicit interface.
    Native compilation adds separate edges to non-opaque implementations. *)
val dependency_graph : Declaration.t -> libraries:Common.Set.t Common.Map.t -> sources:(string * string list) list ->
  dependencies:Rule.dependency list -> string -> ((string * string list) list, string) result
