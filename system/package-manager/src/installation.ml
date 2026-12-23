module D = Package_declaration
module N = Package_node
module Map = Map.Make (String)

let ( / ) = Filename.concat

type failure = { code : string; message : string }
type installed = { packages : (string * Cas_ref.node) list; candidate : Cas_ref.node }
type package = { node : Cas_ref.node; payload : N.package; tree : Cas_ref.tree }

exception Failed of failure
let fail code fmt = Printf.ksprintf (fun message -> raise (Failed {code; message})) fmt

let node_text node = Cas_ref.any_text (Cas_ref.Node node)
let refuse_node node fmt =
  Printf.ksprintf (fun message -> fail "node" "%s: %s" (node_text node) message) fmt

(* Store failures *)

let store_failure status message =
  {code = if status = Store.err_corrupt then "store-corrupt" else "store"; message}

(* The word of the store for the state of an object that it could not give. *)
let state status =
  if status = Store.err_missing then Some "missing"
  else if status = Store.err_corrupt then Some "corrupt"
  else None

(* What the store's message ends with when it names an object: [missing REF] or [corrupt REF]. *)
let named_object status message =
  match state status, List.rev (String.split_on_char ' ' message) with
  | Some state, reference :: word :: _ when word = state -> Cas_ref.any_of_text reference
  | _ -> None

(* The nodes *)

(* A reference to a package node: the label at its place, and what holds it. *)
type reference = { target : Cas_ref.node; label : string; needed : string }

let read_node store node ~needed =
  try Store.read_node store node with Store.Error (status, message) ->
    let failure = store_failure status message in
    match state status, named_object status message with
    | None, _ -> raise (Failed failure)
    | Some _, Some _ -> fail failure.code "%s as %s" message needed
    | Some state, None -> fail failure.code "%s: %s %s as %s" message state (node_text node) needed

let decoded node = function
  | Ok value -> value
  | Error message -> refuse_node node "%s" message

let check_name reference (package : package) =
  if package.payload.name <> reference.label then
    refuse_node reference.target "package %s is referenced as %s" package.payload.name reference.label

let read_packages store node =
  let refs, payload = read_node store node ~needed:"the candidate" in
  let candidate = decoded node (N.decode_candidate payload) in
  let named = decoded node (N.candidate_references candidate refs) in
  let queue = Queue.create () and read = Hashtbl.create 16 in
  let expect labels targets holder =
    List.iter2 (fun label target ->
        let needed = Printf.sprintf "package %s %s" label holder in
        Queue.add {target; label; needed} queue) labels targets in
  let read_package reference =
    let node = reference.target in
    let refs, payload = read_node store node ~needed:reference.needed in
    let payload = decoded node (N.decode_package payload) in
    let tree, required = decoded node (N.package_references payload refs) in
    let package = {node; payload; tree} in
    check_name reference package;
    if payload.platform <> candidate.platform then
      refuse_node node "package %s is for platform %s, and the candidate for %s"
        payload.name payload.platform candidate.platform;
    expect payload.requires required ("required by package " ^ payload.name);
    package in
  expect candidate.packages named "of the candidate";
  while not (Queue.is_empty queue) do
    let reference = Queue.pop queue in
    let key = node_text reference.target in
    match Hashtbl.find_opt read key with
    | Some package -> check_name reference package
    | None -> Hashtbl.add read key (read_package reference)
  done;
  (* Two nodes of one label follow each other in the order of their text forms. *)
  let order (a_text, (a : package)) (b_text, (b : package)) =
    match String.compare a.payload.name b.payload.name with
    | 0 -> String.compare a_text b_text
    | order -> order in
  candidate, List.map snd (List.sort order (List.of_seq (Hashtbl.to_seq read)))

let check_packages packages =
  let rec one_node = function
    | (a : package) :: (b :: _ as rest) ->
        if a.payload.name = b.payload.name then
          fail "node" "package %s is both %s and %s" a.payload.name (node_text a.node) (node_text b.node);
        one_node rest
    | [_] | [] -> () in
  one_node packages;
  let paths package =
    package.payload.name, List.map (fun (file : N.file) -> file.path) package.payload.files in
  match Tree_layout.collision (List.map paths packages) with
  | Some (a, b, path) -> fail "node" "packages %s and %s both provide %s" a b path
  | None -> ()

let read_checked store node =
  let candidate, packages = read_packages store node in
  check_packages packages;
  candidate, packages

let result run = match run () with
  | value -> Ok value
  | exception Failed failure -> Error failure
  | exception Store.Error (status, message) -> Error (store_failure status message)

let read store node = result (fun () -> read_checked store node)

(* The closure *)

(* The store names an absent object and not what references it. The tree of a package is known
   from its node. For a tree below one, the failure is given back: only the materialization of
   the package tree finds the path. *)
let check_closure store node packages =
  match Store.closure store (Cas_ref.Node node) with
  | _ -> None
  | exception Store.Error (status, message) ->
      let failure = store_failure status message in
      match named_object status message with
      | Some (Cas_ref.Tree _ as tree) ->
          let holds package = Cas_ref.any_equal (Cas_ref.Tree package.tree) tree in
          (match List.find_opt holds packages with
           | Some package -> fail failure.code "%s at \".\" of package %s" message package.payload.name
           | None -> Some failure)
      | Some (Cas_ref.Node _ | Cas_ref.Blob _) | None -> raise (Failed failure)

(* The staging directory *)

let materialize store package path =
  try Store.materialize_tree store package.tree path ~writable:true
  with Store.Error (status, message) ->
    let failure = store_failure status message in
    match state status with
    | Some _ -> fail failure.code "%s of package %s" message package.payload.name
    | None -> raise (Failed failure)

(* Walks a tree, which holds the files listed and nothing else: [refuse] is called for the first
   difference. [file] is called on each file, and [leave] on each directory once what it holds was
   seen, the tree itself last. *)
let walk_tree files ~refuse ~file ~leave tree =
  let refuse fmt = Printf.ksprintf refuse fmt in
  let listed = List.fold_left (fun listed (file : N.file) -> Map.add file.path file.executable listed)
      Map.empty files in
  let met = Hashtbl.create 16 in
  let rec walk prefix directory =
    let names = Directory.names directory in
    if names = [] && prefix <> "" then
      refuse "the tree holds the empty directory %s" (String.sub prefix 0 (String.length prefix - 1));
    List.iter (fun name ->
        let path = prefix ^ name in
        match Directory.entry directory name with
        | Some (File {executable}) ->
            (match Map.find_opt path listed with
             | None -> refuse "the tree holds %s, which the node does not list" path
             | Some flag when flag <> executable ->
                 refuse "the tree and the node disagree on the executable flag of %s" path
             | Some _ -> ());
            Hashtbl.add met path ();
            file directory name ~executable
        | Some Subdirectory -> Directory.inside directory name (walk (path ^ "/"))
        | Some Other -> refuse "the tree holds %s, which is neither a file nor a directory" path
        | None -> ()) names;
    leave directory in
  walk "" tree;
  List.iter (fun (file : N.file) ->
      if not (Hashtbl.mem met file.path) then refuse "the tree does not hold %s" file.path) files

let check_tree package tree =
  walk_tree package.payload.files tree
    ~refuse:(fun message -> refuse_node package.node "%s" message)
    ~file:(fun _ _ ~executable:_ -> ()) ~leave:ignore

(* The root to be *)

let rec merge prefix source target =
  List.iter (fun name ->
      let path = prefix ^ name in
      if not (Directory.move_new source name target) then
        match Directory.entry source name, Directory.entry target name with
        | Some Subdirectory, Some Subdirectory ->
            Directory.inside source name (fun source ->
                Directory.inside target name (merge (path ^ "/") source))
        | _ -> fail "install" "%s: already provided" path) (Directory.names source)

(* A directory is made read-only once what it holds is set. *)
let finish_root packages root =
  walk_tree (List.concat_map (fun package -> package.payload.files) packages) root
    ~refuse:(fun message -> fail "install" "the root to be differs from its packages: %s" message)
    ~file:(fun directory name ~executable ->
        Directory.set_mode_of directory name (if executable then 0o555 else 0o444))
    ~leave:(fun directory -> Directory.set_mode directory 0o555)

(* The destination *)

type destination = { root : string; parent : string; leaf : string }

let system path code = fail "install" "%s: %s" path (Unix.error_message code)

let work_prefix leaf = "." ^ leaf ^ ".hlab-package-work"
let root_prefix leaf = "." ^ leaf ^ ".hlab-package-root"

(* The bounds of the system: a name, and a path without its final NUL. *)
let max_name = 255
let max_path = 4095

(* The store is given the path of a directory in the work directory, named by a number. *)
let max_number = 10

let look_at_destination root =
  let slash = String.rindex root '/' in
  let leaf = String.sub root (slash + 1) (String.length root - slash - 1) in
  if leaf = "" || leaf = "." || leaf = ".." then fail "install" "%s: not a path of a new directory" root;
  let written = if slash = 0 then "/" else String.sub root 0 slash in
  let looked path look = try look path with Unix.Unix_error (code, _, _) -> system path code in
  let parent = looked written Unix.realpath in
  if (looked written (fun _ -> Unix.stat parent)).st_kind <> Unix.S_DIR then
    fail "install" "%s is not a directory" written;
  (match Unix.lstat (parent / leaf) with
   | _ -> fail "install" "%s exists" root
   | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ()
   | exception Unix.Unix_error (code, _, _) -> system root code);
  let name = String.length (work_prefix leaf) + Staging.suffix_length in
  if name > max_name || String.length (parent / "") + name + 1 + max_number > max_path then
    system root Unix.ENAMETOOLONG;
  {root; parent; leaf}

let publish staged {root; parent; leaf} =
  try Linux_calls.rename_new staged (parent / leaf) with
  | Unix.Unix_error (Unix.EEXIST, _, _) -> fail "install" "%s exists" root
  | Unix.Unix_error (code, _, _) -> system root code

(* Installation *)

let stage store destination packages ~pending (create : Staging.create) =
  let work = create ~prefix:(work_prefix destination.leaf) in
  let root = create ~prefix:(root_prefix destination.leaf) in
  let staged = List.mapi (fun i package -> package, string_of_int i) packages in
  let in_work name use = Directory.inside (Staging.directory work) name use in
  List.iter (fun (package, name) ->
      materialize store package (Staging.path work / name);
      in_work name (check_tree package)) staged;
  (* An object that the closure missed and that no tree needed any more. *)
  Option.iter (fun failure -> raise (Failed failure)) pending;
  List.iter (fun (_, name) ->
      in_work name (fun tree -> merge "" tree (Staging.directory root))) staged;
  (match Staging.remove work with
   | Ok () -> ()
   | Error message -> fail "install" "%s" message);
  finish_root packages (Staging.directory root);
  publish (Staging.path root) destination;
  Staging.keep root

(* The first failure, then the staging directories that remain. *)
let staged destination use =
  match Staging.run destination.parent use with
  | Ok value, [] -> Ok value
  | result, left ->
      let failures = match result with
        | Ok _ -> []
        | Error (Failed failure) -> [failure]
        | Error (Unix.Unix_error (code, _, path)) ->
            [{code = "install"; message = path ^ ": " ^ Unix.error_message code}]
        | Error Out_of_memory -> [{code = "system"; message = "out of memory"}]
        (* A defect of this program is reported too: a directory may remain. *)
        | Error defect -> [{code = "system"; message = Printexc.to_string defect}] in
      let left = List.map (fun message -> {code = "install"; message}) left in
      Error (failures @ List.filter (fun failure -> not (List.mem failure failures)) left)

let install ~store:path ~candidate ~root =
  let absolute path = String.starts_with ~prefix:"/" path in
  if not (absolute path && absolute root) then invalid_arg "Installation.install: relative path";
  let installation () =
    let destination = look_at_destination root in
    let location = Location.resolved path in
    (match location with
     | Some store when Location.inside store destination.parent ->
         fail "install" "%s is inside the store %s" root path
     | Some _ | None -> ());
    Store.with_store path (fun store ->
        (* An instance that opens and whose place is unknown cannot be compared. *)
        if location = None then fail "install" "%s: cannot be resolved" path;
        let _, packages = read_checked store candidate in
        let pending = check_closure store candidate packages in
        Result.map (fun () ->
            {packages = List.map (fun package -> package.payload.name, package.node) packages; candidate})
          (staged destination (stage store destination packages ~pending))) in
  match result installation with
  | Ok outcome -> outcome
  | Error failure -> Error [failure]
