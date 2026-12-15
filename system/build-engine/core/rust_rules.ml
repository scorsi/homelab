open Declaration

type kind = Library | Staticlib | Binary | Test

let command = function Library -> "rlib" | Staticlib -> "staticlib" | Binary -> "bin" | Test -> "test"

let visibility = field "visibility" Visibility
let toolchain = field "toolchain" (Symbol Token)
let platform = field "platform" (Text Token)
let edition = field "edition" (Text (Enum ["2015"; "2018"; "2021"; "2024"]))
let optimize = field "optimize" (Text (Enum ["0"; "1"; "2"; "3"; "s"; "z"]))
let crate =
  let first = "abcdefghijklmnopqrstuvwxyz_" in
  field "crate" (Text (Identifier {first; rest = first ^ "0123456789"; max_length = 64}))
let flags = field "flags" (Texts (Enum [
    "-Cdebuginfo=0"; "-Cdebuginfo=1"; "-Cdebuginfo=2";
    "-Cpanic=abort"; "-Cpanic=unwind";
    "-Cdebug-assertions=on"; "-Cdebug-assertions=off";
    "-Coverflow-checks=on"; "-Coverflow-checks=off";
    "-Crelocation-model=pic"; "-Ccodegen-units=1";
  ], Sequence {unique = true}))
let cfg_initial = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ_"
let features =
  let first = cfg_initial ^ "0123456789" in
  field "features" (Texts (Identifier {first; rest = first ^ ".+-"; max_length = 64}, Set))
let cfgs =
  let name = {first = cfg_initial; rest = cfg_initial ^ "0123456789"; max_length = 64} in
  field "cfgs" (Texts (Identifier_setting {name; reserved = ["_"; "feature"]}, Set))
let root = field "root" (Text Relative)
let srcs = field "srcs" Sources
let run_srcs = field "run-srcs" Sources
let links = field "links" (Dependencies Set)
let output = field "output" (Text Leaf)

let bindings =
  ["rust-library", Library; "rust-staticlib", Staticlib;
   "rust-binary", Binary; "rust-test", Test]

let schemas =
  let fields = [Field visibility; Field toolchain; Field platform; Field edition; Field optimize;
                Field crate; Field flags; Field features; Field cfgs; Field root; Field srcs; Field links] in
  List.map (fun (rule, kind) ->
      schema ~rule (match kind with Binary -> Field output :: fields
        | Test -> Field run_srcs :: fields | Library | Staticlib -> fields)) bindings

let get target field = Option.get (Declaration.get target field)
let kind target = List.assoc (rule target) bindings
let rlib = Artifact.Specific ("rust", "rlib")
let c_abi = Some "c"

let select target : Rule.selection =
  {toolchain = get target toolchain; platform = get target platform;
   sources = ("compile", get target srcs) ::
     (if kind target = Test then ["run", get target run_srcs] else []);
   dependencies = get target links}

let exports target =
  let crate = get target crate in
  let spec name kind role abi executable : Artifact.spec = {name; kind; role; abi; executable} in
  match kind target with
  | Library -> [spec ("lib" ^ crate ^ ".rlib") rlib crate None false]
  | Staticlib -> [spec ("lib" ^ crate ^ ".a") Static_archive crate c_abi false]
  | Binary -> [spec (get target output) Executable crate None true]
  | Test -> [spec "stderr" Log "stderr" None false; spec "stdout" Log "stdout" None false]

let forward target (spec : Artifact.spec) = kind target = Library && spec.kind = rlib

let check target ~sources ~inherited dependencies =
  let root = get target root and kind = kind target in
  let accepts (artifact : Artifact.spec) =
    match kind with
    | Library | Staticlib -> artifact.kind = rlib
    | Binary | Test -> artifact.kind = rlib ||
        (artifact.kind = Static_archive && artifact.abi = c_abi)
  in
  let rec check_artifacts label roles = function
    | [] -> Ok roles
    | (artifact : Artifact.spec) :: rest ->
        if not (accepts artifact) then
          Error (Printf.sprintf "(%s) cannot link %s: incompatible artifact %s"
                   (command kind) label artifact.name)
        else if Common.Set.mem artifact.role roles then
          Error ("duplicate linked crate name " ^ artifact.role ^ " from " ^ label)
        else check_artifacts label (Common.Set.add artifact.role roles) rest
  in
  let rec check_dependencies roles = function
    | [] ->
        List.fold_left (fun checked (origin : Artifact.origin) ->
            Result.bind checked (fun roles -> check_artifacts origin.producer roles [origin.output]))
          (Ok roles) inherited |> Result.map (fun _ -> ())
    | (label, []) :: _ -> Error ("cannot link " ^ label ^ ": no exported artifacts")
    | (label, artifacts) :: rest ->
        Result.bind (check_artifacts label roles artifacts) (fun roles -> check_dependencies roles rest)
  in
  if not (List.mem root (List.assoc "compile" sources)) then Error ("required source not selected: " ^ root)
  else check_dependencies Common.Set.empty dependencies

let cfg_arguments target =
  let features = List.map (fun name -> "feature=\"" ^ name ^ "\"") (get target features) in
  (* rustc parses a Rust string literal. Declaration values are literal text. *)
  let quote_backslashes s = String.split_on_char '\\' s |> String.concat "\\\\" in
  let cfgs = List.map quote_backslashes (get target cfgs) in
  List.sort String.compare (features @ cfgs) |> List.concat_map (fun cfg -> ["--cfg"; cfg])

let work p = "work/" ^ p
let literal s = [Action.Literal s]

(* Dependency slots can mention producer labels; paths observed by rustc do
   not. The link check has already established that crate roles are unique. *)
let dependency_path slot (spec : Artifact.spec) =
  let base = if Artifact.inherited_path slot then "_outputs/_transitive/" else "_outputs/" in
  base ^ spec.role ^ "/" ^ spec.name

let link_arguments consumed =
  let open Action in
  let externs, dirs, archives = List.fold_left (fun (externs, dirs, archives) (slot, (spec : Artifact.spec)) ->
      let path = dependency_path slot spec in
      if spec.kind = rlib then
        let externs =
          if Artifact.inherited_path slot then externs else (spec.role, path) :: externs in
        externs, Common.Set.add (Filename.dirname path) dirs, archives
      else if spec.kind = Static_archive && spec.abi = c_abi then
        externs, dirs, [Literal "-Clink-arg="; Input_path (work path)] :: archives
      else invalid_arg ("unexpected Rust dependency artifact: " ^ path))
      ([], Common.Set.empty, []) consumed in
  let externs = List.sort (fun (a, _) (b, _) -> String.compare a b) externs
    |> List.concat_map (fun (role, path) -> [literal "--extern"; [Literal (role ^ "="); Input_path (work path)]]) in
  let dirs = Common.Set.elements dirs |> List.concat_map (fun dir -> List.map literal ["-L"; "dependency=" ^ dir]) in
  externs @ dirs @ List.rev archives

let recipe target ~sources ~dependencies ~exports : Rule.recipe =
  let open Action in
  let kind = kind target in
  let out name = "out/" ^ name in
  let spec, source, crate_type = match kind with
    | Test ->
        let spec : Artifact.spec =
          {name = "test"; kind = Executable; role = get target crate; abi = None; executable = true} in
        spec, File "test", "--test"
    | kind ->
        let spec : Artifact.spec = List.hd exports in spec, File (out spec.name), "--crate-type=" ^ command kind
  in
  let settings = ["--edition=" ^ get target edition; "--crate-name=" ^ get target crate; crate_type;
                  "--target=" ^ get target platform; "-Copt-level=" ^ get target optimize] in
  let argv = List.map literal (settings @ get target flags @ cfg_arguments target) @
             link_arguments dependencies @ [[Input_path (work (get target root))]; literal "-o"; [Output_name spec.name]] in
  let compile_step = {program = Launcher; argv; cwd = "work"; stdin = Null; stdout = "stdout"; stderr = "stderr"} in
  let compile : Rule.action =
    {id = "compile"; trace_name = (if kind = Test then "test-compile" else command kind);
     source_paths = List.assoc "compile" sources;
     consumed = List.map (fun (slot, spec) -> work (dependency_path slot spec), Rule.Dependency slot) dependencies;
     operation = {steps = [compile_step]; outputs = [spec, source]}}
  in
  match kind with
  | Test ->
      let step = {program = Mounted "test"; argv = [literal "--test-threads=1"]; cwd = "work"; stdin = Null;
                  stdout = out "stdout"; stderr = out "stderr"} in
      let outputs = List.map (fun (spec : Artifact.spec) ->
          spec, if spec.name = "stdout" then Stdout 0 else Stderr 0) exports in
      let run : Rule.action =
        {id = "run"; trace_name = "test-run"; source_paths = List.assoc "run" sources;
         consumed = ["test", Rule.Produced (compile.id, spec.name)];
         operation = {steps = [step]; outputs}} in
      {actions = [compile; run]; exports = List.map (fun (spec : Artifact.spec) -> run.id, spec.name) exports}
  | Library | Staticlib | Binary -> {actions = [compile]; exports = [compile.id, spec.name]}

let backend : Rule.t = {schemas; select; exports; forward; check; recipe}
