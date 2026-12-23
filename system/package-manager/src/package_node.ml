module Set = Set.Make (String)
module Map = Map.Make (String)
module D = Package_declaration

(* Values *)

type requirement = Beside of string | Capability of { name : string; path : string }

let compare_requirement a b =
  match a, b with
  | Beside a, Beside b -> String.compare a b
  | Beside _, Capability _ -> -1
  | Capability _, Beside _ -> 1
  | Capability a, Capability b ->
      match String.compare a.name b.name with
      | 0 -> String.compare a.path b.path
      | order -> order

let capability_path path =
  String.length path > 1 && path.[0] = '/' && String.is_valid_utf_8 path &&
  not (String.contains path '\000') &&
  List.for_all (fun component -> component <> "" && component <> "." && component <> "..")
    (String.split_on_char '/' (String.sub path 1 (String.length path - 1)))

type file = { path : string; executable : bool; requirements : requirement list }
type origin = Built

type package = {
  name : string;
  origin : origin;
  platform : string;
  requires : string list;
  files : file list;
  commands : string list;
}

type candidate = { platform : string; revision : string; packages : string list }

(* The layout: tags, and how bytes are written *)

let magic = "HPKG"
let package_kind = 1
let candidate_kind = 2
let version = 1
let origin_built = 1
let origin_fetched = 2
let beside_tag = 1
let capability_tag = 2
let max_payload = 65536

let write_u8 out n = Buffer.add_uint8 out n
let write_u32 out n = Buffer.add_int32_le out (Int32.of_int n)
let write_str out text = write_u32 out (String.length text); Buffer.add_string out text
let write_list out write items = write_u32 out (List.length items); List.iter (write out) items

let payload kind write =
  let out = Buffer.create 1024 in
  Buffer.add_string out magic;
  write_u8 out kind;
  write_u8 out version;
  write out;
  Buffer.contents out

let write_requirement out = function
  | Beside name -> write_u8 out beside_tag; write_str out name
  | Capability {name; path} -> write_u8 out capability_tag; write_str out name; write_str out path

let write_file out file =
  write_str out file.path;
  write_u8 out (Bool.to_int file.executable);
  write_list out write_requirement file.requirements

let package_bytes (package : package) =
  payload package_kind (fun out ->
      write_str out package.name;
      write_u8 out (match package.origin with Built -> origin_built);
      write_str out package.platform;
      write_list out write_str package.requires;
      write_list out write_file package.files;
      write_list out write_str package.commands)

let candidate_bytes (candidate : candidate) =
  payload candidate_kind (fun out ->
      write_str out candidate.platform;
      write_str out candidate.revision;
      write_list out write_str candidate.packages)

let package_size package = String.length (package_bytes package)
let candidate_size candidate = String.length (candidate_bytes candidate)

(* Reading *)

exception Refused of string
let refuse fmt = Printf.ksprintf (fun message -> raise (Refused message)) fmt
let require test message = if not test then raise (Refused message)

(* [field] is the field that a truncation or an invalid text is reported in. *)
type reader = { data : string; mutable pos : int; mutable field : string }

let remaining r = String.length r.data - r.pos

let take r count =
  if count > remaining r then refuse "truncated %s" r.field;
  let start = r.pos in
  r.pos <- start + count;
  start

let u8 r = Char.code r.data.[take r 1]
let u32 r = Int32.to_int (String.get_int32_le r.data (take r 4)) land 0xffffffff

let str r =
  let length = u32 r in
  let text = String.sub r.data (take r length) length in
  if not (String.is_valid_utf_8 text) then refuse "invalid UTF-8 in %s" r.field;
  text

(* Every item has a byte at least, so a count beyond the bytes that remain is refused before any
   item is read. *)
let list r read =
  let count = u32 r in
  if count > remaining r then refuse "truncated %s" r.field;
  let rec go items = function
    | 0 -> List.rev items
    | left -> let item = read r in go (item :: items) (left - 1) in
  go [] count

let in_field r field read = r.field <- field; read r

(* Checks each item against the one before it. *)
let ascending compare message =
  let previous = ref None in
  fun item ->
    (match !previous with
     | Some before when compare before item >= 0 -> raise (Refused message)
     | Some _ | None -> ());
    previous := Some item

let start data ~kind ~what =
  if String.length data > max_payload then refuse "payload exceeds %d bytes" max_payload;
  require (String.length data >= 6 && String.starts_with ~prefix:magic data)
    "not a package manager payload";
  let given = Char.code data.[4] in
  if given <> kind then refuse "kind %d is not a %s" given what;
  let given = Char.code data.[5] in
  if given <> version then refuse "unknown %s format version %d" what given;
  {data; pos = 6; field = ""}

let finish r = require (remaining r = 0) "trailing bytes"

let decode read data = match read data with
  | value -> Ok value
  | exception Refused message -> Error message

(* The package payload *)

let read_platform r =
  let platform = in_field r "platform" str in
  require (D.platform platform) "invalid platform";
  platform

let read_requirement path ascend r =
  let requirement = match u8 r with
    | tag when tag = beside_tag -> Beside (str r)
    | tag when tag = capability_tag ->
        let name = str r in
        let path = str r in
        Capability {name; path}
    | tag -> refuse "unknown requirement tag %d" tag in
  (match requirement with
   | Beside name ->
       require (D.entry_name name) "invalid beside name";
       if String.equal name (D.leaf path) then refuse "%s requires itself beside it" path
   | Capability {name; path} ->
       require (D.name name) "invalid capability name";
       require (capability_path path) "invalid capability path");
  ascend requirement;
  requirement

let read_files r =
  let ascend = ascending String.compare "files are not in canonical order" in
  let paths = ref Set.empty in
  let files = list r (fun r ->
      let path = str r in
      require (D.tree_path path) "invalid file path";
      ascend path;
      (match List.find_opt (fun directory -> Set.mem directory !paths) (Tree_layout.directories path) with
       | Some file -> refuse "%s is both a file and a directory" file
       | None -> ());
      paths := Set.add path !paths;
      let executable = match u8 r with
        | 0 -> false
        | 1 -> true
        | _ -> refuse "invalid executable flag" in
      let ascend = ascending compare_requirement
          (Printf.sprintf "requirements of %s are not in canonical order" path) in
      {path; executable; requirements = list r (read_requirement path ascend)}) in
  List.iter (fun file ->
      List.iter (function
          | Capability _ -> ()
          | Beside name ->
              let sibling = D.sibling file.path name in
              if not (Set.mem sibling !paths) then
                refuse "%s requires beside \"%s\", and %s is not a file of the package"
                  file.path name sibling) file.requirements) files;
  files

let read_commands files r =
  let executable = List.fold_left (fun known file -> Map.add file.path file.executable known)
      Map.empty files in
  let ascend = ascending String.compare "commands are not in canonical order" in
  let leaves = ref Set.empty in
  list r (fun r ->
      let path = str r in
      require (D.tree_path path) "invalid command path";
      ascend path;
      (match Map.find_opt path executable with
       | None -> refuse "command %s is not a file of the package" path
       | Some false -> refuse "command %s is not executable" path
       | Some true -> ());
      let leaf = D.leaf path in
      if not (String.starts_with ~prefix:D.command_prefix leaf) then
        refuse "command %s of a built package does not start with %s" leaf D.command_prefix;
      if not (D.built_command_name leaf) then refuse "invalid command name %s" leaf;
      if Set.mem leaf !leaves then refuse "command %s is named twice" leaf;
      leaves := Set.add leaf !leaves;
      path)

let decode_package = decode (fun data ->
    let r = start data ~kind:package_kind ~what:"package" in
    let name = in_field r "name" str in
    require (Option.is_some (D.label name)) "invalid package name";
    let origin = match in_field r "origin" u8 with
      | origin when origin = origin_built -> Built
      | origin when origin = origin_fetched -> refuse "origin fetch is not implemented"
      | origin -> refuse "unknown origin %d" origin in
    let platform = read_platform r in
    let ascend = ascending String.compare "required packages are not in canonical order" in
    let requires = in_field r "requires" (fun r -> list r (fun r ->
        let label = str r in
        require (Option.is_some (D.label label)) "invalid required package";
        ascend label;
        require (label <> name) "a package requires itself";
        label)) in
    let files = in_field r "files" read_files in
    let commands = in_field r "commands" (read_commands files) in
    finish r;
    {name; origin; platform; requires; files; commands})

(* The candidate payload *)

let decode_candidate = decode (fun data ->
    let r = start data ~kind:candidate_kind ~what:"candidate" in
    let platform = read_platform r in
    let revision = in_field r "revision" str in
    require (D.revision revision) "invalid revision";
    let ascend = ascending String.compare "packages are not in canonical order" in
    let packages = in_field r "packages" (fun r -> list r (fun r ->
        let label = str r in
        require (Option.is_some (D.label label)) "invalid package name";
        ascend label;
        label)) in
    require (packages <> []) "a candidate names at least one package";
    finish r;
    {platform; revision; packages})

(* The bytes of a value are given only when they decode: what a decoder refuses is not written,
   and the message is the decoder's. *)
let encode decode bytes = Result.map (fun _ -> bytes) (decode bytes)
let encode_package package = encode decode_package (package_bytes package)
let encode_candidate candidate = encode decode_candidate (candidate_bytes candidate)

(* References *)

let count refs ~expected =
  let given = List.length refs in
  if given = expected then Ok ()
  else Error (Printf.sprintf "%d references, expected %d" given expected)

(* The node references, the first being at the position [first]. *)
let nodes ~first refs =
  let rec go position nodes = function
    | [] -> Ok (List.rev nodes)
    | Cas_ref.Node node :: rest -> go (position + 1) (node :: nodes) rest
    | (Cas_ref.Blob _ | Cas_ref.Tree _) :: _ ->
        Error (Printf.sprintf "reference %d is not a node" position) in
  go first [] refs

let package_references (package : package) refs =
  Result.bind (count refs ~expected:(1 + List.length package.requires)) (fun () ->
      match refs with
      | Cas_ref.Tree tree :: rest -> Result.map (fun nodes -> tree, nodes) (nodes ~first:1 rest)
      | (Cas_ref.Blob _ | Cas_ref.Node _) :: _ | [] -> Error "reference 0 is not a tree")

let references_of_package (package : package) tree nodes =
  if List.length nodes <> List.length package.requires then
    invalid_arg "Package_node.references_of_package: one node for each required package";
  Cas_ref.Tree tree :: List.map (fun node -> Cas_ref.Node node) nodes

let candidate_references candidate refs =
  Result.bind (count refs ~expected:(List.length candidate.packages)) (fun () -> nodes ~first:0 refs)
