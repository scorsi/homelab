(* The common layout of the engine's files, and the fields of a declaration. *)

exception Refused of string

type reader = { bytes : string; mutable position : int }

let refuse reason = raise (Refused reason)
let position reader = reader.position
let remaining reader = String.length reader.bytes - reader.position

let take reader length =
  if length > remaining reader then refuse "truncated";
  let bytes = String.sub reader.bytes reader.position length in
  reader.position <- reader.position + length;
  bytes

let u8 reader = Char.code (take reader 1).[0]
let u32 reader = Int32.to_int (String.get_int32_le (take reader 4) 0) land 0xffffffff

let text reader =
  let length = u32 reader in
  let value = take reader length in
  if not (String.is_valid_utf_8 value) then refuse "invalid UTF-8";
  value

let header reader expected reason =
  let length = String.length expected in
  if remaining reader < length || take reader length <> expected then refuse reason

let subreader reader =
  let length = u32 reader in
  { bytes = take reader length; position = 0 }

let finish reader reason =
  if remaining reader <> 0 then refuse reason

let executable reader =
  match u8 reader with
  | (0 | 1) as flag -> flag
  | _ -> refuse "unknown executable flag"

let blob reader =
  if u8 reader <> 1 then refuse "invalid reference";
  let size = String.get_int64_le (take reader 8) 0 in
  if u8 reader <> 1 then refuse "invalid reference";
  let digest = take reader 32 in
  Printf.sprintf "blob,%Lu,b3:%s" size (Action.hex digest)

let quoted = Action.quoted

let lines read path =
  let bytes = Files.read path in
  let reader = { bytes; position = 0 } in
  let output = Buffer.create 4096 in
  try
    read reader output;
    finish reader "trailing bytes";
    print_string (Buffer.contents output)
  with Refused reason -> raise (Files.Failed (path, reason))

let count reader output label =
  let count = u32 reader in
  Printf.bprintf output "%s %d\n" label count;
  count

let increasing reason =
  let previous = ref None in
  fun key ->
    (match !previous with
     | Some before when compare before key >= 0 -> refuse reason
     | _ -> ());
    previous := Some key

let scalar tag ~in_list =
  match tag with
  | 1 -> "string"
  | 2 -> "atom"
  | 3 -> if in_list then "glob" else refuse "glob outside a list"
  | _ -> refuse "unknown scalar tag"

let fields reader output =
  let ordered = increasing "fields out of order" in
  for _ = 1 to count reader output "fields" do
    let name = text reader in
    ordered name;
    match u8 reader with
    | 4 ->
        let items = u32 reader in
        Printf.bprintf output "field %s list %d\n" (quoted name) items;
        for _ = 1 to items do
          let kind = scalar (u8 reader) ~in_list:true in
          Printf.bprintf output "item %s %s\n" kind (quoted (text reader))
        done
    | tag ->
        let kind = scalar tag ~in_list:false in
        Printf.bprintf output "field %s %s %s\n" (quoted name) kind (quoted (text reader))
  done

let rule_and_fields reader output rule =
  Printf.bprintf output "rule %s\n" (quoted rule);
  fields reader output
