type blob = string

let wire_size = 42
let blob_tag = '\001'
let blake3_tag = '\001'

let blob_of_wire bytes =
  if String.length bytes = wire_size && bytes.[0] = blob_tag && bytes.[9] = blake3_tag then
    Some bytes
  else None

let wire blob = blob
let size blob = String.get_int64_le blob 1

let text blob =
  Printf.sprintf "blob,%Lu,b3:%s" (size blob) (Common.hex (String.sub blob 10 32))

let of_text s =
  match String.split_on_char ',' s with
  | ["blob"; size; digest] when Common.decimal size &&
      String.length digest = 67 && String.starts_with ~prefix:"b3:" digest ->
      (match Int64.of_string_opt ("0u" ^ size) with
       | None -> None
       | Some size ->
           match Common.unhex (String.sub digest 3 64) with
           | exception Exit -> None
           | digest ->
               let b = Buffer.create wire_size in
               Buffer.add_char b blob_tag;
               Buffer.add_int64_le b size;
               Buffer.add_char b blake3_tag;
               Buffer.add_string b digest;
               Some (Buffer.contents b))
  | _ -> None

let of_blake3 ~size digest =
  if String.length digest <> 32 then None
  else begin
    let b = Buffer.create wire_size in
    Buffer.add_char b blob_tag;
    Buffer.add_int64_le b size;
    Buffer.add_char b blake3_tag;
    Buffer.add_string b digest;
    Some (Buffer.contents b)
  end

let equal = String.equal
let compare = String.compare
