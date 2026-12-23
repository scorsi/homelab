open Common
module V = Sexp_value

type limits = { time_ms : float; memory_bytes : float; max_depth : int }
type kind = Workspace | External

type project = {
  name : string;
  product : string;
  layer : Graph.layer;
  kind : kind;
  where : string;
  directory : string;
  file : string;
  source : string;
  bytes : string;
}

type refusal = {
  code : string;
  build_file : string option;
  location : V.location option;
  message : string;
}

exception Refused of refusal

let describe r =
  match r.location, r.build_file with
  | Some at, _ -> Printf.sprintf "%s:%d:%d: %s" at.source at.line at.column r.message
  | None, Some file -> file ^ ": " ^ r.message
  | None, None -> r.message

let graph fmt =
  Printf.ksprintf (fun message ->
      raise (Refused {code = "graph"; build_file = None; location = None; message})) fmt

let system file code = graph "%s: %s" file (Unix.error_message code)

(* Files *)

type unreadable = Too_long | System of string

let read_file limits file : (string, unreadable) result =
  (* The bound is one byte beyond the limit; a limit that no string reaches is no bound. *)
  let bound =
    if limits.memory_bytes >= float_of_int Sys.max_string_length then Sys.max_string_length
    else int_of_float limits.memory_bytes + 1 in
  let read fd : (string, unreadable) result =
    let data = Buffer.create 4096 and chunk = Bytes.create 65536 in
    let rec go () =
      let wanted = min (Bytes.length chunk) (bound - Buffer.length data) in
      let n = if wanted = 0 then 0 else Unix.read fd chunk 0 wanted in
      if n > 0 then (Buffer.add_subbytes data chunk 0 n; go ()) in
    go ();
    if float_of_int (Buffer.length data) > limits.memory_bytes then Error Too_long
    else Ok (Buffer.contents data) in
  (* A file that cannot be closed could not be read. *)
  try
    let fd = Platform.open_regular file in
    match read fd with
    | result -> Unix.close fd; result
    | exception cause -> (try Unix.close fd with Unix.Unix_error _ -> ()); raise cause
  with Unix.Unix_error (code, _, _) -> Error (System (Unix.error_message code))

(* The first form *)

let expected = {|a build file starts with (ns build {:project "NAME" :product "NAME"} ...)|}
let keyword ?namespace name = V.Keyword {namespace; name}
let project_key = keyword "project"
let product_key = keyword "product"
let known = [project_key; product_key; keyword "doc"; keyword ~namespace:"sexp-lang" "core"]

(* The project and the product that the first form states. *)
let identity budget ~source bytes =
  let invalid at fmt =
    Printf.ksprintf (fun message ->
        raise (Refused {code = "evaluation-invalid"; build_file = Some source;
                        location = Some at; message})) fmt in
  let place form within = Option.value (V.annotation form).location ~default:within in
  match Sexp_reader.next (Sexp_reader.start budget Sexp_reader.Code ~source bytes) with
  | None -> invalid {source; line = 1; column = 1} "%s" expected
  | Some (at, (V.List (V.Symbol ({namespace = None; name = "ns"}, _) ::
                       V.Symbol ({namespace = None; name = "build"}, _) :: parts, _) as form)) ->
      let at = place form at in
      let parts = match parts with V.String _ :: parts -> parts | parts -> parts in
      let attributes, at = match parts with
        | (V.Map (attributes, _) as map) :: _ -> attributes, place map at
        | _ -> V.Map.empty, at in
      let is_known (key, _) = List.exists (V.equal budget key) known in
      (match List.find_opt (fun entry -> not (is_known entry)) (V.Map.bindings budget attributes) with
       | Some (key, _) ->
           invalid at "unknown attribute %s of a build file" (Sexp_printer.to_string budget key)
       | None -> ());
      let name key =
        let text = Sexp_printer.to_string budget key in
        match V.Map.find budget key attributes with
        | None -> invalid at "missing attribute %s" text
        | Some (V.String name) when Lexical.name name -> name
        | Some _ -> invalid at "attribute %s must be a name" text in
      let project = name project_key in
      project, name product_key
  | Some (at, _) -> invalid at "%s" expected

(* [written] is the path as a refusal of the system names it. *)
let first_form ~written ~after_read limits source =
  let refuse code location message =
    raise (Refused {code; build_file = Some source; location; message}) in
  let limit kind = refuse ("evaluation-" ^ kind ^ "-limit") None
      (Printf.sprintf "evaluation exceeded its %s limit" kind) in
  try
    let budget = Sexp_budget.start ~now:Platform.monotonic_time ~time_ms:limits.time_ms
        ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth in
    match read_file limits source with
    | Error Too_long -> limit "memory"
    | Error (System message) -> graph "%s: %s" written message
    | Ok bytes ->
        after_read source bytes;
        Sexp_budget.check budget;
        let identity = identity budget ~source bytes in
        Sexp_budget.check budget;
        identity, bytes
  with
  | Sexp_reader.Error {location; message} -> refuse "evaluation-syntax" (Some location) message
  | Sexp_budget.Exhausted Time -> limit "time"
  | Sexp_budget.Exhausted Memory -> limit "memory"
  | Sexp_budget.Exhausted Depth -> limit "depth"

(* The index *)

type t = {
  limits : limits;
  projects : project list;
  names : project Map.t;
  products : project list Map.t;  (* each by name *)
}

let limits index = index.limits
let projects index = index.projects
let project index name = Map.find_opt name index.names
let of_product index product = Option.value (Map.find_opt product index.products) ~default:[]

let layer_name = function
  | Graph.Foundation -> "foundation"
  | System -> "system"
  | Infrastructure -> "infrastructure"
  | Applications -> "applications"

(* A build file whose first form was read; its layer is not checked yet. *)
type indexed = {
  stated_name : string;
  stated_product : string;
  kind : kind;
  where : string;
  directory : string;
  file : string;
  bytes : string;
}

(* The first form is read under the path of the file: nothing of it is evaluated, and a refusal
   names the file. *)
let read ~before_read ~after_read limits kind ~where directory =
  let file = directory / Discovery.manifest_name in
  before_read file;
  let written = match kind with
    | Workspace -> file
    | External -> where / Discovery.manifest_name in
  let (stated_name, stated_product), bytes = first_form ~written ~after_read limits file in
  {stated_name; stated_product; kind; where; directory; file; bytes}

(* The name of a file of a project in the language. It says nothing of where the project lies:
   what a build file declares must not depend on it, and a program sees the names of its sources
   (ex-location). Project names are distinct, so the names of two files are. *)
let source_name layer name relative = String.concat "/" [layer_name layer; name; relative]

let source (project : project) relative = source_name project.layer project.name relative

(* A source name is LAYER/NAME/RELATIVE: only its first two names are taken apart. *)
let file index source =
  let ( let* ) = Option.bind in
  let* i = String.index_opt source '/' in
  let* j = String.index_from_opt source (i + 1) '/' in
  let* (project : project) = Map.find_opt (String.sub source (i + 1) (j - i - 1)) index.names in
  if String.equal (String.sub source 0 i) (layer_name project.layer) then
    Some (project.directory / String.sub source (j + 1) (String.length source - j - 1))
  else None

(* The directory itself may be reached through a link, as the workspace may: [directory] is where
   the path [where] of the configuration leads, and a refusal names the path as it was written. *)
let check_external_directory ~where directory =
  match Unix.lstat directory with
  | {st_kind = Unix.S_DIR; _} -> ()
  | _ -> system where Unix.ENOTDIR
  | exception Unix.Unix_error (code, _, _) -> system where code

let check_external_file ~where directory =
  let written = where / Discovery.manifest_name in
  match Unix.lstat (directory / Discovery.manifest_name) with
  | {st_kind = Unix.S_REG; _} -> ()
  | _ -> graph "%s: build file is not a regular file" written
  | exception Unix.Unix_error (code, _, _) -> system written code

let place {stated_name = name; stated_product = product; kind; where; directory; file; bytes} =
  let layer = match kind with
    | Workspace ->
        (match components where with
         | [layer; dir] when dir = name -> Graph.layer layer
         | _ -> None)
    (* The directory that the configuration names, not the one it resolves to. *)
    | External ->
        if Filename.basename where = name then
          Graph.layer (Filename.basename (Filename.dirname where))
        else None in
  match layer with
  | Some layer ->
      let source = source_name layer name Discovery.manifest_name in
      {name; product; layer; kind; where; directory; file; source; bytes}
  | None -> graph "%s: project %s must be at <layer>/%s" (path where Discovery.manifest_name) name name

let by_name projects =
  List.fold_left (fun names (project : project) ->
      match Map.find_opt project.name names with
      | Some (first : project) ->
          graph "duplicate project %s at %s and %s" project.name first.where project.where
      | None -> Map.add project.name project names) Map.empty projects

let check_products projects =
  ignore (List.fold_left (fun products (project : project) ->
      match Map.find_opt project.product products with
      | Some (first : project) ->
          if first.layer <> project.layer then
            graph "product %s spans layers: %s and %s" project.product first.where project.where;
          products
      | None -> Map.add project.product project products) Map.empty projects)

let check_language_library projects path =
  let library = match List.find_opt (fun (project : project) -> project.where = path) projects with
    | Some library -> library
    | None -> graph "language-library %s: not a project of the workspace" path in
  if library.product <> "sexp-lang" then
    graph "language-library %s: project %s is of product %s, not sexp-lang"
      path library.name library.product;
  let is kind file =
    match Unix.lstat file with
    | st -> st.st_kind = kind
    | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> false
    | exception Unix.Unix_error (code, _, _) -> system file code in
  let modules = library.directory / "modules" in
  if not (is Unix.S_DIR modules && is Unix.S_REG (modules / "core.sexp")) then
    graph "language-library %s: no regular file modules/core.sexp" path

(* Where a directory is once the links that lead to it are followed. *)
let resolved directory =
  try Unix.realpath directory with Unix.Unix_error (code, _, _) -> system directory code

(* The path of a directory under the root, both resolved; none when it lies outside. *)
let within root directory =
  if String.equal directory root then Some ""
  else if String.starts_with ~prefix:(root ^ "/") directory then
    Some (String.sub directory (String.length root + 1) (String.length directory - String.length root - 1))
  else None

let create ~before_external ~before_read ~after_read ~limits ~root ~packages ~language_library
    ~namespace_projects =
  let read = read ~before_read ~after_read in
  let workspace package = read limits Workspace ~where:package (path root package) in
  let resolved_root = lazy (resolved root) in
  let packages = List.map workspace (List.sort String.compare packages) in
  (* A file is read once: a directory whose build file was read is a project found twice, before
     the file is opened again. *)
  let twice (first : indexed) directory =
    graph "duplicate project %s at %s and %s" first.stated_name first.where directory in
  (* [seen] has the external projects read so far, each with its resolved directory. *)
  let external_ seen directory =
    (* A link outside the workspace may lead into it: the places are compared resolved. *)
    let real = resolved directory in
    (match within (Lazy.force resolved_root) real with
     | Some package ->
         (match List.find_opt (fun (indexed : indexed) -> String.equal indexed.where package) packages with
          | Some first -> twice first directory
          | None -> graph "%s: external project inside the workspace" directory)
     | None -> ());
    (match List.assoc_opt real seen with Some first -> twice first directory | None -> ());
    (* The directory was resolved once: it is covered, then looked at and read, under that one
       path. Following the links of the configured path again could lead to another directory,
       which nothing covers. *)
    check_external_directory ~where:directory real;
    before_external real;
    check_external_file ~where:directory real;
    (real, read limits External ~where:directory real) :: seen in
  let externals = if absolute language_library then [language_library] else [] in
  let externals =
    List.rev_map snd (List.fold_left external_ [] (externals @ namespace_projects)) in
  let projects = List.map place (packages @ externals) in
  let names = by_name projects in
  check_products projects;
  check_language_library projects language_library;
  let products = Map.fold (fun _ (project : project) products ->
      Map.update project.product (fun members ->
          Some (project :: Option.value members ~default:[])) products) names Map.empty in
  {limits; projects; names; products = Map.map List.rev products}
