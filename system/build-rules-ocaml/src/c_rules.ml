open Common
open Declaration

let toolchain = field "toolchain" (Symbol Token)
let platform = field "platform" (Text Token)
let srcs = field "srcs" (Texts (Relative, Set))
let flags = field "flags" (Texts (Enum C_abi.compile_flags, Sequence {unique = true}))
let links = field "links" (Dependencies (Sequence {unique = true}))
let link_flags = field "c-link-flags"
    (Texts (Enum C_abi.link_flags, Sequence {unique = true}))
let schemas =
  let common = [Field toolchain; Field platform; Field srcs; Field flags; Field links] in
  [schema ~rule:"c-test" (Field link_flags :: common)]
let get target field = Option.get (Declaration.get target field)
let paths target = get target srcs

let select target : Rule.selection =
  {toolchain = Some (get target toolchain, get target platform);
   sources = ["c", List.map (fun path -> Path path) (paths target)]; dependencies = get target links}

let valid_path path = Filename.extension path = ".c" && Lexical.leaf (Filename.basename (Filename.remove_extension path))
let unique xs = List.length xs = Set.cardinal (Set.of_list xs)

let named name kind executable : Artifact.spec =
  {name; kind; role = name; abi = None; executable}

let test_executable = named "test" Executable true
let test_logs = List.map (fun name -> named name Log false) ["stderr"; "stdout"]

let exports _ ~sources:_ = test_logs @ [test_executable]

let check target ~sources ~dependencies : (unit, string) result =
  let paths = List.assoc "c" sources in
  if paths = [] then Error (rule target ^ " requires at least one source")
  else match List.find_opt (fun path -> not (valid_path path)) paths with
  | Some path -> Error ("expected a .c source with a non-empty basename: " ^ path)
  | None when not (unique (List.map Filename.basename paths)) -> Error "C source basenames must be distinct"
  | None ->
      match List.find_opt (fun ({spec; _} : Rule.dependency) ->
          not (C_abi.is_header spec || C_abi.is_archive spec)) dependencies with
      | Some dep -> Error (rule target ^ " cannot link " ^ dep.producer ^
                           ": expected a C header or static archive")
      | None when not (unique (List.filter_map (fun ({spec; _} : Rule.dependency) ->
          if C_abi.is_header spec then Some spec.name else None) dependencies)) ->
          Error "linked C header basenames must be distinct"
      | None -> Ok ()

let literal text = [Action.Literal text]

let include_arguments dependencies =
  let dirs = List.map (fun (dep : Rule.dependency) -> Rule.mount_directory dep.slot) dependencies
             |> List.sort_uniq String.compare in
  List.concat_map (fun dir -> [literal "-I"; literal dir]) dirs

let mounts dependencies = List.map (fun (dep : Rule.dependency) -> Rule.Dependency dep.slot) dependencies

let launch argv : Action.step =
  {program = Launcher; argv; cwd = "."; stdin = Null; stdout = "stdout"; stderr = "stderr"}

let file (spec : Artifact.spec) = spec, Action.File ("out" / spec.name)

let test_recipe target dependencies =
  let headers, archives = List.partition (fun (dep : Rule.dependency) -> C_abi.is_header dep.spec) dependencies in
  let source_paths = paths target and exe = test_executable in
  let sources = List.map (fun path -> [Action.Input_path ("work" / path)]) source_paths in
  let libraries = List.map (fun (dep : Rule.dependency) -> [Action.Input_path (Rule.mount_path dep.slot)]) archives in
  let argv = List.map literal (get target flags) @ include_arguments headers @ sources @ libraries @
             List.map literal (get target link_flags) @ [literal "-o"; [Action.Output_name exe.name]] in
  let compile : Rule.action =
    {id = "compile"; trace_name = "c-test-compile"; source_paths; consumed = mounts dependencies;
     operation = {steps = [launch argv]; outputs = [file exe]}} in
  let step : Action.step =
    {program = Mounted "test"; argv = []; cwd = "work"; stdin = Null; stdout = "out/stdout"; stderr = "out/stderr"} in
  let outputs = List.map (fun (spec : Artifact.spec) ->
      spec, if spec.name = "stdout" then Action.Stdout 0 else Action.Stderr 0) test_logs in
  let run : Rule.action =
    {id = "run"; trace_name = "test-run"; source_paths = []; consumed = [Rule.Produced ("test", (compile.id, exe.name))];
     operation = {steps = [step]; outputs}} in
  Rule.static [compile; run]
    (List.map (fun (spec : Artifact.spec) -> Rule.Output (run.id, spec.name)) test_logs @
     [Rule.Output (compile.id, exe.name)])

let recipe target ~libraries:_ ~sources:_ ~dependencies ~exports:_ =
  test_recipe target dependencies

let backend : Rule.t = {schemas; select; exports; check; recipe; forward = (fun _ _ -> false)}
