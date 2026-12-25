(* The verb [node]: what a node of the package manager holds, one line for each thing. *)

open Layout

exception Refused of string

let refuse reason = raise (Refused reason)

(* Bytes that are read in order. *)
type cursor = { bytes : string; mutable at : int }

let remaining cursor = String.length cursor.bytes - cursor.at

let take cursor length =
  if length > remaining cursor then refuse "truncated node";
  let value = String.sub cursor.bytes cursor.at length in
  cursor.at <- cursor.at + length;
  value

let read_u8 cursor = Char.code (take cursor 1).[0]
let read_u32 cursor = Int32.to_int (String.get_int32_le (take cursor 4) 0) land 0xffffffff
let read_str cursor = take cursor (read_u32 cursor)

let read_count cursor =
  let count = read_u32 cursor in
  if count > remaining cursor then refuse "invalid list count";
  count

(* In the order of the bytes, which List.init does not promise. *)
let read_list cursor read_item =
  let rec items count =
    if count = 0 then []
    else
      let item = read_item cursor in
      item :: items (count - 1)
  in
  items (read_count cursor)

let finished cursor = if remaining cursor > 0 then refuse "trailing bytes"

(* The six bytes that start an envelope or a payload; fewer are none. *)
let read_header cursor missing = if remaining cursor < 6 then refuse missing else take cursor 6

let read_reference bytes kind =
  if Char.code bytes.[0] <> kind_tag kind || Char.code bytes.[9] <> blake3 then
    refuse "invalid reference";
  reference_text
    { kind; size = String.get_int64_le bytes 1; digest = hex (String.sub bytes 10 32) }

let read_requirement cursor =
  match read_u8 cursor with
  | 1 -> [ "beside"; read_str cursor ]
  | 2 ->
      let name = read_str cursor in
      [ "capability"; name; read_str cursor ]
  | _ -> refuse "unknown requirement tag"

let read_artifact cursor =
  let path = read_str cursor in
  let requirements = read_list cursor read_requirement in
  if requirements = [] then refuse "an artifact without requirement";
  [ "artifact"; path ] :: requirements

(* The lines of a payload, then those that its references complete: the first field and the
   label of each line, with the kind that its reference must have. *)
let read_payload payload =
  let cursor = { bytes = payload; at = 0 } in
  let header = read_header cursor "not a package manager payload" in
  if not (String.starts_with ~prefix:"HPKG" header) then refuse "not a package manager payload";
  let kind = Char.code header.[4] in
  if kind <> 1 && kind <> 2 then refuse "unknown HPKG kind";
  if Char.code header.[5] <> 1 then refuse "unknown HPKG version";
  let named field label = ([ field; label ], Node) in
  let read =
    if kind = 2 then begin
      let platform = read_str cursor in
      let revision = read_str cursor in
      let packages = read_list cursor read_str in
      ([ [ "candidate"; platform; revision ] ], List.map (named "named") packages)
    end
    else begin
      let name = read_str cursor in
      if read_u8 cursor <> 1 then refuse "not a built package";
      let platform = read_str cursor in
      let requires = read_list cursor read_str in
      let commands = read_list cursor read_str in
      let artifacts = read_list cursor read_artifact in
      ( ([ "package"; name; "built"; platform ]
         :: List.map (fun path -> [ "command"; path ]) commands)
        @ List.concat artifacts,
        ([ "tree" ], Tree) :: List.map (named "requires") requires )
    end
  in
  finished cursor;
  read

let read_node bytes =
  let cursor = { bytes; at = 0 } in
  let foreign = "not a canonical store node" in
  if read_header cursor foreign <> envelope Node then refuse foreign;
  let references = read_list cursor (fun cursor -> take cursor 42) in
  let payload = read_str cursor in
  finished cursor;
  let lines, referencing = read_payload payload in
  if List.length references <> List.length referencing then refuse "reference count mismatch";
  lines
  @ List.map2
      (fun (fields, kind) reference -> fields @ [ read_reference reference kind ])
      referencing references

(* Nothing is printed of a node that is refused. *)
let print tool store node =
  let bytes = Store_tool.read tool store node in
  match read_node bytes with
  | lines -> List.iter (fun fields -> print_endline (String.concat "\t" fields)) lines
  | exception Refused reason -> Store_tool.failed "%s: %s" reason (reference_text node)
