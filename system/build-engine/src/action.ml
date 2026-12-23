open Common
open Formats

type file = string * bool * Cas_ref.blob
type program = Launcher | Produced of string | Mounted of string
type atom = Literal of string | Input_path of string | Output_name of string
type stdin = Null | From_file of string

type step = {
  program : program;
  argv : atom list list;
  cwd : string;
  stdin : stdin;
  stdout : string;
  stderr : string;
}

type output_source = File of string | Stdout of int | Stderr of int
type operation = { steps : step list; outputs : (Artifact.spec * output_source) list }

type t = {
  toolchain : string;
  identity : Blake3_digest.t;
  runner : Cas_ref.blob;
  platform : string;
  scratch_root : string;
  operation : operation;
  inputs : file list;
  consumed : file list;
  environment : (string * string) list;
}

let file_path (p, _, _) = p
let name ((spec : Artifact.spec), _) = spec.name
let specs a = List.map fst a.operation.outputs
let set_by key xs = List.sort (fun a b -> String.compare (key a) (key b)) xs |> sorted key
let text s = not (String.contains s '\000')
let utf8 s = text s && String.is_valid_utf_8 s
let output_path op source =
  let step i = match List.nth_opt op.steps i with
    | Some step -> step | None -> raise (Invalid "invalid output step") in
  match source with
  | File path -> path
  | Stdout i -> require (i >= 0) "invalid output step"; (step i).stdout
  | Stderr i -> require (i >= 0) "invalid output step"; (step i).stderr

let make ~toolchain ~identity ~runner ~platform ~scratch_root ~environment ~inputs ~consumed operation =
  require (Lexical.name toolchain && platform <> "" && utf8 platform) "invalid action toolchain or platform";
  require (absolute scratch_root && (scratch_root = "/" ||
           List.for_all Lexical.component (List.tl (components scratch_root)))) "invalid scratch root";
  require (operation.steps <> []) "action has no steps";
  let inputs = set_by file_path inputs and consumed = set_by file_path consumed
  and environment = set_by fst environment
  and outputs = set_by name operation.outputs in
  List.iter (fun (n, v) ->
      require (n <> "" && text n && not (String.contains n '=') && text v) "invalid action environment")
    environment;
  let mounts = List.fold_left (fun mounts (p, x, _) ->
      require (not (Map.mem p mounts)) ("duplicate mount: " ^ p);
      Map.add p x mounts) Map.empty (inputs @ consumed) in
  (* Collect file paths and their implicit parent directories before accepting
     a layout. A file cannot also denote a directory, regardless of order. *)
  let files = ref Set.empty and dirs = ref (Set.of_list ["."; "work"; "out"]) in
  let rec parents p =
    let parent = Filename.dirname p in
    if parent <> "." && not (Set.mem parent !dirs) then begin
      dirs := Set.add parent !dirs;
      parents parent
    end in
  let add_file p =
    require (relative p) ("invalid action path: " ^ p);
    require (not (Set.mem p !files)) ("duplicate action path: " ^ p);
    files := Set.add p !files;
    parents p
  in
  Map.iter (fun p _ -> add_file p) mounts;
  let named = Set.of_list (List.map name outputs) in
  let captures = ref Set.empty and produced = ref Set.empty in
  List.iteri (fun i step ->
      let generated p =
        if not (Set.mem p !produced) then (add_file p; produced := Set.add p !produced)
      in
      (match step.program with
       | Launcher -> ()
       | Mounted p -> require (Map.find_opt p mounts = Some true) ("not an executable mount: " ^ p)
       | Produced p ->
           require (i > 0) ("no earlier step can produce " ^ p);
           generated p);
      require (step.cwd = "." || relative step.cwd) ("invalid working directory: " ^ step.cwd);
      parents step.cwd;
      dirs := Set.add step.cwd !dirs;
      (match step.stdin with
       | Null -> ()
       | From_file p when Map.mem p mounts || Set.mem p !captures -> ()
       | From_file p ->
           require (i > 0) ("no earlier step can produce stdin " ^ p);
           generated p);
      List.iter (fun p -> add_file p; captures := Set.add p !captures) [step.stdout; step.stderr];
      List.iter (List.iter (function
          | Literal s -> require (text s) "NUL in argument"
          | Input_path p -> require (Map.mem p mounts) ("unknown input placeholder: " ^ p)
          | Output_name n -> require (Set.mem n named) ("unknown output placeholder: " ^ n))) step.argv)
    operation.steps;
  let locations = ref Set.empty in
  List.iter (fun ((spec : Artifact.spec), source) ->
      require (Lexical.leaf spec.name) ("invalid output name: " ^ spec.name);
      require (utf8 spec.role && Option.fold ~none:true ~some:utf8 spec.abi) ("invalid output metadata: " ^ spec.name);
      (match spec.kind with
       | Specific (owner, kind) -> require (utf8 owner && utf8 kind) ("invalid output kind: " ^ spec.name)
       | Executable | Static_archive | Log -> ());
      let p = output_path operation source in
      require (not (Set.mem p !locations)) ("output locations collide: " ^ p);
      locations := Set.add p !locations;
      match source with
      | File _ when not (Set.mem p !produced) -> add_file p
      | File _ | Stdout _ | Stderr _ -> ()) outputs;
  require (Set.disjoint !dirs !files) "action file collides with a directory";
  {toolchain; identity; runner; platform; scratch_root; operation = {operation with outputs};
   inputs; consumed; environment}

let relative_to ~cwd p =
  let rec drop from dest = match from, dest with
    | a :: from, b :: dest when a = b -> drop from dest
    | _ -> String.concat "/" (List.map (fun _ -> "..") from @ dest)
  in
  drop (if cwd = "." then [] else components cwd) (components p)

let argv a step =
  let path = relative_to ~cwd:step.cwd in
  let outputs = List.map (fun ((spec : Artifact.spec), source) ->
      spec.name, output_path a.operation source) a.operation.outputs in
  List.map (fun atoms -> List.map (function
      | Literal s -> s
      | Input_path p -> path p
      | Output_name name -> path (List.assoc name outputs)) atoms |> String.concat "") step.argv

let encode a =
  let open Formats.Write in
  let b = Buffer.create 512 in
  let tagged tag b s = u8 b tag; sized b s in
  let atom b = function Literal s -> tagged 1 b s | Input_path p -> tagged 2 b p | Output_name n -> tagged 3 b n in
  let step b s =
    (match s.program with Launcher -> u8 b 1 | Produced p -> tagged 2 b p | Mounted p -> tagged 3 b p);
    list b (fun b -> list b atom) s.argv;
    sized b s.cwd;
    (match s.stdin with Null -> u8 b 1 | From_file p -> tagged 2 b p);
    sized b s.stdout; sized b s.stderr
  in
  let output b ((spec : Artifact.spec), source) =
    sized b spec.name;
    (match spec.kind with
     | Executable -> u8 b 1 | Static_archive -> u8 b 2 | Log -> u8 b 3
     | Specific (owner, kind) -> tagged 4 b owner; sized b kind);
    sized b spec.role;
    (match spec.abi with None -> u8 b 0 | Some abi -> tagged 1 b abi);
    u8 b (Bool.to_int spec.executable);
    match source with
    | File p -> tagged 1 b p | Stdout i -> u8 b 2; u32 b i | Stderr i -> u8 b 3; u32 b i
  in
  bytes b "HBLD\003\002";
  sized b a.toolchain; bytes b (Blake3_digest.wire a.identity); bytes b (Cas_ref.wire a.runner);
  sized b a.platform; u8 b 1; sized b a.scratch_root;
  list b step a.operation.steps;
  list b (fun b (name, value) -> sized b name; sized b value) a.environment;
  list b write_file a.inputs; list b write_file a.consumed;
  list b output a.operation.outputs;
  Buffer.contents b

let key = Action_key.of_canonical ~blake3:Store.blake3
let artifact_file (path, artifact) =
  path, (Artifact.spec artifact).executable, Artifact.reference artifact

let store_call fn =
  try fn () with Store.Error (status, msg) ->
    fail (if status = Store.err_corrupt then "store-corrupt" else "execution") "%s" msg
