module B = Sexp_budget
module M = Sexp_module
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

type unreadable = Too_long | Not_regular | System of string

(* The descriptor is closed whatever happens; a file that cannot be closed could not be read. *)
let closing descriptor use =
  match use descriptor with
  | result -> Unix.close descriptor; result
  | exception cause ->
      (try Unix.close descriptor with Unix.Unix_error _ -> ());
      raise cause

(* [reserve] is asked for the bytes of the file before they are read. A memory limit that no
   string reaches is no bound. *)
let read_file ~reserve limits path =
  let bound =
    if limits.memory_bytes >= float_of_int Sys.max_string_length then Sys.max_string_length
    else int_of_float limits.memory_bytes + 1 in
  let content descriptor =
    let found = Unix.fstat descriptor in
    if found.st_kind <> Unix.S_REG then Error Not_regular
    else begin
      reserve (float_of_int (min found.st_size bound));
      let data = Buffer.create 4096 in
      let rec go () =
        let offset = Buffer.length data in
        let length = min 65536 (bound - offset) in
        let chunk = Test_linux.read_at descriptor ~offset ~length in
        Buffer.add_string data chunk;
        if length > 0 && String.length chunk = length then go () in
      go ();
      if float_of_int (Buffer.length data) > limits.memory_bytes then Error Too_long
      else Ok (Buffer.contents data)
    end in
  try closing (Test_linux.open_no_follow path) content with
  (* A symbolic link, and a socket: neither can be opened so. *)
  | Unix.Unix_error ((Unix.ELOOP | Unix.ENXIO), _, _) -> Error Not_regular
  | Unix.Unix_error (code, _, _) -> Error (System (Unix.error_message code))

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
  (* What is gone since it was listed is no entry, and a directory that is gone holds none; but a
     build file, for a project does not leave the index silently. *)
  let names where =
    try
      match Test_linux.open_directory (start // where) with
      | directory -> closing directory Test_linux.names
      | exception Unix.Unix_error (Unix.ENOENT, _, _) when where <> "" -> []
    with Unix.Unix_error (code, _, _) -> system (root // where) code in
  let rec walk found where =
    List.fold_left (fun found name ->
        let entry = where // name in
        match (Unix.lstat (start // entry)).st_kind with
        | Unix.S_REG when name = build_name -> where :: found
        | _ when name = build_name ->
            refuse "%s: build file is not a regular file" (root // entry)
        | Unix.S_DIR when name <> ".git" -> walk found entry
        | _ -> found
        | exception Unix.Unix_error (Unix.ENOENT, _, _) when name <> build_name -> found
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

let budget limits =
  B.start ~now:Test_linux.monotonic_time ~time_ms:limits.time_ms
    ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth

let limit file kind =
  let name = match kind with
    | B.Time -> "time"
    | B.Memory -> "memory"
    | B.Depth -> "depth"
    | B.Grace -> invalid_arg "Test_projects: the host asks for no cancellation" in
  {code = "evaluation-" ^ name ^ "-limit"; file = Some file; location = None;
   message = Printf.sprintf "evaluation exceeded its %s limit" name; chain = []}

(* [written] is the path of the file as the refusals that are not of its form name it. *)
let read_identity limits ~written file =
  try
    let budget = budget limits in
    match read_file ~reserve:(B.reserve budget) limits file with
    | Error Too_long -> raise (B.Exhausted B.Memory)
    | Error Not_regular -> refuse "%s: build file is not a regular file" written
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
  | B.Exhausted kind -> raise (Refused (limit file kind))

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
   the project is then looked at and read under [directory]. *)
let external_project limits root ~workspace ~seen where =
  let directory = resolved where in
  let twice first = refuse "duplicate project %s at %s and %s" first.name first.where where in
  (match within (resolved root) directory with
   | Some relative ->
       (match List.find_opt (fun project -> project.where = relative) workspace with
        | Some first -> twice first
        | None -> refuse "%s: external project inside the workspace" where)
   | None -> ());
  Option.iter twice
    (List.find_opt (fun project -> String.equal project.directory directory) seen);
  (match (Unix.lstat directory).st_kind with
   | Unix.S_DIR -> ()
   | _ -> system where Unix.ENOTDIR
   | exception Unix.Unix_error (code, _, _) -> system where code);
  let written = where / build_name and file = directory / build_name in
  (* Its type is looked at first: what is no file may not be opened either. What cannot be looked
     at is refused by the reading. *)
  (match (Unix.lstat file).st_kind with
   | Unix.S_REG -> ()
   | _ -> refuse "%s: build file is not a regular file" written
   | exception Unix.Unix_error _ -> ());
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
  let is kind file = match (Unix.lstat (library.directory / file)).st_kind with
    | found -> found = kind
    | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> false
    | exception Unix.Unix_error (code, _, _) ->
        let written = match library.kind with
          | Workspace -> library.directory
          | External -> library.where in
        system (written / file) code in
  if not (is Unix.S_DIR "modules" && is Unix.S_REG "modules/core.sexp") then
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

(* Files and sources *)

let read index path = read_file ~reserve:ignore index.limits path

(* What a test file declares must not depend on where its project lies, and a program sees the
   names of its sources (ex-location). *)
let source project path = String.concat "/" [project.layer; project.name; path]

let absolute index (location : V.location) =
  match String.split_on_char '/' location.source with
  | layer :: name :: (_ :: _ as path) ->
      (match project index name with
       | Some project when project.layer = layer ->
           {location with source = project.directory / String.concat "/" path}
       | Some _ | None -> location)
  | _ -> location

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

(* The place of a module: the path of its file is relative to the directory of its project. *)
type place = { project : project; under_tests : bool; relative : string }

(* The use of the modules by one evaluation: of the test file whose content is given, or of the
   namespace of a scenario. *)
type evaluation = {
  modules : modules;
  budget : B.t;
  own : project;
  test_file : string option;
  mutable served : (string * (place * Sexp_eval.found)) list;  (* the latest first *)
}

let of_test_file modules budget own bytes =
  {modules; budget; own; test_file = Some bytes; served = []}

let of_scenario modules budget own = {modules; budget; own; test_file = None; served = []}

let found evaluation =
  List.rev_map (fun (namespace, (_, found)) -> namespace, found) evaluation.served

let loaded_test_file = "test"

(* The native namespace of the runner: no file is ever read for its name. *)
let reserved = "test.native"

type origin = { owner : project; local : bool; path : string }

let origin evaluation namespace =
  match List.assoc_opt namespace evaluation.served with
  | Some ({project; under_tests; relative}, _) when namespace <> loaded_test_file ->
      Some {owner = project; local = under_tests; path = project.directory / relative}
  | Some _ | None -> None

let tests_directory = "tests"

(* The module of a namespace and its content, or the reason why there is none. *)
let locate {modules; budget; own; test_file; _} namespace =
  let length = float_of_int (String.length namespace) in
  (* A name of no character takes 40 bytes once the namespace is split: a string and a cell. *)
  B.reserve budget (40. *. length);
  match String.split_on_char '.' namespace with
  | _ when namespace = reserved && test_file <> None ->
      Error "test.native is native to the runner: a test file has no such namespace"
  | [] | [_] -> Error "a namespace is PRODUCT.NAME"
  | product :: parts ->
      match of_product modules.index product with
      | [] -> Error ("no project of product " ^ product)
      | projects ->
          let relative = "modules/" ^ String.concat "/" parts ^ ".sexp" in
          let places = List.concat_map (fun project ->
              let modules = {project; under_tests = false; relative} in
              if namespace = reserved then []
              else if test_file = None && String.equal project.name own.name then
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
              if not (p.under_tests || q.under_tests) then
                Error (Printf.sprintf "%s is in projects %s and %s of product %s"
                         relative p.project.name q.project.name product)
              else
                let p, q = if p.under_tests then q, p else p, q in
                Error (Printf.sprintf "%s is both %s of project %s and %s of project %s"
                         namespace p.relative p.project.name q.relative q.project.name)
          | None, None, [place, file] ->
              (* A limit that ends this evaluation is no content: the next one reads the file. *)
              let read () = read_file ~reserve:(B.reserve budget) modules.index.limits file in
              let content = once modules.contents file read in
              B.check budget;
              match content with
              | Ok bytes -> Ok (place, bytes)
              | Error Too_long -> raise (B.Exhausted B.Memory)
              | Error Not_regular -> Error (file ^ " is not a regular file")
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
  else match locate evaluation M.core with
    | Ok (core, _) -> layered M.core core.project ~by:p
    | Error _ -> Ok ()

(* The resolver *)

(* The project of the namespace that the host loads, which is the first one found. *)
let loader evaluation =
  match List.rev evaluation.served with
  | (_, (place, _)) :: _ -> place.project
  | [] -> evaluation.own

let find evaluation namespace =
  let serve place bytes =
    let add name value exports = V.Map.add evaluation.budget name value exports in
    let exports = add project_key (V.String place.project.name) V.Map.empty in
    let exports = if place.under_tests then add tests_key (V.Bool true) exports else exports in
    let found = {Sexp_eval.source = source place.project place.relative; bytes; exports} in
    if not (List.mem_assoc namespace evaluation.served) then
      evaluation.served <- (namespace, (place, found)) :: evaluation.served;
    Ok found in
  match evaluation.test_file with
  | Some bytes when namespace = loaded_test_file ->
      serve {project = evaluation.own; under_tests = false; relative = test_name} bytes
  | Some _ | None ->
      Result.bind (locate evaluation namespace) (fun (place, bytes) ->
          (* The core is first found for what the host loads, which implies it. *)
          Result.bind
            (if String.equal namespace M.core then
               layered namespace place.project ~by:(loader evaluation)
             else Ok ())
            (fun () -> serve place bytes))

let resolver evaluation = {Sexp_eval.find = find evaluation; visible = visible evaluation}

(* The ns form of a source, read again. None for a source that the language refused before its
   ns form was checked. *)
let declaration budget ({source; bytes; _} : Sexp_eval.found) =
  match Sexp_reader.next (Sexp_reader.start budget Sexp_reader.Code ~source bytes) with
  | Some (at, form) when M.is_ns form -> Some (M.declaration budget at form)
  | Some _ | None -> None
  | exception (Sexp_reader.Error _ | M.Refused _) -> None

let states_export evaluation namespace =
  let ( let* ) = Option.bind in
  let* _, found = List.assoc_opt namespace evaluation.served in
  let* declared = declaration evaluation.budget found in
  if V.Map.mem evaluation.budget (key "export") declared.attributes then
    Some (absolute evaluation.modules.index declared.at)
  else None

(* The diagnostic of an evaluation *)

let frames budget here trace =
  List.map (fun (frame : V.frame) ->
      B.tick budget;
      let site = Option.map here frame.site in
      match frame.kind with
      | V.Call -> Call (frame.label, site)
      | V.Expansion -> Expansion (frame.label, site)) trace

let causes budget here (error : V.error) =
  let rec go links (error : V.error) =
    B.tick budget;
    match error.cause with
    | Some cause -> go (Cause (Option.map here cause.location, cause.message) :: links) cause
    | None -> List.rev links in
  go [] error

(* The requires by which the load of [loaded] first reached [failing], from it back to [loaded].
   The resolver keeps no location of a require: the ns forms are read again, in the order of the
   load. The load went no further than a module without a declaration, which is then the failing
   one. *)
let requires budget here found ~loaded failing =
  let seen = Hashtbl.create 16 in
  let rec visit namespace =
    B.tick budget;
    if Hashtbl.mem seen namespace then None
    else begin
      Hashtbl.add seen namespace ();
      match Option.bind (List.assoc_opt namespace found) (declaration budget) with
      | None -> None
      | Some declared ->
          let implicit =
            if declared.implicit_core then
              [M.core, Required_implicitly_by (namespace, here declared.at)]
            else [] in
          let specs = List.map (fun (spec : M.spec) ->
              spec.required, Required_by (namespace, here spec.at)) declared.specs in
          List.find_map (fun (required, link) ->
              if String.equal required failing then Some [link]
              else Option.map (fun links -> links @ [link]) (visit required))
            (implicit @ specs)
    end in
  if String.equal failing loaded then [] else Option.value (visit loaded) ~default:[]

let failure index evaluation e ~loaded ~file ~unlocated ~last (outcome : Sexp_eval.outcome) =
  let here = absolute index and found = found evaluation in
  (* A chain follows a location only. *)
  let diagnostic code location message chain =
    match location with
    | Some _ -> {code; file = Some file; location; message; chain = chain @ [last]}
    | None -> {code; file = Some file; location; message; chain = []} in
  let located code location message chain =
    let location = match location with Some at -> Some (here at) | None -> unlocated in
    diagnostic code location message chain in
  let limited kind =
    let {code; message; _} = limit file kind in
    diagnostic code unlocated message [] in
  (* The module whose source holds a location. *)
  let holding (at : V.location) =
    match List.find_opt (fun (_, (found : Sexp_eval.found)) -> found.source = at.source) found with
    | Some (namespace, _) -> namespace
    | None -> loaded in
  (* The module being evaluated: the last whose evaluation started. *)
  let current () = match List.rev (Sexp_eval.namespaces e) with
    | namespace :: _ :: _ -> namespace
    | [_] | [] -> loaded in
  try
    let budget = budget index.limits in
    let requires = requires budget here found ~loaded in
    let built = match outcome with
      | Reader_refusal {location; message} ->
          located "evaluation-syntax" (Some location) message (requires (holding location))
      | Load_refusal {location; message} ->
          located "evaluation-load" location message
            (match location with Some at -> requires (holding at) | None -> [])
      | Analysis_refusal {location; message; expansions} ->
          located "evaluation-analysis" (Some location) message
            (frames budget here expansions @ requires (current ()))
      | Error error ->
          located "evaluation-runtime" error.location error.message
            (frames budget here error.trace @ causes budget here error @ requires (current ()))
      | Limit kind -> raise (B.Exhausted kind)
      | Cancelled -> invalid_arg "Test_projects.failure: a cancellation"
      | Value _ -> invalid_arg "Test_projects.failure: a value" in
    B.check budget;
    built
  with B.Exhausted kind -> limited kind
