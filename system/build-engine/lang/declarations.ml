open Budget
open Value
module D = Declaration

type t = {
  registry : D.registry;
  mutable project : string option;
  targets : (string, D.t) Hashtbl.t;
}

let create registry = {registry; project = None; targets = Hashtbl.create 32}
let names registry = "project" :: "glob" :: D.rules registry

let invalid_form form = invalid ("invalid or duplicate " ^ form)
let text budget form pred = function
  | String s when pred s -> s
  | value -> no_globs budget value; invalid_form form

let raw budget value =
  let scalar = function
    | String s -> D.Str s
    | Symbol s -> D.Atom s
    | Glob p -> D.Pattern p
    | value -> D.Other (contains_glob budget value)
  in
  match value with
  | Nil | Pair _ ->
      (match to_list budget value with
       | Some items -> D.Items (List.map (fun v -> tick budget; scalar v) items)
       | None -> D.Scalar (scalar value))
  | _ -> D.Scalar (scalar value)

let field_position budget keys (error : D.error) =
  let rec locate field skip = function
    | [] -> None
    | ((key : Syntax.keyword), _) :: rest ->
        tick budget;
        if key.name <> field then locate field skip rest
        else if skip then locate field false rest
        else Some key.position
  in
  Option.bind error.field (fun field -> locate field (error.category = D.Duplicate_field) keys)

let declare budget state rule keywords args =
  let target = match args with
    | [target] -> target
    | _ -> invalid_form "target name"
  in
  if state.project = None then invalid "project must precede every target";
  let name = match target with
    | String name -> name
    | value -> no_globs budget value; invalid_form "target name"
  in
  let fields = List.map (fun ((key : Syntax.keyword), value) ->
      tick budget;
      key.name, raw budget value) keywords in
  match D.validate ~tick:(fun () -> tick budget) state.registry ~rule ~name fields with
  | Ok target ->
      if Hashtbl.mem state.targets name then invalid_form "target name";
      Hashtbl.add state.targets name target;
      Void
  | Error error ->
      let position = field_position budget keywords error in
      let fail = if error.category = D.Misplaced_glob then runtime else invalid in
      fail ?position error.message

let apply budget state primitive keywords args =
  match primitive, keywords, args with
  | "project", [], [v] when state.project = None ->
      state.project <- Some (text budget "project" Lexical.name v);
      Void
  | "glob", [], [v] -> Glob (text budget "glob pattern" Lexical.pattern v)
  | ("glob" | "project"), _, _ -> invalid_form primitive
  | _ -> declare budget state primitive keywords args

let finish budget state =
  let name = match state.project with Some p -> p | None -> invalid "missing project declaration" in
  let targets = Hashtbl.fold (fun _ target acc -> tick budget; target :: acc) state.targets [] in
  match D.project ~tick:(fun () -> tick budget) ~name targets with
  | Ok project -> project
  | Error error -> invalid error.message
