type selection = {
  sources : (string * Declaration.source list) list;
  dependencies : Declaration.target_ref list;
}

type slot = { directory : string; origin : Artifact.origin }

let slot ~directory origin = {directory; origin}
let mount_directory slot = slot.directory
let mount_path slot = Common.path slot.directory slot.origin.output.name
module Slot_map = Map.Make (struct type t = slot let compare = Stdlib.compare end)

type relation = Direct | Inherited
type dependency = {
  slot : slot;
  spec : Artifact.spec;
  relation : relation;
  producer : string;
}

type output_slot = string * string
type input = Dependency of slot | Produced of string * output_slot
type export = Output of output_slot | Source of string

type action = {
  id : string;
  trace_name : string;
  source_paths : string list;
  consumed : input list;
  operation : Action.operation;
}

type stage =
  | Emit of action list * stage
  | Discover of action * string * (string -> (stage, string) result)
  | Finish of export list

type t = {
  implementation : string;
  schemas : Declaration.schema list;
  toolchain : string option;
  select : Declaration.t -> selection;
  exports : Declaration.t -> sources:(string * string list) list -> Artifact.spec list;
  forward : Declaration.t -> Artifact.spec -> bool;
  check : Declaration.t -> sources:(string * string list) list ->
    dependencies:dependency list -> (unit, string) result;
  recipe : Declaration.t -> platform:string option -> libraries:Common.Set.t Common.Map.t ->
    sources:(string * string list) list ->
    dependencies:dependency list -> exports:Artifact.spec list -> stage;
}

let static actions exports = Emit (actions, Finish exports)

let valid_implementation text =
  match String.split_on_char ' ' text with
  | [name; version] -> Lexical.name name && Common.decimal version && version.[0] <> '0'
  | _ -> false

let register backends =
  let ( let* ) = Result.bind in
  let* () =
    match List.find_opt (fun backend -> not (valid_implementation backend.implementation)) backends with
    | Some backend -> Error (Printf.sprintf "invalid implementation identity %S" backend.implementation)
    | None -> Ok () in
  let schemas = List.concat_map (fun backend -> backend.schemas) backends in
  let* registry = Declaration.registry schemas in
  (* A rule is a native of build.native, and the language tells which names a native may bear.
     A rule name has at most 64 bytes: the names are read under a budget that such texts cannot
     exhaust, on a clock that does not advance. *)
  let* () =
    let budget =
      Sexp_budget.start ~now:(fun () -> 0.) ~time_ms:1. ~memory_bytes:1048576. ~max_depth:16 in
    match List.find_opt (fun rule -> not (Sexp_eval.native_name budget rule))
            (Declaration.rules registry) with
    | Some rule ->
        Error (Printf.sprintf "reserved rule name %s: the language accepts no native of that name" rule)
    | None -> Ok () in
  Ok (
      let rules = List.fold_left (fun rules backend ->
          List.fold_left (fun rules schema ->
              Common.Map.add (Declaration.schema_rule schema) backend rules)
            rules backend.schemas) Common.Map.empty backends in
      registry, rules)
