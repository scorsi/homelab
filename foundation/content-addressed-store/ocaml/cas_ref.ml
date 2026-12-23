type blob = string
type tree = string
type node = string
type t = Blob of blob | Tree of tree | Node of node

let wire_size = 42
let blob_tag = '\001'
let tree_tag = '\002'
let node_tag = '\003'
let blake3_tag = '\001'

(* Private copies of three helpers of the text form: the binding depends on no module of its
   consumers. *)
let hex bytes =
  let digits = "0123456789abcdef" in
  String.init (String.length bytes * 2) (fun i ->
      let n = Char.code bytes.[i lsr 1] in digits.[if i mod 2 = 0 then n lsr 4 else n land 15])

(* Raises [Exit] unless the text is lowercase hexadecimal of even length. *)
let unhex text =
  let digit = function
    | '0' .. '9' as c -> Char.code c - 48
    | 'a' .. 'f' as c -> Char.code c - 87
    | _ -> raise Exit
  in
  if String.length text mod 2 <> 0 then raise Exit;
  String.init (String.length text lsr 1) (fun i ->
      Char.chr ((digit text.[2*i] lsl 4) lor digit text.[2*i+1]))

let decimal s = s <> "" && String.for_all (function '0' .. '9' -> true | _ -> false) s

let blob_of_wire bytes =
  if String.length bytes = wire_size && bytes.[0] = blob_tag && bytes.[9] = blake3_tag then
    Some bytes
  else None

let wire blob = blob
let size blob = String.get_int64_le blob 1

let text blob =
  Printf.sprintf "blob,%Lu,b3:%s" (size blob) (hex (String.sub blob 10 32))

let assemble tag size digest =
  let b = Buffer.create wire_size in
  Buffer.add_char b tag;
  Buffer.add_int64_le b size;
  Buffer.add_char b blake3_tag;
  Buffer.add_string b digest;
  Buffer.contents b

(* The wire form of [KIND,SIZE,b3:HEX], for the kinds that [tag_of] names. *)
let wire_of_text tag_of s =
  match String.split_on_char ',' s with
  | [kind; size; digest] when decimal size &&
      String.length digest = 67 && String.starts_with ~prefix:"b3:" digest ->
      (match tag_of kind, Int64.of_string_opt ("0u" ^ size) with
       | Some tag, Some size ->
           (match unhex (String.sub digest 3 64) with
            | exception Exit -> None
            | digest -> Some (assemble tag size digest))
       | _ -> None)
  | _ -> None

let of_text s = wire_of_text (function "blob" -> Some blob_tag | _ -> None) s

let of_blake3 ~size digest =
  if String.length digest <> 32 then None else Some (assemble blob_tag size digest)

let equal = String.equal
let compare = String.compare

let any_of_wire bytes =
  if String.length bytes <> wire_size || bytes.[9] <> blake3_tag then None
  else if bytes.[0] = blob_tag then Some (Blob bytes)
  else if bytes.[0] = tree_tag then Some (Tree bytes)
  else if bytes.[0] = node_tag then Some (Node bytes)
  else None

let any_wire = function Blob bytes | Tree bytes | Node bytes -> bytes

let any_of_text s =
  let tag_of = function
    | "blob" -> Some blob_tag
    | "tree" -> Some tree_tag
    | "node" -> Some node_tag
    | _ -> None
  in
  Option.bind (wire_of_text tag_of s) any_of_wire

let any_text reference =
  let kind = match reference with Blob _ -> "blob" | Tree _ -> "tree" | Node _ -> "node" in
  let bytes = any_wire reference in
  Printf.sprintf "%s,%Lu,b3:%s" kind (String.get_int64_le bytes 1) (hex (String.sub bytes 10 32))

let any_equal a b = String.equal (any_wire a) (any_wire b)
let any_compare a b = String.compare (any_wire a) (any_wire b)
