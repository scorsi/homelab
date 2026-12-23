module D = Package_declaration
module N = Package_node
module Map = Map.Make (String)

let ( / ) = Filename.concat

type failure = { code : string; message : string }
type installed = { packages : (string * Cas_ref.node) list; candidate : Cas_ref.node }
type file = { path : string; executable : bool; blob : Cas_ref.blob }

type package = {
  node : Cas_ref.node;
  payload : N.package;
  tree : Cas_ref.tree;
  files : file list;
}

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

(* The failure of the store for an object, with what needs it. The line ends with [missing REF] or
   [corrupt REF], then [needed]. *)
let object_failure reference ~needed status message =
  let failure = store_failure status message in
  match state status with
  | None -> Failed failure
  | Some state ->
      let ending = state ^ " " ^ Cas_ref.any_text reference in
      let named = if String.ends_with ~suffix:ending message then message
        else message ^ ": " ^ ending in
      Failed {failure with message = named ^ needed}

(* The nodes *)

(* A node that was read: its tree is not looked at yet. *)
type read = { read : Cas_ref.node; stated : N.package; root : Cas_ref.tree }

(* A reference to a package node: the label at its place, and what holds it. *)
type reference = { target : Cas_ref.node; label : string; needed : string }

let read_node store node ~needed =
  try Store.read_node store node with Store.Error (status, message) ->
    raise (object_failure (Cas_ref.Node node) ~needed:(" as " ^ needed) status message)

let decoded node = function
  | Ok value -> value
  | Error message -> refuse_node node "%s" message

let check_name reference node =
  if node.stated.name <> reference.label then
    refuse_node reference.target "package %s is referenced as %s" node.stated.name reference.label

let read_nodes store node =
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
    let stated = decoded node (N.decode_package payload) in
    let root, required = decoded node (N.package_references stated refs) in
    let read = {read = node; stated; root} in
    check_name reference read;
    if stated.platform <> candidate.platform then
      refuse_node node "package %s is for platform %s, and the candidate for %s"
        stated.name stated.platform candidate.platform;
    expect stated.requires required ("required by package " ^ stated.name);
    read in
  expect candidate.packages named "of the candidate";
  while not (Queue.is_empty queue) do
    let reference = Queue.pop queue in
    let key = node_text reference.target in
    match Hashtbl.find_opt read key with
    | Some node -> check_name reference node
    | None -> Hashtbl.add read key (read_package reference)
  done;
  (* Two nodes of one label follow each other in the order of their text forms. *)
  let order (a_text, a) (b_text, b) =
    match String.compare a.stated.name b.stated.name with
    | 0 -> String.compare a_text b_text
    | order -> order in
  candidate, List.map snd (List.sort order (List.of_seq (Hashtbl.to_seq read)))

let rec check_one_node = function
  | a :: (b :: _ as rest) ->
      if a.stated.name = b.stated.name then
        fail "node" "package %s is both %s and %s" a.stated.name (node_text a.read) (node_text b.read);
      check_one_node rest
  | [_] | [] -> ()

(* The trees *)

(* A path as the store writes it: its bytes may not be text. *)
let quoted path =
  let text = Buffer.create (String.length path + 2) in
  Buffer.add_char text '"';
  String.iter (function
      | '"' | '\\' as c -> Buffer.add_char text '\\'; Buffer.add_char text c
      | ' ' .. '~' as c -> Buffer.add_char text c
      | c -> Printf.bprintf text "\\x%02x" (Char.code c)) path;
  Buffer.add_char text '"';
  Buffer.contents text

(* The files of a package tree, in the order of the walk. The depth is bounded by the length of a
   path, which is looked at before the tree of a directory is read. The breadth is bounded by the
   count of the entries: few objects can describe any number of paths, so that each entry is
   counted before anything is kept of it. *)
let walk store node =
  let refuse fmt = refuse_node node.read fmt in
  let read tree path =
    try Store.read_tree store tree with Store.Error (status, message) ->
      let needed = Printf.sprintf " at %s of package %s" (quoted path) node.stated.name in
      raise (object_failure (Cas_ref.Tree tree) ~needed status message) in
  let count = ref 0 in
  let rec add prefix files (name, entry) =
    incr count;
    if !count > N.max_entries then refuse "the tree holds more than %d entries" N.max_entries;
    let path = prefix ^ name in
    if not (D.tree_path path) then refuse "the tree holds %s, which is not a tree path" (quoted path);
    match entry with
    | Store.Symlink _ -> refuse "the tree holds the symbolic link %s" path
    | Store.File blob -> {path; executable = false; blob} :: files
    | Store.Executable blob -> {path; executable = true; blob} :: files
    | Store.Directory tree ->
        let entries = read tree path in
        if entries = [] then refuse "the tree holds the empty directory %s" path;
        List.fold_left (add (path ^ "/")) files entries in
  List.rev (List.fold_left (add "") [] (read node.root "."))

let by_path files =
  List.fold_left (fun known file -> Map.add file.path file known) Map.empty files

(* The paths that the payload names are those of files of the tree. *)
let check_against_tree node files =
  let refuse fmt = refuse_node node.read fmt in
  let files = by_path files in
  List.iter (fun path ->
      match Map.find_opt path files with
      | None -> refuse "command %s is not a file of the package" path
      | Some {executable = false; _} -> refuse "command %s is not executable" path
      | Some {executable = true; _} -> ()) node.stated.commands;
  List.iter (fun ({path; requirements} : N.artifact) ->
      if not (Map.mem path files) then refuse "artifact %s is not a file of the package" path;
      List.iter (function
          | N.Capability _ -> ()
          | N.Beside name ->
              let sibling = D.sibling path name in
              if not (Map.mem sibling files) then
                refuse "%s requires beside \"%s\", and %s is not a file of the package"
                  path name sibling) requirements) node.stated.artifacts

let read_tree store node =
  let files = walk store node in
  check_against_tree node files;
  {node = node.read; payload = node.stated; tree = node.root; files}

let check_collisions packages =
  let paths package = package.payload.name, List.map (fun file -> file.path) package.files in
  match Tree_layout.collision (List.map paths packages) with
  | Some (a, b, path) -> fail "node" "packages %s and %s both provide %s" a b path
  | None -> ()

(* Steps 3 to 6 *)
let read_checked store node =
  let candidate, nodes = read_nodes store node in
  check_one_node nodes;
  let packages = List.map (read_tree store) nodes in
  check_collisions packages;
  candidate, packages

let out_of_memory = {code = "system"; message = "out of memory"}

let result run = match run () with
  | value -> Ok value
  | exception Failed failure -> Error failure
  | exception Out_of_memory -> Error out_of_memory
  | exception Store.Error (status, message) -> Error (store_failure status message)

let read store node = result (fun () -> read_checked store node)

(* The staging directory *)

let materialize store package path =
  try Store.materialize_tree store package.tree path ~writable:true
  with Store.Error (status, message) ->
    let failure = store_failure status message in
    match state status with
    | Some _ -> fail failure.code "%s of package %s" message package.payload.name
    | None -> raise (Failed failure)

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

(* The root to be holds a file at each path that was read in the store, and nothing else. This
   looks at paths, types and executable bits, never at a blob: the store verified the bytes as it
   wrote them. A directory is made read-only once what it holds is set. *)
let finish_root packages root =
  let refuse fmt =
    Printf.ksprintf (fail "install" "the root to be differs from its packages: %s") fmt in
  let provided = by_path (List.concat_map (fun package -> package.files) packages) in
  let met = Hashtbl.create 16 in
  let rec walk at directory =
    let names = Directory.names directory in
    if names = [] && at <> "" then refuse "the directory %s is empty" at;
    List.iter (fun name ->
        let path = if at = "" then name else at ^ "/" ^ name in
        match Directory.entry directory name with
        | Some (File {executable}) ->
            (match Map.find_opt path provided with
             | None -> refuse "no package provides %s" path
             | Some file when file.executable <> executable ->
                 refuse "the executable flag of %s is not that of its package" path
             | Some _ -> ());
            Hashtbl.add met path ();
            Directory.set_mode_of directory name (if executable then 0o555 else 0o444)
        | Some Subdirectory -> Directory.inside directory name (walk path)
        | Some Other -> refuse "%s is neither a file nor a directory" path
        | None -> ()) names;
    Directory.set_mode directory 0o555 in
  walk "" root;
  Map.iter (fun path _ -> if not (Hashtbl.mem met path) then refuse "%s is absent" path) provided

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

let stage store destination packages (create : Staging.create) =
  let work = create ~prefix:(work_prefix destination.leaf) in
  let root = create ~prefix:(root_prefix destination.leaf) in
  let staged = List.mapi (fun i package -> package, string_of_int i) packages in
  let in_work name use = Directory.inside (Staging.directory work) name use in
  List.iter (fun (package, name) -> materialize store package (Staging.path work / name)) staged;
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
        | Error Out_of_memory -> [out_of_memory]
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
        (* Built before the root is published: a failure to build it leaves no root. *)
        let installed =
          {packages = List.map (fun package -> package.payload.name, package.node) packages; candidate} in
        Result.map (fun () -> installed) (staged destination (stage store destination packages))) in
  match result installation with
  | Ok outcome -> outcome
  | Error failure -> Error [failure]
