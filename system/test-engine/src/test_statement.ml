type class_ = Pass | Failure | Infrastructure_error | Timeout
type t = { class_ : class_; reason : string option }

let max_length = 4096
let version = "1"

let class_name = function
  | Pass -> "pass"
  | Failure -> "failure"
  | Infrastructure_error -> "infrastructure-error"
  | Timeout -> "timeout"

let exit_status = function Pass -> 0 | Failure | Infrastructure_error | Timeout -> 1

let class_of_name name =
  List.find_opt (fun class_ -> class_name class_ = name)
    [Pass; Failure; Infrastructure_error; Timeout]

let is_decimal text =
  text <> "" && String.for_all (fun c -> c >= '0' && c <= '9') text
  && (text = "0" || text.[0] <> '0')

let is_control c = c < ' ' || c = '\x7f'

(* The bytes before the first LF and those after it. *)
let first_line bytes =
  Option.map
    (fun at -> String.sub bytes 0 at, String.sub bytes (at + 1) (String.length bytes - at - 1))
    (String.index_opt bytes '\n')

let after prefix line =
  if String.starts_with ~prefix line then
    let length = String.length prefix in
    Some (String.sub line length (String.length line - length))
  else None

let check condition message = if condition then Ok () else Error message
let present value message = Option.to_result ~none:message value

let reason_fault reason =
  let (let*) = Result.bind in
  let* () = check (reason <> "") "empty reason" in
  let* () = check (String.is_valid_utf_8 reason) "invalid UTF-8 in reason" in
  check (not (String.exists is_control reason)) "control character in reason"

let parse bytes =
  let (let*) = Result.bind in
  let* () =
    check (String.length bytes <= max_length) (Printf.sprintf "longer than %d bytes" max_length) in
  let foreign = "not a test statement" in
  let* line, rest = present (first_line bytes) foreign in
  let* number = present (after "test-statement " line) foreign in
  let* () = check (is_decimal number) foreign in
  let* () = check (number = version) ("unknown statement version " ^ number) in
  let* () = check (rest <> "") "missing class" in
  let* line, rest = present (first_line rest) "truncated" in
  let* name = present (after "class " line) "missing class" in
  let* class_ = present (class_of_name name) "unknown class" in
  if rest = "" then Ok {class_; reason = None}
  else
    let* line, rest = present (first_line rest) "truncated" in
    let* reason = present (after "reason " line) "unexpected line" in
    let* () = check (class_ <> Pass) "reason of a pass" in
    let* () = reason_fault reason in
    let* () = check (rest = "") "trailing bytes" in
    Ok {class_; reason = Some reason}

let print {class_; reason} =
  let refuse message = invalid_arg ("Test_statement.print: " ^ message) in
  let last = match reason with
    | None -> ""
    | Some _ when class_ = Pass -> refuse "reason of a pass"
    | Some reason ->
        Result.iter_error refuse (reason_fault reason);
        "reason " ^ reason ^ "\n" in
  let bytes = "test-statement " ^ version ^ "\nclass " ^ class_name class_ ^ "\n" ^ last in
  if String.length bytes > max_length then
    refuse (Printf.sprintf "longer than %d bytes" max_length);
  bytes
