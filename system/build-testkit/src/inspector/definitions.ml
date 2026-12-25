(* Where a source module of the common language writes its public top-level definitions. It reads
   tokens and not the language: it refuses no source, and evaluates nothing. *)

type token = { text : string; line : int; column : int }

(* The tokens of a source, without its comments and whitespace. A string is one token, so that
   what it holds is hidden; one that is not closed runs to the end. Lines and columns count from
   1, a column counting Unicode scalar values. *)
let tokens source =
  let length = String.length source and found = ref [] in
  let line = ref 1 and column = ref 1 and position = ref 0 in
  let advance () =
    let character = source.[!position] in
    if character = '\n' then (incr line; column := 1)
      (* A continuation byte of UTF-8 is no scalar value of its own. *)
    else if Char.code character land 0xc0 <> 0x80 then incr column;
    incr position
  in
  let is_space = function
    | ' ' | '\t' | '\n' | '\r' | '\011' | '\012' | ',' -> true
    | _ -> false
  in
  let is_delimiter = function
    | '(' | ')' | '[' | ']' | '{' | '}' | '"' | ';' | '@' | '^' | '`' | '~' | '\\' -> true
    | character -> is_space character
  in
  let next () = if !position + 1 < length then Some source.[!position + 1] else None in
  while !position < length do
    let start = !position and at_line = !line and at_column = !column in
    let emit () =
      found :=
        { text = String.sub source start (!position - start); line = at_line; column = at_column }
        :: !found
    in
    match source.[!position] with
    | ';' -> while !position < length && source.[!position] <> '\n' do advance () done
    | character when is_space character -> advance ()
    | '"' ->
        advance ();
        while !position < length && source.[!position] <> '"' do
          if source.[!position] = '\\' && !position + 1 < length then advance ();
          advance ()
        done;
        if !position < length then advance ();
        emit ()
    | '#' when next () = Some '_' || next () = Some '{' || next () = Some '(' ->
        advance (); advance (); emit ()
    | character when is_delimiter character -> advance (); emit ()
    | _ ->
        while !position < length && not (is_delimiter source.[!position]) do advance () done;
        emit ()
  done;
  Array.of_list (List.rev !found)

let opens = function "(" | "[" | "{" | "#{" | "#(" -> true | _ -> false
let closes = function ")" | "]" | "}" -> true | _ -> false

(* The index after the form that starts at [index], its prefixes and metadata included. *)
let rec after tokens index =
  if index >= Array.length tokens then index
  else
    match tokens.(index).text with
    | "^" | "#_" -> after tokens (after tokens (index + 1))
    | "'" | "`" | "~" | "@" -> after tokens (index + 1)
    | text when opens text -> after_items tokens (index + 1)
    | _ -> index + 1

and after_items tokens index =
  if index >= Array.length tokens then index
  else if closes tokens.(index).text then index + 1
  else after_items tokens (after tokens index)

(* The tokens without the forms that #_ discards. *)
let kept tokens =
  let rec walk index found =
    if index >= Array.length tokens then Array.of_list (List.rev found)
    else if tokens.(index).text = "#_" then walk (after tokens index) found
    else walk (index + 1) (tokens.(index) :: found)
  in
  walk 0 []

(* Whether the metadata that starts at [index] makes a definition private: :private, or a map
   that gives the key :private the value true. *)
let private_metadata tokens index =
  let text index = if index < Array.length tokens then tokens.(index).text else "" in
  let rec entries index =
    if index >= Array.length tokens || closes (text index) then false
    else
      let value = after tokens index in
      (text index = ":private" && text value = "true") || entries (after tokens value)
  in
  match text index with
  | ":private" -> true
  | "{" -> entries (index + 1)
  | _ -> false

(* The name of the definition whose head is at [index - 1], if it is a public one. *)
let name tokens index =
  let rec skip index hidden =
    if index >= Array.length tokens then None
    else if tokens.(index).text = "^" then
      skip (after tokens (index + 1)) (hidden || private_metadata tokens (index + 1))
    else
      let token = tokens.(index) in
      if hidden || opens token.text || closes token.text || token.text.[0] = '"' then None
      else Some token
  in
  skip index false

let definitions path =
  let tokens = kept (tokens (Files.read path)) in
  let count = Array.length tokens in
  let depth = ref 0 in
  for index = 0 to count - 1 do
    let text = tokens.(index).text in
    if !depth = 0 && text = "(" && index + 1 < count then begin
      match tokens.(index + 1).text with
      | "def" | "defn" | "defmacro" ->
          Option.iter
            (fun token -> Printf.printf "%s\t%d\t%d\n" token.text token.line token.column)
            (name tokens (index + 2))
      | _ -> ()
    end;
    if opens text then incr depth else if closes text && !depth > 0 then decr depth
  done
