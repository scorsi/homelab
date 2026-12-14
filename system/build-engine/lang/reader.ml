open Budget

type datum =
  | Symbol of string | Keyword of string | String of string
  | Number of Number.t | Boolean of bool | Nil | Pair of datum * datum

type t = { source : string; mutable position : int; budget : Budget.t }

let start budget source =
  if not (String.is_valid_utf_8 source) then syntax "the build file is not UTF-8";
  let header = "(build-language 1)" in
  let length = Option.value ~default:(String.length source) (String.index_opt source '\n') in
  if length <> String.length header || not (String.starts_with ~prefix:header source) then
    syntax "first line must be (build-language 1)";
  {source; position = min (length + 1) (String.length source); budget}

let eof r = r.position = String.length r.source
let at r = r.source.[r.position]
let take r =
  tick r.budget;
  if eof r then syntax "unexpected end of the build file";
  let c = at r in
  r.position <- r.position + 1;
  c
let starts r s =
  let n = String.length s in
  r.position + n <= String.length r.source &&
  let rec loop i = i = n || (r.source.[r.position + i] = s.[i] && loop (i + 1)) in
  loop 0
let skip_prefix r = r.position <- r.position + 2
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

let delimiter c =
  match c with '(' | ')' | '[' | ']' | '{' | '}' | '"' | '\'' | '`' | ',' | ';' -> true | _ -> false

let string r =
  let b = Buffer.create 24 in
  let rec loop () =
    match take r with
    | '"' -> Buffer.contents b
    | '\\' ->
        (match take r with
         | ('\\' | '"') as c -> Buffer.add_char b c
         | 't' -> Buffer.add_char b '\t' | 'n' -> Buffer.add_char b '\n'
         | _ -> syntax "unknown string escape");
        loop ()
    | c -> Buffer.add_char b c; loop ()
  in
  loop ()

let token r =
  let start = r.position in
  let rec loop () =
    if not (eof r || delimiter (at r) || whitespace r.source r.position <> 0 ||
            starts r "#|" || starts r "#;") then begin
      (match take r with
       | '\\' | '|' | '\000' -> syntax "unsupported symbol notation"
       | _ -> ());
      loop ()
    end
  in
  loop ();
  String.sub r.source start (r.position - start)

let atom r =
  if starts r "#:" then begin
    skip_prefix r;
    let key = token r in
    if key = "" || String.contains key '#' then syntax "malformed keyword";
    Keyword key
  end else
    match token r with
      | "." -> syntax "dotted list syntax is unavailable"
      | "#t" -> Boolean true
      | "#f" -> Boolean false
      | s when String.starts_with ~prefix:"#" s -> syntax "unsupported reader notation"
      | "+inf.0" | "-inf.0" | "+nan.0" | "-nan.0" -> syntax "expected a decimal number"
      | s ->
          match Number.parse r.budget s with Some n -> Number n | None -> Symbol s

let abbreviated name datum = Pair (Symbol name, Pair (datum, Nil))

let rec skip r =
  if not (eof r) then
    let n = whitespace r.source r.position in
    if n > 0 then (tick r.budget; r.position <- r.position + n; skip r)
    else if at r = ';' then begin
      while not (eof r) && at r <> '\n' && at r <> '\r' do ignore (take r) done;
      skip r
    end else if starts r "#|" then begin
      skip_prefix r;
      let rec block depth =
        tick r.budget;
        if starts r "|#" then (skip_prefix r; if depth > 1 then block (depth - 1))
        else if starts r "#|" then (skip_prefix r; block (depth + 1))
        else (ignore (take r); block depth)
      in
      block 1;
      skip r
    end else if starts r "#;" then begin
      skip_prefix r;
      ignore (read r);
      skip r
    end

and read r =
  skip r;
  if eof r then syntax "unexpected end of the build file";
  match at r with
  | '(' ->
      ignore (take r);
      let rec items reversed =
        skip r;
        if eof r then syntax "unterminated list";
        if at r = ')' then (ignore (take r); join Nil reversed)
        else items (read r :: reversed)
      and join tail reversed =
        List.fold_left (fun tail head -> tick r.budget; Pair (head, tail)) tail reversed
      in items []
  | ')' | '[' | ']' | '{' | '}' -> syntax "unexpected list delimiter"
  | '"' -> ignore (take r); String (string r)
  | '\'' -> ignore (take r); abbreviated "quote" (read r)
  | '`' -> ignore (take r); abbreviated "quasiquote" (read r)
  | ',' ->
      ignore (take r);
      if not (eof r) && at r = '@' then syntax "unquote-splicing is unavailable";
      abbreviated "unquote" (read r)
  | _ -> atom r

let next r =
  skip r;
  if eof r then None else Some (read r)
