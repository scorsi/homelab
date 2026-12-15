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

let parse ~file ~read:read_bytes =
  let open Reader in
  let bad (form : datum) fmt = Printf.ksprintf (fun message ->
      Budget.invalid ~position:form.position message) fmt in
  (* This is a bounded data reader, not an evaluation. Its resource ceiling
     is independent of the per-build-file evaluation policy. *)
  let budget = Budget.start ~now:(fun () -> 0.) (Some infinity) (Some (16. *. 1024. *. 1024.)) in
  let list = Syntax.list budget in
  let symbol form = fst (Syntax.symbol form) in
  let name form =
    let n = symbol form in
    if not (Lexical.name n) then bad form "invalid name %s" n;
    n
  in
  let text valid what form = match form.node with
    | String s when valid s -> s
    | _ -> bad form "expected %s" what
  in
  let path = text relative "a relative path without empty, '.' or '..' components" in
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
        | {node = Symbol "library"; _} :: n :: (_ :: _ as modules) ->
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
  let check_members form members =
    Set.iter (fun p ->
        let rec ancestors prefix = function
          | [] | [_] -> ()
          | part :: rest ->
              let parent = Common.path prefix part in
              if Set.mem parent members then bad form "overlapping members %s and %s" parent p;
              ancestors parent rest
        in ancestors "" (Common.components p)) members
  in
  let closure fields =
    let members = List.fold_left (fun members form ->
        match list form with
        | [{node = Symbol "file"; _}; p] ->
            let p = path p in
            if Set.mem p members then bad form "duplicate member %s" p;
            Set.add p members
        | _ -> bad form "expected (file PATH)") Set.empty (arguments fields "members") in
    let pins = List.fold_left (fun pins form ->
        match list form with
        | [{node = Symbol "pin"; _}; source; snapshot] ->
            let snapshot = path snapshot in
            if Map.exists (fun _ p -> p = snapshot) pins then bad form "duplicate pin snapshot %s" snapshot;
            add form "pin" (manifest source) snapshot pins
        | _ -> bad form "expected (pin MANIFEST SNAPSHOT)") Map.empty (arguments fields "pins") in
    {members; pins}
  in
  let merge form name what a b =
    Map.union (fun key _ _ -> bad form "%s: overlapping %s %s" name what key) a b
  in
  try
    let reader = start ~subject:"toolchain catalog" ~header:"(toolchain-catalog 2)" budget (load budget read_bytes) in
    let rec forms components tools =
      match next reader with
      | None -> components, tools
      | Some form ->
          match list form with
          | {node = Symbol "component"; _} :: n :: rest ->
              let n = name n in
              let c = closure (fields form ["members"; "pins"] rest) in
              check_members form c.members;
              forms (add form "component" n c components) tools
          | {node = Symbol "toolchain"; _} :: n :: rest ->
              forms components (add form "toolchain" (name n) (form, rest) tools)
          | _ -> bad form "expected a component or toolchain declaration"
    in
    let components, tools = forms Map.empty Map.empty in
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
    Budget.check budget;
    tools
  with
  | Budget.Error (_, message, position) ->
      (match position with
       | Some p -> fail "toolchain" "%s:%d:%d: %s" file p.line p.column message
       | None -> fail "toolchain" "%s: %s" file message)
  | Stack_overflow | Out_of_memory -> fail "toolchain" "%s: catalog exceeds reader capacity" file
