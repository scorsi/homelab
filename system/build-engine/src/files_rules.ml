open Declaration

let srcs = field "srcs" (Texts (Relative, Set))
let kind = field "kind" (Symbol (Enum ["c-header"; "data"]))
let role = field "role" (Text Leaf)
let schemas = [schema ~rule:"files" [Field srcs; Field kind; Field role]]
let get target field = Option.get (Declaration.get target field)

let paths target =
  List.sort (fun a b -> String.compare (Filename.basename a) (Filename.basename b)) (get target srcs)

let select target : Rule.selection =
  {sources = ["files", List.map (fun p -> Path p) (paths target)]; dependencies = []}

let exports target ~sources:_ =
  let kind, abi = match get target kind with
    | "c-header" -> Artifact.c_header, Some "c"
    | "data" -> Artifact.data, None
    | _ -> assert false in
  let role = get target role in
  List.map (fun path ->
      {Artifact.name = Filename.basename path; kind; role; abi; executable = false; requirements = []})
    (paths target)

let check _ ~sources ~dependencies:_ =
  if List.assoc "files" sources = [] then Error "files requires at least one source" else Ok ()

let recipe target ~platform:_ ~libraries:_ ~sources:_ ~dependencies:_ ~exports:_ =
  Rule.static [] (List.map (fun path -> Rule.Source path) (paths target))

let backend : Rule.t =
  {implementation = "files 2"; schemas; toolchain = None; select; exports; forward = (fun _ _ -> false); check; recipe}
