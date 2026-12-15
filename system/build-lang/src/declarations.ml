open Budget
open Value
module D = Declaration

type t = {
  registry : D.registry;
  mutable project : (string * string) option;
  targets : (string, D.t) Hashtbl.t;
  exports : (string, D.visibility) Hashtbl.t;
}

let create registry =
  {registry; project = None; targets = Hashtbl.create 32; exports = Hashtbl.create 16}
let names registry = "project" :: "export" :: "glob" :: D.rules registry

let invalid_form form = invalid ("invalid or duplicate " ^ form)
let text budget form pred = function
  | String s when pred s -> s
  | value -> no_globs budget value; invalid_form form

let require_field form field = function
  | [((key : Syntax.keyword), value)] when key.name = field -> value
  | [] -> invalid (form ^ ": missing keyword: #:" ^ field)
  | _ -> invalid (form ^ ": expected exactly one #:" ^ field ^ " keyword")

let duplicate kind name = fail "graph" ("duplicate " ^ kind ^ " " ^ name)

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
      if Hashtbl.mem state.targets name then duplicate "target" name;
      Hashtbl.add state.targets name target;
      Void
  | Error error ->
      let position = field_position budget keywords error in
      let fail = if error.category = D.Misplaced_glob then runtime else invalid in
      fail ?position error.message

let apply budget state primitive keywords args =
  match primitive, keywords, args with
  | "project", keywords, [v] when state.project = None ->
      let name = text budget "project name" Lexical.name v in
      let product = require_field "project" "product" keywords |> text budget "product name" Lexical.name in
      state.project <- Some (name, product);
      Void
  | "export", keywords, [] ->
      if state.project = None then invalid "project must precede every export";
      let rec fields target visibility = function
        | [] -> target, visibility
        | ((key : Syntax.keyword), value) :: rest ->
            tick budget;
            match key.name with
            | "target" when target = None -> fields (Some value) visibility rest
            | "visibility" when visibility = None -> fields target (Some value) rest
            | "target" | "visibility" -> invalid ~position:key.position ("duplicate keyword: #:" ^ key.name)
            | _ -> invalid ~position:key.position ("unknown keyword: #:" ^ key.name)
      in
      let required name = function Some value -> value | None -> invalid ("export: missing keyword: #:" ^ name) in
      let target, visibility = fields None None keywords in
      let target = required "target" target |> text budget "export target" (fun s ->
          String.length s <= 65 && String.starts_with ~prefix:":" s &&
          Lexical.name (String.sub s 1 (String.length s - 1))) in
      let target = String.sub target 1 (String.length target - 1) in
      let visibility = match required "visibility" visibility with
        | Symbol "product" -> D.Product
        | Symbol "public" -> D.Public
        | value -> no_globs budget value; invalid "export: visibility must be 'product or 'public" in
      if Hashtbl.mem state.exports target then duplicate "export" target;
      Hashtbl.add state.exports target visibility;
      Void
  | "glob", [], [v] -> Glob (text budget "glob pattern" Lexical.pattern v)
  | ("glob" | "project" | "export"), _, _ -> invalid_form primitive
  | _ -> declare budget state primitive keywords args

let finish budget state =
  let name, product = match state.project with Some p -> p | None -> invalid "missing project declaration" in
  let targets = Hashtbl.fold (fun _ target acc -> tick budget; target :: acc) state.targets [] in
  let exports = Hashtbl.fold (fun name visibility acc -> tick budget; (name, visibility) :: acc) state.exports [] in
  match D.project ~tick:(fun () -> tick budget) ~name ~product ~exports targets with
  | Ok project -> project
  | Error {category = D.Unknown_target; message; _} -> fail "graph" message
  | Error error -> invalid error.message
