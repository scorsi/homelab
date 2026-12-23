(* Names *)

let lower = function 'a' .. 'z' -> true | _ -> false

let name text =
  let length = String.length text in
  length >= 1 && length <= 64 && lower text.[0] &&
  String.for_all (function '0' .. '9' | '-' -> true | c -> lower c) text

let label text =
  match String.index_opt text ':' with
  | None -> None
  | Some colon ->
      let owner = String.sub text 0 colon in
      let named = String.sub text (colon + 1) (String.length text - colon - 1) in
      if name owner && name named then Some (owner, named) else None

let entry_name text =
  let length = String.length text in
  length >= 1 && length <= 255 && text <> "." && text <> ".." &&
  not (String.contains text '\000') && not (String.contains text '/') &&
  String.is_valid_utf_8 text

let tree_path text =
  String.length text <= 4095 && List.for_all entry_name (String.split_on_char '/' text)

(* The path up to its last slash, included, and what follows. *)
let split path =
  let first = match String.rindex_opt path '/' with Some slash -> slash + 1 | None -> 0 in
  String.sub path 0 first, String.sub path first (String.length path - first)

let leaf path = snd (split path)
let sibling path name = fst (split path) ^ name

let platform_token text =
  text <> "" &&
  String.for_all (function
      | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | '.' -> true
      | _ -> false) text

let platform text = platform_token text && String.length text <= 64

let revision text =
  let length = String.length text in
  length >= 1 && length <= 255 && String.for_all (function '!' .. '~' -> true | _ -> false) text

let command_prefix = "hlab-"
let built_command_name text =
  name text && String.starts_with ~prefix:command_prefix text &&
  String.length text > String.length command_prefix

let layers = ["foundation"; "system"; "infrastructure"; "applications"]
let layer_rank layer = List.find_index (String.equal layer) layers

(* Declarations *)

type visibility = Product | Public
type outputs = All | Named of string list
type placement = { target : string; outputs : outputs; directory : string }

type t = {
  name : string;
  build : placement list;
  commands : string list;
  requires : string list;
}

type written = {
  written_target : string;
  written_outputs : string list option;
  written_directory : string;
}

type unread_placement = {
  read_directory : unit -> string;
  read_outputs : unit -> string list option;
  read_target : unit -> string;
}

type unread = {
  placements : unread_placement Seq.t;
  command_names : string Seq.t;
  requirements : (string * bool) Seq.t;
}

exception Refused of string
let refuse fmt = Printf.ksprintf (fun message -> raise (Refused message)) fmt

let compare_outputs a b =
  match a, b with
  | All, All -> 0
  | All, Named _ -> -1
  | Named _, All -> 1
  | Named a, Named b -> List.compare String.compare a b

let compare_placement a b =
  match String.compare a.target b.target with
  | 0 ->
      (match String.compare a.directory b.directory with
       | 0 -> compare_outputs a.outputs b.outputs
       | order -> order)
  | order -> order

(* The items sorted; [repeated] is called when two are equal. *)
let distinct compare ~repeated items =
  let sorted = List.sort compare items in
  let rec check = function
    | a :: (b :: _ as rest) -> if compare a b = 0 then repeated () else check rest
    | [_] | [] -> () in
  check sorted;
  sorted

let placement ~project ~name:package number unread =
  let refuse key what =
    refuse "%s: field :build: placement %d: :%s: %s" package number key what in
  let valid key test = if not test then refuse key "invalid value" in
  let directory = unread.read_directory () in
  valid "directory" (directory = "." || tree_path directory);
  let outputs = match unread.read_outputs () with
    | None -> All
    | Some names ->
        valid "outputs" (names <> [] && List.for_all entry_name names);
        Named (distinct String.compare names
                 ~repeated:(fun () -> refuse "outputs" "duplicate item")) in
  let target = unread.read_target () in
  let target =
    if name target then project ^ ":" ^ target
    else match label target with
      | None -> refuse "target" "invalid value"
      | Some (owner, _) when owner = project ->
          refuse "target" "a target of this project is named without its project"
      | Some _ -> target in
  {target; outputs; directory}

let check ~project ~name:package unread =
  if not (name project) then invalid_arg "Package_declaration.check: invalid project name";
  let in_field key what = refuse "%s: field :%s: %s" package key what in
  let repeated key () = in_field key "duplicate item" in
  let command text =
    if not (String.starts_with ~prefix:command_prefix text) then
      refuse "%s: field :commands: command %s of a built package does not start with %s"
        package text command_prefix;
    if not (built_command_name text) then in_field "commands" "invalid value";
    text in
  let requirement (text, by_value) =
    match label text with
    | None -> in_field "requires" "invalid value"
    | Some (owner, _) when owner = project && not by_value ->
        in_field "requires" "a package of this file is referenced by value"
    | Some _ -> text in
  try
    if not (name package) then refuse "package: invalid package name %s" package;
    (* The items are read one at a time, each checked before the next is read. *)
    let build =
      List.of_seq (Seq.mapi (fun i unread -> placement ~project ~name:package (i + 1) unread)
                     unread.placements)
      |> distinct compare_placement
        ~repeated:(fun () -> refuse "%s: field :build: duplicate placement" package) in
    let commands =
      List.of_seq (Seq.map command unread.command_names)
      |> distinct String.compare ~repeated:(repeated "commands") in
    let requires =
      List.of_seq (Seq.map requirement unread.requirements)
      |> distinct String.compare ~repeated:(repeated "requires") in
    Ok {name = package; build; commands; requires}
  with Refused message -> Error message

let make ~project ~name ~build ~commands ~requires =
  let placement written =
    {read_directory = (fun () -> written.written_directory);
     read_outputs = (fun () -> written.written_outputs);
     read_target = (fun () -> written.written_target)} in
  check ~project ~name
    {placements = Seq.map placement (List.to_seq build);
     command_names = List.to_seq commands;
     requirements = List.to_seq requires}

let equal (a : t) (b : t) =
  String.equal a.name b.name &&
  List.equal (fun a b -> compare_placement a b = 0) a.build b.build &&
  List.equal String.equal a.commands b.commands &&
  List.equal String.equal a.requires b.requires

(* The declarations of a package file *)

type project = {
  project : string;
  product : string;
  layer : string;
  packages : t list;
  exports : (string * visibility) list;
}

let project ~project ~product ~layer ~exports packages =
  try
    let twice what () = refuse "project %s: %s" project what in
    let packages =
      distinct (fun (a : t) (b : t) -> String.compare a.name b.name) packages
        ~repeated:(twice "two packages of one name") in
    let exports =
      distinct (fun (a, _) (b, _) -> String.compare a b) exports
        ~repeated:(twice "a package is exported twice") in
    List.iter (fun (name, _) ->
        if not (List.exists (fun (package : t) -> String.equal package.name name) packages) then
          refuse "project %s: the export %s names no package" project name) exports;
    Ok {project; product; layer; packages; exports}
  with Refused message -> Error message

let equal_project a b =
  String.equal a.project b.project &&
  String.equal a.product b.product &&
  List.equal equal a.packages b.packages &&
  List.equal (fun (a, (va : visibility)) (b, vb) -> String.equal a b && va = vb) a.exports b.exports

let find project name =
  List.find_opt (fun (package : t) -> String.equal package.name name) project.packages

let export project name = List.assoc_opt name project.exports
