open Common

type location = Bound | Relocatable
type closure = {members : Set.t; pins : string Map.t}
type toolchain = {
  host : string;
  target : string;
  location : location;
  launcher : string;
  closure : closure;
  libraries : Set.t Map.t;
}

let filename = "toolchains.sexp"

module V = Sexp_value

exception Refused of V.location * string

(* A form of the catalog with the place where a refusal of it is reported: its own for a symbol
   or a collection, that of the enclosing list for a string, a number, a keyword, a boolean or
   nil, which the reader does not locate. *)
type form = { value : V.t; at : V.location }

let located enclosing value =
  let at = match value with
    | V.Symbol (_, {location = Some at; _}) | V.List (_, {location = Some at; _})
    | V.Vector (_, {location = Some at; _}) | V.Map (_, {location = Some at; _})
    | V.Set (_, {location = Some at; _}) -> at
    | _ -> enclosing in
  {value; at}

let exceeded file (kind : Sexp_budget.kind) =
  let kind = match kind with
    | Time -> "time"
    | Memory -> "memory"
    | Depth -> "depth"
    | Grace -> invalid_arg "Toolchain_catalog: the engine asks for no cancellation" in
  fail "toolchain" "%s: reading the catalog exceeded its %s limit" file kind

(* The catalog is a data file (SEXP-LANG-ADR-0001): [contents] is read whole with the data profile
   of the language's reader, under [budget], and nothing is evaluated. *)
let parse budget ~file contents =
  let bad form fmt = Printf.ksprintf (fun message -> raise (Refused (form.at, message))) fmt in
  let list form = match form.value with
    | V.List (items, _) -> List.map (fun item -> Sexp_budget.tick budget; located form.at item) items
    | _ -> bad form "expected a proper list"
  in
  let symbol form = match form.value with
    | V.Symbol ({namespace = None; name}, _) -> name
    | V.Symbol ({namespace = Some namespace; name}, _) -> namespace ^ "/" ^ name
    | _ -> bad form "expected identifier"
  in
  let is name form = match form.value with
    | V.Symbol ({namespace = None; name = symbol}, _) -> String.equal symbol name
    | _ -> false
  in
  let name form =
    let n = symbol form in
    if not (Lexical.name n) then bad form "invalid name %s" n;
    n
  in
  let text valid what form = match form.value with
    | V.String s when valid s -> s
    | _ -> bad form "expected %s" what
  in
  (* Checking a path splits it into its components, which take 40 bytes for a component of no
     character: the budget is asked before a path is handled, as a native asks it for a text. *)
  let charge s = Sexp_budget.reserve budget (40. *. float_of_int (String.length s)) in
  let path = text (fun s -> charge s; relative s)
      "a relative path without empty, '.' or '..' components" in
  let token = text (fun s ->
      s <> "" && String.for_all (function 'a'..'z' | 'A'..'Z' | '0'..'9' | '_' | '-' | '.' -> true | _ -> false) s)
      "a platform token" in
  let fields form required forms =
    let fields = List.fold_left (fun fields field ->
        match list field with
        | key :: values ->
            let key = symbol key in
            if not (List.mem key required) then bad field "unknown field %s" key;
            if Map.mem key fields then bad field "duplicate field %s" key;
            Map.add key (field, values) fields
        | [] -> bad field "empty field") Map.empty forms in
    List.iter (fun key -> if not (Map.mem key fields) then bad form "missing field %s" key) required;
    fields
  in
  let arguments fields name = snd (Map.find name fields) in
  let argument fields name =
    match Map.find name fields with
    | _, [value] -> value
    | field, _ -> bad field "field %s requires exactly one argument" name
  in
  let add form what key value map =
    if Map.mem key map then bad form "duplicate %s %s" what key;
    Map.add key value map
  in
  let module_name = text (fun s ->
      let n = String.length s in
      n > 0 && n <= 255 && (match s.[0] with 'A'..'Z' -> true | _ -> false) &&
      String.for_all (function 'A'..'Z' | 'a'..'z' | '0'..'9' | '_' | '\'' -> true | _ -> false) s)
      "an OCaml module name" in
  let libraries forms =
    List.fold_left (fun (libraries, names) form ->
        match list form with
        | library :: n :: (_ :: _ as modules) when is "library" library ->
            let n = name n in
            let modules, names = List.fold_left (fun (modules, names) form ->
                let m = module_name form in
                if Set.mem m names then bad form "duplicate library module %s" m;
                Set.add m modules, Set.add m names) (Set.empty, names) modules in
            add form "library" n modules libraries, names
        | _ -> bad form "expected (library NAME MODULE ...) with at least one module")
      (Map.empty, Set.empty) forms |> fst
  in
  let manifest form =
    let p = path form in
    match components p with
    | ["bootstrap"; "pins"; _; leaf] when Filename.check_suffix leaf ".sha256" && leaf <> ".sha256" -> p
    | _ -> bad form "pin must name bootstrap/pins/PIN/MANIFEST.sha256"
  in
  (* Each ancestor of a member is a text as long as the member may be, built and compared: the
     budget is asked for it first, so that the work on a deep path is within the limits. *)
  let check_members form members =
    Set.iter (fun p ->
        charge p;
        let rec ancestors prefix = function
          | [] | [_] -> ()
          | part :: rest ->
              Sexp_budget.reserve budget (float_of_int (String.length prefix + String.length part + 1));
              let parent = Common.path prefix part in
              if Set.mem parent members then bad form "overlapping members %s and %s" parent p;
              ancestors parent rest
        in ancestors "" (Common.components p)) members
  in
  let closure fields =
    let members = List.fold_left (fun members form ->
        match list form with
        | [file; p] when is "file" file ->
            let p = path p in
            if Set.mem p members then bad form "duplicate member %s" p;
            Set.add p members
        | _ -> bad form "expected (file PATH)") Set.empty (arguments fields "members") in
    let pins = List.fold_left (fun pins form ->
        match list form with
        | [pin; source; snapshot] when is "pin" pin ->
            let snapshot = path snapshot in
            if Map.exists (fun _ p -> Sexp_budget.tick budget; p = snapshot) pins then
              bad form "duplicate pin snapshot %s" snapshot;
            add form "pin" (manifest source) snapshot pins
        | _ -> bad form "expected (pin MANIFEST SNAPSHOT)") Map.empty (arguments fields "pins") in
    {members; pins}
  in
  let merge form name what a b =
    Map.union (fun key _ _ -> bad form "%s: overlapping %s %s" name what key) a b
  in
  try
    (* The whole file is validated before any form is looked at. *)
    let read = Sexp_reader.all budget Sexp_reader.Data ~source:file contents in
    let read = List.map (fun (at, value) -> {value; at}) read in
    let header = "expected (toolchain-catalog 2) as the first form" in
    let declarations = match read with
      | [] -> raise (Refused ({source = file; line = 1; column = 1}, header))
      | first :: rest ->
          (match first.value with
           | V.List ([V.Symbol ({namespace = None; name = "toolchain-catalog"}, _); V.Number version], _)
             when Sexp_number.is_exact version
               && Sexp_number.compare budget version (Sexp_number.of_int 2) = Some 0 -> ()
           | _ -> bad first "%s" header);
          rest
    in
    let components, tools = List.fold_left (fun (components, tools) form ->
        Sexp_budget.tick budget;
        match list form with
        | kind :: n :: rest when is "component" kind ->
            let n = name n in
            let c = closure (fields form ["members"; "pins"] rest) in
            check_members form c.members;
            add form "component" n c components, tools
        | kind :: n :: rest when is "toolchain" kind ->
            components, add form "toolchain" (name n) (form, rest) tools
        | _ -> bad form "expected a component or toolchain declaration")
        (Map.empty, Map.empty) declarations in
    let tools = Map.mapi (fun n (form, forms) ->
        let fields = fields form ["host"; "target"; "location"; "launcher"; "uses"; "members"; "pins"; "libraries"] forms in
        let host = token (argument fields "host") and target = token (argument fields "target") in
        let location_form = argument fields "location" in
        let location = match symbol location_form with
          | "bound" -> Bound | "relocatable" -> Relocatable
          | _ -> bad location_form "location must be bound or relocatable"
        in
        let launcher = path (argument fields "launcher") in
        let closure = List.fold_left_map (fun used use ->
            let component = name use in
            if Set.mem component used then bad use "duplicate use of component %s" component;
            match Map.find_opt component components with
            | None -> bad use "unknown component %s" component
            | Some c -> Set.add component used, c) Set.empty (arguments fields "uses") |> snd
          |> List.fold_left (fun a b ->
              (match Set.min_elt_opt (Set.inter a.members b.members) with
               | Some p -> bad form "%s: overlapping member %s" n p
               | None -> ());
              {members = Set.union a.members b.members;
               pins = merge form n "pin" a.pins b.pins}) (closure fields) in
        let snapshots = List.map snd (Map.bindings closure.pins) in
        if List.length (List.sort_uniq String.compare snapshots) <> List.length snapshots then
          bad form "%s: overlapping pin snapshots" n;
        check_members form closure.members;
        {host; target; location; launcher; closure; libraries = libraries (arguments fields "libraries")}) tools in
    Sexp_budget.check budget;
    tools
  with
  | Sexp_reader.Error {location = at; message} ->
      fail "toolchain" "%s:%d:%d: %s" file at.line at.column message
  | Refused (at, message) ->
      (* A limit that the work so far has exceeded is the failure, not the form refused after. *)
      (match Sexp_budget.check budget with
       | () -> fail "toolchain" "%s:%d:%d: %s" file at.line at.column message
       | exception Sexp_budget.Exhausted kind -> exceeded file kind)
  | Sexp_budget.Exhausted kind -> exceeded file kind
