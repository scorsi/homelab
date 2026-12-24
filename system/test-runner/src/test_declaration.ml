module B = Sexp_budget
module N = Sexp_number
module V = Sexp_value

type limits = { depth : int; memory_bytes : int; processor_ms : int }

type t = {
  backend : string;
  environments : string list;
  grace_ms : int;
  limits : limits;
  namespace : string;
  scenario : string;
  soft_deadline_ms : int;
  test : string;
}

let max_length = 65_536
let max_host_paths_length = 1_048_576

(* What is read is bounded by its length: this budget never runs out. *)
let budget =
  B.start ~now:(fun () -> 0.) ~time_ms:infinity ~memory_bytes:infinity ~max_depth:max_int

let shown value = Sexp_printer.to_string budget value
let quoted text = shown (V.String text)

let check condition message = if condition then Ok () else Error message

let rec each f = function
  | [] -> Ok ()
  | x :: more -> Result.bind (f x) (fun () -> each f more)

(* The first element that does not follow the one before it, with its number from 1. *)
let out_of_order texts =
  let rec go number = function
    | a :: (b :: _ as more) ->
        if String.compare a b < 0 then go (number + 1) more else Some (number + 1, b)
    | _ -> None in
  go 1 texts

(* Names *)

let is_name text =
  let is_letter c = c >= 'a' && c <= 'z' in
  text <> "" && String.length text <= 64 && is_letter text.[0]
  && String.for_all (fun c -> is_letter c || (c >= '0' && c <= '9') || c = '-') text

let is_environment_name text = is_name text && text <> "log" && text <> "clock"

let is_namespace_name text =
  String.length text <= 255 && String.contains text '.'
  && List.for_all is_name (String.split_on_char '.' text)

let is_component text =
  not (List.mem text [""; "."; ".."]) && String.length text <= 255
  && not (String.contains text '\000')

let is_environment_path text =
  text = "."
  || String.length text <= 4000 && String.is_valid_utf_8 text
     && List.for_all is_component (String.split_on_char '/' text)

let is_label text =
  match String.split_on_char ':' text with
  | [project; scenario] -> is_name project && is_name scenario
  | _ -> false

let is_test_name text = text <> "" && String.length text <= 255

let module_path name =
  if not (is_namespace_name name) then invalid_arg ("Test_declaration.module_path: " ^ name);
  "modules/" ^ String.map (function '.' -> '/' | c -> c) name ^ ".sexp"

(* The declaration *)

let source = "declaration.sexp"

let keys =
  ["backend"; "environments"; "grace-ms"; "limits"; "namespace"; "scenario"; "soft-deadline-ms";
   "test"]

let limit_keys = ["depth"; "memory-bytes"; "processor-ms"]

let keyword name = V.Keyword { V.namespace = None; name }

(* That a map has exactly the keys of the names given. [within] is written before a key. *)
let exactly within names map =
  let (let*) = Result.bind in
  let known = List.map keyword names in
  let absent key = V.Map.find budget key map = None in
  let foreign (key, _) = not (List.exists (V.equal budget key) known) in
  let* () =
    match List.find_opt absent known with
    | Some key -> Error ("missing key " ^ within ^ shown key)
    | None -> Ok () in
  match List.find_opt foreign (V.Map.bindings budget map) with
  | Some (key, _) -> Error ("unknown key " ^ within ^ shown key)
  | None -> Ok ()

(* The value of a key that the map has, of the kind that [take] accepts. *)
let field within map name take what =
  match Option.bind (V.Map.find budget (keyword name) map) take with
  | Some value -> Ok value
  | None -> Error (Printf.sprintf "%s:%s: expected %s" within name what)

let as_string = function V.String text -> Some text | _ -> None
let as_integer = function V.Number (N.Integer n) -> Some n | _ -> None
let as_map = function V.Map (map, _) -> Some map | _ -> None

let as_strings = function
  | V.Vector (items, _) ->
      let texts = List.map as_string (V.Vector.to_list budget items) in
      if List.for_all Option.is_some texts then Some (List.filter_map Fun.id texts) else None
  | _ -> None

let read bytes =
  let (let*) = Result.bind in
  let* () =
    check (String.length bytes <= max_length) (Printf.sprintf "longer than %d bytes" max_length) in
  let* values =
    match Sexp_reader.all budget Sexp_reader.Data ~source bytes with
    | values -> Ok (List.map snd values)
    | exception Sexp_reader.Error { location = { V.source; line; column }; message } ->
        Error (Printf.sprintf "%s:%d:%d: %s" source line column message) in
  let* value =
    match values with
    | [value] -> Ok value
    | _ -> Error (Printf.sprintf "expected one value, found %d" (List.length values)) in
  let* map = Option.to_result ~none:"expected a map" (as_map value) in
  let* () = exactly "" keys map in
  let string name = field "" map name as_string "a string" in
  let integer name = field "" map name as_integer "an integer" in
  let* backend = string "backend" in
  let* environments = field "" map "environments" as_strings "a vector of strings" in
  let* grace = integer "grace-ms" in
  let* limits = field "" map "limits" as_map "a map" in
  let* namespace = string "namespace" in
  let* scenario = string "scenario" in
  let* soft_deadline = integer "soft-deadline-ms" in
  let* test = string "test" in
  let within = ":limits " in
  let* () = exactly within limit_keys limits in
  let limit name = field within limits name as_integer "an integer" in
  let* depth = limit "depth" in
  let* memory = limit "memory-bytes" in
  let* processor = limit "processor-ms" in
  let is key accepts what text =
    check (accepts text) (Printf.sprintf "%s: %s is not %s" key (quoted text) what) in
  (* An integer that an OCaml integer does not hold is out of every range. *)
  let from_one ?(most = max_int) key n =
    match N.Integer.to_int n with
    | Some value when value >= 1 && value <= most -> Ok value
    | Some _ | None ->
        Error (Printf.sprintf "%s: %s is out of range" key (N.Integer.to_decimal budget n)) in
  let* () = is ":backend" is_name "a name" backend in
  let* () = each (is ":environments" is_environment_name "an environment name") environments in
  let* () =
    match out_of_order environments with
    | Some (_, name) -> Error (Printf.sprintf ":environments: %s is out of order" (quoted name))
    | None -> Ok () in
  let* grace_ms = from_one ":grace-ms" grace in
  let* depth = from_one ~most:10_000 ":limits :depth" depth in
  let* memory_bytes = from_one ":limits :memory-bytes" memory in
  let* processor_ms = from_one ":limits :processor-ms" processor in
  let* () = is ":namespace" is_namespace_name "a namespace name" namespace in
  let* () = is ":scenario" is_label "a label" scenario in
  let* soft_deadline_ms = from_one ":soft-deadline-ms" soft_deadline in
  let* () = check (is_test_name test) ":test: not a test name" in
  let* () = check (shown value ^ "\n" = bytes) "not in canonical form" in
  Ok {backend; environments; grace_ms; limits = {depth; memory_bytes; processor_ms}; namespace;
      scenario; soft_deadline_ms; test}

let print d =
  let map entries =
    let add map (name, value) = V.Map.add budget (keyword name) value map in
    V.Map (List.fold_left add V.Map.empty entries, V.no_annotation) in
  let string text = V.String text and integer n = V.Number (N.of_int n) in
  let environments =
    V.Vector (V.Vector.of_list budget (List.map string d.environments), V.no_annotation) in
  let limits =
    map
      ["depth", integer d.limits.depth; "memory-bytes", integer d.limits.memory_bytes;
       "processor-ms", integer d.limits.processor_ms] in
  let value =
    map
      ["backend", string d.backend; "environments", environments; "grace-ms", integer d.grace_ms;
       "limits", limits; "namespace", string d.namespace; "scenario", string d.scenario;
       "soft-deadline-ms", integer d.soft_deadline_ms; "test", string d.test] in
  let bytes = shown value ^ "\n" in
  match read bytes with
  | Ok _ -> bytes
  | Error message -> invalid_arg ("Test_declaration.print: " ^ message)

(* The host paths *)

let is_decimal text =
  text <> "" && String.for_all (fun c -> c >= '0' && c <= '9') text
  && (text = "0" || text.[0] <> '0')

let is_host_path path =
  String.length path <= 4095
  && match String.split_on_char '/' path with
     | "" :: (_ :: _ as components) -> List.for_all is_component components
     | _ -> false

let host_paths_start = "test-host-paths "
let host_paths_version = "1"

let read_host_paths bytes =
  let (let*) = Result.bind in
  let* () =
    check (String.length bytes <= max_host_paths_length)
      (Printf.sprintf "longer than %d bytes" max_host_paths_length) in
  let foreign = "not a list of host paths" in
  let* line = Option.to_result ~none:foreign (String.index_opt bytes '\n') in
  let first = String.sub bytes 0 line in
  let* () = check (String.starts_with ~prefix:host_paths_start first) foreign in
  let skip = String.length host_paths_start in
  let version = String.sub first skip (line - skip) in
  let* () = check (is_decimal version) foreign in
  let* () = check (version = host_paths_version) ("unknown host paths version " ^ version) in
  let rest = String.sub bytes (line + 1) (String.length bytes - line - 1) in
  let* () = check (rest = "" || String.ends_with ~suffix:"\000" rest) "truncated" in
  let paths =
    if rest = "" then []
    else String.split_on_char '\000' (String.sub rest 0 (String.length rest - 1)) in
  let* () =
    match List.find_index (fun path -> not (is_host_path path)) paths with
    | Some index -> Error (Printf.sprintf "path %d is not an absolute path" (index + 1))
    | None -> Ok () in
  match out_of_order paths with
  | Some (number, _) -> Error (Printf.sprintf "path %d is out of order" number)
  | None -> Ok paths

let print_host_paths paths =
  let path_and_end path =
    if String.contains path '\000' then invalid_arg "Test_declaration.print_host_paths: a NUL byte";
    path ^ "\000" in
  let bytes =
    host_paths_start ^ host_paths_version ^ "\n" ^ String.concat "" (List.map path_and_end paths) in
  match read_host_paths bytes with
  | Ok _ -> bytes
  | Error message -> invalid_arg ("Test_declaration.print_host_paths: " ^ message)
