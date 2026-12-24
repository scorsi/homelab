type kind = Executable | Static_archive | Log | Specific of string * string
type artifact = { name : string; kind : kind; executable : bool; reference : Cas_ref.blob }
type target = { label : string; artifacts : artifact list }
type t = { consumer : string; targets : target list }

(* Reading of the layout *)

exception Refused of string
let refuse fmt = Printf.ksprintf (fun message -> raise (Refused message)) fmt
let require test message = if not test then raise (Refused message)

type reader = { data : string; mutable pos : int }

let remaining r = String.length r.data - r.pos

(* Moves past [count] bytes and gives where they start. *)
let take r count =
  require (count <= remaining r) "truncated";
  let start = r.pos in
  r.pos <- start + count;
  start

let bytes r count = let start = take r count in String.sub r.data start count
let u8 r = Char.code r.data.[take r 1]
let u32 r = Int32.to_int (String.get_int32_le r.data (take r 4)) land 0xffffffff

let str r =
  let text = bytes r (u32 r) in
  require (String.is_valid_utf_8 text) "invalid UTF-8";
  text

(* Every item has a byte at least: a greater count is a truncation, found before any item. *)
let list r read =
  let count = u32 r in
  require (count <= remaining r) "truncated";
  let rec go items = function
    | 0 -> List.rev items
    | left -> let item = read r in go (item :: items) (left - 1) in
  go [] count

let ascending compare message =
  let previous = ref None in
  fun item ->
    Option.iter (fun before -> require (compare before item < 0) message) !previous;
    previous := Some item

(* Names of the engine *)

let is_name text =
  let lower c = c >= 'a' && c <= 'z' in
  let length = String.length text in
  length >= 1 && length <= 64 && lower text.[0]
  && String.for_all (function '0' .. '9' | '-' -> true | c -> lower c) text

let is_label text = match String.split_on_char ':' text with
  | [project; target] -> is_name project && is_name target
  | _ -> false

let is_platform text =
  text <> ""
  && String.for_all (function
      | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | '.' -> true
      | _ -> false) text

(* A single path component, of any length. *)
let is_output_name text =
  not (List.mem text [""; "."; ".."])
  && not (String.exists (fun c -> c = '/' || c = '\000') text)

let is_capability_path text =
  String.length text > 1 && text.[0] = '/' && not (String.contains text '\000')
  && List.for_all (fun component -> not (List.mem component [""; "."; ".."]))
    (List.tl (String.split_on_char '/' text))

(* The report *)

let read_producer r = match u8 r with
  | 0 -> ()
  | 1 ->
      require (is_name (str r)) "invalid toolchain name";
      require (is_platform (str r)) "invalid platform"
  | tag -> refuse "unknown producer tag %d" tag

let read_kind r = match u8 r with
  | 1 -> Executable
  | 2 -> Static_archive
  | 3 -> Log
  | 4 ->
      let owner = str r in
      let name = str r in
      Specific (owner, name)
  | tag -> refuse "unknown kind tag %d" tag

let read_abi r = match u8 r with
  | 0 -> ()
  | 1 -> ignore (str r)
  | tag -> refuse "unknown abi tag %d" tag

type requirement = Beside of string | Capability of string * string

(* The constructors are in the canonical order: beside requirements, then capabilities. *)
let compare_requirement a b = match a, b with
  | Beside a, Beside b -> String.compare a b
  | Beside _, Capability _ -> -1
  | Capability _, Beside _ -> 1
  | Capability (a, a_path), Capability (b, b_path) ->
      (match String.compare a b with 0 -> String.compare a_path b_path | order -> order)

let read_requirement artifact ~invalid ascend r =
  let requirement = match u8 r with
    | 1 -> Beside (str r)
    | 2 ->
        let name = str r in
        let path = str r in
        Capability (name, path)
    | tag -> refuse "unknown requirement tag %d" tag in
  let valid = match requirement with
    | Beside other -> not (String.equal other artifact)
    | Capability (name, path) -> is_name name && is_capability_path path in
  require valid invalid;
  ascend requirement;
  requirement

let read_target ascend r =
  let label = str r in
  require (is_label label) "invalid label";
  ascend label;
  read_producer r;
  let ascend =
    ascending String.compare
      (Printf.sprintf "artifacts of %s are not in canonical order" label) in
  let invalid_requirements name = Printf.sprintf "invalid requirements of %s of %s" name label in
  let read = list r (fun r ->
      let name = str r in
      require (is_output_name name) "invalid output name";
      ascend name;
      let kind = read_kind r in
      ignore (str r);
      read_abi r;
      let executable = match u8 r with
        | 0 -> false
        | 1 -> true
        | _ -> refuse "invalid executable flag" in
      let reference = match Cas_ref.blob_of_wire (bytes r Cas_ref.wire_size) with
        | Some reference when Option.is_some (Int64.unsigned_to_int (Cas_ref.size reference)) ->
            reference
        | Some _ -> refuse "number too large"
        | None -> refuse "invalid reference" in
      let invalid = invalid_requirements name in
      let ascend = ascending compare_requirement invalid in
      let requirements = list r (read_requirement name ~invalid ascend) in
      {name; kind; executable; reference}, requirements) in
  let names = Hashtbl.create 16 in
  List.iter (fun (artifact, _) -> Hashtbl.replace names artifact.name ()) read;
  let exported = function Beside name -> Hashtbl.mem names name | Capability _ -> true in
  List.iter (fun (artifact, requirements) ->
      require (List.for_all exported requirements) (invalid_requirements artifact.name)) read;
  {label; artifacts = List.map fst read}

let read_report data =
  require (String.length data >= 6 && String.starts_with ~prefix:"HBLD\007" data)
    "not an artifact report";
  let version = Char.code data.[5] in
  if version <> 1 then refuse "unknown artifact report version %d" version;
  let r = {data; pos = 6} in
  let consumer = str r in
  require (is_name consumer) "invalid consumer";
  let targets =
    list r (read_target (ascending String.compare "targets are not in canonical order")) in
  require (targets <> []) "no target";
  require (remaining r = 0) "trailing bytes";
  {consumer; targets}

let decode data = match read_report data with
  | report -> Ok report
  | exception Refused message -> Error message

let find report label =
  List.find_opt (fun target -> String.equal target.label label) report.targets
