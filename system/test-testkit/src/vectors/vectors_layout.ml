(* The fields of the layouts of test-engine/docs/reuse.md, "Conventions", and the splicing that
   makes a refused vector from a well-formed one. *)

type row = string * string list  (* the name of a vector, then its other fields *)

let add add_value value =
  let buffer = Buffer.create 8 in
  add_value buffer value;
  Buffer.contents buffer

let u8 = add Buffer.add_uint8
let u32 n = add Buffer.add_int32_le (Int32.of_int n)
let u64 = add Buffer.add_int64_le

let bstr bytes = u32 (String.length bytes) ^ bytes
let list items = u32 (List.length items) ^ String.concat "" items

(* The largest number of the product (test-engine/docs/formats.md, "Conventions") and one more,
   which an OCaml int does not hold. *)
let largest = 4611686018427387903L
let too_large = Int64.succ largest

(* kind:u8 | size:u64 | algorithm:u8 | digest:32 bytes
   (content-addressed-store/docs/canonical.md). *)
let reference ~kind ~size ~algorithm digest = u8 kind ^ u64 size ^ u8 algorithm ^ digest
let blob = 1
let tree = 2
let node = 3
let blake3 = 1

let repeated byte = String.make 32 (Char.chr byte)

(* What makes a refused vector from a well-formed one, as the tables write it. *)
type change =
  | Take of int  (* the first bytes alone *)
  | Cut of int  (* without the last bytes *)
  | Overwrite of int * string  (* the bytes at an offset replaced, the length kept *)
  | Append of string

let change edit bytes =
  let length = String.length bytes in
  match edit with
  | Take count -> String.sub bytes 0 count
  | Cut count -> String.sub bytes 0 (length - count)
  | Overwrite (at, by) ->
      let after = at + String.length by in
      String.sub bytes 0 at ^ by ^ String.sub bytes after (length - after)
  | Append more -> bytes ^ more

(* Lowercase hexadecimal, "-" for none (test-engine/docs/formats.md, "Known-answer vectors"). *)
let hex bytes =
  if bytes = "" then "-"
  else begin
    let digits = "0123456789abcdef" in
    String.init (2 * String.length bytes) (fun i ->
      let byte = Char.code bytes.[i / 2] in
      digits.[if i mod 2 = 0 then byte lsr 4 else byte land 15])
  end

(* A vector of bytes that a decoder refuses with this message. *)
let refused (name, bytes, message) : row = (name, [hex bytes; message])
