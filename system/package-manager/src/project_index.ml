module B = Sexp_budget
module D = Package_declaration
module V = Sexp_value
module Map = Map.Make (String)

let ( / ) = Filename.concat

type limits = { time_ms : float; memory_bytes : float; max_depth : int }

let budget limits =
  B.start ~now:Linux_calls.monotonic_time ~time_ms:limits.time_ms
    ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth

type kind = Workspace | External

type project = {
  name : string;
  product : string;
  layer : string;
  kind : kind;
  where : string;
  directory : string;
  package_file : string option;
}

type refusal = {
  code : string;
  file : string option;
  location : V.location option;
  message : string;
}

exception Refused of refusal

let refuse fmt =
  Printf.ksprintf (fun message ->
      raise (Refused {code = "index"; file = None; location = None; message})) fmt

let system path code = refuse "%s: %s" path (Unix.error_message code)

let limit_name : B.kind -> string = function
  | Time -> "time"
  | Memory -> "memory"
  | Depth -> "depth"
  | Grace -> invalid_arg "Project_index: the host asks for no cancellation"

(* Files *)

type unreadable = Too_long | System of string

let read_file limits file =
  (* The bound is one byte beyond the limit; a limit that no string reaches is no bound. *)
  let bound =
    if limits.memory_bytes >= float_of_int Sys.max_string_length then Sys.max_string_length
    else int_of_float limits.memory_bytes + 1 in
  let read fd =
    let data = Buffer.create 4096 and chunk = Bytes.create 65536 in
    let rec go () =
      let wanted = min (Bytes.length chunk) (bound - Buffer.length data) in
      let count = if wanted = 0 then 0 else Unix.read fd chunk 0 wanted in
      if count > 0 then (Buffer.add_subbytes data chunk 0 count; go ()) in
    go ();
    if float_of_int (Buffer.length data) > limits.memory_bytes then Error Too_long
    else Ok (Buffer.contents data) in
  (* A file that cannot be closed could not be read. *)
  try
    let fd = Linux_calls.open_regular file in
    match read fd with
    | result -> Unix.close fd; result
    | exception cause -> (try Unix.close fd with Unix.Unix_error _ -> ()); raise cause
  with Unix.Unix_error (code, _, _) -> Error (System (Unix.error_message code))

let build_name = "build.sexp"
let package_name = "package.sexp"

(* The directories of the workspace that hold a build file, relative to its root, in bytewise
   order. *)
let discover root =
  (match (Unix.stat root).st_kind with
   | Unix.S_DIR -> ()
   | _ | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) ->
       refuse "%s is not a directory" root
   | exception Unix.Unix_error (code, _, _) -> system root code);
  let rec walk relative found directory =
    List.fold_left (fun found child ->
        let relative' = if relative = "" then child else relative / child in
        match Directory.entry directory child with
        | Some (File _) when child = build_name -> relative :: found
        | Some _ when child = build_name ->
            refuse "%s: build file is not a regular file" (root / relative')
        | Some Subdirectory when child <> ".git" ->
            Directory.inside directory child (walk relative' found)
        | Some _ | None -> found) found (Directory.names directory) in
  (* The directory that the root leads to: a message names the root as it was given. *)
  let resolved = try Unix.realpath root with Unix.Unix_error (code, _, _) -> system root code in
  let written path =
    match Location.inside resolved path with
    | true when path <> resolved ->
        let prefix = String.length (resolved / "") in
        root / String.sub path prefix (String.length path - prefix)
    | _ -> root in
  let found = try
      let directory = Directory.open_path resolved in
      Fun.protect ~finally:(fun () -> Directory.close directory) (fun () -> walk "" [] directory)
    with Unix.Unix_error (code, _, path) -> system (written path) code in
  List.sort String.compare found

(* The first form *)

let attribute name = V.Keyword {V.namespace = None; name}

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
      let name key = match V.Map.find budget (attribute key) attributes with
        | Some (V.String name) when D.name name -> name
        | Some _ | None -> refuse "%s: attribute :%s must be a name" file key in
      let project = name "project" in
      project, name "product"
  | Some _ | None ->
      refuse "%s: a build file starts with (ns build {:project \"NAME\" :product \"NAME\"} ...)" file

(* [written] is the path of the file as a refusal of the system names it. *)
let read_identity limits ~written file =
  let limit kind =
    let name = limit_name kind in
    raise (Refused {code = "evaluation-" ^ name ^ "-limit"; file = Some file; location = None;
                    message = Printf.sprintf "evaluation exceeded its %s limit" name}) in
  try
    let budget = budget limits in
    match read_file limits file with
    | Error Too_long -> limit B.Memory
    | Error (System message) -> refuse "%s: %s" written message
    | Ok bytes ->
        B.check budget;
        let identity = identity budget file bytes in
        B.check budget;
        identity
  with
  | Sexp_reader.Error {location; message} ->
      raise (Refused {code = "index"; file = None; location = Some location; message})
  | B.Exhausted kind -> limit kind

(* The index *)

type t = {
  limits : limits;
  projects : project list;
  names : project Map.t;
}

let limits index = index.limits
let projects index = index.projects
let project index name = Map.find_opt name index.names

let of_product index product =
  List.filter (fun project -> project.product = product) (List.map snd (Map.bindings index.names))

(* A name that does not say where the project lies: what a package file declares must not depend
   on it, and a program sees the names of its sources (ex-location). Project names are distinct,
   so the names of two files are. *)
let source project relative = String.concat "/" [project.layer; project.name; relative]

let file index source =
  match String.split_on_char '/' source with
  | layer :: name :: (_ :: _ as relative) ->
      (match project index name with
       | Some project when project.layer = layer ->
           Some (project.directory / String.concat "/" relative)
       | Some _ | None -> None)
  | _ -> None

(* The layer is read from the directory once every build file is read: it is empty until then. *)
let workspace_project limits root where =
  let directory = if where = "" then root else root / where in
  let file = directory / build_name in
  let name, product = read_identity limits ~written:file file in
  let package_file = directory / package_name in
  let package_file = match Unix.lstat package_file with
    | _ -> Some package_file
    | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None
    | exception Unix.Unix_error (code, _, _) -> system package_file code in
  {name; product; layer = ""; kind = Workspace; where; directory; package_file}

let resolved path =
  try Unix.realpath path with Unix.Unix_error (code, _, _) -> system path code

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
  let again (project : project) = {project with kind = External; where; package_file = None} in
  let same (project : project) = String.equal project.directory directory in
  match within (resolved root) directory with
  | Some relative ->
      (match List.find_opt (fun (project : project) -> project.where = relative) workspace with
       | Some project -> again project
       | None -> refuse "%s: external project inside the workspace" where)
  | None ->
      match List.find_opt same seen with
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
          {name; product; layer = ""; kind = External; where; directory; package_file = None}

(* The directory is named after the project, and its parent after the layer. *)
let place project =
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
  | Some layer when Option.is_some (D.layer_rank layer) -> {project with layer}
  | Some _ | None ->
      let file = if project.where = "" then build_name else project.where / build_name in
      refuse "%s: project %s must be at <layer>/%s" file project.name project.name

let by_name projects =
  List.fold_left (fun names project ->
      match Map.find_opt project.name names with
      | Some first ->
          refuse "duplicate project %s at %s and %s" project.name first.where project.where
      | None -> Map.add project.name project names) Map.empty projects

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
  try
    let workspace = List.map (workspace_project limits root) (discover root) in
    let externals =
      if String.starts_with ~prefix:"/" language_library then language_library :: namespace_projects
      else namespace_projects in
    let externals = List.rev (List.fold_left (fun seen where ->
        external_project limits root ~workspace ~seen where :: seen) [] externals) in
    let projects = List.map place (workspace @ externals) in
    let names = by_name projects in
    check_language_library projects language_library;
    Ok {limits; projects; names}
  with Refused refusal -> Error refusal
