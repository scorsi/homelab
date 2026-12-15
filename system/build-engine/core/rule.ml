type selection = {
  toolchain : string;
  platform : string;
  sources : (string * Declaration.source list) list;
  dependencies : Declaration.target_ref list;
}

type slot = string * string
type input = Dependency of string | Produced of slot

type action = {
  id : string;
  trace_name : string;
  source_paths : string list;
  consumed : (string * input) list;
  operation : Action.operation;
}

type recipe = {
  actions : action list;
  exports : slot list;
}

type t = {
  schemas : Declaration.schema list;
  select : Declaration.t -> selection;
  exports : Declaration.t -> Artifact.spec list;
  forward : Declaration.t -> Artifact.spec -> bool;
  check : Declaration.t -> sources:(string * string list) list -> inherited:Artifact.origin list ->
    (string * Artifact.spec list) list ->
    (unit, string) result;
  recipe : Declaration.t -> sources:(string * string list) list ->
    dependencies:(string * Artifact.spec) list -> exports:Artifact.spec list -> recipe;
}

let register backends =
  let schemas = List.concat_map (fun backend -> backend.schemas) backends in
  Result.map (fun registry ->
      let rules = List.fold_left (fun rules backend ->
          List.fold_left (fun rules schema ->
              Common.Map.add (Declaration.schema_rule schema) backend rules)
            rules backend.schemas) Common.Map.empty backends in
      registry, rules) (Declaration.registry schemas)
