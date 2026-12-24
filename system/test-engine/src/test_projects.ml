module B = Sexp_budget
module V = Sexp_value
module Names = Map.Make (String)

let ( / ) = Filename.concat

(* A path under a directory; the empty one is the directory itself. *)
let ( // ) directory path =
  if path = "" then directory else if directory = "" then path else directory / path

(* Diagnostics *)

type link =
  | Call of string * V.location option
  | Expansion of string * V.location option
  | Cause of V.location option * string
  | Required_by of string * V.location
  | Required_implicitly_by of string * V.location
  | Evaluating of string
  | Loading of string * string

type diagnostic = {
  code : string;
  file : string option;
  location : V.location option;
  message : string;
  chain : link list;
}

let place (at : V.location) = Printf.sprintf "%s:%d:%d" at.source at.line at.column

let line = function
  | Call (label, Some site) -> Printf.sprintf "in %s (%s)" label (place site)
  | Call (label, None) -> "in " ^ label
  | Expansion (label, Some site) -> Printf.sprintf "expanding %s (%s)" label (place site)
  | Expansion (label, None) -> "expanding " ^ label
  | Cause (Some at, message) -> Printf.sprintf "caused by %s: %s" (place at) message
  | Cause (None, message) -> "caused by " ^ message
  | Required_by (namespace, at) -> Printf.sprintf "required by %s (%s)" namespace (place at)
  | Required_implicitly_by (namespace, at) ->
      Printf.sprintf "required implicitly by %s (%s)" namespace (place at)
  | Evaluating file -> "evaluating " ^ file
  | Loading (namespace, label) -> Printf.sprintf "loading %s for the scenario %s" namespace label

let render diagnostic =
  let first = match diagnostic.location, diagnostic.file with
    | Some at, _ -> place at ^ ": " ^ diagnostic.message
    | None, Some file -> file ^ ": " ^ diagnostic.message
    | None, None -> diagnostic.message in
  let text = Buffer.create 256 in
  let write start line =
    Buffer.add_string text start;
    Buffer.add_string text (String.concat "\\n" (String.split_on_char '\n' line));
    Buffer.add_char text '\n' in
  write ("error " ^ diagnostic.code ^ " ") first;
  List.iter (fun link -> write "  " (line link)) diagnostic.chain;
  Buffer.contents text

exception Refused of diagnostic

let refuse ?file fmt =
  Printf.ksprintf (fun message ->
      raise (Refused {code = "index"; file; location = None; message; chain = []})) fmt

let system path code = refuse "%s: %s" path (Unix.error_message code)

(* The projects *)

type limits = { time_ms : float; memory_bytes : float; max_depth : int }
type kind = Workspace | External

type project = {
  name : string;
  product : string;
  layer : string;
  kind : kind;
  where : string;
  directory : string;
  test_file : string option;
}

let layers = ["foundation"; "system"; "infrastructure"; "applications"]
let layer_rank layer = List.find_index (String.equal layer) layers

let is_name text =
  let letter c = c >= 'a' && c <= 'z' in
  text <> "" && String.length text <= 64 && letter text.[0] &&
  String.for_all (fun c -> letter c || (c >= '0' && c <= '9') || c = '-') text

(* Files *)

type unreadable = Too_long | System of string

(* The descriptor is closed whatever happens; a file that cannot be closed could not be read. *)
let closing descriptor use =
  match use descriptor with
  | result -> Unix.close descriptor; result
  | exception cause ->
      (try Unix.close descriptor with Unix.Unix_error _ -> ());
      raise cause

(* The content of a regular file, which is opened without following a link. At most the memory
   limit and one byte are read; a limit that no string reaches is no bound. *)
let read_file limits file =
  let bound =
    if limits.memory_bytes >= float_of_int Sys.max_string_length then Sys.max_string_length
    else int_of_float limits.memory_bytes + 1 in
  let read descriptor =
    if (Unix.fstat descriptor).st_kind <> Unix.S_REG then
      raise (Unix.Unix_error (Unix.EINVAL, "openat2", file));
    let data = Buffer.create 4096 in
    let rec go () =
      let offset = Buffer.length data in
      let length = min 65536 (bound - offset) in
      let chunk = Test_linux.read_at descriptor ~offset ~length in
      Buffer.add_string data chunk;
      if length > 0 && String.length chunk = length then go () in
    go ();
    if float_of_int (Buffer.length data) > limits.memory_bytes then Error Too_long
    else Ok (Buffer.contents data) in
  try
    let directory = Unix.openfile (Filename.dirname file) [Unix.O_RDONLY; Unix.O_CLOEXEC] 0 in
    let descriptor = closing directory (fun directory ->
        Test_linux.open_beneath directory (Filename.basename file) ~read:true) in
    closing descriptor read
  with Unix.Unix_error (code, _, _) -> Error (System (Unix.error_message code))

let build_name = "build.sexp"
let test_name = "test.sexp"

let resolved path =
  try Unix.realpath path with Unix.Unix_error (code, _, _) -> system path code

(* The directories of the workspace that hold a build file, relative to its root, in bytewise
   order. A message names the root as it was given, and not the directory that it leads to. *)
let discover root =
  (match (Unix.stat root).st_kind with
   | Unix.S_DIR -> ()
   | _ | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) ->
       refuse "%s is not a directory" root
   | exception Unix.Unix_error (code, _, _) -> system root code);
  let start = resolved root in
  let names where =
    try closing (Test_linux.open_directory (start // where)) Test_linux.names
    with Unix.Unix_error (code, _, _) -> system (root // where) code in
  let rec walk found where =
    List.fold_left (fun found name ->
        let entry = where // name in
        match (Unix.lstat (start // entry)).st_kind with
        | Unix.S_REG when name = build_name -> where :: found
        | _ when name = build_name ->
            refuse "%s: build file is not a regular file" (root // entry)
        | Unix.S_DIR when name <> ".git" -> walk found entry
        | _ | exception Unix.Unix_error (Unix.ENOENT, _, _) -> found
        | exception Unix.Unix_error (code, _, _) -> system (root // entry) code)
      found (List.sort String.compare (names where)) in
  List.sort String.compare (walk [] "")

(* The first form *)

let key ?namespace name = V.Keyword {V.namespace; name}

(* The project and the product that the first form of a build file states. No other attribute is
   looked at: the build engine owns the form of a build file. *)
let identity budget file bytes =
  match Sexp_reader.next (Sexp_reader.start budget Sexp_reader.Code ~source:file bytes) with
  | Some (_, V.List (V.Symbol ({namespace = None; name = "ns"}, _) ::
                     V.Symbol ({namespace = None; name = "build"}, _) :: parts, _)) ->
      let parts = match parts with V.String _ :: parts -> parts | parts -> parts in
      let attributes = match parts with
        | V.Map (attributes, _) :: _ -> attributes
        | _ -> V.Map.empty in
      let name attribute = match V.Map.find budget (key attribute) attributes with
        | Some (V.String name) when is_name name -> name
        | Some _ | None -> refuse ~file "attribute :%s must be a name" attribute in
      let project = name "project" in
      project, name "product"
  | Some _ | None ->
      refuse ~file
        "a build file starts with (ns build {:project \"NAME\" :product \"NAME\"} ...)"

(* [written] is the path of the file as a refusal of the system names it. *)
let read_identity limits ~written file =
  try
    let budget = B.start ~now:Test_linux.monotonic_time ~time_ms:limits.time_ms
        ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth in
    match read_file limits file with
    | Error Too_long -> raise (B.Exhausted B.Memory)
    | Error (System message) -> refuse "%s: %s" written message
    | Ok bytes ->
        B.check budget;
        let identity = identity budget file bytes in
        B.check budget;
        identity
  with
  | Sexp_reader.Error {location; message} ->
      raise (Refused {code = "index"; file = Some file; location = Some location; message;
                      chain = [Evaluating file]})
  | B.Exhausted kind ->
      let name = match kind with
        | B.Time -> "time"
        | B.Memory -> "memory"
        | B.Depth -> "depth"
        | B.Grace -> invalid_arg "Test_projects: the host asks for no cancellation" in
      raise (Refused {code = "evaluation-" ^ name ^ "-limit"; file = Some file; location = None;
                      message = Printf.sprintf "evaluation exceeded its %s limit" name;
                      chain = []})

(* The index *)

type t = { limits : limits; projects : project list; names : project Names.t }

let limits index = index.limits
let projects index = index.projects
let project index name = Names.find_opt name index.names

(* In bytewise order of names. *)
let of_product index product =
  List.filter (fun project -> project.product = product)
    (List.map snd (Names.bindings index.names))

(* The layer is read from the directory once every build file is read: it is empty until then. *)
let workspace_project limits root where =
  let directory = root // where in
  let file = directory / build_name in
  let name, product = read_identity limits ~written:file file in
  let test_file = directory / test_name in
  let test_file = match (Unix.lstat test_file).st_kind with
    | Unix.S_REG -> Some test_file
    | _ -> refuse "%s: test file is not a regular file" (where // test_name)
    | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None
    | exception Unix.Unix_error (code, _, _) -> system test_file code in
  {name; product; layer = ""; kind = Workspace; where; directory; test_file}

(* The path of a directory under the root, both resolved; none when it lies outside. *)
let within root directory =
  let prefix = if String.ends_with ~suffix:"/" root then root else root ^ "/" in
  if String.equal directory root then Some ""
  else if String.starts_with ~prefix directory then
    let length = String.length prefix in
    Some (String.sub directory length (String.length directory - length))
  else None

(* [where] is the directory as the configuration writes it. It is resolved once: everything of
   the project is then looked at and read under [directory]. A directory that was read already is
   a project found twice, which the checks refuse: its build file is not opened again. *)
let external_project limits root ~workspace ~seen where =
  let directory = resolved where in
  let again project = {project with kind = External; where; test_file = None} in
  match within (resolved root) directory with
  | Some relative ->
      (match List.find_opt (fun project -> project.where = relative) workspace with
       | Some project -> again project
       | None -> refuse "%s: external project inside the workspace" where)
  | None ->
      match List.find_opt (fun project -> String.equal project.directory directory) seen with
      | Some project -> again project
      | None ->
          (match (Unix.lstat directory).st_kind with
           | Unix.S_DIR -> ()
           | _ -> system where Unix.ENOTDIR
           | exception Unix.Unix_error (code, _, _) -> system where code);
          let written = where / build_name and file = directory / build_name in
          (match (Unix.lstat file).st_kind with
           | Unix.S_REG -> ()
           | _ -> refuse "%s: build file is not a regular file" written
           | exception Unix.Unix_error (code, _, _) -> system written code);
          let name, product = read_identity limits ~written file in
          {name; product; layer = ""; kind = External; where; directory; test_file = None}

(* The directory is named after the project, and its parent after the layer. *)
let placed project =
  let layer = match project.kind with
    | Workspace ->
        (match String.split_on_char '/' project.where with
         | [layer; name] when name = project.name -> Some layer
         | _ -> None)
    | External ->
        if Filename.basename project.where = project.name then
          Some (Filename.basename (Filename.dirname project.where))
        else None in
  match layer with
  | Some layer when Option.is_some (layer_rank layer) -> {project with layer}
  | Some _ | None ->
      refuse "%s: project %s must be at <layer>/%s"
        (project.where // build_name) project.name project.name

let by_name projects =
  List.fold_left (fun names project ->
      match Names.find_opt project.name names with
      | Some first ->
          refuse "duplicate project %s at %s and %s" project.name first.where project.where
      | None -> Names.add project.name project names) Names.empty projects

let check_language_library projects path =
  let library = match List.find_opt (fun project -> project.where = path) projects with
    | Some library -> library
    | None -> refuse "language-library %s: not a project of the workspace" path in
  if library.product <> "sexp-lang" then
    refuse "language-library %s: project %s is of product %s, not sexp-lang"
      path library.name library.product;
  let is kind file = match (Unix.lstat file).st_kind with
    | found -> found = kind
    | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> false
    | exception Unix.Unix_error (code, _, _) -> system file code in
  let modules = library.directory / "modules" in
  if not (is Unix.S_DIR modules && is Unix.S_REG (modules / "core.sexp")) then
    refuse "language-library %s: no regular file modules/core.sexp" path

let create ~limits ~root ~language_library ~namespace_projects =
  if not (String.starts_with ~prefix:"/" root) then
    invalid_arg "Test_projects.create: the workspace root is relative";
  try
    let workspace = List.map (workspace_project limits root) (discover root) in
    let externals =
      if String.starts_with ~prefix:"/" language_library then
        language_library :: namespace_projects
      else namespace_projects in
    let externals = List.rev (List.fold_left (fun seen where ->
        external_project limits root ~workspace ~seen where :: seen) [] externals) in
    let projects = List.map placed (workspace @ externals) in
    let names = by_name projects in
    check_language_library projects language_library;
    Ok {limits; projects; names}
  with Refused diagnostic -> Error diagnostic

(* Finding a module *)

type state = Held of string | Absent | Not_followed of string | Failed of string

type modules = {
  index : t;
  states : (string, state) Hashtbl.t;  (* by the path of the file *)
  contents : (string, (string, unreadable) result) Hashtbl.t;  (* by the path of the file *)
}

let modules index = {index; states = Hashtbl.create 64; contents = Hashtbl.create 64}

let once table key compute =
  match Hashtbl.find_opt table key with
  | Some value -> value
  | None ->
      let value = compute () in
      Hashtbl.add table key value;
      value

(* What is at a path below a directory, given by its names: each directory is looked at, the outer
   first, then the file. *)
let rec look path = function
  | [] -> Held path
  | name :: rest ->
      let path = path / name in
      match (Unix.lstat path).st_kind with
      | Unix.S_REG when rest = [] -> Held path
      | _ when rest = [] -> Not_followed (path ^ " is not a regular file")
      | Unix.S_DIR -> look path rest
      | _ -> Not_followed (path ^ " is not a directory")
      | exception Unix.Unix_error (Unix.ENOENT, _, _) -> Absent
      | exception Unix.Unix_error (code, _, _) ->
          Failed (path ^ ": " ^ Unix.error_message code)

(* The use of the modules by one evaluation: of the test file whose content is given, or of a
   scenario. *)
type evaluation = {
  modules : modules;
  budget : B.t;
  own : project;
  test_file : string option;
  mutable found : (string * Sexp_eval.found) list;  (* the latest first *)
}

let of_test_file modules budget own bytes =
  {modules; budget; own; test_file = Some bytes; found = []}

let of_scenario modules budget own = {modules; budget; own; test_file = None; found = []}
let found evaluation = List.rev evaluation.found

type located = { project : project; under_tests : bool; relative : string }

let tests_directory = "tests"

(* The module of a namespace and its content, or the reason why there is none. *)
let locate {modules; budget; own; test_file; _} namespace =
  let length = float_of_int (String.length namespace) in
  (* A name of no character takes 40 bytes once the namespace is split: a string and a cell. *)
  B.reserve budget (40. *. length);
  match String.split_on_char '.' namespace with
  | [] | [_] -> Error "a namespace is PRODUCT.NAME"
  | product :: parts ->
      match of_product modules.index product with
      | [] -> Error ("no project of product " ^ product)
      | projects ->
          let relative = "modules/" ^ String.concat "/" parts ^ ".sexp" in
          let places = List.concat_map (fun project ->
              let modules = {project; under_tests = false; relative} in
              if test_file = None && String.equal project.name own.name then
                [modules; {project; under_tests = true; relative = tests_directory / relative}]
              else [modules]) projects in
          (* As many paths as the namespace has names, each no longer than the directory and the
             namespace: the budget is asked before they are built. *)
          let paths = float_of_int (List.length parts) in
          let state place =
            let directory = place.project.directory in
            B.reserve budget
              (paths *. (float_of_int (String.length directory) +. length +. 64.));
            once modules.states (directory / place.relative) (fun () ->
                look directory (String.split_on_char '/' place.relative)) in
          let states = List.map (fun place -> place, state place) places in
          let first reason = List.find_map (fun (_, state) -> reason state) states in
          let held = List.filter_map (function
              | place, Held file -> Some (place, file)
              | _ -> None) states in
          match first (function Not_followed reason -> Some reason | _ -> None),
                first (function Failed reason -> Some reason | _ -> None), held with
          | Some reason, _, _ | None, Some reason, _ -> Error reason
          | None, None, [] ->
              Error (Printf.sprintf "no project of product %s has %s" product relative)
          | None, None, (p, _) :: (q, _) :: _ ->
              Error (Printf.sprintf "%s is in projects %s and %s of product %s"
                       relative p.project.name q.project.name product)
          | None, None, [place, file] ->
              match once modules.contents file (fun () -> read_file modules.index.limits file) with
              | Ok bytes -> Ok (place, bytes)
              | Error Too_long -> raise (B.Exhausted B.Memory)
              | Error (System message) -> Error (file ^ ": " ^ message)

(* Visibility *)

(* The exports of a module say which project holds it, and whether under tests/modules. *)
let project_key = key "project"
let tests_key = key "tests"

let owner {modules; budget; _} (info : Sexp_eval.module_info) =
  let project = match V.Map.find budget project_key info.exports with
    | Some (V.String name) -> project modules.index name
    | Some _ | None -> None in
  match project with
  | Some project -> project
  | None -> invalid_arg "Test_projects: exports of another resolver"

let rank project = Option.get (layer_rank project.layer)
let system_rank = Option.get (layer_rank "system")

(* The layer rule of a require: what a test loads is part of system wherever it lies
   (HOMELAB-ADR-0010). *)
let layered namespace required ~by =
  if rank required > max system_rank (rank by) then
    Error (Printf.sprintf "%s is in layer %s, above what project %s in %s may require"
             namespace required.layer by.name by.layer)
  else Ok ()

let implies_core budget (info : Sexp_eval.module_info) =
  match V.Map.find budget (key ~namespace:"sexp-lang" "core") info.attributes with
  | Some (V.Bool false) -> false
  | Some _ | None -> true

let visible evaluation ~(requirer : Sexp_eval.module_info) ~(required : Sexp_eval.module_info) =
  let ( let* ) = Result.bind in
  let refuse_if refused fmt =
    Printf.ksprintf (fun reason -> if refused then Error reason else Ok ()) fmt in
  let budget = evaluation.budget in
  let p = owner evaluation required and q = owner evaluation requirer in
  let export = V.Map.find budget (key "export") required.attributes in
  let exported_to visibility = match export with
    | Some (V.Keyword {namespace = None; name}) -> name = visibility
    | Some _ | None -> false in
  let product = exported_to "product" and public = exported_to "public" in
  let other = p.name <> q.name in
  let* () = refuse_if (V.Map.mem budget tests_key required.exports && export <> None)
      "%s is under tests/modules and states an :export" required.name in
  let* () = refuse_if (export <> None && not (product || public))
      "%s states an :export that is neither :product nor :public" required.name in
  let* () = layered required.name p ~by:q in
  let* () = refuse_if (other && export = None)
      "%s is private to project %s" required.name p.name in
  let* () = refuse_if (other && product && p.product <> q.product)
      "%s has product visibility (%s, not %s)" required.name p.product q.product in
  (* The language asks about no implicit require: the layer of the language library is checked
     here for a namespace that implies the core, and in [find] for what the host loads. *)
  if not (implies_core budget required) then Ok ()
  else match locate evaluation Sexp_module.core with
    | Ok (core, _) -> layered Sexp_module.core core.project ~by:p
    | Error _ -> Ok ()

(* The resolver *)

(* The name of a file in the language does not say where its project lies: what a test file
   declares must not depend on it, and a program sees the names of its sources (ex-location). *)
let source project relative = String.concat "/" [project.layer; project.name; relative]

let find evaluation namespace =
  let serve place bytes =
    let add name value exports = V.Map.add evaluation.budget name value exports in
    let exports = add project_key (V.String place.project.name) V.Map.empty in
    let exports = if place.under_tests then add tests_key (V.Bool true) exports else exports in
    let found = {Sexp_eval.source = source place.project place.relative; bytes; exports} in
    if not (List.mem_assoc namespace evaluation.found) then
      evaluation.found <- (namespace, found) :: evaluation.found;
    Ok found in
  match evaluation.test_file with
  | Some bytes when namespace = "test" ->
      serve {project = evaluation.own; under_tests = false; relative = test_name} bytes
  | Some _ | None ->
      Result.bind (locate evaluation namespace) (fun (place, bytes) ->
          (* The core is first found for what the host loads, which implies it. *)
          Result.bind
            (if String.equal namespace Sexp_module.core then
               layered namespace place.project ~by:evaluation.own
             else Ok ())
            (fun () -> serve place bytes))

let resolver evaluation = {Sexp_eval.find = find evaluation; visible = visible evaluation}
