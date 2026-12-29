type verb = Hit | Pass | Failure | Infrastructure_error | Timeout

type output =
  | Run of { verb : verb; label : string; test : string; key : string }
  | Unavailable of { label : string; test : string; key : string; capability : string }
  | Other of string

type diagnostic =
  | Run_error of { label : string; test : string; reason : string }
  | Error_line of { code : string; text : string }
  | Other_line of string

let verbs =
  [ ("hit", Hit); ("pass", Pass); ("failure", Failure);
    ("infrastructure-error", Infrastructure_error); ("timeout", Timeout) ]

(* The test field at the start of [text], unescaped, and what follows its first space that no
   backslash escapes: [None] after the space when there is no such space. *)
let test_field text =
  let length = String.length text in
  let buffer = Buffer.create length in
  let finish rest =
    if Buffer.length buffer = 0 then None else Some (Buffer.contents buffer, rest)
  in
  let rec go i =
    if i >= length then finish None
    else match text.[i] with
      | ' ' -> finish (Some (String.sub text (i + 1) (length - i - 1)))
      | '\\' ->
          if i + 1 >= length then None
          else (match text.[i + 1] with
            | ' ' -> Buffer.add_char buffer ' '; go (i + 2)
            | 'n' -> Buffer.add_char buffer '\n'; go (i + 2)
            | '\\' -> Buffer.add_char buffer '\\'; go (i + 2)
            | _ -> None)
      | c -> Buffer.add_char buffer c; go (i + 1)
  in
  go 0

let is_key key =
  String.length key = 64
  && String.for_all (function '0' .. '9' | 'a' .. 'f' -> true | _ -> false) key

let is_run_key key = is_key key || key = "by-name"

(* LABEL TEST and what follows them. *)
let label_and_test text =
  match Format_text.cut ' ' text with
  | Some (label, rest) when Format_text.is_label label -> (
      match test_field rest with
      | Some (test, Some rest) -> Some (label, test, rest)
      | _ -> None)
  | _ -> None

(* A line that has not the form of a run is one of the two programs'. *)
let output_line line =
  match Format_text.cut ' ' line with
  | Some (word, rest) -> (
      match label_and_test rest with
      | None -> Other line
      | Some (label, test, rest) -> (
          match List.assoc_opt word verbs, String.split_on_char ' ' rest with
          | Some verb, [ key ] when is_run_key key && (verb <> Hit || key <> "by-name") ->
              Run { verb; label; test; key }
          | None, [ key; capability ]
            when word = "unavailable" && is_run_key key && Format_text.is_name capability ->
              Unavailable { label; test; key; capability }
          | _ -> Other line))
  | None -> Other line

let output bytes =
  match Format_text.lines bytes with
  | None -> Error "the last line has no LF"
  | Some lines -> Ok (List.map output_line lines)

let codes =
  [ "usage"; "config"; "index"; "evaluation-syntax"; "evaluation-analysis";
    "evaluation-load"; "evaluation-invalid"; "evaluation-runtime"; "evaluation-time-limit";
    "evaluation-memory-limit"; "evaluation-depth-limit"; "test"; "build"; "package"; "work";
    "pass-index"; "pass-index-corrupt"; "store"; "store-corrupt"; "system" ]

(* "LABEL TEST: REASON": the colon ends the test field, whose spaces are escaped. *)
let run_error text =
  match label_and_test text with
  | Some (label, test, reason) when String.ends_with ~suffix:":" test ->
      let n = String.length test - 1 in
      if n = 0 then None
      else Some (Run_error { label; test = String.sub test 0 n; reason })
  | _ -> None

let diagnostic line =
  match Format_text.cut ' ' line with
  | Some ("error", rest) -> (
      match Format_text.cut ' ' rest with
      | Some (code, text) when List.mem code codes -> (
          match if code = "test" then run_error text else None with
          | Some error -> error
          | None -> Error_line { code; text })
      | _ -> Other_line line)
  | _ -> Other_line line

let diagnostics bytes =
  match Format_text.lines bytes with
  | None -> Error "the last line has no LF"
  | Some lines -> Ok (List.map diagnostic lines)
