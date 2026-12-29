type kind = Blob | Tree | Node

type reference = { kind : kind; size : int; digest : string }

let kind_tag = function Blob -> 1 | Tree -> 2 | Node -> 3
let kind_word = function Blob -> "blob" | Tree -> "tree" | Node -> "node"

let reference_text r =
  Printf.sprintf "%s,%d,b3:%s" (kind_word r.kind) r.size (Format_text.hex r.digest)

type raw_reference = { kind_tag : int; wide_size : int64; algorithm : int; raw_digest : string }

exception Refused of string

let refuse message = raise (Refused message)

type cursor = { data : string; mutable at : int }

let cursor data = { data; at = 0 }
let position c = c.at
let remaining c = String.length c.data - c.at

let bytes c n =
  if n > remaining c then refuse "truncated";
  let value = String.sub c.data c.at n in
  c.at <- c.at + n;
  value

let u8 c = Char.code (bytes c 1).[0]
let u32 c = Int32.to_int (String.get_int32_le (bytes c 4) 0) land 0xffff_ffff
let u64 c = String.get_int64_le (bytes c 8) 0
let bstr c = bytes c (u32 c)

(* One field: its 42 bytes are there, or it is truncated. *)
let raw_reference c =
  let field = bytes c 42 in
  {
    kind_tag = Char.code field.[0];
    wide_size = String.get_int64_le field 1;
    algorithm = Char.code field.[9];
    raw_digest = String.sub field 10 32;
  }

let count c =
  let n = u32 c in
  if n > remaining c then refuse "truncated";
  n

let list c item =
  let rec go n found = if n = 0 then List.rev found else go (n - 1) (item c :: found) in
  go (count c) []

let run_version = 2
let pass_entry_version = 1

let header c ~kind ~version ~wrong ~unknown =
  if bytes c 4 <> "HTST" then refuse wrong;
  if u8 c <> kind then refuse wrong;
  let actual = u8 c in
  if actual <> version then refuse (Printf.sprintf "%s %d" unknown actual)

let number wide =
  if wide < 0L || wide > Int64.of_int Format_text.largest then None
  else Some (Int64.to_int wide)

let reference kind ~large ~invalid raw =
  let size = match number raw.wide_size with Some n -> n | None -> refuse large in
  if raw.kind_tag <> kind_tag kind || raw.algorithm <> 1 then refuse invalid;
  { kind; size; digest = raw.raw_digest }

let add_u8 b n = Buffer.add_uint8 b n
let add_u64 b n = Buffer.add_int64_le b (Int64.of_int n)

let add_u32 b n = Buffer.add_int32_le b (Int32.of_int n)

let add_bstr b s =
  add_u32 b (String.length s);
  Buffer.add_string b s

let add_list b add items =
  add_u32 b (List.length items);
  List.iter (add b) items

let add_header b ~kind ~version =
  Buffer.add_string b "HTST";
  add_u8 b kind;
  add_u8 b version

let add_reference b (r : reference) =
  add_u8 b (kind_tag r.kind);
  add_u64 b r.size;
  add_u8 b 1;
  Buffer.add_string b r.digest
