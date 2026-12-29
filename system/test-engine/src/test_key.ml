type input =
  | File of { path : string; executable : bool; reference : Cas_ref.blob }
  | Root of { path : string; packages : Cas_ref.node list }
  | Given of { path : string; reference : Cas_ref.blob }

type run = {
  program : string;
  arguments : string list;
  environment : (string * string) list;
  deadline_ms : int;
  memory_bytes : int;
  states_class : bool;
  result_files : string list;
  inputs : input list;
}

(* The key as it is written: 64 lowercase hexadecimal digits. *)
type t = string

let hex key = key
let equal = String.equal

let of_hex text =
  let digit = function '0' .. '9' | 'a' .. 'f' -> true | _ -> false in
  if String.length text = 2 * Blake3_digest.wire_size && String.for_all digit text then Some text
  else None

(* The layout *)

let magic = "HTST"
let run_kind = 1
let run_version = 2
let file_tag = 1
let root_tag = 2
let given_tag = 3
let prefix = "homelab-test-run-key\000"

let path_of = function File {path; _} | Root {path; _} | Given {path; _} -> path

(* Whether the size in the 42 bytes of a reference is a number of the product. *)
let has_size wire = Option.is_some (Int64.unsigned_to_int (String.get_int64_le wire 1))

let wire_of_node node = Cas_ref.any_wire (Cas_ref.Node node)

let has_sizes = function
  | File {reference; _} | Given {reference; _} -> has_size (Cas_ref.wire reference)
  | Root {packages; _} -> List.for_all (fun node -> has_size (wire_of_node node)) packages

(* What the decoder looks at once every input is read, and the encoder before it writes. *)

let is_program program = function
  | File {path; executable; _} -> executable && String.equal path program
  | Root _ | Given _ -> false

let under_a_root inputs =
  let roots = Hashtbl.create 8 in
  List.iter (function Root {path; _} -> Hashtbl.replace roots path () | File _ | Given _ -> ())
    inputs;
  let rec below path from =
    match String.index_from_opt path from '/' with
    | None -> false
    | Some slash -> Hashtbl.mem roots (String.sub path 0 slash) || below path (slash + 1) in
  List.exists (fun input -> below (path_of input) 0) inputs

(* Writing *)

let write_flag out flag = Buffer.add_uint8 out (Bool.to_int flag)
let write_u32 out n = Buffer.add_int32_le out (Int32.of_int n)
let write_u64 out n = Buffer.add_int64_le out (Int64.of_int n)
let write_bstr out text = write_u32 out (String.length text); Buffer.add_string out text
let write_list out write items = write_u32 out (List.length items); List.iter (write out) items

let write_variable out (name, value) = write_bstr out name; write_bstr out value

let write_input out = function
  | File {path; executable; reference} ->
      Buffer.add_uint8 out file_tag;
      write_bstr out path;
      write_flag out executable;
      Buffer.add_string out (Cas_ref.wire reference)
  | Root {path; packages} ->
      Buffer.add_uint8 out root_tag;
      write_bstr out path;
      write_list out
        (fun out node -> Buffer.add_string out (wire_of_node node)) packages
  | Given {path; reference} ->
      Buffer.add_uint8 out given_tag;
      write_bstr out path;
      Buffer.add_string out (Cas_ref.wire reference)

let encode run =
  let refuse what = invalid_arg ("Test_key.encode: " ^ what) in
  let sorted name what items =
    let items = List.sort (fun a b -> String.compare (name a) (name b)) items in
    let rec check = function
      | a :: (b :: _ as rest) ->
          if String.equal (name a) (name b) then refuse ("two " ^ what) else check rest
      | [_] | [] -> () in
    check items;
    items in
  if run.deadline_ms < 0 || run.memory_bytes < 0 then refuse "negative number";
  if not (List.for_all has_sizes run.inputs) then refuse "number too large";
  if not (List.for_all String.is_valid_utf_8 run.result_files) then
    refuse "invalid UTF-8 in the name of a result file";
  let result_files = sorted Fun.id "result files of one name" run.result_files in
  let inputs = sorted path_of "inputs of one path" run.inputs in
  if not (List.exists (is_program run.program) inputs) then
    refuse "program is not an executable input";
  if under_a_root inputs then refuse "an input lies under a root";
  let out = Buffer.create 4096 in
  Buffer.add_string out magic;
  Buffer.add_uint8 out run_kind;
  Buffer.add_uint8 out run_version;
  write_bstr out run.program;
  write_list out write_bstr run.arguments;
  write_list out write_variable run.environment;
  write_u64 out run.deadline_ms;
  write_u64 out run.memory_bytes;
  write_flag out run.states_class;
  write_list out write_bstr result_files;
  write_list out write_input inputs;
  Buffer.contents out

(* Reading *)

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
let bstr r = bytes r (u32 r)

(* The interface gives an [int], which has 62 bits for a number that is not negative. *)
let u64 r =
  let number = String.get_int64_le r.data (take r 8) in
  match Int64.unsigned_to_int number with
  | Some number -> number
  | None -> refuse "number too large"

let flag r = match u8 r with 0 -> false | 1 -> true | _ -> refuse "invalid flag"

(* Every item has a byte at least: a greater count is a truncation, found before any item. *)
let list r read =
  let count = u32 r in
  require (count <= remaining r) "truncated";
  let rec go items = function
    | 0 -> List.rev items
    | left -> let item = read r in go (item :: items) (left - 1) in
  go [] count

let ascending message =
  let previous = ref None in
  fun name ->
    Option.iter (fun before -> require (String.compare before name < 0) message) !previous;
    previous := Some name

(* A reference is one field: it is judged once its bytes are read, its size first. *)
let read_reference r =
  let wire = bytes r Cas_ref.wire_size in
  require (has_size wire) "number too large";
  Cas_ref.any_of_wire wire

let read_blob r =
  match read_reference r with
  | Some (Cas_ref.Blob reference) -> reference
  | Some (Cas_ref.Tree _ | Cas_ref.Node _) | None -> refuse "invalid reference"

let read_result_file ascend r =
  let name = bstr r in
  require (String.is_valid_utf_8 name) "invalid UTF-8";
  ascend name;
  name

let read_input ascend r =
  let read_path r = let path = bstr r in ascend path; path in
  match u8 r with
  | tag when tag = file_tag ->
      let path = read_path r in
      let executable = flag r in
      let reference = read_blob r in
      File {path; executable; reference}
  | tag when tag = root_tag ->
      let path = read_path r in
      let packages = list r (fun r ->
          match read_reference r with
          | Some (Cas_ref.Node node) -> node
          | Some (Cas_ref.Blob _ | Cas_ref.Tree _) | None -> refuse "invalid reference") in
      Root {path; packages}
  | tag when tag = given_tag ->
      let path = read_path r in
      let reference = read_blob r in
      Given {path; reference}
  | tag -> refuse "unknown input tag %d" tag

let read_run r =
  require (String.equal (bytes r (String.length magic)) magic) "not a run";
  require (u8 r = run_kind) "not a run";
  let version = u8 r in
  if version <> run_version then refuse "unknown run version %d" version;
  let program = bstr r in
  let arguments = list r bstr in
  let environment = list r (fun r -> let name = bstr r in let value = bstr r in name, value) in
  let deadline_ms = u64 r in
  let memory_bytes = u64 r in
  let states_class = flag r in
  let result_files = list r (read_result_file (ascending "result files are not in order")) in
  let inputs = list r (read_input (ascending "inputs are not in order")) in
  require (List.exists (is_program program) inputs) "program is not an executable input";
  require (not (under_a_root inputs)) "an input lies under a root";
  require (remaining r = 0) "trailing bytes";
  {program; arguments; environment; deadline_ms; memory_bytes; states_class; result_files; inputs}

let decode data = match read_run {data; pos = 0} with
  | run -> Ok run
  | exception Refused message -> Error message

(* The key *)

let key run =
  let digest = Blake3_digest.wire (Store.blake3 (prefix ^ run)) in
  let digit n = "0123456789abcdef".[n] in
  String.init (2 * String.length digest) (fun i ->
      let byte = Char.code digest.[i / 2] in
      digit (if i mod 2 = 0 then byte lsr 4 else byte land 15))
