(* A file of data forms of the common language, one map a line, as describe prints it, flattened
   to one line for each value that is no collection. It reads the tokens and nothing further:
   foundation/sexp-lang/docs/language.md says what they are. *)

exception Refused of string

type form =
  | Value of string  (* a token, as written *)
  | Vector of form list
  | List of form list
  | Map of (string * form) list

let unreadable () = raise (Refused "unreadable form")

(* The comma is whitespace in the language. *)
let is_space = function ' ' | '\t' | '\r' | '\011' | '\012' | ',' -> true | _ -> false

let is_delimiter = function
  | '(' | ')' | '[' | ']' | '{' | '}' | '"' | ';' | '@' | '^' | '`' | '~' | '\\' -> true
  | character -> is_space character

(* The map of one line, without its line feed. *)
let read_line line =
  let length = String.length line and position = ref 0 in
  let peek () = if !position < length then Some line.[!position] else None in
  let skip () = while !position < length && is_space line.[!position] do incr position done in
  let written start = String.sub line start (!position - start) in
  (* A token is followed by whitespace, a bracket or the end of the line. *)
  let ended () =
    match peek () with
    | None | Some ('(' | ')' | '[' | ']' | '{' | '}') -> ()
    | Some character -> if not (is_space character) then unreadable ()
  in
  let rec form () =
    skip ();
    match peek () with
    | Some '(' -> List (items ')')
    | Some '[' -> Vector (items ']')
    | Some '{' -> Map (entries ())
    | Some '"' ->
        let start = !position in
        let rec close () =
          incr position;
          match peek () with
          | None -> unreadable ()
          | Some '"' -> incr position
          | Some '\\' ->
              incr position;
              if !position >= length then unreadable ();
              close ()
          | Some _ -> close ()
        in
        close ();
        ended ();
        Value (written start)
    | None | Some ('#' | '\'') -> unreadable ()
    | Some character ->
        if is_delimiter character || character < ' ' then unreadable ();
        let start = !position in
        while !position < length && not (is_delimiter line.[!position]) do
          if line.[!position] < ' ' then unreadable ();
          incr position
        done;
        ended ();
        Value (written start)
  and closes delimiter =
    skip ();
    if peek () = Some delimiter then (incr position; true) else false
  and items delimiter =
    incr position;
    let rec more found =
      if closes delimiter then List.rev found else more (form () :: found)
    in
    more []
  and entries () =
    incr position;
    let rec more previous found =
      if closes '}' then List.rev found
      else
        match form () with
        | Value key
          when String.starts_with ~prefix:":" key
               && (match previous with None -> true | Some before -> String.compare before key < 0)
          ->
            (* A closing brace here is an odd count, which form refuses. *)
            let value = form () in
            more (Some key) ((key, value) :: found)
        | _ -> raise (Refused "keys out of order")
    in
    more None []
  in
  if not (String.is_valid_utf_8 line) then unreadable ();
  skip ();
  if peek () = None then raise (Refused "not a map");
  match form () with
  | Map entries ->
      skip ();
      if !position < length then unreadable ();
      Map entries
  | _ -> raise (Refused "not a map")

(* The values of a form with their paths, in the order of the text. *)
let flatten emit map =
  let rec walk path form =
    let below step = List.rev (step :: List.rev path) in
    let leaf value = emit (String.concat "/" path) value in
    match form with
    | Value value -> leaf value
    | Vector [] -> leaf "[]"
    | List [] -> leaf "()"
    | Map [] -> leaf "{}"
    | Vector items ->
        List.iteri (fun index item -> walk (below (Printf.sprintf "[%d]" index)) item) items
    | List items ->
        List.iteri (fun index item -> walk (below (Printf.sprintf "(%d)" index)) item) items
    | Map entries -> List.iter (fun (key, value) -> walk (below key) value) entries
  in
  walk [] map

(* Nothing is written before every line has been read. *)
let data path =
  let file = Files.read path in
  let output = Buffer.create (String.length file) in
  let rec lines number start =
    if start < String.length file then begin
      let refuse message =
        raise (Files.Failed (Printf.sprintf "%s:%d" path number, message))
      in
      match String.index_from_opt file start '\n' with
      | None -> refuse "no line feed at the end"
      | Some stop ->
          (match read_line (String.sub file start (stop - start)) with
           | map ->
               flatten (Printf.bprintf output "%d\t%s\t%s\n" number) map
           | exception Refused message -> refuse message);
          lines (number + 1) (stop + 1)
    end
  in
  lines 1 0;
  print_string (Buffer.contents output)
