let largest = 4_611_686_018_427_387_903

let is_digit c = c >= '0' && c <= '9'

let is_decimal text =
  text <> "" && String.for_all is_digit text && (text = "0" || text.[0] <> '0')

(* [int_of_string_opt] refuses what passes [max_int], which is [largest]. *)
let number text = if is_decimal text then int_of_string_opt text else None

let cut c text =
  match String.index_opt text c with
  | None -> None
  | Some i ->
      Some (String.sub text 0 i, String.sub text (i + 1) (String.length text - i - 1))

let line bytes = cut '\n' bytes

let lines bytes =
  if bytes = "" then Some []
  else if bytes.[String.length bytes - 1] <> '\n' then None
  else Some (String.split_on_char '\n' (String.sub bytes 0 (String.length bytes - 1)))

let is_lower c = c >= 'a' && c <= 'z'

let is_name text =
  let length = String.length text in
  length >= 1 && length <= 64 && is_lower text.[0]
  && String.for_all (fun c -> is_lower c || is_digit c || c = '-') text

let is_label text =
  match cut ':' text with
  | Some (project, scenario) -> is_name project && is_name scenario
  | None -> false

let hex bytes =
  String.concat ""
    (List.init (String.length bytes) (fun i -> Printf.sprintf "%02x" (Char.code bytes.[i])))

let of_hex text =
  let value c =
    match c with
    | '0' .. '9' -> Some (Char.code c - Char.code '0')
    | 'a' .. 'f' -> Some (Char.code c - Char.code 'a' + 10)
    | _ -> None
  in
  let length = String.length text in
  if length mod 2 <> 0 || not (String.for_all (fun c -> value c <> None) text) then None
  else
    Some
      (String.init (length / 2) (fun i ->
           Char.chr
             ((Option.get (value text.[2 * i]) * 16) + Option.get (value text.[(2 * i) + 1]))))
