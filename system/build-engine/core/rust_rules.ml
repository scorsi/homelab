open Declaration

type kind = Library | Staticlib | Binary | Test

let tag = function Library -> 1 | Staticlib -> 2 | Binary -> 3 | Test -> 4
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
let links = field "links" (Dependencies Set)
let output = field "output" (Text Leaf)

let bindings =
  ["rust-library", Library; "rust-staticlib", Staticlib;
   "rust-binary", Binary; "rust-test", Test]

let schemas =
  let fields = [Field visibility; Field toolchain; Field platform; Field edition; Field optimize;
                Field crate; Field flags; Field features; Field cfgs; Field root; Field srcs; Field links] in
  List.map (fun (rule, kind) ->
      schema ~rule (if kind = Binary then Field output :: fields else fields)) bindings

let get target field = Option.get (Declaration.get target field)
let kind target = List.assoc (rule target) bindings
let rlib = Artifact.Specific ("rust", "rlib")
let c_abi = Some "c"

let select target : Rule.selection =
  {toolchain = get target toolchain; platform = get target platform;
   sources = get target srcs; dependencies = get target links}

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
  if not (List.mem root sources) then Error ("required source not selected: " ^ root)
  else check_dependencies Common.Set.empty dependencies

let cfg_arguments target =
  let features = List.map (fun name -> "feature=\"" ^ name ^ "\"") (get target features) in
  (* rustc parses a Rust string literal. Declaration values are literal text. *)
  let quote_backslashes s = String.split_on_char '\\' s |> String.concat "\\\\" in
  let cfgs = List.map quote_backslashes (get target cfgs) in
  List.sort String.compare (features @ cfgs) |> List.concat_map (fun cfg -> ["--cfg"; cfg])

let link_arguments consumed =
  let externs, dirs, archives = List.fold_left (fun (externs, dirs, archives) (path, artifact) ->
      let spec = Artifact.spec artifact in
      if spec.kind = rlib then
        let externs =
          if Artifact.inherited_path path then externs else (spec.role, path) :: externs in
        externs, Common.Set.add (Filename.dirname path) dirs, archives
      else if spec.kind = Static_archive && spec.abi = c_abi then
        externs, dirs, ("-Clink-arg=" ^ path) :: archives
      else invalid_arg ("unexpected Rust dependency artifact: " ^ path))
      ([], Common.Set.empty, []) consumed in
  let externs = List.sort (fun (a, _) (b, _) -> String.compare a b) externs
    |> List.concat_map (fun (role, path) -> ["--extern"; role ^ "=" ^ path]) in
  let dirs = Common.Set.elements dirs |> List.concat_map (fun dir -> ["-L"; "dependency=" ^ dir]) in
  externs @ dirs @ List.rev archives

(* Transitional kind-3 encoding for the existing vectors and cache keys.
   The v1 schema is Rust-specific; the engine treats these bytes as opaque. *)
let lower_v1 (context : Rule.context) target kind ~inputs ~consumed ~output_names =
  let open Formats.Write in
  let b = Buffer.create 512 in
  let pair b (k, v) = sized b k; sized b v in
  header b 3;
  u8 b (tag kind);
  sized b (get target toolchain);
  sized b context.identity;
  bytes b (Cas_ref.wire context.runner);
  sized b (get target platform);
  sized b (get target edition);
  sized b (get target optimize);
  sized b (get target crate);
  list b sized (get target flags);
  list b sized (get target features);
  list b sized (get target cfgs);
  sized b (get target root);
  list b Formats.write_file inputs;
  list b Formats.write_file (List.map Action.artifact_file consumed);
  list b pair context.environment;
  list b sized output_names;
  sized b "local";
  Buffer.contents b

let action context target ~inputs ~consumed ~exports : Action.operation =
  let open Action in
  let kind = kind target in
  let output_names = List.map (fun (spec : Artifact.spec) -> spec.name) exports in
  let out name = "out/" ^ name in
  let test_program = "test" in
  let from_work name = "../" ^ name in
  let crate_type, output = match kind with
    | Test -> "--test", from_work test_program
    | kind -> "--crate-type=" ^ command kind, from_work (out (List.hd output_names))
  in
  let settings = ["--edition=" ^ get target edition; "--crate-name=" ^ get target crate; crate_type;
                  "--target=" ^ get target platform; "-Copt-level=" ^ get target optimize] in
  let argv = settings @ get target flags @ cfg_arguments target @ link_arguments consumed @
             [get target root; "-o"; output] in
  let compile = {program = Launcher; argv; cwd = "work"; stdin = Null; stdout = "stdout"; stderr = "stderr"} in
  let steps = match kind with
    | Test ->
        [compile; {program = Produced {path = test_program; argv0 = output}; argv = [];
                   cwd = compile.cwd; stdin = compile.stdin; stdout = out "stdout"; stderr = out "stderr"}]
    | Library | Staticlib | Binary -> [compile]
  in
  let outputs = List.map (fun (spec : Artifact.spec) -> spec, out spec.name) exports in
  {canonical = lower_v1 context target kind ~inputs ~consumed ~output_names;
   trace_name = command kind; steps; outputs}

let backend : Rule.t = {schemas; select; exports; forward; check; action}
