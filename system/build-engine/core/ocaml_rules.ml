open Common
open Declaration

let toolchain = field "toolchain" (Symbol Token)
let platform = field "platform" (Text Token)
let modules = field "modules" (Texts (Relative, Set))
let links = field "links" (Dependencies (Sequence {unique = true}))
let flags = field "flags" (Texts (Enum ["-g"; "-opaque"; "-no-keep-locs"], Sequence {unique = true}))
let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
let letters = upper ^ "abcdefghijklmnopqrstuvwxyz"
let tail = letters ^ "0123456789_'"
let stdlib = field "stdlib" (Texts (Identifier {first = upper; rest = tail; max_length = 255}, Set))
let schemas = [schema ~rule:"ocaml-library"
    [Field toolchain; Field platform; Field modules; Field links; Field flags; Field stdlib]]
let get target field = Option.get (Declaration.get target field)

let select target : Rule.selection =
  {toolchain = Some (get target toolchain, get target platform);
   sources = ["modules", List.map (fun path -> Path path) (get target modules)];
   dependencies = get target links}

type unit_sources = { stem : string; impl : string option; intf : string option }

exception Invalid of string
let reject fmt = Printf.ksprintf (fun message -> raise (Invalid message)) fmt
let checked f = try Ok (f ()) with Invalid message -> Error message

let valid_name first name =
  String.length name > 0 && String.length name <= 255 && String.contains first name.[0] &&
  String.for_all (String.contains tail) name

let units paths =
  if paths = [] then reject "ocaml-library requires at least one module";
  List.fold_left (fun units path ->
      (* Keep the compiler's textual report unambiguous: no whitespace,
         Makefile metacharacters, or path separators inside a component. *)
      if not (String.for_all (fun c -> String.contains (tail ^ "/.-") c) path) then
        reject "unsupported OCaml module path %S" path;
      let suffix = Filename.extension path in
      if suffix <> ".ml" && suffix <> ".mli" then reject "expected a .ml or .mli file: %s" path;
      let stem = Filename.remove_extension path in
      let base = Filename.basename stem in
      if not (valid_name letters base) then reject "invalid OCaml module basename %s" path;
      let name = String.capitalize_ascii base in
      let unit = match Map.find_opt name units with
        | None -> {stem; impl = None; intf = None}
        | Some unit when unit.stem = stem -> unit
        | Some unit -> reject "OCaml module %s is defined by both %s and %s" name unit.stem stem in
      let unit = match suffix, unit.impl, unit.intf with
        | ".ml", None, _ -> {unit with impl = Some path}
        | ".mli", _, None -> {unit with intf = Some path}
        | _ -> reject "duplicate OCaml module source %s" path in
      Map.add name unit units) Map.empty paths

let interface unit = match unit.intf with Some path -> path | None -> Option.get unit.impl

(* Before native compilation is implemented, linked targets promise the
   source defining each interface. The artifact role, not the filename or
   the producer label, supplies the OCaml module name to the consumer. *)
let module_source = Artifact.Specific ("ocaml", "module-source")
let interfaces units =
  Map.bindings units |> List.map (fun (name, unit) ->
      let path = interface unit in
      let spec : Artifact.spec =
        {name = Filename.basename path; kind = module_source; role = name; abi = None; executable = false} in
      spec, path)
  |> List.sort (fun ((a : Artifact.spec), _) (b, _) -> String.compare a.name b.name)

let exports target =
  match checked (fun () -> interfaces (units (get target modules))) with
  | Ok exports -> List.map fst exports
  | Error _ -> [] (* [check] reports the source error with the target label. *)

let environment target paths dependencies =
  let units = units paths in
  let stdlib = Set.of_list (get target stdlib) in
  Map.iter (fun name _ ->
      if Set.mem name stdlib then reject "OCaml module %s collides with the declared standard library" name) units;
  let external_names = List.fold_left (fun names ({spec; producer; _} : Rule.dependency) ->
      if spec.kind <> module_source || not (valid_name upper spec.role) then
        reject "cannot link %s: incompatible artifact %s" producer spec.name;
      if Map.mem spec.role units || Set.mem spec.role names then
        reject "OCaml module %s from %s collides with another module" spec.role producer;
      Set.add spec.role names) stdlib dependencies in
  units, external_names

let check target ~sources ~dependencies =
  checked (fun () -> ignore (environment target (List.assoc "modules" sources) dependencies))

let mount path = "work/" ^ path

let records paths report =
  let expected = Map.of_list (List.map (fun path -> mount path, path) paths) in
  let lines = match List.rev (String.split_on_char '\n' report) with
    | "" :: rest -> List.rev rest
    | _ -> reject "malformed OCaml report: missing final LF" in
  let declared = List.fold_left (fun declared line ->
      match String.split_on_char ':' line with
      | [source; names] ->
          let path = match Map.find_opt source expected with
            | Some path -> path
            | None -> reject "malformed OCaml report: unexpected source %S" source in
          if Map.mem path declared then reject "malformed OCaml report: duplicate record for %s" path;
          let names =
            match names with
            | "" -> []
            | names when names.[0] = ' ' -> String.split_on_char ' ' names |> List.tl
            | _ -> reject "malformed OCaml report: expected a space before module names for %s" path in
          let deps = List.fold_left (fun deps name ->
              if not (valid_name upper name) || Set.mem name deps then
                reject "malformed OCaml report: invalid or duplicate module %S for %s" name path;
              Set.add name deps) Set.empty names in
          Map.add path deps declared
      | _ -> reject "malformed OCaml report: expected one source record per line") Map.empty lines in
  List.iter (fun path ->
      if not (Map.mem path declared) then reject "malformed OCaml report: missing record for %s" path) paths;
  declared

let order edges =
  let ready, remaining, users = Map.fold (fun source deps (ready, remaining, users) ->
      let users = Set.fold (fun dep users ->
          Map.update dep (function None -> Some [source] | Some xs -> Some (source :: xs)) users) deps users in
      if Set.is_empty deps then Set.add source ready, remaining, users
      else ready, Map.add source (Set.cardinal deps) remaining, users) edges
      (Set.empty, Map.empty, Map.empty) in
  let cycle remaining =
    let rec walk seen rev source =
      if Set.mem source seen then
        let cycle = List.rev rev |> List.drop_while ((<>) source) in
        reject "OCaml module dependency cycle: %s" (String.concat " -> " (cycle @ [source]))
      else
        let next = Set.filter (fun dep -> Map.mem dep remaining) (Map.find source edges) |> Set.min_elt in
        walk (Set.add source seen) (source :: rev) next in
    walk Set.empty [] (fst (Map.min_binding remaining))
  in
  let rec loop ready remaining rev =
    match Set.min_elt_opt ready with
    | None when Map.is_empty remaining -> List.rev rev
    | None -> cycle remaining
    | Some source ->
        let ready, remaining = List.fold_left (fun (ready, remaining) user ->
            let count = Map.find user remaining - 1 in
            if count = 0 then Set.add user ready, Map.remove user remaining
            else ready, Map.add user count remaining)
            (Set.remove source ready, remaining) (Option.value ~default:[] (Map.find_opt source users)) in
        loop ready remaining ((source, Set.elements (Map.find source edges)) :: rev)
  in
  loop ready remaining []

let graph units external_names paths report =
  checked (fun () ->
      let own_interfaces = Map.fold (fun _ unit edges ->
          match unit.impl, unit.intf with
          | Some impl, Some intf -> Map.add impl intf edges
          | _ -> edges) units Map.empty in
      records paths report |> Map.mapi (fun path names ->
          let own = match Map.find_opt path own_interfaces with None -> Set.empty | Some intf -> Set.singleton intf in
          Set.fold (fun name deps ->
              match Map.find_opt name units with
              | Some unit -> Set.add (interface unit) deps
              | None when Set.mem name external_names -> deps
              | None -> reject "%s: unknown OCaml module %s" path name) names own)
      |> order)

let dependency_graph target ~sources ~dependencies report =
  let paths = List.assoc "modules" sources in
  match checked (fun () -> environment target paths dependencies) with
  | Ok (units, external_names) -> graph units external_names paths report
  | Error _ as err -> err

let recipe target ~sources ~dependencies ~exports:_ =
  let paths = List.assoc "modules" sources in
  let spec : Artifact.spec =
    {name = "modules.dep"; kind = Specific ("ocaml", "dependency-report");
     role = "modules"; abi = None; executable = false} in
  let argv = [[Action.Literal "-depend"]; [Action.Literal "-modules"]] @
             List.map (fun path -> [Action.Input_path (mount path)]) paths in
  let step : Action.step =
    {program = Launcher; argv; cwd = "."; stdin = Null; stdout = "out/modules.dep"; stderr = "stderr"} in
  let action : Rule.action =
    {id = "discover"; trace_name = "ocaml-depend"; source_paths = paths; consumed = [];
     operation = {steps = [step]; outputs = [spec, Action.Stdout 0]}} in
  let expand report =
    dependency_graph target ~sources ~dependencies report |> Result.map (fun _ ->
        (* D4 stops at the validated graph. D5 lowers it to compilation actions. *)
        Rule.Finish (List.map (fun (_, path) -> Rule.Source path) (interfaces (units paths)))) in
  Rule.Discover (action, spec.name, expand)

let backend : Rule.t = {schemas; select; exports; forward = (fun _ _ -> false); check; recipe}
