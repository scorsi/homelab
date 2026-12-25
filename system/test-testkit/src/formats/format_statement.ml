type class_ = Pass | Failure | Infrastructure_error | Timeout

let class_of_word = function
  | "pass" -> Some Pass
  | "failure" -> Some Failure
  | "infrastructure-error" -> Some Infrastructure_error
  | "timeout" -> Some Timeout
  | _ -> None

let class_word = function
  | Pass -> "pass"
  | Failure -> "failure"
  | Infrastructure_error -> "infrastructure-error"
  | Timeout -> "timeout"

type t = { class_ : class_; reason : string option }

let ( let* ) = Result.bind
let require condition message = if condition then Ok () else Error message

(* What follows [word] and one space at the start of [line]. *)
let after word line =
  let prefix = word ^ " " in
  if String.starts_with ~prefix line then
    let n = String.length prefix in
    Some (String.sub line n (String.length line - n))
  else None

let some message = function Some value -> Ok value | None -> Error message

let is_control c = c < ' ' || c = '\x7f'

let read_reason class_ bytes =
  let* line, rest = some "truncated" (Format_text.line bytes) in
  let* text = some "unexpected line" (after "reason" line) in
  let* () = require (class_ <> Pass) "reason of a pass" in
  let* () = require (text <> "") "empty reason" in
  let* () = require (String.is_valid_utf_8 text) "invalid UTF-8 in reason" in
  let* () = require (not (String.exists is_control text)) "control character in reason" in
  let* () = require (rest = "") "trailing bytes" in
  Ok { class_; reason = Some text }

let read bytes =
  let* () = require (String.length bytes <= 4096) "longer than 4096 bytes" in
  let* first, rest = some "not a test statement" (Format_text.line bytes) in
  let* version = some "not a test statement" (after "test-statement" first) in
  let* () = require (Format_text.is_decimal version) "not a test statement" in
  let* () = require (version = "1") ("unknown statement version " ^ version) in
  let* () = require (rest <> "") "missing class" in
  let* second, rest = some "truncated" (Format_text.line rest) in
  let* word = some "missing class" (after "class" second) in
  let* class_ = some "unknown class" (class_of_word word) in
  if rest = "" then Ok { class_; reason = None } else read_reason class_ rest
