module B = Sexp_budget
module D = Package_declaration
module E = Sexp_eval
module I = Project_index
module M = Sexp_module
module V = Sexp_value

(* Diagnostics *)

type link =
  | Call of string * V.location option
  | Expansion of string * V.location option
  | Cause of V.location option * string
  | Required_by of string * V.location
  | Required_implicitly_by of string * V.location
  | Evaluating of string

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

let limit file kind =
  let name = I.limit_name kind in
  {code = "evaluation-" ^ name ^ "-limit"; file = Some file; location = None;
   message = Printf.sprintf "evaluation exceeded its %s limit" name; chain = []}

(* A chain follows a location only. *)
let located code file location message chain =
  let chain = match location with Some _ -> chain @ [Evaluating file] | None -> [] in
  {code; file = Some file; location; message; chain}

let index_refusal message = {code = "index"; file = None; location = None; message; chain = []}

(* The index *)

type limits = I.limits = { time_ms : float; memory_bytes : float; max_depth : int }
type kind = I.kind = Workspace | External

type project = I.project = {
  name : string;
  product : string;
  layer : string;
  kind : kind;
  where : string;
  directory : string;
  package_file : string option;
}

type index = I.t

let index ~limits ~root ~language_library ~namespace_projects =
  if not (String.starts_with ~prefix:"/" root) then
    invalid_arg "Package_host.index: the workspace root is relative";
  Result.map_error (fun (refusal : I.refusal) ->
      {code = refusal.code; file = refusal.file; location = refusal.location;
       message = refusal.message; chain = []})
    (I.create ~limits ~root ~language_library ~namespace_projects)

let projects = I.projects
let find_project = I.project

(* The chain of a diagnostic. It is built under a budget of its own: that of the evaluation may
   be spent.

   The language names a source without saying where its project lies (Project_index.source); a
   diagnostic names the file. [path] gives the path of a source. *)

let paths index =
  let known = Hashtbl.create 16 in
  fun source ->
    match Hashtbl.find_opt known source with
    | Some file -> file
    | None ->
        let file = Option.value (I.file index source) ~default:source in
        Hashtbl.add known source file;
        file

let here path (at : V.location) = {at with V.source = path at.source}

let frames budget path trace =
  List.map (fun (frame : V.frame) ->
      B.tick budget;
      let site = Option.map (here path) frame.site in
      match frame.kind with
      | V.Call -> Call (frame.label, site)
      | V.Expansion -> Expansion (frame.label, site)) trace

let causes budget path (error : V.error) =
  let rec go links (error : V.error) =
    B.tick budget;
    match error.cause with
    | Some cause -> go (Cause (Option.map (here path) cause.location, cause.message) :: links) cause
    | None -> List.rev links in
  go [] error

let loaded = "package"

(* The requires by which the load of [package] first reached [failing], from it back to
   [package]. The resolver keeps no location of a require: the [ns] forms are read again, in the
   order of the load. *)
let requires budget path found failing =
  let seen = Hashtbl.create 16 in
  let declared namespace =
    match List.assoc_opt namespace found with
    | None -> None
    | Some (source : E.found) ->
        match Sexp_reader.next (Sexp_reader.start budget Sexp_reader.Code ~source:source.source source.bytes) with
        | Some (at, form) when M.is_ns form -> Some (M.declaration budget at form)
        | Some _ | None -> None
        (* The load went no further than this module, which is then the failing one. *)
        | exception (Sexp_reader.Error _ | M.Refused _) -> None in
  let rec visit namespace =
    B.tick budget;
    if Hashtbl.mem seen namespace then None
    else begin
      Hashtbl.add seen namespace ();
      match declared namespace with
      | None -> None
      | Some (declared : M.declaration) ->
          let implicit =
            if declared.implicit_core then
              [M.core, Required_implicitly_by (namespace, here path declared.at)]
            else [] in
          let specs = List.map (fun (spec : M.spec) ->
              spec.required, Required_by (namespace, here path spec.at)) declared.specs in
          List.find_map (fun (required, link) ->
              if String.equal required failing then Some [link]
              else Option.map (fun links -> links @ [link]) (visit required))
            (implicit @ specs)
    end in
  if String.equal failing loaded then [] else Option.value (visit loaded) ~default:[]

(* The module whose source holds a location. *)
let holding found (at : V.location) =
  match List.find_opt (fun (_, (source : E.found)) -> String.equal source.source at.source) found with
  | Some (namespace, _) -> namespace
  | None -> loaded

(* The module being evaluated: the last whose evaluation started. *)
let current e = match List.rev (E.namespaces e) with
  | namespace :: _ :: _ -> namespace
  | [_] | [] -> loaded

let failure limits path e found file (outcome : E.outcome) =
  let budget = I.budget limits in
  let requires = requires budget path found in
  let held location = match location with Some at -> requires (holding found at) | None -> [] in
  let located code location message chain =
    located code file (Option.map (here path) location) message chain in
  match outcome with
  | E.Reader_refusal {location; message} ->
      located "evaluation-syntax" (Some location) message (held (Some location))
  | E.Load_refusal {location; message} ->
      located "evaluation-load" location message (held location)
  | E.Analysis_refusal {location; message; expansions} ->
      located "evaluation-analysis" (Some location) message
        (frames budget path expansions @ requires (current e))
  | E.Error error ->
      let code = match error.category with
        | {namespace = Some "package"; name = "invalid"} -> "evaluation-invalid"
        | _ -> "evaluation-runtime" in
      located code error.location error.message
        (frames budget path error.trace @ causes budget path error @ requires (current e))
  | E.Limit kind -> limit file kind
  | E.Cancelled -> invalid_arg "Package_host: the host asks for no cancellation"
  | E.Value _ -> invalid_arg "Package_host: a value is no failure"

(* A refusal of the first form or of the collection. *)
exception Refused of V.location option * string

(* The first form *)

let known_attributes =
  [V.Keyword {namespace = None; name = "doc"}; V.Keyword {namespace = Some "sexp-lang"; name = "core"}]

let check_first_form limits file bytes =
  let budget = I.budget limits in
  B.check budget;
  let expected at =
    raise (Refused (Some at, "a package file starts with (ns package (:require ...))")) in
  (match Sexp_reader.next (Sexp_reader.start budget Sexp_reader.Code ~source:file bytes) with
   | None -> expected {source = file; line = 1; column = 1}
   | Some (at, V.List (V.Symbol ({namespace = None; name = "ns"}, _) ::
                       V.Symbol ({namespace = None; name = "package"}, _) :: parts, _)) ->
       (match (match parts with V.String _ :: parts -> parts | parts -> parts) with
        | V.Map (attributes, annotation) :: _ ->
            let unknown (key, _) = not (List.exists (V.equal budget key) known_attributes) in
            (match List.find_opt unknown (V.Map.bindings budget attributes) with
             | Some (key, _) ->
                 raise (Refused (Some (Option.value annotation.location ~default:at),
                                 Printf.sprintf "unknown attribute %s of a package file"
                                   (Sexp_printer.to_string budget key)))
             | None -> ())
        | _ -> ())
   | Some (at, _) -> expected at);
  B.check budget

(* Collection *)

let mark = V.Keyword {namespace = Some "package"; name = "package"}
let export = V.Keyword {namespace = None; name = "export"}

let collect budget e (project : project) =
  let refuse (definition : E.definition) fmt =
    Printf.ksprintf (fun message -> raise (Refused (Some definition.defined_at, message))) fmt in
  let marked (definition : E.definition) =
    B.tick budget;
    let name = definition.name in
    let metadata key = Option.bind definition.metadata (V.Map.find budget key) in
    match metadata mark with
    | None -> None
    | Some value ->
        (match value with
         | V.Bool true -> ()
         | _ -> refuse definition "%s: :package/package must be true" name);
        let package = match Option.bind definition.value Package_native.package with
          | Some package when (Package_native.declaration package).name = name -> package
          | Some _ | None ->
              refuse definition
                "%s is marked as a package but its value is not a package value named %s" name name in
        let visibility = match metadata export with
          | None -> None
          | Some (V.Keyword {namespace = None; name = "product"}) -> Some D.Product
          | Some (V.Keyword {namespace = None; name = "public"}) -> Some D.Public
          | Some _ -> refuse definition "%s: :export must be :product or :public" name in
        Some (definition, package, visibility) in
  let collected = List.filter_map marked (E.definitions e ~namespace:loaded) in
  let bound = Hashtbl.create 16 in
  List.iter (fun ((definition : E.definition), package, _) ->
      Hashtbl.replace bound definition.name package) collected;
  List.iter (fun ((definition : E.definition), package, _) ->
      List.iter (fun (other, required) ->
          B.tick budget;
          match Hashtbl.find_opt bound other with
          | Some package when Package_native.equal package required -> ()
          | Some _ | None ->
              refuse definition
                "%s requires the package value %s, which no defpackage of this package file binds"
                definition.name other) (Package_native.required package)) collected;
  if collected = [] then raise (Refused (None, "a package file declares at least one package"));
  let exports = List.filter_map (fun ((definition : E.definition), _, visibility) ->
      Option.map (fun visibility -> definition.name, visibility) visibility) collected in
  let packages = List.map (fun (_, package, _) -> Package_native.declaration package) collected in
  match D.project ~project:project.name ~product:project.product ~layer:project.layer ~exports packages with
  | Ok declarations -> declarations
  (* The names of the definitions of a namespace are distinct. *)
  | Error message -> invalid_arg ("Package_host: " ^ message)

(* Evaluation *)

type result = (D.project, diagnostic) Stdlib.result

type session = {
  index : I.t;
  modules : Namespace_resolver.t;
  path : string -> string;
  results : (string, result * string list) Hashtbl.t;
}

let session index =
  {index; modules = Namespace_resolver.create index; path = paths index; results = Hashtbl.create 16}

(* One evaluation of the package file, and the sources that it read. *)
let load session (project : project) file bytes =
  let limits = I.limits session.index and path = session.path in
  let budget = I.budget limits in
  let serving = Namespace_resolver.evaluation session.modules budget project bytes in
  let e = E.create budget ~namespace:"hlab-package"
      {resolver = Namespace_resolver.resolver serving;
       interfaces = [Sexp_kernel.interface; Package_native.interface ~project:project.name]} in
  let outcome = E.load e loaded in
  let result = match outcome with
    | E.Value _ ->
        (* What a native did is seen by the next check only, and a load may end before it. *)
        (match
           B.check budget;
           let declarations = collect budget e project in
           B.check budget;
           declarations
         with
         | declarations -> Ok declarations
         | exception B.Exhausted kind -> Error (limit file kind)
         | exception Refused (at, message) ->
             Error (located "evaluation-invalid" file (Option.map (here path) at) message []))
    | outcome ->
        match failure limits path e (Namespace_resolver.found serving) file outcome with
        | diagnostic -> Error diagnostic
        | exception B.Exhausted kind -> Error (limit file kind) in
  result, List.map (fun (source : E.found) -> path source.source) (E.sources e)

let evaluate_file session (project : project) file : result * string list =
  let limits = I.limits session.index in
  match (Unix.lstat file).st_kind with
  | exception Unix.Unix_error (code, _, _) ->
      Error (index_refusal (file ^ ": " ^ Unix.error_message code)), []
  | Unix.S_REG ->
      (match I.read_file limits file with
       | Error (I.System message) -> Error (index_refusal (file ^ ": " ^ message)), []
       | Error I.Too_long -> Error (limit file B.Memory), [file]
       | Ok bytes ->
           match check_first_form limits file bytes with
           | () -> load session project file bytes
           | exception B.Exhausted kind -> Error (limit file kind), [file]
           | exception Sexp_reader.Error {location; message} ->
               Error (located "evaluation-syntax" file (Some location) message []), [file]
           | exception Refused (at, message) ->
               Error (located "evaluation-invalid" file at message []), [file])
  | _ -> Error (index_refusal (file ^ ": package file is not a regular file")), []

let evaluate session ~project:name =
  match Hashtbl.find_opt session.results name with
  | Some (result, _) -> result
  | None ->
      match I.project session.index name with
      | Some ({package_file = Some file; _} as project) ->
          let result, sources = evaluate_file session project file in
          Hashtbl.add session.results name (result, sources);
          result
      | Some {package_file = None; _} | None ->
          invalid_arg ("Package_host.evaluate: no package file of project " ^ name)

let sources session ~project =
  match Hashtbl.find_opt session.results project with
  | Some (_, sources) -> sources
  | None -> []
