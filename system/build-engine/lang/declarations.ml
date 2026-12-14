open Budget
open Value

type t = { mutable project : string option; targets : (string, Formats.target) Hashtbl.t }
let create () = {project = None; targets = Hashtbl.create 32}

let names = ["project"; "glob"] @ List.map fst Rule.bindings
let invalid_field field = invalid ("invalid or duplicate " ^ field)
let need budget field decode value =
  match decode (observable value) with
  | Some decoded -> decoded
  | None -> no_globs budget value; invalid_field field

let text pred = function String s when pred s -> Some s | _ -> None
let name budget field value = need budget field (text Common.name) value
let path budget field value = need budget field (text Common.relative) value
let enum field choices v =
  let rec lookup n = function
    | [] -> invalid_field field
    | key :: rest -> if v = Symbol key then n else lookup (n + 1) rest
  in
  ignore (observable v);
  lookup 1 choices

let items budget field key value =
  let values = need budget field (to_list budget) value in
  let seen = Hashtbl.create 8 in
  List.map (fun v ->
      tick budget;
      let k = key v in
      if Hashtbl.mem seen k then invalid_field field;
      Hashtbl.add seen k ();
      k) values

let label s =
  Option.is_some (Common.label s) ||
  (String.starts_with ~prefix:":" s && Common.name (String.sub s 1 (String.length s - 1)))
let token s =
  let rec loop i =
    i = String.length s ||
    (s.[i] <> '\000' && Reader.whitespace s i = 0 && loop (i + 1))
  in
  s <> "" && loop 0

let declare budget state rule keywords args =
  let required = ["visibility"; "toolchain"; "platform"; "edition"; "optimize"; "crate";
                  "flags"; "root"; "srcs"; "links"] in
  let required = if rule = Rule.Binary then "output" :: required else required in
  List.iter (fun ((key : Syntax.keyword), _) ->
      if not (List.mem key.name required) then
        invalid ~position:key.position "invalid or duplicate target keywords") keywords;
  (* The compiler has already rejected duplicate keywords. *)
  if List.length keywords <> List.length required then invalid_field "target keywords";
  let target = match args with
    | [target] -> target
    | _ -> invalid_field "target name"
  in
  if state.project = None then invalid "project must precede every target";
  let name = name budget "target name" target in
  if Hashtbl.mem state.targets name then invalid_field "target name";
  let field key decode =
    let key, value = List.find (fun ((k : Syntax.keyword), _) -> k.name = key) keywords in
    at key.position (fun () -> decode value)
  in
  let visibility = field "visibility" (enum "visibility" ["public"; "project"]) in
  let toolchain = field "toolchain" (need budget "toolchain" (function Symbol s when token s -> Some s | _ -> None)) in
  let platform = field "platform" (need budget "platform" (text token)) in
  let edition = field "edition" (need budget "edition" (text Rule.edition)) in
  let optimize = field "optimize" (need budget "optimize" (text Rule.optimize)) in
  let crate = field "crate" (need budget "crate" (text Rule.crate_name)) in
  let flags = field "flags" (items budget "flags" (need budget "flags" (text Rule.flag))) in
  let root = field "root" (path budget "root") in
  let srcs = field "srcs" (items budget "srcs" (function Glob p -> 2, p | v -> 1, path budget "srcs" v))
      |> List.sort compare in
  let links = field "links" (items budget "links" (need budget "links" (text label))) |> List.sort String.compare in
  let binary =
    if rule = Rule.Binary then Some (field "output" (need budget "output" (text Formats.output_name)))
    else None
  in
  let outputs = Rule.outputs rule ~crate ~binary in
  Hashtbl.add state.targets name {rule; name; visibility; toolchain; platform; edition; optimize;
                                  crate; flags; root; srcs; links; outputs};
  Void

let apply budget state primitive keywords args =
  match primitive, keywords, args with
  | "project", [], [v] when state.project = None ->
      state.project <- Some (name budget "project" v);
      Void
  | "glob", [], [v] -> Glob (need budget "glob pattern" (text Common.pattern) v)
  | ("glob" | "project"), [], _ -> invalid_field primitive
  | _ ->
      match List.assoc_opt primitive Rule.bindings with
      | Some rule -> declare budget state rule keywords args
      | None ->
          match keywords with
          | ((key : Syntax.keyword), _) :: _ -> runtime ~position:key.position (primitive ^ ": unexpected keyword")
          | [] -> runtime (primitive ^ ": unexpected keyword")

let encode budget state =
  let open Formats.Write in
  let project = match state.project with Some p -> p | None -> invalid "missing project declaration" in
  let targets = Hashtbl.to_seq_values state.targets |> List.of_seq
      |> List.sort (fun (a : Formats.target) b -> String.compare a.name b.name) in
  let b = Buffer.create 256 in
  header b 1;
  sized b project;
  list b (fun b (target : Formats.target) ->
      tick budget;
      u8 b (Rule.tag target.rule);
      sized b target.name;
      u8 b target.visibility;
      sized b target.toolchain;
      sized b target.platform;
      sized b target.edition;
      sized b target.optimize;
      sized b target.crate;
      list b sized target.flags;
      sized b target.root;
      list b (fun b (tag, src) -> u8 b tag; sized b src) target.srcs;
      list b sized target.links;
      if target.rule = Rule.Binary then sized b (List.hd target.outputs)) targets;
  Buffer.contents b
