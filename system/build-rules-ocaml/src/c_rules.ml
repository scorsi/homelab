open Common
open Declaration

let toolchain = field "toolchain" (Symbol Token)
let platform = field "platform" (Text Token)
let srcs = field "srcs" (Texts (Relative, Set))
let flags = field "flags" (Texts (Enum [
    "-O0"; "-O2"; "-g0"; "-fPIC"; "-Wall"; "-Wextra"; "-Werror";
  ], Sequence {unique = true}))
let links = field "links" (Dependencies (Sequence {unique = true}))
let link_flags = field "c-link-flags"
    (Texts (Enum ["-lunwind"; "-lutil"; "-lrt"; "-pthread"; "-lm"; "-ldl"], Sequence {unique = true}))
let schemas =
  let common = [Field toolchain; Field platform; Field srcs; Field flags; Field links] in
  [schema ~rule:"c-object" common; schema ~rule:"c-test" (Field link_flags :: common)]
let get target field = Option.get (Declaration.get target field)
let is_test target = rule target = "c-test"

let spec path : Artifact.spec =
  let stem = Filename.basename (Filename.remove_extension path) in
  {name = stem ^ ".o"; kind = Artifact.c_object; role = stem; abi = Some "c"; executable = false}

let paths target = List.sort (fun a b -> String.compare (spec a).name (spec b).name) (get target srcs)

let select target : Rule.selection =
  {toolchain = Some (get target toolchain, get target platform);
   sources = ["c", List.map (fun path -> Path path) (paths target)]; dependencies = get target links}

let valid_path path = Filename.extension path = ".c" && Lexical.leaf (spec path).role
let unique xs = List.length xs = Set.cardinal (Set.of_list xs)
let names paths = List.map (fun path -> (spec path).name) paths

let named name kind executable : Artifact.spec =
  {name; kind; role = name; abi = None; executable}

let test_executable = named "test" Executable true
let test_logs = List.map (fun name -> named name Log false) ["stderr"; "stdout"]

let exports target ~sources:_ =
  let paths = paths target in
  if is_test target then test_logs @ [test_executable]
  else if List.for_all valid_path paths && unique (names paths) then List.map spec paths
  else [] (* [check] reports invalid source paths with the target label. *)

let is_header (spec : Artifact.spec) = spec.kind = Artifact.c_header && spec.abi = Some "c"
let is_archive (spec : Artifact.spec) = spec.kind = Artifact.Static_archive && spec.abi = Some "c"

let check target ~sources ~dependencies : (unit, string) result =
  let paths = List.assoc "c" sources in
  let test = is_test target in
  if paths = [] then Error (rule target ^ " requires at least one source")
  else match List.find_opt (fun path -> not (valid_path path)) paths with
  | Some path -> Error ("expected a .c source with a non-empty basename: " ^ path)
  | None when not (unique (names paths)) -> Error "C source basenames must be distinct"
  | None ->
      match List.find_opt (fun ({spec; _} : Rule.dependency) ->
          not (is_header spec || (test && is_archive spec))) dependencies with
      | Some dep -> Error (rule target ^ " cannot link " ^ dep.producer ^
                           (if test then ": expected a C header or static archive" else ": expected a C header"))
      | None when not (unique (List.filter_map (fun ({spec; _} : Rule.dependency) ->
          if is_header spec then Some spec.name else None) dependencies)) ->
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

let object_recipe target dependencies =
  let includes = include_arguments dependencies and consumed = mounts dependencies in
  let actions, exports = paths target |> List.mapi (fun i path ->
      let spec = spec path in
      let id = "compile-" ^ string_of_int i in
      let argv = List.map literal (["--hlab-cc"; "-c"] @ get target flags) @ includes @
                 [literal "-o"; [Action.Output_name spec.name]; [Action.Input_path ("work" / path)]] in
      let action : Rule.action =
        {id; trace_name = "c-compile"; source_paths = [path]; consumed;
         operation = {steps = [launch argv]; outputs = [file spec]}} in
      action, Rule.Output (id, spec.name)) |> List.split in
  Rule.static actions exports

let test_recipe target dependencies =
  let headers, archives = List.partition (fun (dep : Rule.dependency) -> is_header dep.spec) dependencies in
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
  if is_test target then test_recipe target dependencies else object_recipe target dependencies

let backend : Rule.t = {schemas; select; exports; check; recipe; forward = (fun _ _ -> false)}
