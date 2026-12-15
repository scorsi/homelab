open Common
open Declaration

let toolchain = field "toolchain" (Symbol Token)
let platform = field "platform" (Text Token)
let srcs = field "srcs" (Texts (Relative, Set))
let flags = field "flags" (Texts (Enum [
    "-O0"; "-O2"; "-g0"; "-fPIC"; "-Wall"; "-Wextra"; "-Werror";
  ], Sequence {unique = true}))
let links = field "links" (Dependencies (Sequence {unique = true}))
let schemas = [schema ~rule:"c-object" [Field toolchain; Field platform; Field srcs; Field flags; Field links]]
let get target field = Option.get (Declaration.get target field)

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

let exports target =
  let paths = paths target in
  if List.for_all valid_path paths && unique (names paths) then List.map spec paths
  else [] (* [check] reports invalid source paths with the target label. *)

let check _ ~sources ~dependencies : (unit, string) result =
  let paths = List.assoc "c" sources in
  if paths = [] then Error "c-object requires at least one source"
  else match List.find_opt (fun path -> not (valid_path path)) paths with
  | Some path -> Error ("expected a .c source with a non-empty basename: " ^ path)
  | None when not (unique (names paths)) -> Error "C source basenames must be distinct"
  | None ->
      match List.find_opt (fun ({spec; _} : Rule.dependency) ->
          spec.kind <> Artifact.c_header || spec.abi <> Some "c") dependencies with
      | Some dep -> Error ("c-object cannot link " ^ dep.producer ^ ": expected a C header")
      | None when not (unique (List.map (fun (dep : Rule.dependency) -> dep.spec.name) dependencies)) ->
          Error "linked C header basenames must be distinct"
      | None -> Ok ()

let recipe target ~sources:_ ~dependencies ~exports:_ =
  let literal text = [Action.Literal text] in
  let dirs = List.map (fun (dep : Rule.dependency) -> Rule.mount_directory dep.slot) dependencies
             |> List.sort_uniq String.compare in
  let includes = List.concat_map (fun dir -> [literal "-I"; literal dir]) dirs in
  let consumed = List.map (fun (dep : Rule.dependency) -> Rule.Dependency dep.slot) dependencies in
  let actions, exports = paths target |> List.mapi (fun i path ->
      let spec = spec path in
      let id = "compile-" ^ string_of_int i in
      let argv = List.map literal (["--hlab-cc"; "-c"] @ get target flags) @ includes @
                 [literal "-o"; [Action.Output_name spec.name]; [Action.Input_path ("work" / path)]] in
      let step : Action.step =
        {program = Launcher; argv; cwd = "."; stdin = Null; stdout = "stdout"; stderr = "stderr"} in
      let action : Rule.action =
        {id; trace_name = "c-compile"; source_paths = [path]; consumed;
         operation = {steps = [step]; outputs = [spec, Action.File ("out" / spec.name)]}} in
      action, Rule.Output (id, spec.name)) |> List.split in
  Rule.static actions exports

let backend : Rule.t = {schemas; select; exports; check; recipe; forward = (fun _ _ -> false)}
