let space = function
  | 9 | 10 | 11 | 12 | 13 | 32 | 133 | 160 | 5760 | 8232 | 8233 | 8239 | 8287 | 12288 -> true
  | c -> c >= 8192 && c <= 8202

let whitespace source i =
  let c = Char.code source.[i] in
  if c < 128 then (if space c then 1 else 0)
  else if c land 192 = 128 then 0
  else
    let d = String.get_utf_8_uchar source i in
    if space (Uchar.to_int (Uchar.utf_decode_uchar d)) then Uchar.utf_decode_length d else 0

let components = String.split_on_char '/'
let component x = x <> "" && x <> "." && x <> ".." && not (String.contains x '\000')
let relative x = String.is_valid_utf_8 x && List.for_all component (components x)
let leaf x = String.is_valid_utf_8 x && component x && not (String.contains x '/')

let name s =
  let lower = function 'a' .. 'z' -> true | _ -> false in
  String.length s <= 64 && s <> "" && lower s.[0] &&
  String.for_all (function '0' .. '9' | '-' -> true | c -> lower c) s

let pattern s =
  relative s && not (String.exists (function '?' | '[' | '{' -> true | _ -> false) s) &&
  List.for_all (fun c ->
      c = "**" ||
      let rec valid i =
        i + 1 >= String.length c || ((c.[i] <> '*' || c.[i+1] <> '*') && valid (i+1))
      in valid 0) (components s)
