(* The configuration of the test command ([docs/cli.md], "Configuration"). *)

exception Refused of string

let fail fmt = Printf.ksprintf (fun message -> raise (Refused message)) fmt

let decimal text = text <> "" && String.for_all (function '0' .. '9' -> true | _ -> false) text

(* A decimal number from 1 to the largest unsigned 64-bit one. *)
let limit text =
  match Int64.of_string_opt ("0u" ^ text) with
  | Some value when decimal text && value <> 0L -> Some (float_of_string text)
  | Some _ | None -> None

(* The depth up to which the language guarantees that the host does not fail. *)
let depth text =
  match int_of_string_opt text with
  | Some value when decimal text && value >= 1 && value <= 10000 -> Some value
  | Some _ | None -> None

let absolute path = String.starts_with ~prefix:"/" path
let relative path =
  List.for_all (fun part -> part <> "" && part <> "." && part <> "..") (String.split_on_char '/' path)

(* The format of the host paths says what a hidden path is. *)
let is_host_path path =
  match Test_declaration.print_host_paths [path] with
  | _ -> true
  | exception Invalid_argument _ -> false

(* The lines that name one path each, all required, in the order of the reference. *)
let paths =
  ["hlab-build"; "build-config"; "hlab-package"; "package-config"; "store"; "index"; "passes";
   "scratch"; "work"]

(* [NAME present] or [NAME absent]. *)
let capability text =
  match String.split_on_char ' ' text with
  | [name; "present"] when Test_declaration.is_name name -> Some (name, true)
  | [name; "absent"] when Test_declaration.is_name name -> Some (name, false)
  | _ -> None

let parse file =
  let data, identity =
    try In_channel.with_open_bin file (fun channel ->
        let data = In_channel.input_all channel in
        let found = Unix.fstat (Unix.descr_of_in_channel channel) in
        data, (found.st_dev, found.st_ino))
    with Sys_error message -> fail "%s" message in
  if not (String.ends_with ~suffix:"\n" data) then fail "%s: missing final LF" file;
  let lines = String.split_on_char '\n' (String.sub data 0 (String.length data - 1)) in
  let header = ref false and time = ref None and memory = ref None and max_depth = ref None in
  let named = Hashtbl.create 9 in
  let library = ref None and projects = ref [] and capabilities = ref [] and hidden = ref [] in
  let once cell value = match !cell, value with
    | None, Some _ -> cell := value; true
    | _ -> false in
  let add cell path = if List.mem path !cell then false else (cell := path :: !cell; true) in
  let accept line =
    let keyword, argument = match String.index_opt line ' ' with
      | Some space ->
          String.sub line 0 space, String.sub line (space + 1) (String.length line - space - 1)
      | None -> line, "" in
    match keyword with
    | "test-config" when argument = "2" && not !header -> header := true; true
    | "eval-time-limit-ms" -> once time (limit argument)
    | "eval-memory-limit-bytes" -> once memory (limit argument)
    | "eval-depth-limit" -> once max_depth (depth argument)
    | "language-library" when absolute argument || relative argument -> once library (Some argument)
    | "namespace-project" when absolute argument -> add projects argument
    | "capability" ->
        (match capability argument with
         | Some (name, state) when not (List.mem_assoc name !capabilities) ->
             capabilities := (name, state) :: !capabilities; true
         | Some _ | None -> false)
    | "hidden-path" when is_host_path argument -> add hidden argument
    | _ when List.mem keyword paths && absolute argument && not (Hashtbl.mem named keyword) ->
        Hashtbl.add named keyword argument; true
    | _ -> false in
  List.iteri (fun i line ->
      if String.contains line '\000' || not (String.is_valid_utf_8 line) || not (accept line) then
        fail "%s: malformed or duplicate line %d" file (i + 1)) lines;
  if not !header then fail "%s: missing test-config 2" file;
  let given keyword = function
    | Some value -> value
    | None -> fail "%s: missing %s" file keyword in
  let required keyword cell = given keyword !cell in
  let time_ms = required "eval-time-limit-ms" time in
  let memory_bytes = required "eval-memory-limit-bytes" memory in
  let max_depth = required "eval-depth-limit" max_depth in
  let language_library = required "language-library" library in
  let path keyword = given keyword (Hashtbl.find_opt named keyword) in
  List.iter (fun keyword -> ignore (path keyword)) paths;
  {Test_configuration.file; identity; limits = {time_ms; memory_bytes; max_depth}; language_library;
   namespace_projects = List.rev !projects; capabilities = List.rev !capabilities;
   hidden_paths = List.rev !hidden;
   hlab_build = path "hlab-build"; build_config = path "build-config";
   hlab_package = path "hlab-package"; package_config = path "package-config";
   store = path "store"; index = path "index"; passes = path "passes"; scratch = path "scratch";
   work = path "work"}

let read file = try Ok (parse file) with Refused message -> Error message
