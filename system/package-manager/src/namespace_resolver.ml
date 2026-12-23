module B = Sexp_budget
module D = Package_declaration
module I = Project_index
module V = Sexp_value

let ( / ) = Filename.concat

type answer =
  | Module of I.project * string * string  (* the name of the source and its bytes *)
  | Missing of string
  | Too_long

type t = { index : I.t; answers : (string, answer) Hashtbl.t }

let create index = {index; answers = Hashtbl.create 64}

(* Finding a module *)

type state = Held of string | Absent | Refused of string | Failed of string

(* What a project has at the place of a namespace: each directory is looked at, the outer first,
   then the file. *)
let look (project : I.project) parts =
  let kind path = match (Unix.lstat path).st_kind with
    | kind -> Ok (Some kind)
    | exception Unix.Unix_error (Unix.ENOENT, _, _) -> Ok None
    | exception Unix.Unix_error (code, _, _) -> Error (path ^ ": " ^ Unix.error_message code) in
  let rec go path parts =
    let file = parts = [] in
    let path = if file then path ^ ".sexp" else path in
    match kind path, parts with
    | Error message, _ -> Failed message
    | Ok None, _ -> Absent
    | Ok (Some Unix.S_REG), [] -> Held path
    | Ok (Some _), [] -> Refused (path ^ " is not a regular file")
    | Ok (Some Unix.S_DIR), part :: rest -> go (path / part) rest
    | Ok (Some _), _ :: _ -> Refused (path ^ " is not a directory") in
  go (project.directory / "modules") parts

let search modules budget namespace =
  let length = float_of_int (String.length namespace) in
  (* A name of no character takes 40 bytes once the namespace is split: a string and a cell. *)
  B.reserve budget (40. *. length);
  match String.split_on_char '.' namespace with
  | [] | [_] -> Missing "a namespace is PRODUCT.NAME"
  | product :: parts ->
      match I.of_product modules.index product with
      | [] -> Missing ("no project of product " ^ product)
      | projects ->
          (* As many paths as the namespace has names, each no longer than the directory and the
             namespace: the budget is asked before they are built. *)
          let paths = float_of_int (List.length parts) in
          List.iter (fun (project : I.project) ->
              B.reserve budget
                (paths *. (float_of_int (String.length project.directory) +. length +. 64.))) projects;
          let states = List.map (fun project -> project, look project parts) projects in
          let refused = List.find_map (function _, Refused reason -> Some reason | _ -> None) states in
          let failed = List.find_map (function _, Failed reason -> Some reason | _ -> None) states in
          let holders = List.filter_map (function
              | project, Held file -> Some (project, file)
              | _ -> None) states in
          let relative = "modules/" ^ String.concat "/" parts ^ ".sexp" in
          match refused, failed, holders with
          | Some reason, _, _ | None, Some reason, _ -> Missing reason
          | None, None, [] ->
              Missing (Printf.sprintf "no project of product %s has %s" product relative)
          | None, None, (p, _) :: (q, _) :: _ ->
              Missing (Printf.sprintf "%s is in projects %s and %s of product %s"
                         relative p.name q.name product)
          | None, None, [project, file] ->
              match I.read_file (I.limits modules.index) file with
              | Ok bytes -> Module (project, I.source project relative, bytes)
              | Error I.Too_long -> Too_long
              | Error (I.System message) -> Missing (file ^ ": " ^ message)

let answer modules budget namespace =
  match Hashtbl.find_opt modules.answers namespace with
  | Some answer -> answer
  | None ->
      let answer = search modules budget namespace in
      Hashtbl.add modules.answers namespace answer;
      answer

(* Visibility *)

let key name = V.Keyword {V.namespace = None; name}

(* The exports of a module name the project that owns it. *)
let owner_key = key "project"

let owner modules budget (info : Sexp_eval.module_info) =
  let project = match V.Map.find budget owner_key info.exports with
    | Some (V.String name) -> I.project modules.index name
    | Some _ | None -> None in
  match project with
  | Some project -> project
  | None -> invalid_arg "Namespace_resolver: exports of another resolver"

type export = Private | Product | Public | Invalid

let rank (project : I.project) = Option.get (D.layer_rank project.layer)
let system = Option.get (D.layer_rank "system")

(* The layer rule of a require: a declaration file is part of system wherever it lies
   (HOMELAB-ADR-0010). *)
let layered namespace (required : I.project) ~(by : I.project) =
  if rank required > max system (rank by) then
    Error (Printf.sprintf "%s is in layer %s, above what project %s in %s may require"
             namespace required.layer by.name by.layer)
  else Ok ()

let implies_core budget (info : Sexp_eval.module_info) =
  let key = V.Keyword {V.namespace = Some "sexp-lang"; name = "core"} in
  match V.Map.find budget key info.attributes with
  | Some (V.Bool false) -> false
  | Some _ | None -> true

let visible modules budget ~(requirer : Sexp_eval.module_info) ~(required : Sexp_eval.module_info) =
  let ( let* ) = Result.bind in
  let refuse_if refused fmt =
    Printf.ksprintf (fun reason -> if refused then Error reason else Ok ()) fmt in
  let p = owner modules budget required and q = owner modules budget requirer in
  let export = match V.Map.find budget (key "export") required.attributes with
    | None -> Private
    | Some (V.Keyword {namespace = None; name = "product"}) -> Product
    | Some (V.Keyword {namespace = None; name = "public"}) -> Public
    | Some _ -> Invalid in
  let other = p.name <> q.name in
  let* () = refuse_if (export = Invalid)
      "%s states an :export that is neither :product nor :public" required.name in
  let* () = layered required.name p ~by:q in
  let* () = refuse_if (other && export = Private) "%s is private to project %s" required.name p.name in
  let* () = refuse_if (other && export = Product && p.product <> q.product)
      "%s has product visibility (%s, not %s)" required.name p.product q.product in
  (* The language asks about no implicit require: the layer of the language library is checked
     here for a namespace that implies the core, and in [find] for the package file. *)
  if not (implies_core budget required) then Ok ()
  else match answer modules budget Sexp_module.core with
    | Module (library, _, _) -> layered Sexp_module.core library ~by:p
    | Missing _ | Too_long -> Ok ()

(* Evaluations *)

type evaluation = {
  modules : t;
  budget : B.t;
  project : I.project;
  bytes : string;
  mutable found : (string * Sexp_eval.found) list;  (* the latest first *)
}

let evaluation modules budget project bytes = {modules; budget; project; bytes; found = []}
let found evaluation = List.rev evaluation.found

let find evaluation namespace =
  let {modules; budget; project = own; bytes; _} = evaluation in
  let serve (project : I.project) source bytes =
    let exports = V.Map.add budget owner_key (V.String project.name) V.Map.empty in
    let found = {Sexp_eval.source; bytes; exports} in
    if not (List.mem_assoc namespace evaluation.found) then
      evaluation.found <- (namespace, found) :: evaluation.found;
    Ok found in
  if namespace = "package" then serve own (I.source own "package.sexp") bytes
  else match answer modules budget namespace with
    | Module (project, source, bytes) ->
        (* The core is first found for the package file, which implies it. *)
        Result.bind
          (if String.equal namespace Sexp_module.core then layered namespace project ~by:own else Ok ())
          (fun () -> serve project source bytes)
    | Missing reason -> Error reason
    | Too_long -> raise (B.Exhausted B.Memory)

let resolver evaluation =
  {Sexp_eval.find = find evaluation; visible = visible evaluation.modules evaluation.budget}
