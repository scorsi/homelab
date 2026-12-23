exception Refused of string
let refuse fmt = Printf.ksprintf (fun message -> raise (Refused message)) fmt
let require test message = if not test then raise (Refused message)

type t = {
  data : string;
  mutable pos : int;
  mutable truncated : string;
  mutable invalid_text : string;
}

let start data ~pos ~truncated ~invalid_text = {data; pos; truncated; invalid_text}

let messages r ~truncated ~invalid_text =
  r.truncated <- truncated;
  r.invalid_text <- invalid_text

let remaining r = String.length r.data - r.pos

(* Moves past [count] bytes and gives where they start. *)
let take r count =
  require (count <= remaining r) r.truncated;
  let start = r.pos in
  r.pos <- start + count;
  start

let u8 r = Char.code r.data.[take r 1]
let u32 r = Int32.to_int (String.get_int32_le r.data (take r 4)) land 0xffffffff
let bytes r count = let start = take r count in String.sub r.data start count

let str r =
  let text = bytes r (u32 r) in
  require (String.is_valid_utf_8 text) r.invalid_text;
  text

let list r read =
  let count = u32 r in
  require (count <= remaining r) r.truncated;
  let rec go items = function
    | 0 -> List.rev items
    | left -> let item = read r in go (item :: items) (left - 1) in
  go [] count

let finish r = require (remaining r = 0) "trailing bytes"

let ascending compare message =
  let previous = ref None in
  fun item ->
    (match !previous with
     | Some before -> require (compare before item < 0) message
     | None -> ());
    previous := Some item

let decode read data = match read data with
  | value -> Ok value
  | exception Refused message -> Error message
