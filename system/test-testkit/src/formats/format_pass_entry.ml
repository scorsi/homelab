module B = Format_binary

type t = { key : string; files : (string * B.reference) list }

let file c =
  let name = B.bstr c in
  (name, B.raw_reference c)

(* Check 5, which has one message. *)
let judge files =
  let wrong = "not a pass entry" in
  let rec go previous = function
    | [] -> []
    | (name, raw) :: others ->
        if not (String.is_valid_utf_8 name) then B.refuse wrong;
        (match previous with
         | Some before when String.compare before name >= 0 -> B.refuse wrong
         | _ -> ());
        let reference = B.reference B.Blob ~large:wrong ~invalid:wrong raw in
        (name, reference) :: go (Some name) others
  in
  go None files

let decode ~digest bytes =
  let c = B.cursor bytes in
  B.header c ~kind:2 ~version:B.pass_entry_version
    ~wrong:"not a pass entry" ~unknown:"unknown pass entry version";
  let key = B.bytes c 32 in
  let files = B.list c file in
  let before = String.sub bytes 0 (B.position c) in
  let checksum = B.bytes c 32 in
  if digest before <> checksum then B.refuse "checksum mismatch";
  if B.remaining c > 0 then B.refuse "trailing bytes";
  { key = Format_text.hex key; files = judge files }

let read ~digest bytes =
  match decode ~digest bytes with
  | entry -> Ok entry
  | exception B.Refused message -> Error message

let length names =
  List.fold_left (fun total name -> total + 46 + String.length name) 74 names

let format = "test-engine-pass-index 1\n"

let entry_path ~passes ~key =
  String.concat "/" [ passes; "entries"; String.sub key 0 2; key ]

type place =
  | Format_file
  | Entries
  | Shard of string
  | Entry of string
  | Temporaries
  | Provisional of { key : string; number : int }
  | Stray

let is_hex length text =
  String.length text = length
  && String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) text

let place path =
  match String.split_on_char '/' path with
  | [ "format" ] -> Format_file
  | [ "entries" ] -> Entries
  | [ "tmp" ] -> Temporaries
  | [ "entries"; shard ] when is_hex 2 shard -> Shard shard
  | [ "entries"; shard; key ] when is_hex 64 key && shard = String.sub key 0 2 -> Entry key
  | [ "tmp"; name ] -> (
      match Format_text.cut '.' name with
      | Some (key, n) when is_hex 64 key -> (
          match Format_text.number n with
          | Some number -> Provisional { key; number }
          | None -> Stray)
      | _ -> Stray)
  | _ -> Stray

let creation ~name entry =
  let prefix = name ^ ".init." in
  if not (String.starts_with ~prefix entry) then None
  else
    let n = String.length prefix in
    Format_text.number (String.sub entry n (String.length entry - n))
