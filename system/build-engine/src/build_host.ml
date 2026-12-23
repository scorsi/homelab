module B = Sexp_budget
module E = Sexp_eval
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
  build_file : string option;
  location : V.location option;
  message : string;
  chain : link list;
}

exception Failed of diagnostic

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
  | Evaluating build_file -> "evaluating " ^ build_file

(* The lines of a diagnostic, one at a time and each with its line feed: a chain may be long. *)
let lines diagnostic write =
  let first = match diagnostic.location, diagnostic.build_file with
    | Some at, _ -> place at ^ ": " ^ diagnostic.message
    | None, Some build_file -> build_file ^ ": " ^ diagnostic.message
    | None, None -> diagnostic.message in
  let one_line text = String.concat "\\n" (String.split_on_char '\n' text) in
  write ("error " ^ diagnostic.code ^ " " ^ one_line first ^ "\n");
  List.iter (fun link -> write ("  " ^ one_line (line link) ^ "\n")) diagnostic.chain

let render diagnostic =
  let text = Buffer.create 256 in
  lines diagnostic (Buffer.add_string text);
  Buffer.contents text

let report diagnostic =
  lines diagnostic prerr_string;
  flush stderr

let limit_missing =
  {code = "evaluation-limit-missing"; build_file = None; location = None;
   message = "configuration requires every evaluation limit"; chain = []}

let limit build_file (kind : B.kind) =
  let kind = match kind with
    | Time -> "time"
    | Memory -> "memory"
    | Depth -> "depth"
    | Grace -> invalid_arg "Build_host: the engine asks for no cancellation" in
  {code = "evaluation-" ^ kind ^ "-limit"; build_file = Some build_file; location = None;
   message = Printf.sprintf "evaluation exceeded its %s limit" kind; chain = []}

(* A chain follows a location only. *)
let located code build_file location message chain =
  let chain = match location with Some _ -> chain @ [Evaluating build_file] | None -> [] in
  {code; build_file = Some build_file; location; message; chain}

let of_index (refusal : Build_index.refusal) =
  match refusal.build_file with
  | Some build_file -> located refusal.code build_file refusal.location refusal.message []
  | None ->
      {code = refusal.code; build_file = None; location = refusal.location;
       message = refusal.message; chain = []}

(* The language names a source without saying where its project lies (Build_index.source); a
   diagnostic names the file. [paths index] gives the path of a source, and keeps it: the
   locations of one source share it. A name that is not of a project stays as it is. *)
let paths index =
  let known = Hashtbl.create 16 in
  fun source ->
    match Hashtbl.find_opt known source with
    | Some file -> file
    | None ->
        let file = Option.value (Build_index.file index source) ~default:source in
        Hashtbl.add known source file;
        file

let here path (at : V.location) = {at with V.source = path at.source}

(* The chain *)

let frames budget path trace =
  List.map (fun (frame : V.frame) ->
      B.tick budget;
      let site = Option.map (here path) frame.site in
      match frame.kind with
      | V.Call -> Call (frame.label, site)
      | V.Expansion -> Expansion (frame.label, site)) trace

(* An error may have any number of causes: they are walked without nesting. *)
let causes budget path (error : V.error) =
  let rec go links (error : V.error) =
    B.tick budget;
    match error.cause with
    | Some cause ->
        go (Cause (Option.map (here path) cause.location, cause.message) :: links) cause
    | None -> List.rev links in
  go [] error

(* The requires by which the load of [loaded] first reached [failing], from it back to [loaded],
   which is [build] or the module that the engine requested. The resolver
   keeps no location of a require: the [ns] forms are read again, in the order of the load. *)
let requires budget path ~loaded found failing =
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
let holding ~loaded found (at : V.location) =
  match List.find_opt (fun (_, (source : E.found)) -> String.equal source.source at.source) found with
  | Some (namespace, _) -> namespace
  | None -> loaded

(* The module being evaluated: the last whose evaluation started. *)
let current ~loaded e =
  match List.rev (E.namespaces e) with
  | namespace :: _ :: _ -> namespace
  | [_] | [] -> loaded

let failure (limits : Build_index.limits) path ~loaded e serving build_file (outcome : E.outcome) =
  let found = Build_resolver.found serving in
  (* The budget of the evaluation may be spent: the chain is built under one of its own. *)
  let budget = B.start ~now:Platform.monotonic_time ~time_ms:limits.time_ms
      ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth in
  let requires = requires budget path ~loaded found in
  (* The module that holds a location is found by the name of its source. *)
  let held location = match location with Some at -> requires (holding ~loaded found at) | None -> [] in
  let located code location message chain =
    located code build_file (Option.map (here path) location) message chain in
  match outcome with
  | E.Reader_refusal {location; message} ->
      located "evaluation-syntax" (Some location) message (held (Some location))
  | E.Load_refusal {location; message} ->
      located "evaluation-load" location message (held location)
  | E.Analysis_refusal {location; message; expansions} ->
      located "evaluation-analysis" (Some location) message
        (frames budget path expansions @ requires (current ~loaded e))
  | E.Error error ->
      let code = match error.category with
        | {namespace = Some "build"; name = "invalid"} -> "evaluation-invalid"
        | _ -> "evaluation-runtime" in
      located code error.location error.message
        (frames budget path error.trace @ causes budget path error @ requires (current ~loaded e))
  | E.Limit kind -> limit build_file kind
  | E.Cancelled -> invalid_arg "Build_host: the engine asks for no cancellation"
  | E.Value _ -> invalid_arg "Build_host: a value is no failure"

(* Collection *)

exception Refused of V.location * string

let mark = V.Keyword {namespace = Some "build"; name = "target"}
let export = V.Keyword {namespace = None; name = "export"}

let collect budget e (project : Build_index.project) =
  let refuse (definition : E.definition) fmt =
    Printf.ksprintf (fun message -> raise (Refused (definition.defined_at, message))) fmt in
  let marked (definition : E.definition) =
    B.tick budget;
    let name = definition.name in
    match Option.bind definition.metadata (V.Map.find budget mark) with
    | None -> None
    | Some value ->
        (match value with
         | V.Bool true -> ()
         | _ -> refuse definition "%s: :build/target must be true" name);
        let target = match Option.bind definition.value Build_native.target with
          | Some target when Build_native.name target = Some name -> target
          | Some _ | None ->
              refuse definition "%s is marked as a target but its value is not a target value named %s"
                name name in
        let visibility = match Option.bind definition.metadata (V.Map.find budget export) with
          | None -> None
          | Some (V.Keyword {namespace = None; name = "product"}) -> Some Declaration.Product
          | Some (V.Keyword {namespace = None; name = "public"}) -> Some Declaration.Public
          | Some _ -> refuse definition "%s: :export must be :product or :public" name in
        Some (definition, target, visibility) in
  let collected = List.filter_map marked (E.definitions e ~namespace:"build") in
  let bound = List.fold_left (fun bound ((definition : E.definition), target, _) ->
      Common.Map.add definition.name target bound) Common.Map.empty collected in
  List.iter (fun ((definition : E.definition), target, _) ->
      List.iter (fun (other, referenced) ->
          B.tick budget;
          match Common.Map.find_opt other bound with
          | Some target when Build_native.equal target referenced -> ()
          | Some _ | None ->
              refuse definition
                "%s references the target value %s, which no deftarget of this build file binds"
                definition.name other)
        (Build_native.references target)) collected;
  let declaration target = match Build_native.declaration target with
    | Some declaration -> declaration
    | None -> invalid_arg "Build_host: a collected target has no name" in
  let targets = List.map (fun (_, target, _) -> declaration target) collected in
  let exports = List.filter_map (fun ((definition : E.definition), _, visibility) ->
      Option.map (fun visibility -> definition.name, visibility) visibility) collected in
  match Declaration.project ~tick:(fun () -> B.tick budget) ~name:project.name
          ~product:project.product ~exports targets with
  | Ok project -> project
  (* The names of the definitions are distinct names, and the index checked the project's. *)
  | Error error -> invalid_arg ("Build_host: " ^ error.message)

(* Evaluation *)

type provenance = {
  sources : (string * string list) list;
  candidates : Build_resolver.candidate list;
}

type declarations = (string * Declaration.project) list

(* One evaluation: it loads the module [loaded], which is in [file], through the resolver that
   [serve] gives for its budget, then reads its result with [finish], which may raise [Refused].
   The result, or its diagnostic, with the sources read. *)
let run native path (limits : Build_index.limits) ~serve ~loaded ~file finish =
  let sources = ref [file] in
  let result =
    try
      let budget = B.start ~now:Platform.monotonic_time ~time_ms:limits.time_ms
          ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth in
      let serving = serve budget in
      let e = E.create budget ~namespace:"hlab-build"
          {resolver = Build_resolver.resolver serving; interfaces = [Sexp_kernel.interface; native]} in
      let outcome = E.load e loaded in
      sources := List.map (fun (source : E.found) -> path source.source) (E.sources e);
      match outcome with
      | E.Value _ ->
          (* What a native did is seen by the next check only, and a load may end before it: an
             evaluation that ends over its time or memory limit has failed, and so has what is
             read from it. *)
          B.check budget;
          (try
             let result = finish budget e in
             B.check budget;
             Ok result
           with Refused (at, message) ->
             Error (located "evaluation-invalid" file (Some (here path at)) message []))
      | outcome -> Error (failure limits path ~loaded e serving file outcome)
    with B.Exhausted kind -> Error (limit file kind) in
  result, !sources

(* The project of one build file. *)
let evaluate_file native modules path limits (project : Build_index.project) =
  run native path limits ~loaded:"build" ~file:project.file
    ~serve:(fun budget -> Build_resolver.evaluation modules budget project)
    (fun budget e -> collect budget e project)

let evaluate ?(before_external = ignore) ?(after_read = fun _ _ -> ()) ~before_read ~before_look registry
    ~limits ~root ~packages ~language_library ~namespace_projects =
  if not (Common.absolute root) then invalid_arg "Build_host.evaluate: the workspace root is relative";
  match Build_index.create ~before_external ~before_read ~after_read ~limits ~root ~packages
          ~language_library ~namespace_projects with
  | exception Build_index.Refused refusal -> Error (of_index refusal, {sources = []; candidates = []})
  | index ->
      let native = Build_native.interface registry in
      let modules = Build_resolver.create ~before_look ~after_read index in
      let path = paths index in
      let provenance sources = {sources = List.rev sources; candidates = Build_resolver.candidates modules} in
      let rec go declarations sources = function
        | [] -> Ok (List.rev declarations, provenance sources)
        | (project : Build_index.project) :: rest ->
            let result, read = evaluate_file native modules path limits project in
            let sources = (project.where, read) :: sources in
            match result with
            | Ok declared -> go ((project.where, declared) :: declarations) sources rest
            | Error diagnostic -> Error (diagnostic, provenance sources) in
      go [] [] (List.filter (fun (project : Build_index.project) -> project.kind = Build_index.Workspace)
                  (Build_index.projects index))

(* The vocabulary *)

let product = "build"

(* The files of the namespaces of the product, by the inverse of what the resolver does:
   modules/a/b.sexp is PRODUCT.a.b. A name that holds a dot, or none before the suffix, is in the
   path of no namespace, and the native namespace of the engine is never read. A namespace that
   two projects hold is refused when it is loaded. *)
let namespaces index ~native =
  let plain name = name <> "" && not (String.contains name '.') in
  let rec directory project names found path =
    List.fold_left (fun found entry ->
        let path = Filename.concat path entry in
        match (Unix.lstat path).st_kind with
        | Unix.S_DIR when plain entry -> directory project (entry :: names) found path
        | Unix.S_REG when Filename.check_suffix entry ".sexp" ->
            let name = Filename.chop_suffix entry ".sexp" in
            let namespace = String.concat "." (product :: List.rev (name :: names)) in
            if not (plain name) || String.equal namespace native || Common.Map.mem namespace found
            then found
            else Common.Map.add namespace (project, path) found
        | _ -> found) found (Common.children path) in
  List.fold_left (fun found (project : Build_index.project) ->
      let modules = Filename.concat project.directory "modules" in
      match Common.stat_opt modules with
      | Some {st_kind = Unix.S_DIR; _} -> directory project [] found modules
      | Some _ | None -> found) Common.Map.empty (Build_index.of_product index product)

(* The description of a loaded namespace on one line. It is data when the documentation that its
   definitions state is: a value that does not read back as it is printed is refused. *)
let description namespace budget e =
  let print = Sexp_printer.to_string budget in
  let is_data value =
    let text = print value in
    match Sexp_reader.all budget Sexp_reader.Data ~source:namespace text with
    | [_, read] -> String.equal (print read) text
    | _ -> false
    | exception Sexp_reader.Error _ -> false in
  let check (definition : E.definition) name =
    let key = V.Keyword {namespace = None; name} in
    match Option.bind definition.metadata (V.Map.find budget key) with
    | Some value when not (is_data value) ->
        raise (Refused (definition.defined_at, Printf.sprintf "%s: :%s must be data" definition.name name))
    | Some _ | None -> () in
  List.iter (fun (definition : E.definition) ->
      if Option.is_some definition.value && not definition.private_ then
        List.iter (check definition) ["doc"; "arglists"]) (E.definitions e ~namespace);
  print (Sexp_describe.namespace e namespace)

let vocabulary registry ~limits ~root ~packages ~language_library ~namespace_projects =
  if not (Common.absolute root) then invalid_arg "Build_host.vocabulary: the workspace root is relative";
  let native = Build_native.interface registry in
  match
    let index = Build_index.create ~before_external:ignore ~before_read:ignore
        ~after_read:(fun _ _ -> ()) ~limits ~root ~packages ~language_library ~namespace_projects in
    index, Discovery.graph_io (fun () -> namespaces index ~native:native.namespace)
  with
  | exception Build_index.Refused refusal -> Error (of_index refusal)
  | exception Common.Error (code, message) ->
      Error {code; build_file = None; location = None; message; chain = []}
  | index, namespaces ->
      let modules = Build_resolver.create ~before_look:ignore ~after_read:(fun _ _ -> ()) index in
      let path = paths index in
      let rec go lines = function
        | [] -> Ok (List.rev lines)
        | (namespace, (project, file)) :: rest ->
            let result, _ = run native path limits ~loaded:namespace ~file
                ~serve:(fun budget -> Build_resolver.request modules budget project)
                (description namespace) in
            match result with
            | Ok line -> go (line :: lines) rest
            | Error diagnostic -> Error diagnostic in
      go [] (Common.Map.bindings namespaces)
