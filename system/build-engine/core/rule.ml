type selection = {
  toolchain : string;
  platform : string;
  sources : Declaration.source list;
  dependencies : Declaration.target_ref list;
}

type context = {
  identity : string;
  runner : Cas_ref.blob;
  environment : (string * string) list;
}

type t = {
  schemas : Declaration.schema list;
  select : Declaration.t -> selection;
  exports : Declaration.t -> Artifact.spec list;
  forward : Declaration.t -> Artifact.spec -> bool;
  check : Declaration.t -> sources:string list -> inherited:Artifact.origin list ->
    (string * Artifact.spec list) list ->
    (unit, string) result;
  action : context -> Declaration.t -> inputs:Action.file list ->
    consumed:(string * Artifact.t) list -> exports:Artifact.spec list -> Action.operation;
}

let register backends =
  let schemas = List.concat_map (fun backend -> backend.schemas) backends in
  Result.map (fun registry ->
      let rules = List.fold_left (fun rules backend ->
          List.fold_left (fun rules schema ->
              Common.Map.add (Declaration.schema_rule schema) backend rules)
            rules backend.schemas) Common.Map.empty backends in
      registry, rules) (Declaration.registry schemas)
