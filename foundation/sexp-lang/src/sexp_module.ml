module B = Sexp_budget
module V = Sexp_value
module Names = Map.Make (String)
module Seen = Set.Make (String)

type found = { source : string; bytes : string; exports : V.map }
type info = { name : string; attributes : V.map; exports : V.map }

type resolver = {
  find : string -> (found, string) result;
  visible : requirer:info -> required:info -> (unit, string) result;
}

let kernel = "sexp-lang.kernel"
let core = "sexp-lang.core"

type spec = {
  required : string;
  at : V.location;
  alias : string option;
  referred : (string * V.location) list;
}

type declaration = {
  name : string;
  at : V.location;
  attributes : V.map;
  implicit_core : bool;
  specs : spec list;
}

type refusal = { location : V.location option; message : string }

exception Refused of refusal

let refuse location fmt = Printf.ksprintf (fun message -> raise (Refused { location; message })) fmt

(* Where a form is: one without location is where the form around it is. *)
let place form within = match (V.annotation form).V.location with Some at -> at | None -> within

let keyword { V.namespace; name } =
  match namespace with Some namespace -> ":" ^ namespace ^ "/" ^ name | None -> ":" ^ name

let is_ns = function
  | V.List (V.Symbol ({ V.namespace = None; name = "ns" }, _) :: _, _) -> true
  | _ -> false

(* The ns form *)

(* An alias, where it is written, and the namespace it stands for. *)
type aliasing = { alias : string; written : V.location; stands_for : string }

(* One spec of a require, alone, and its alias: the checks across specs come after. *)
let spec b within form =
  let at = place form within in
  let malformed () = refuse (Some at) "malformed ns: expected [namespace :as alias :refer [name...]]" in
  let name vector = function
    | V.Symbol ({ V.namespace = None; name }, a) ->
      B.tick b;
      name, Option.value a.V.location ~default:at
    | _ ->
      refuse (Some (place vector at)) "malformed ns: :refer needs a vector of symbols without namespace" in
  let rec options alias referred = function
    | [] -> alias, referred
    | V.Keyword ({ V.namespace = None; name = ("as" | "refer") as option } as key) :: more ->
      B.tick b;
      let given = if option = "as" then Option.is_some alias else Option.is_some referred in
      if given then refuse (Some at) "malformed ns: option %s given twice" (keyword key);
      (match option, more with
       | _, [] -> malformed ()
       | "as", (V.Symbol ({ V.namespace = None; name }, _) as symbol) :: more ->
         options (Some (name, place symbol at)) referred more
       | "as", value :: _ ->
         refuse (Some (place value at)) "malformed ns: an alias must be a symbol without namespace"
       | _, V.Keyword _ :: _ -> refuse (Some at) ":refer :all is not supported: refer names explicitly"
       | _, (V.Vector (names, _) as vector) :: more ->
         let names = List.rev (List.rev_map (name vector) (V.Vector.to_list b names)) in
         options alias (Some names) more
       | _, value :: _ ->
         refuse (Some (place value at)) "malformed ns: :refer needs a vector of symbols without namespace")
    | V.Keyword key :: _ -> refuse (Some at) "malformed ns: unknown option %s in a require" (keyword key)
    | _ -> malformed () in
  match form with
  | V.Vector (items, _) ->
    (match V.Vector.to_list b items with
     | V.Symbol ({ V.namespace = None; name = required }, _) :: more ->
       let alias, referred = options None None more in
       ( { required; at; alias = Option.map fst alias; referred = Option.value referred ~default:[] },
         Option.map (fun (alias, written) -> { alias; written; stands_for = required }) alias )
     | _ -> malformed ())
  | _ -> malformed ()

(* What the specs read so far use: a namespace, an alias and a referred name are used once.
   [aliasings] has the aliases, the latest first. *)
type used = { namespaces : Seen.t; aliases : Seen.t; names : Seen.t; aliasings : aliasing list }

let require b (used, specs) form within =
  B.tick b;
  let spec, aliasing = spec b within form in
  if String.equal spec.required kernel || String.equal spec.required core then
    refuse (Some spec.at) "%s is referred implicitly and cannot be required" spec.required;
  if Seen.mem spec.required used.namespaces then
    refuse (Some spec.at) "malformed ns: %s is required twice" spec.required;
  let aliases =
    match spec.alias with
    | None -> used.aliases
    | Some alias ->
      if Seen.mem alias used.aliases then
        refuse (Some spec.at) "malformed ns: alias %s is used twice" alias;
      Seen.add alias used.aliases in
  let names =
    List.fold_left
      (fun names (name, at) ->
        B.tick b;
        if Seen.mem name names then refuse (Some at) "malformed ns: %s is referred twice" name;
        Seen.add name names)
      used.names spec.referred in
  let aliasings = Option.fold aliasing ~none:used.aliasings ~some:(fun a -> a :: used.aliasings) in
  { namespaces = Seen.add spec.required used.namespaces; aliases; names; aliasings }, spec :: specs

(* A checked ns form, and its aliases in order. *)
let declared b at form =
  let at = place form at in
  let malformed () =
    refuse (Some at) "malformed ns: expected (ns name docstring? attributes? (:require spec...)...)" in
  match form with
  | V.List (_ :: name :: parts, _) ->
    let doc, parts = match parts with V.String doc :: parts -> Some doc, parts | _ -> None, parts in
    let attributes, parts =
      match parts with
      | (V.Map (attributes, _) as map) :: parts -> Some (attributes, place map at), parts
      | _ -> None, parts in
    (* The kind and the order of the direct parts, before any of them is looked into. *)
    let clause = function
      | V.List (V.Keyword head :: specs, _) as clause -> B.tick b; head, specs, place clause at
      | _ -> malformed () in
    let clauses = List.rev (List.rev_map clause parts) in
    let name =
      match name with
      | V.Symbol ({ V.namespace = None; name }, _) -> name
      | _ -> refuse (Some (place name at)) "malformed ns: the name must be a symbol without namespace" in
    let doc_key = V.Keyword { V.namespace = None; name = "doc" } in
    let attributes, implicit_core =
      match attributes with
      | None -> V.Map.empty, true
      | Some (attributes, here) ->
        let implicit_core =
          match V.Map.find b (V.Keyword { V.namespace = Some "sexp-lang"; name = "core" }) attributes with
          | None -> true
          | Some (V.Bool stated) -> stated
          | Some _ -> refuse (Some here) "malformed ns: :sexp-lang/core must be true or false" in
        if Option.is_some doc && V.Map.mem b doc_key attributes then
          refuse (Some here) "malformed ns: both a docstring and a :doc attribute";
        attributes, implicit_core in
    let attributes =
      match doc with Some doc -> V.Map.add b doc_key (V.String doc) attributes | None -> attributes in
    let requires acc (head, specs, here) =
      match head with
      | { V.namespace = None; name = "require" } ->
        List.fold_left (fun acc form -> require b acc form here) acc specs
      | { V.namespace = None;
          name = "use" | "import" | "refer-clojure" | "gen-class" | "load" | "require-macros" } ->
        refuse (Some here) "%s is not supported: a namespace has only :require clauses" (keyword head)
      | _ -> refuse (Some here) "malformed ns: unknown clause %s" (keyword head) in
    let none =
      { namespaces = Seen.empty; aliases = Seen.empty; names = Seen.empty; aliasings = [] } in
    let used, specs = List.fold_left requires (none, []) clauses in
    { name; at; attributes; implicit_core; specs = List.rev specs }, List.rev used.aliasings
  | _ -> malformed ()

let declaration b at form = fst (declared b at form)

(* The import graph *)

type pending = { declared : declaration; found : found; rest : Sexp_reader.t }
type known = Root | Native | Loaded of info * bool

(* [path] has the modules whose requires are being resolved, the innermost first. *)
let cycle b path name =
  let rec back acc = function
    | [] -> acc
    | inner :: more ->
      B.tick b;
      if String.equal inner name then inner :: acc else back (inner :: acc) more in
  String.concat " -> " (back [ name ] path)

let plan b resolver ~known ~read name =
  let planned = ref Names.empty and order = ref [] and aliases = ref [] in
  let lookup name =
    match Names.find_opt name !planned with
    | Some (info, implicit_core) -> Some (Loaded (info, implicit_core))
    | None -> known name in
  (* Resolve [name], required by the form at [at] from the innermost module of [path]. [admit]
     checks the require once the ns form of [name] is read, before its own requires are. *)
  let rec visit path inside at name admit =
    B.tick b;
    match lookup name with
    | Some Root -> refuse at "%s is the root namespace" name
    | Some Native -> ()
    | Some (Loaded (info, implicit_core)) -> admit info implicit_core
    | None ->
      if Seen.mem name inside then refuse at "cyclic require: %s" (cycle b path name);
      (* What the host does to find a source is not counted: the limits are checked before. *)
      B.check b;
      match resolver.find name with
      | Error reason -> refuse at "namespace %s cannot be found: %s" name reason
      | Ok found ->
        read found;
        let rest = Sexp_reader.start b Sexp_reader.Code ~source:found.source found.bytes in
        let declared, aliasings =
          match Sexp_reader.next rest with
          | Some (here, form) when is_ns form -> declared b here form
          | Some (here, _) -> refuse (Some here) "module %s does not start with an ns form" name
          | None -> refuse at "module %s does not start with an ns form" name in
        if not (String.equal declared.name name) then
          refuse at "the source resolved for %s declares namespace %s" name declared.name;
        let info = { name; attributes = declared.attributes; exports = found.exports } in
        admit info declared.implicit_core;
        let path = name :: path and inside = Seen.add name inside in
        let require (spec : spec) =
          B.tick b;
          visit path inside (Some spec.at) spec.required (fun required uses_core ->
            if uses_core && not declared.implicit_core then
              refuse (Some spec.at) "%s states {:sexp-lang/core false} but requires %s, which uses %s" name
                spec.required core;
            match resolver.visible ~requirer:info ~required with
            | Ok () -> ()
            | Error reason ->
              refuse (Some spec.at) "namespace %s cannot be required from %s: %s" spec.required name reason)
        in
        B.enter b;
        (match
           if declared.implicit_core then visit path inside (Some declared.at) core (fun _ _ -> ());
           List.iter require declared.specs
         with
         | () -> B.leave b
         | exception x -> B.leave b; raise x);
        planned := Names.add name (info, declared.implicit_core) !planned;
        order := { declared; found; rest } :: !order;
        aliases := aliasings :: !aliases in
  (* The full name of a namespace names it everywhere: an expansion relies on it. The whole graph
     is resolved before, so that no namespace of it is missed. *)
  let check { alias; written; stands_for } =
    B.tick b;
    let taken =
      String.equal alias kernel || String.equal alias core || Option.is_some (lookup alias) in
    if taken && not (String.equal alias stands_for) then
      refuse (Some written) "alias %s is the name of a namespace" alias in
  match known name with
  | Some Root -> refuse None "%s is the root namespace" name
  | Some Native -> refuse None "%s is a native namespace of the host" name
  | Some (Loaded _) -> []
  | None ->
    (match known kernel with
     | Some Native -> ()
     | Some (Root | Loaded _) | None -> refuse None "the host does not provide %s" kernel);
    visit [] Seen.empty None name (fun _ _ -> ());
    List.iter (List.iter check) (List.rev !aliases);
    List.rev !order
