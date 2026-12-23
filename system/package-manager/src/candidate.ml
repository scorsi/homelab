module N = Package_node
module P = Candidate_plan
module Map = Map.Make (String)

let ( / ) = Filename.concat
let ( let* ) = Result.bind

type request = {
  limits : Package_host.limits;
  language_library : string;
  namespace_projects : string list;
  workspace : string;
  revision : string;
  platform : string;
  hlab_build : string;
  build_config : string;
  store : string;
  index : string;
  scratch : string;
  trace : string;
  work : string;
  labels : string list;
}

type failure =
  | Diagnostic of Package_host.diagnostic
  | Failed of { code : string; message : string }
  | Unremoved of { failure : failure; message : string }

type prepared = { packages : (string * Cas_ref.node) list; candidate : Cas_ref.node }
type run = consumer:string -> labels:string list -> report:string -> (unit, string) result

let failed code message = Error (Failed {code; message})
let out_of_memory = Failed {code = "system"; message = "out of memory"}
let failed_as code result = Result.map_error (fun message -> Failed {code; message}) result

(* The engine *)

let rec wait pid =
  try snd (Unix.waitpid [] pid) with Unix.Unix_error (Unix.EINTR, _, _) -> wait pid

let run_hlab_build request ~consumer ~labels ~report =
  let arguments = Array.of_list
      ([request.hlab_build; "artifacts"; "--config"; request.build_config;
        "--workspace"; request.workspace; "--store"; request.store; "--index"; request.index;
        "--scratch"; request.scratch; "--trace"; request.trace;
        "--consumer"; consumer; "--emit"; report] @ labels) in
  let start () =
    let input = Unix.openfile "/dev/null" [Unix.O_RDONLY; Unix.O_CLOEXEC] 0 in
    Fun.protect ~finally:(fun () -> Unix.close input) (fun () ->
        Unix.create_process_env request.hlab_build arguments [||] input Unix.stdout Unix.stderr) in
  match start () with
  | exception Unix.Unix_error (code, _, _) ->
      Error (Printf.sprintf "cannot run %s: %s" request.hlab_build (Unix.error_message code))
  | pid ->
      let ended fmt =
        Printf.ksprintf (fun how ->
            Error (Printf.sprintf "hlab-build artifacts for project %s %s" consumer how)) fmt in
      match wait pid with
      | Unix.WEXITED 0 -> Ok ()
      | Unix.WEXITED status -> ended "exited with status %d" status
      | Unix.WSIGNALED signal | Unix.WSTOPPED signal ->
          ended "was killed by signal %d" (Linux_calls.signal_number signal)

(* A report has no limit of its own: the engine that wrote it is trusted to end. *)
let unlimited = {Project_index.time_ms = infinity; memory_bytes = infinity; max_depth = max_int}

let read_report ~consumer ~labels file =
  let refuse message = Error (Printf.sprintf "artifact report for project %s: %s" consumer message) in
  match Project_index.read_file unlimited file with
  | Error (System message) -> refuse message
  | Error Too_long -> refuse "too long"
  | Ok bytes ->
      match Artifact_report.decode bytes with
      | Error message -> refuse message
      | Ok report when report.consumer <> consumer -> refuse ("consumer is " ^ report.consumer)
      | Ok report ->
          let given = List.map (fun (target : Artifact_report.target) -> target.label) report.targets in
          if List.equal String.equal given labels then Ok report
          else refuse "targets differ from those asked"

let read_reports (run : run) directory requests =
  let rec go reports = function
    | [] -> Ok (List.rev reports)
    | (consumer, labels) :: rest ->
        let report = directory / (consumer ^ ".report") in
        let* () = run ~consumer ~labels ~report in
        let* report = read_report ~consumer ~labels report in
        go ((consumer, report) :: reports) rest in
  go [] requests

(* Runs [use] in a private directory, which is removed however it ends. *)
let with_private_directory work use =
  let result, left = Staging.run work (fun create ->
      let staging = create ~prefix:"hlab-package" in
      use (Staging.path staging)) in
  let result = match result with
    | Ok result -> result
    | Error (Unix.Unix_error (code, _, path)) -> failed "system" (path ^ ": " ^ Unix.error_message code)
    | Error Out_of_memory -> Error out_of_memory
    (* A defect of this program is reported too: the directory may remain. *)
    | Error defect -> failed "system" (Printexc.to_string defect) in
  match result, left with
  | result, [] -> result
  | Ok _, message :: _ -> failed "system" message
  | Error failure, message :: _ -> Error (Unremoved {failure; message})

(* The writes *)

type entry = File of P.placed | Directory of entry Map.t

let add_file entries (file : P.placed) =
  let rec add entries = function
    | [] -> invalid_arg "Candidate.write: an empty path"
    | [name] -> Map.add name (File file) entries
    | name :: rest ->
        let inside = match Map.find_opt name entries with
          | Some (Directory inside) -> inside
          | None -> Map.empty
          | Some (File _) -> invalid_arg "Candidate.write: a file is a directory" in
        Map.add name (Directory (add inside rest)) entries in
  add entries (String.split_on_char '/' file.path)

let rec put_directory store entries =
  let entry = function
    | File {executable = true; reference; _} -> Store.Executable reference
    | File {executable = false; reference; _} -> Store.File reference
    | Directory inside -> Store.Directory (put_directory store inside) in
  Store.put_tree store (List.map (fun (name, held) -> name, entry held) (Map.bindings entries))

(* What the plan accepted is a valid payload: a refusal here is a defect. *)
let payload = function
  | Ok bytes -> bytes
  | Error message -> invalid_arg ("Candidate.write: " ^ message)

let write store ~platform ~revision ~named planned =
  let candidate = payload (P.candidate ~platform ~revision named) in
  let node_of nodes label = match Map.find_opt label nodes with
    | Some node -> node
    | None -> invalid_arg ("Candidate.write: no node of " ^ label) in
  let nodes = List.fold_left (fun nodes (planned : P.planned) ->
      let tree = put_directory store (List.fold_left add_file Map.empty planned.files) in
      let required = List.map (node_of nodes) planned.node.requires in
      let refs = N.references_of_package planned.node tree required in
      let node = Store.put_node store ~refs ~payload:(payload (N.encode_package planned.node)) in
      Map.add planned.label node nodes) Map.empty planned in
  let refs = List.map (fun label -> Cas_ref.Node (node_of nodes label)) candidate.packages in
  let candidate = Store.put_node store ~refs ~payload:(payload (N.encode_candidate candidate)) in
  {packages = Map.bindings nodes; candidate}

let publish request planned =
  match Store.with_store request.store (fun store ->
      write store ~platform:request.platform ~revision:request.revision ~named:request.labels planned) with
  | prepared -> Ok prepared
  | exception Store.Error (status, message) ->
      failed (if status = Store.err_corrupt then "store-corrupt" else "store") message

(* The sequence *)

let resolve index labels =
  let session = Package_host.session index in
  let project name =
    Option.map (fun (project : Package_host.project) ->
        {P.product = project.product; layer = project.layer; where = project.where;
         has_package_file = Option.is_some project.package_file})
      (Package_host.find_project index name) in
  match P.graph ~project ~evaluate:(fun project -> Package_host.evaluate session ~project) labels with
  | Ok packages -> Ok packages
  | Error (Refused message) -> failed "package" message
  | Error (Evaluation diagnostic) -> Error (Diagnostic diagnostic)

(* The private directory must not lie among the files of another: the first that holds it. *)
let check_work request =
  let holds work (_, path) = match Location.resolved path with
    | Some place -> Location.inside place work
    | None -> false in
  let places = ["workspace", request.workspace; "store", request.store; "index", request.index;
                "scratch", request.scratch] in
  match Option.bind (Location.resolved request.work) (fun work -> List.find_opt (holds work) places) with
  | None -> Ok ()
  | Some (option, path) ->
      failed "usage" (Printf.sprintf "--work %s is inside --%s %s" request.work option path)

let sequence run request =
  let* () = check_work request in
  let* index = Result.map_error (fun diagnostic -> Diagnostic diagnostic)
      (Package_host.index ~limits:request.limits ~root:request.workspace
         ~language_library:request.language_library ~namespace_projects:request.namespace_projects) in
  let* packages = resolve index request.labels in
  with_private_directory request.work (fun directory ->
      let* reports = failed_as "build" (read_reports run directory (P.requests packages)) in
      let* planned = failed_as "package" (P.plan ~platform:request.platform packages ~reports) in
      let* _ = failed_as "package"
          (P.candidate ~platform:request.platform ~revision:request.revision request.labels) in
      publish request planned)

let prepare ?run request =
  let run = Option.value run ~default:(run_hlab_build request) in
  try sequence run request with Out_of_memory -> Error out_of_memory
