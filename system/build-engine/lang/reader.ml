open Budget

type datum = {position : position; node : node}
and node =
  | Symbol of string | Keyword of string | String of string
  | Number of Number.t | Boolean of bool | Nil | Pair of datum * datum

type t = {
  source : string;
  mutable offset : int;
  mutable line : int;
  mutable line_start : int;
  budget : Budget.t;
}

let position r = {line = r.line; column = r.offset - r.line_start + 1}

(* Small datum and position blocks count in the same GC accounting as other
   interpreter data; the reader's ticks periodically check those allocations. *)
let located position node = {position; node}

(* The reader fills at most the requested length, returning zero only at EOF.
   Keep short reads packed in bounded blocks, and reserve room for the blocks
   and then for the contiguous string used by the lexer. *)
let load budget read =
  let limit =
    if budget.limit >= float Sys.max_string_length then Sys.max_string_length
    else int_of_float budget.limit
  in
  let block_size = max 1 (min 16_384 (limit / 4)) in
  let rec gather blocks total =
    let remaining = limit - total in
    (* One extra byte can distinguish EOF from a source over the limit. *)
    let len = min block_size (remaining + 1) in
    reserve budget (float len +. 16.);
    let block = Bytes.create len in
    let rec fill pos =
      check_time budget;
      let n = read block pos (len - pos) in
      check_time budget;
      let pos = pos + n in
      if pos > remaining then memory_limit ();
      if n = 0 then begin
        let length = total + pos in
        reserve budget (float length +. 16.);
        let source = Bytes.create length in
        Bytes.blit block 0 source total pos;
        let rec copy offset = function
          | [] -> Bytes.unsafe_to_string source
          | previous :: rest ->
              check_time budget;
              let len = Bytes.length previous in
              let offset = offset - len in
              Bytes.blit previous 0 source offset len;
              copy offset rest
        in copy total blocks
      end else if pos = len then gather (block :: blocks) (total + len)
      else fill pos
    in fill 0
  in gather [] 0

let start budget source =
  check_time budget;
  let utf_8 = String.is_valid_utf_8 source in
  check_time budget;
  if not utf_8 then begin
    let rec locate offset line line_start =
      tick budget;
      let decoded = String.get_utf_8_uchar source offset in
      if not (Uchar.utf_decode_is_valid decoded) then
        syntax ~position:{line; column = offset - line_start + 1} "the build file is not UTF-8";
      let next = offset + Uchar.utf_decode_length decoded in
      if source.[offset] = '\n' then locate next (line + 1) next else locate next line line_start
    in locate 0 1 0
  end;
  let header = "(build-language 1)" in
  let length = Option.value ~default:(String.length source) (String.index_opt source '\n') in
  check_time budget;
  if length <> String.length header || not (String.starts_with ~prefix:header source) then
    syntax ~position:{line = 1; column = 1} "first line must be (build-language 1)";
  let offset = min (length + 1) (String.length source) in
  if offset = length then {source; offset; line = 1; line_start = 0; budget}
  else {source; offset; line = 2; line_start = offset; budget}

let eof r = r.offset = String.length r.source
let peek r = r.source.[r.offset]
let take r =
  tick r.budget;
  let c = peek r in
  r.offset <- r.offset + 1;
  if c = '\n' then begin
    r.line <- r.line + 1;
    r.line_start <- r.offset
  end;
  c
let starts r s =
  let n = String.length s in
  r.offset + n <= String.length r.source &&
  let rec loop i = i = n || (r.source.[r.offset + i] = s.[i] && loop (i + 1)) in
  loop 0
let skip_prefix r = r.offset <- r.offset + 2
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

let unexpected_end position = syntax ~position "unexpected end of the build file"

let string r start =
  let b = Buffer.create 24 in
  let next () = if eof r then unexpected_end start else take r in
  let rec loop () =
    match next () with
    | '"' -> Buffer.contents b
    | '\\' ->
        (match next () with
         | ('\\' | '"') as c -> Buffer.add_char b c
         | 't' -> Buffer.add_char b '\t' | 'n' -> Buffer.add_char b '\n'
         | _ -> syntax ~position:start "unknown string escape");
        loop ()
    | c -> Buffer.add_char b c; loop ()
  in
  loop ()

let token r =
  let start = r.offset in
  let rec loop () =
    if not (eof r || delimiter (peek r) || whitespace r.source r.offset <> 0 ||
            starts r "#|" || starts r "#;") then begin
      (match take r with
       | '\\' | '|' | '\000' -> syntax "unsupported symbol notation"
       | _ -> ());
      loop ()
    end
  in
  loop ();
  String.sub r.source start (r.offset - start)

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

let abbreviated position name datum =
  let tail = located datum.position (Pair (datum, located position Nil)) in
  Pair (located position (Symbol name), tail)

let rec skip r =
  if not (eof r) then
    let n = whitespace r.source r.offset in
    if n > 0 then begin
      if peek r = '\n' then ignore (take r)
      else (tick r.budget; r.offset <- r.offset + n);
      skip r
    end else if peek r = ';' then begin
      while not (eof r) && peek r <> '\n' && peek r <> '\r' do ignore (take r) done;
      skip r
    end else if starts r "#|" then begin
      let start = position r in
      skip_prefix r;
      let rec block depth =
        tick r.budget;
        if starts r "|#" then (skip_prefix r; if depth > 1 then block (depth - 1))
        else if starts r "#|" then (skip_prefix r; block (depth + 1))
        else if eof r then unexpected_end start
        else (ignore (take r); block depth)
      in
      block 1;
      skip r
    end else if starts r "#;" then begin
      let start = position r in
      skip_prefix r;
      ignore (read ~after:start r);
      skip r
    end

and read ?after r =
  skip r;
  let start = position r in
  if eof r then unexpected_end (Option.value after ~default:start);
  let node = match peek r with
  | '(' ->
      ignore (take r);
      let rec items reversed =
        skip r;
        if eof r then syntax ~position:start "unterminated list";
        if peek r = ')' then begin
          let ending = position r in
          ignore (take r);
          let rec join tail = function
            | [] -> Nil
            | [head] -> Pair (head, tail)
            | head :: rest ->
                  tick r.budget;
                  join (located head.position (Pair (head, tail))) rest
          in join (located ending Nil) reversed
        end else items (read r :: reversed)
      in items []
  | ')' | '[' | ']' | '{' | '}' -> syntax ~position:start "unexpected list delimiter"
  | '"' -> ignore (take r); String (string r start)
  | '\'' -> ignore (take r); abbreviated start "quote" (read ~after:start r)
  | '`' -> ignore (take r); abbreviated start "quasiquote" (read ~after:start r)
  | ',' ->
      ignore (take r);
      if not (eof r) && peek r = '@' then syntax ~position:start "unquote-splicing is unavailable";
      abbreviated start "unquote" (read ~after:start r)
  | _ -> at start (fun () -> atom r)
  in
  located start node

let next r =
  skip r;
  if eof r then None else Some (read r)
