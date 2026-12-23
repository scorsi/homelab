open Common
module V = Sexp_value

type candidate = {
  namespace : string;
  project : Build_index.project;
  directories : string list;
  file : string;
}

type answer =
  | Module of Build_index.project * string * string  (* the name of the source and its bytes *)
  | Missing of string
  | Too_long

type t = {
  index : Build_index.t;
  before_look : string -> unit;
  after_read : string -> string -> unit;
  answers : (string, answer) Hashtbl.t;
  mutable looked : candidate list;  (* the latest first *)
}

let create ~before_look ~after_read index =
  {index; before_look; after_read; answers = Hashtbl.create 64; looked = []}
let candidates modules = List.rev modules.looked

(* What a project has at the place of a candidate. *)
type state = Held | Absent | Not_a_directory of string | Not_a_file of string | Failed of string

let look modules candidate =
  let kind file : (Unix.file_kind option, string) result =
    modules.before_look file;
    match Unix.lstat file with
    | st -> Ok (Some st.st_kind)
    | exception Unix.Unix_error (Unix.ENOENT, _, _) -> Ok None
    | exception Unix.Unix_error (code, _, _) -> Error (file ^ ": " ^ Unix.error_message code) in
  let rec go = function
    | dir :: rest ->
        (match kind dir with
         | Ok (Some Unix.S_DIR) -> go rest
         | Ok (Some _) -> Not_a_directory dir
         | Ok None -> Absent
         | Error message -> Failed message)
    | [] ->
        match kind candidate.file with
        | Ok (Some Unix.S_REG) -> Held
        | Ok (Some _) -> Not_a_file candidate.file
        | Ok None -> Absent
        | Error message -> Failed message in
  go candidate.directories

let candidate namespace parts (project : Build_index.project) =
  let rec split dir directories = function
    | [] | [_] as last -> List.rev directories, dir / String.concat "" last ^ ".sexp"
    | part :: rest -> let dir = dir / part in split dir (dir :: directories) rest in
  let modules = project.directory / "modules" in
  let directories, file = split modules [modules] parts in
  {namespace; project; directories; file}

let search modules budget namespace =
  let length = float_of_int (String.length namespace) in
  (* A name of no character takes 40 bytes once the namespace is split: a string and a cell. *)
  Sexp_budget.reserve budget (40. *. length);
  match String.split_on_char '.' namespace with
  | [] | [_] -> Missing "a namespace is PRODUCT.NAME"
  | product :: parts ->
      match Build_index.of_product modules.index product with
      | [] -> Missing ("no project of product " ^ product)
      | projects ->
          (* A candidate holds the path of each directory down to its file: as many paths as the
             namespace has names, each no longer than the directory and the namespace, with its
             header and its cell. The budget is asked before they are built, and kept. *)
          let paths = float_of_int (List.length parts) in
          Sexp_budget.reserve budget
            (List.fold_left (fun bytes (project : Build_index.project) ->
                 bytes +. paths *. (float_of_int (String.length project.directory) +. length +. 64.))
                0. projects);
          let candidates = List.map (candidate namespace parts) projects in
          modules.looked <- List.rev_append candidates modules.looked;
          let states = List.map (fun candidate -> candidate, look modules candidate) candidates in
          let refused = List.find_map (function
              | _, Not_a_directory file -> Some (file ^ " is not a directory")
              | _, Not_a_file file -> Some (file ^ " is not a regular file")
              | _ -> None) states in
          let failed = List.find_map (function _, Failed message -> Some message | _ -> None) states in
          let holders = List.filter (fun (_, state) -> state = Held) states in
          let relative = "modules/" ^ String.concat "/" parts ^ ".sexp" in
          match refused, holders, failed with
          | Some reason, _, _ -> Missing reason
          | None, (p, _) :: (q, _) :: _, _ ->
              Missing (Printf.sprintf "%s is in projects %s and %s of product %s"
                         relative p.project.name q.project.name product)
          (* A project that cannot be looked at may hold the file. *)
          | None, _, Some message -> Missing message
          | None, [], None -> Missing (Printf.sprintf "no project of product %s has %s" product relative)
          | None, [{project; file; _}, _], None ->
              match Build_index.read_file (Build_index.limits modules.index) file with
              | Ok bytes ->
                  modules.after_read file bytes;
                  Module (project, Build_index.source project relative, bytes)
              | Error Too_long -> Too_long
              | Error (System message) -> Missing (file ^ ": " ^ message)

let answer modules budget namespace =
  match Hashtbl.find_opt modules.answers namespace with
  | Some answer -> answer
  | None ->
      let answer = search modules budget namespace in
      Hashtbl.add modules.answers namespace answer;
      answer

(* Visibility *)

let key name = V.Keyword {V.namespace = None; name}

let exports budget (project : Build_index.project) =
  List.fold_left (fun map (name, value) -> V.Map.add budget (key name) (V.String value) map) V.Map.empty
    ["project", project.name; "product", project.product;
     "layer", Build_index.layer_name project.layer]

type owner = { name : string; product : string; layer : Graph.layer }

let owner budget (info : Sexp_eval.module_info) =
  let field name = match V.Map.find budget (key name) info.exports with
    | Some (V.String value) -> value
    | _ -> invalid_arg "Build_resolver.visible: exports of another resolver" in
  let layer = match Graph.layer (field "layer") with
    | Some layer -> layer
    | None -> invalid_arg "Build_resolver.visible: exports of another resolver" in
  {name = field "project"; product = field "product"; layer}

type export = Private | Product | Public | Invalid

(* The layer rule of a require: a declaration file is part of system wherever it lies
   (HOMELAB-ADR-0010). [name] and [within] are the requiring project and its layer. *)
let layered namespace layer ~name ~within =
  if layer > max Graph.System within then
    Result.Error (Printf.sprintf "%s is in layer %s, above what project %s in %s may require" namespace
                    (Build_index.layer_name layer) name (Build_index.layer_name within))
  else Ok ()

(* The language asks about no implicit require: the layer of the language library is checked
   here for each namespace that implies sexp-lang.core, and in [find] for the build file. *)
let implies_core budget (info : Sexp_eval.module_info) =
  match V.Map.find budget (V.Keyword {V.namespace = Some "sexp-lang"; name = "core"}) info.attributes with
  | Some (V.Bool false) -> false
  | Some _ | None -> true

let visible ~core budget ~(requirer : Sexp_eval.module_info) ~(required : Sexp_eval.module_info) =
  let ( let* ) = Result.bind in
  let unless refused fmt =
    Printf.ksprintf (fun reason -> if refused then Result.Error reason else Ok ()) fmt in
  let p = owner budget required and q = owner budget requirer in
  let export = match V.Map.find budget (key "export") required.attributes with
    | None -> Private
    | Some (V.Keyword {namespace = None; name = "product"}) -> Product
    | Some (V.Keyword {namespace = None; name = "public"}) -> Public
    | Some _ -> Invalid in
  let own = p.name = q.name in
  let* () = unless (export = Invalid)
      "%s states an :export that is neither :product nor :public" required.name in
  let* () = layered required.name p.layer ~name:q.name ~within:q.layer in
  let* () = unless (not own && export = Private) "%s is private to project %s" required.name p.name in
  let* () = unless (not own && export = Product && p.product <> q.product)
      "%s has product visibility (%s, not %s)" required.name p.product q.product in
  (* The implicit require of the core by the required namespace. *)
  match if implies_core budget required then core () else None with
  | Some (library : Build_index.project) ->
      layered Sexp_module.core library.layer ~name:p.name ~within:p.layer
  | None -> Ok ()

(* Evaluations *)

type evaluation = {
  modules : t;
  budget : Sexp_budget.t;
  project : Build_index.project;
  serves_build : bool;
  mutable found : (string * Sexp_eval.found) list;  (* the latest first *)
}

let evaluation modules budget project = {modules; budget; project; serves_build = true; found = []}
let request modules budget project = {modules; budget; project; serves_build = false; found = []}
let found evaluation = List.rev evaluation.found

let find evaluation namespace =
  let serve (project : Build_index.project) source bytes =
    let found = {Sexp_eval.source; bytes; exports = exports evaluation.budget project} in
    if not (List.mem_assoc namespace evaluation.found) then
      evaluation.found <- (namespace, found) :: evaluation.found;
    Ok found in
  if evaluation.serves_build && namespace = "build" then
    serve evaluation.project evaluation.project.source evaluation.project.bytes
  else match answer evaluation.modules evaluation.budget namespace with
    | Module (project, source, bytes) ->
        (* The core is first found for the module that the engine loads, which implies it. *)
        Result.bind
          (if String.equal namespace Sexp_module.core then
             layered namespace project.layer ~name:evaluation.project.name
               ~within:evaluation.project.layer
           else Ok ())
          (fun () -> serve project source bytes)
    | Missing reason -> Error reason
    | Too_long -> raise (Sexp_budget.Exhausted Memory)

(* The project of the language library, when it holds the core. *)
let core evaluation () =
  match answer evaluation.modules evaluation.budget Sexp_module.core with
  | Module (project, _, _) -> Some project
  | Missing _ | Too_long -> None

let resolver evaluation =
  {Sexp_eval.find = find evaluation; visible = visible ~core:(core evaluation) evaluation.budget}
