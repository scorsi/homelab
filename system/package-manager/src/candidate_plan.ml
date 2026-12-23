module D = Package_declaration
module N = Package_node
module R = Artifact_report
module Map = Map.Make (String)
module Set = Set.Make (String)

let split label = match D.label label with
  | Some names -> names
  | None -> invalid_arg ("Candidate_plan: not a label: " ^ label)

(* The package graph *)

type project = { product : string; layer : string; where : string; has_package_file : bool }
type resolved = { label : string; declaration : D.t }
type 'e graph_failure = Refused of string | Evaluation of 'e

let rank layer = match D.layer_rank layer with
  | Some rank -> rank
  | None -> invalid_arg ("Candidate_plan: not a layer: " ^ layer)

(* The package that requires another: its label, its project and what leads to it, the package
   itself first. *)
type requirer = { requiring : string; name : string; project : project; path : string list }

let graph (type e) ~project ~evaluate named =
  let exception Stop of e graph_failure in
  let refuse fmt = Printf.ksprintf (fun message -> raise (Stop (Refused message))) fmt in
  let declared = Hashtbl.create 16 in
  let declarations name = match Hashtbl.find_opt declared name with
    | Some declarations -> declarations
    | None ->
        match evaluate name with
        | Ok declarations -> Hashtbl.add declared name declarations; declarations
        | Error failure -> raise (Stop (Evaluation failure)) in
  let done_ = Hashtbl.create 16 in
  let check_requirement by owner (producer : project) exports label name =
    let l = by.requiring in
    if rank producer.layer > rank by.project.layer then
      refuse "%s: required package %s is in a higher layer (%s)" l label producer.where;
    if owner <> by.name then begin
      match D.export exports name with
      | Some D.Public -> ()
      | Some D.Product when producer.product = by.project.product -> ()
      | Some D.Product ->
          refuse "%s: required package %s has product visibility (%s, not %s)"
            l label producer.product by.project.product
      | None -> refuse "%s: required package %s is not exported" l label
    end;
    if List.mem label by.path then begin
      let rec since found = function
        | other :: _ when String.equal other label -> label :: found
        | other :: rest -> since (other :: found) rest
        | [] -> found in
      refuse "cycle in package requirements: %s" (String.concat " -> " (since [label] by.path))
    end in
  let rec visit by resolved label =
    let owner, name = split label in
    let prefix = match by with Some by -> by.requiring ^ ": " | None -> "" in
    let producer = match project owner with
      | Some producer -> producer
      | None -> refuse "%sunknown project %s in %s" prefix owner label in
    if not producer.has_package_file then refuse "%sproject %s has no package file" prefix owner;
    let declarations = declarations owner in
    let declaration = match D.find declarations name with
      | Some declaration -> declaration
      | None -> refuse "%sunknown package %s" prefix label in
    Option.iter (fun by -> check_requirement by owner producer declarations label name) by;
    if Hashtbl.mem done_ label then resolved
    else begin
      let path = label :: (match by with Some by -> by.path | None -> []) in
      let by = {requiring = label; name = owner; project = producer; path} in
      let resolved = List.fold_left (visit (Some by)) resolved declaration.requires in
      Hashtbl.add done_ label ();
      {label; declaration} :: resolved
    end in
  let named = List.sort_uniq String.compare named in
  List.iter (fun label -> ignore (split label)) named;
  match List.fold_left (visit None) [] named with
  | resolved -> Ok (List.rev resolved)
  | exception Stop failure -> Error failure

(* Requests to the engine *)

let requests packages =
  List.fold_left (fun requests {label; declaration} ->
      let targets = Set.of_list (List.map (fun (p : D.placement) -> p.target) declaration.build) in
      if Set.is_empty targets then requests
      else Map.update (fst (split label)) (fun asked ->
          Some (Set.union targets (Option.value asked ~default:Set.empty))) requests)
    Map.empty packages
  |> Map.bindings |> List.map (fun (project, targets) -> project, Set.elements targets)

(* Checks *)

type placed = { path : string; executable : bool; reference : Cas_ref.blob }
type planned = { label : string; node : N.package; files : placed list }

exception Refusal of string
let refuse fmt = Printf.ksprintf (fun message -> raise (Refusal message)) fmt

(* An artifact at its place in the tree of a package. *)
type located = { at : string; target : string; artifact : R.artifact }

let select label (target : R.target) = function
  | D.All -> target.artifacts
  | D.Named names ->
      List.map (fun name ->
          match List.find_opt (fun (a : R.artifact) -> String.equal a.name name) target.artifacts with
          | Some artifact -> artifact
          | None -> refuse "%s: target %s has no output %s" label target.label name) names

let place ~platform label report (placement : D.placement) =
  let target = match Option.bind report (fun report -> R.find report placement.target) with
    | Some target -> target
    | None -> invalid_arg ("Candidate_plan.plan: no report for " ^ placement.target) in
  (match target.producer with
   | R.No_toolchain ->
       refuse "%s: target %s has no platform: no toolchain produced its artifacts" label target.label
   | R.Toolchain producer when producer.platform <> platform ->
       refuse "%s: target %s was produced by toolchain %s for platform %s, not %s"
         label target.label producer.toolchain producer.platform platform
   | R.Toolchain _ -> ());
  List.map (fun (artifact : R.artifact) ->
      let at = match placement.directory with
        | "." -> artifact.name
        | directory -> directory ^ "/" ^ artifact.name in
      if not (D.tree_path at) then refuse "%s: %s is not a path of a package tree" label at;
      {at; target = target.label; artifact}) (select label target placement.outputs)

let check_paths label files =
  let rec twice = function
    | a :: (b :: _ as rest) ->
        if String.equal a.at b.at then refuse "%s: %s is placed twice" label a.at else twice rest
    | [_] | [] -> () in
  twice files;
  match Tree_layout.file_and_directory (List.map (fun file -> file.at) files) with
  | Some path -> refuse "%s: %s is both a file and a directory" label path
  | None -> ()

let check_requirements label files =
  let by_path = Map.of_seq (Seq.map (fun file -> file.at, file) (List.to_seq files)) in
  List.iter (fun file ->
      List.iter (function
          | N.Capability _ -> ()
          | N.Beside name ->
              let sibling = D.sibling file.at name in
              match Map.find_opt sibling by_path with
              | Some other when other.target = file.target && other.artifact.name = name -> ()
              | Some _ | None ->
                  refuse "%s: artifact %s requires beside \"%s\": the package places no output %s of %s at %s"
                    label file.at name name file.target sibling) file.artifact.requirements) files

(* The bound of a directory, which is the store's, and that of a package tree are one figure. *)
let check_entries label files =
  let paths = List.map (fun file -> file.at) files in
  (match Tree_layout.crowded ~most:N.max_entries paths with
   | Some (directory, count) ->
       refuse "%s: directory %s holds %d entries, more than %d" label directory count N.max_entries
   | None -> ());
  if Tree_layout.exceeds ~most:N.max_entries paths then
    refuse "%s: the tree holds more than %d entries" label N.max_entries

let command label files name =
  let provides file = file.artifact.executable && String.equal (D.leaf file.at) name in
  match List.filter provides files with
  | [file] -> file.at
  | [] -> refuse "%s: command %s is no executable file of the package tree" label name
  | a :: b :: _ -> refuse "%s: command %s is ambiguous: %s and %s" label name a.at b.at

let plan_package ~platform ~reports {label; declaration} =
  let report = List.assoc_opt (fst (split label)) reports in
  let files = List.concat_map (place ~platform label report) declaration.build
    |> List.sort (fun a b -> String.compare a.at b.at) in
  check_paths label files;
  check_requirements label files;
  let commands = List.map (command label files) declaration.commands in
  check_entries label files;
  (* The tree says which files there are: the node names those that state a requirement. *)
  let artifact {at; artifact; _} = match artifact.requirements with
    | [] -> None
    | requirements -> Some {N.path = at; requirements} in
  let node = {
    N.name = label; origin = N.Built; platform; requires = declaration.requires;
    commands = List.sort String.compare commands; artifacts = List.filter_map artifact files;
  } in
  let size = N.package_size node in
  if size > N.max_payload then
    refuse "%s: package node payload of %d bytes exceeds %d bytes" label size N.max_payload;
  {label; node; files = List.map (fun {at; artifact; _} ->
       {path = at; executable = artifact.executable; reference = artifact.reference}) files}

let plan ~platform packages ~reports =
  let by_label (a : resolved) (b : resolved) = String.compare a.label b.label in
  try
    let planned = List.map (plan_package ~platform ~reports) (List.sort by_label packages) in
    let paths (planned : planned) =
      planned.label, List.map (fun (file : placed) -> file.path) planned.files in
    (match Tree_layout.collision (List.map paths planned) with
     | Some (a, b, path) -> refuse "packages %s and %s both provide %s" a b path
     | None -> ());
    let planned = Map.of_seq (Seq.map (fun (p : planned) -> p.label, p) (List.to_seq planned)) in
    Ok (List.map (fun (package : resolved) -> Map.find package.label planned) packages)
  with Refusal message -> Error message

let candidate ~platform ~revision labels =
  let packages = List.sort_uniq String.compare labels in
  if not (D.platform platform && D.revision revision && packages <> [] &&
          List.for_all (fun label -> Option.is_some (D.label label)) packages) then
    invalid_arg "Candidate_plan.candidate: invalid platform, revision or labels";
  let candidate = {N.platform; revision; packages} in
  let size = N.candidate_size candidate in
  if size > N.max_payload then
    Error (Printf.sprintf "candidate node payload of %d bytes exceeds %d bytes" size N.max_payload)
  else Ok candidate
