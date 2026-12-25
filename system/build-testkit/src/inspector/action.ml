(* An action of the build engine, read from the document that gives its layout,
   system/build-engine/docs/formats.md, "Action", with no source of the engine. The bytes are
   read into fields, and the fields written as text or as bytes again. *)

exception Refused of string

let refuse message = raise (Refused message)

type blob = { size : int64; digest : string }
type program = Launcher | Produced of string | Mounted of string
type atom = Literal of string | Mount of string | Output of string
type stdin = Null | From of string

type step = { program : program; argv : atom list list; cwd : string; stdin : stdin;
              stdout : string; stderr : string }

type file = { path : string; executable : bool; blob : blob }
type kind = Executable | Static_archive | Log | Opaque of string * string
type source = File of string | Stdout of int | Stderr of int

type output = { name : string; kind : kind; role : string; abi : string option;
                runs : bool; source : source }

type action = { toolchain : string; identity : string; runner : blob; platform : string;
                scratch_root : string; steps : step list; environment : (string * string) list;
                inputs : file list; consumed : file list; outputs : output list }

let header = "HBLD\003\002"

(* A text between quotes, on one line of printable ASCII whatever its bytes are. *)
let quoted text =
  let result = Buffer.create (String.length text + 2) in
  Buffer.add_char result '"';
  String.iter
    (function
      | ('"' | '\\') as character ->
          Buffer.add_char result '\\';
          Buffer.add_char result character
      | ' ' .. '~' as character -> Buffer.add_char result character
      | character -> Printf.bprintf result "\\x%02x" (Char.code character))
    text;
  Buffer.add_char result '"';
  Buffer.contents result

let hex bytes =
  String.concat ""
    (List.map (fun byte -> Printf.sprintf "%02x" (Char.code byte))
       (List.of_seq (String.to_seq bytes)))

(* Reading. Every function takes the name of what it reads, for the refusal. *)

type reader = { bytes : string; mutable position : int }

let take reader length field =
  if length > String.length reader.bytes - reader.position then refuse ("truncated " ^ field);
  let bytes = String.sub reader.bytes reader.position length in
  reader.position <- reader.position + length;
  bytes

let u32 reader field = Int32.to_int (String.get_int32_le (take reader 4 field) 0) land 0xffffffff

let tag reader field first last =
  let value = Char.code (take reader 1 field).[0] in
  if value < first || value > last then refuse ("unknown " ^ field);
  value

let bstr reader field =
  let length = u32 reader (field ^ " length") in
  take reader length field

let str reader field =
  let text = bstr reader field in
  if not (String.is_valid_utf_8 text) then refuse ("invalid UTF-8 in " ^ field);
  text

let is_relative path =
  (not (String.contains path '\000'))
  && List.for_all
       (function "" | "." | ".." -> false | _ -> true)
       (String.split_on_char '/' path)

let path reader field =
  let path = str reader field in
  if not (is_relative path) then refuse (Printf.sprintf "invalid %s path" field);
  path

let leaf reader field =
  let name = path reader field in
  if String.contains name '/' then refuse (field ^ " is not a leaf name");
  name

let flag reader = tag reader "executable flag" 0 1 = 1

let blob reader =
  ignore (tag reader "blob reference kind" 1 1);
  let size = String.get_int64_le (take reader 8 "blob size") 0 in
  ignore (tag reader "blob reference algorithm" 1 1);
  { size; digest = take reader 32 "blob digest" }

(* The count is not trusted: the file ends before an item that is not there. *)
let list reader field item =
  let rec items remaining found =
    if remaining = 0 then List.rev found else items (remaining - 1) (item reader :: found)
  in
  items (u32 reader (field ^ " count")) []

(* A list in strictly increasing order of a key, [by] being the name of the key. *)
let sorted reader field by key item =
  let previous = ref None in
  list reader field (fun reader ->
      let item = item reader in
      (match !previous with
       | Some before when String.compare before (key item) >= 0 ->
           refuse (Printf.sprintf "%s not strictly sorted by %s" field by)
       | _ -> previous := Some (key item));
      item)

let read_scratch_root reader =
  ignore (tag reader "policy tag" 1 1);
  let root = bstr reader "scratch root" in
  let length = String.length root in
  if not (root = "/"
          || (length > 1 && root.[0] = '/' && is_relative (String.sub root 1 (length - 1))))
  then refuse "invalid scratch root path";
  root

let read_atom reader =
  match tag reader "argument atom tag" 1 3 with
  | 1 ->
      let text = bstr reader "literal argument" in
      if String.contains text '\000' then refuse "NUL in literal argument";
      Literal text
  | 2 -> Mount (path reader "mount argument")
  | _ -> Output (leaf reader "output argument")

let read_step reader =
  let program =
    match tag reader "program tag" 1 3 with
    | 1 -> Launcher
    | 2 -> Produced (path reader "program")
    | _ -> Mounted (path reader "program")
  in
  let argv = list reader "argv" (fun reader -> list reader "atoms" read_atom) in
  let cwd = str reader "cwd" in
  if cwd <> "." && not (is_relative cwd) then refuse "invalid cwd path";
  let stdin =
    match tag reader "stdin tag" 1 2 with 1 -> Null | _ -> From (path reader "stdin")
  in
  let stdout = path reader "stdout" in
  let stderr = path reader "stderr" in
  { program; argv; cwd; stdin; stdout; stderr }

let read_variable reader =
  let name = bstr reader "environment name" in
  if name = "" || String.contains name '=' || String.contains name '\000' then
    refuse "invalid environment name";
  let value = bstr reader "environment value" in
  if String.contains value '\000' then refuse "NUL in environment value";
  (name, value)

let read_file reader =
  let path = path reader "mount" in
  let executable = flag reader in
  { path; executable; blob = blob reader }

let read_output reader =
  let name = leaf reader "output name" in
  let kind =
    match tag reader "output kind tag" 1 4 with
    | 1 -> Executable
    | 2 -> Static_archive
    | 3 -> Log
    | _ ->
        let owner = str reader "output kind owner" in
        Opaque (owner, str reader "output kind name")
  in
  let role = str reader "output role" in
  let abi =
    match tag reader "output ABI tag" 0 1 with 0 -> None | _ -> Some (str reader "output ABI")
  in
  let runs = flag reader in
  let source =
    match tag reader "output source tag" 1 3 with
    | 1 -> File (path reader "output file")
    | 2 -> Stdout (u32 reader "step index")
    | _ -> Stderr (u32 reader "step index")
  in
  { name; kind; role; abi; runs; source }

(* What no field shows alone. *)

(* The directories that lead to a relative path, the nearest first. *)
let rec parents path =
  match String.rindex_opt path '/' with
  | None -> []
  | Some slash ->
      let parent = String.sub path 0 slash in
      parent :: parents parent

let check action =
  let files = Hashtbl.create 64 and directories = Hashtbl.create 64 in
  let collision path = refuse ("path collision at " ^ quoted path) in
  let add_directory path =
    if Hashtbl.mem files path then collision path;
    Hashtbl.replace directories path ()
  in
  let add_file path =
    if Hashtbl.mem files path || Hashtbl.mem directories path then collision path;
    Hashtbl.replace files path ();
    List.iter add_directory (parents path)
  in
  let mounts = Hashtbl.create 64 in
  List.iter
    (fun (file : file) ->
      add_file file.path;
      Hashtbl.replace mounts file.path file.executable)
    (action.inputs @ action.consumed);
  (* The step that makes each captured stream. *)
  let captures = Hashtbl.create 16 in
  List.iteri
    (fun index step ->
      List.iter add_directory (step.cwd :: parents step.cwd);
      List.iter
        (fun path ->
          add_file path;
          Hashtbl.replace captures path index)
        [ step.stdout; step.stderr ])
    action.steps;
  let steps = Array.of_list action.steps in
  let locations = Hashtbl.create 16 in
  List.iter
    (fun output ->
      let captured index stream =
        if index >= Array.length steps then refuse "output step index out of range";
        stream steps.(index)
      in
      let location =
        match output.source with
        | File path -> add_file path; path
        | Stdout index -> captured index (fun step -> step.stdout)
        | Stderr index -> captured index (fun step -> step.stderr)
      in
      if Hashtbl.mem locations location then refuse ("duplicate output path " ^ quoted location);
      Hashtbl.replace locations location ())
    action.outputs;
  List.iteri
    (fun index step ->
      (* A file that an earlier step made: where it is a captured stream, its step is known. *)
      let made_before path =
        let late =
          match Hashtbl.find_opt captures path with Some maker -> maker >= index | None -> index = 0
        in
        if late then refuse ("no earlier step for " ^ quoted path);
        if Hashtbl.mem directories path then
          refuse ("file path names a directory " ^ quoted path);
        List.iter (fun parent -> if Hashtbl.mem files parent then collision parent) (parents path)
      in
      (match step.program with
       | Launcher -> ()
       | Mounted path ->
           if Hashtbl.find_opt mounts path <> Some true then
             refuse "program does not name an executable mount"
       | Produced path ->
           if Hashtbl.mem mounts path then refuse "produced program names a mount";
           made_before path);
      (match step.stdin with
       | From path when not (Hashtbl.mem mounts path) -> made_before path
       | From _ | Null -> ());
      List.iter
        (function
          | Mount path when not (Hashtbl.mem mounts path) ->
              refuse ("argument names an undeclared mount " ^ quoted path)
          | Output name when not (List.exists (fun output -> output.name = name) action.outputs) ->
              refuse ("argument names an undeclared output " ^ quoted name)
          | Mount _ | Output _ | Literal _ -> ())
        (List.concat step.argv))
    action.steps

let decode bytes =
  let reader = { bytes; position = 0 } in
  if take reader (String.length header) "action header" <> header then
    refuse "expected Action v2 header";
  let toolchain = str reader "toolchain" in
  let identity = take reader 32 "toolchain identity" in
  let runner = blob reader in
  let platform = str reader "platform" in
  let scratch_root = read_scratch_root reader in
  let steps = list reader "steps" read_step in
  if steps = [] then refuse "empty step list";
  let environment = sorted reader "environment" "name" fst read_variable in
  let mounts field = sorted reader field "path" (fun (file : file) -> file.path) read_file in
  let inputs = mounts "inputs" in
  let consumed = mounts "consumed" in
  let outputs = sorted reader "outputs" "name" (fun output -> output.name) read_output in
  if reader.position <> String.length bytes then refuse "trailing bytes";
  let action =
    { toolchain; identity; runner; platform; scratch_root; steps; environment; inputs; consumed;
      outputs }
  in
  check action;
  action

(* Writing the bytes. The lists are written in the order they have. *)

let put_tag buffer value = Buffer.add_uint8 buffer value
let put_u32 buffer value = Buffer.add_int32_le buffer (Int32.of_int value)

let put_str buffer text =
  put_u32 buffer (String.length text);
  Buffer.add_string buffer text

let put_list put buffer items =
  put_u32 buffer (List.length items);
  List.iter (put buffer) items

let put_flag buffer value = put_tag buffer (if value then 1 else 0)

let put_blob buffer blob =
  put_tag buffer 1;
  Buffer.add_int64_le buffer blob.size;
  put_tag buffer 1;
  Buffer.add_string buffer blob.digest

let put_tagged buffer value text = put_tag buffer value; put_str buffer text

let put_atom buffer = function
  | Literal text -> put_tagged buffer 1 text
  | Mount path -> put_tagged buffer 2 path
  | Output name -> put_tagged buffer 3 name

let put_step buffer step =
  (match step.program with
   | Launcher -> put_tag buffer 1
   | Produced path -> put_tagged buffer 2 path
   | Mounted path -> put_tagged buffer 3 path);
  put_list (put_list put_atom) buffer step.argv;
  put_str buffer step.cwd;
  (match step.stdin with Null -> put_tag buffer 1 | From path -> put_tagged buffer 2 path);
  put_str buffer step.stdout;
  put_str buffer step.stderr

let put_variable buffer (name, value) = put_str buffer name; put_str buffer value

let put_file buffer (file : file) =
  put_str buffer file.path;
  put_flag buffer file.executable;
  put_blob buffer file.blob

let put_output buffer output =
  put_str buffer output.name;
  (match output.kind with
   | Executable -> put_tag buffer 1
   | Static_archive -> put_tag buffer 2
   | Log -> put_tag buffer 3
   | Opaque (owner, name) -> put_tagged buffer 4 owner; put_str buffer name);
  put_str buffer output.role;
  (match output.abi with None -> put_tag buffer 0 | Some name -> put_tagged buffer 1 name);
  put_flag buffer output.runs;
  match output.source with
  | File path -> put_tagged buffer 1 path
  | Stdout index -> put_tag buffer 2; put_u32 buffer index
  | Stderr index -> put_tag buffer 3; put_u32 buffer index

let encode action =
  let buffer = Buffer.create 4096 in
  Buffer.add_string buffer header;
  put_str buffer action.toolchain;
  Buffer.add_string buffer action.identity;
  put_blob buffer action.runner;
  put_str buffer action.platform;
  put_tagged buffer 1 action.scratch_root;
  put_list put_step buffer action.steps;
  put_list put_variable buffer action.environment;
  put_list put_file buffer action.inputs;
  put_list put_file buffer action.consumed;
  put_list put_output buffer action.outputs;
  Buffer.contents buffer

(* Writing the text. *)

let print action =
  let line format = Printf.printf (format ^^ "\n") in
  let reference blob = Printf.sprintf "blob,%Lu,b3:%s" blob.size (hex blob.digest) in
  let digit value = if value then 1 else 0 in
  line "toolchain %s" (quoted action.toolchain);
  line "toolchain-identity %s" (hex action.identity);
  line "runner %s" (reference action.runner);
  line "platform %s" (quoted action.platform);
  line "policy local scratch-root %s" (quoted action.scratch_root);
  line "steps %d" (List.length action.steps);
  List.iteri
    (fun index step ->
      line "step %d program %s" index
        (match step.program with
         | Launcher -> "launcher"
         | Produced path -> "produced " ^ quoted path
         | Mounted path -> "mounted " ^ quoted path);
      line "step %d cwd %s" index (quoted step.cwd);
      line "step %d stdin %s" index
        (match step.stdin with Null -> "null" | From path -> "file " ^ quoted path);
      line "step %d stdout %s" index (quoted step.stdout);
      line "step %d stderr %s" index (quoted step.stderr);
      line "step %d argv %d" index (List.length step.argv);
      List.iteri
        (fun place atoms ->
          line "step %d arg %d atoms %d" index place (List.length atoms);
          List.iter
            (fun atom ->
              let kind, text =
                match atom with
                | Literal text -> ("literal", text)
                | Mount path -> ("mount", path)
                | Output name -> ("output", name)
              in
              line "step %d arg %d atom %s %s" index place kind (quoted text))
            atoms)
        step.argv)
    action.steps;
  line "environment %d" (List.length action.environment);
  List.iter
    (fun (name, value) -> line "variable %s %s" (quoted name) (quoted value))
    action.environment;
  let mounts field files =
    line "%s %d" field (List.length files);
    List.iter
      (fun (file : file) ->
        line "%s file %s executable %d ref %s" field (quoted file.path) (digit file.executable)
          (reference file.blob))
      files
  in
  mounts "inputs" action.inputs;
  mounts "consumed" action.consumed;
  line "outputs %d" (List.length action.outputs);
  List.iter
    (fun output ->
      line "output %s kind %s role %s abi %s executable %d source %s" (quoted output.name)
        (match output.kind with
         | Executable -> "executable"
         | Static_archive -> "static-archive"
         | Log -> "log"
         | Opaque (owner, name) -> Printf.sprintf "opaque %s %s" (quoted owner) (quoted name))
        (quoted output.role)
        (match output.abi with None -> "absent" | Some name -> quoted name)
        (digit output.runs)
        (match output.source with
         | File path -> "file " ^ quoted path
         | Stdout index -> Printf.sprintf "stdout %d" index
         | Stderr index -> Printf.sprintf "stderr %d" index))
    action.outputs

let read path =
  let bytes = Files.read path in
  try decode bytes with Refused message -> raise (Files.Failed (path, message))

let action path = print (read path)

(* The target is a new file: one that exists is refused, and one that could not be written
   whole does not stay. *)
let reencode_action path target =
  let bytes = encode (read path) in
  let failed message =
    let prefix = target ^ ": " in
    let start = String.length prefix in
    let message =
      if String.starts_with ~prefix message then
        String.sub message start (String.length message - start)
      else message
    in
    raise (Files.Failed (target, message))
  in
  let channel =
    try open_out_gen [ Open_wronly; Open_creat; Open_excl; Open_binary ] 0o644 target
    with Sys_error message -> failed message
  in
  try
    output_string channel bytes;
    close_out channel
  with Sys_error message ->
    close_out_noerr channel;
    (try Sys.remove target with Sys_error _ -> ());
    failed message
