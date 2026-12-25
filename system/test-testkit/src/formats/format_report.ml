type place = { source : string; line : int; column : int }

type operation =
  | Start of { environment : string }
  | Run of { environment : string; start : int; argv : string }
  | Read_file of { environment : string; start : int; path : string }
  | Read_bytes of { environment : string; start : int; path : string }
  | End_environment of { environment : string; start : int }
  | Sleep of { milliseconds : int }

type streams = {
  stdout_offset : int;
  stdout_length : int;
  stderr_offset : int;
  stderr_length : int;
}

type outcome =
  | Started of { start : int }
  | Exited of { status : int; streams : streams }
  | Signaled of { signal : int; streams : streams }
  | Ok_bytes of int
  | Ok_empty
  | Failed of { category : string; message : string }
  | Interrupted
  | Lost_operation

type ending = Returned_step | Raised_step
type frame_kind = Call | Expansion
type limit = Time | Memory | Depth | Grace

type error = { category : string; message : string; data : string; place : place option }

type body =
  | Start_run of { scenario : string; namespace : string; test : string; backend : string }
  | Refused of string
  | Called
  | Step_begin of string
  | Step_end of { name : string; ending : ending }
  | Log of string
  | Operation of { ordinal : int; operation : operation }
  | Done of { ordinal : int; outcome : outcome }
  | Soft_deadline
  | Returned
  | Error_ of error
  | Frame of { kind : frame_kind; label : string; site : place option }
  | Frames_omitted of int
  | Cause of error
  | Causes_omitted of int
  | Limit of limit
  | Lost of { environment : string; start : int; diagnostic : string }
  | Defect of string
  | End of Format_statement.class_

type event = { time : int; name : string; body : body }
type t = { events : event list; finished : bool }

(* Splitting a line *)

(* The fields of a line from [from], the position after a space or the start. A field that
   starts with a quote goes on to the quote that closes it, then to the next space. *)
let fields line from =
  let length = String.length line in
  let rec space i = if i >= length || line.[i] = ' ' then i else space (i + 1) in
  let rec quote i =
    if i >= length then length
    else match line.[i] with
      | '\\' -> quote (i + 2)
      | '"' -> space (i + 1)
      | _ -> quote (i + 1)
  in
  let rec go from found =
    let stop =
      if from < length && line.[from] = '"' then quote (from + 1) else space from
    in
    let found = String.sub line from (stop - from) :: found in
    if stop >= length then List.rev found else go (stop + 1) found
  in
  go from []

(* Judging the fields *)

exception Wrong
exception Unknown

(* A line is read to its last field before a malformed text is reported: "wrong fields" comes
   first wherever in the line each is found. *)
type reading = { mutable malformed : bool }

let number field =
  match Format_text.number field with Some n -> n | None -> raise Wrong

let hex_value = function
  | '0' .. '9' as c -> Some (Char.code c - Char.code '0')
  | 'a' .. 'f' as c -> Some (Char.code c - Char.code 'a' + 10)
  | _ -> None

(* The value of a string in the canonical printing of the language, the whole of [field]. *)
let string_of_printing field =
  let length = String.length field in
  let buffer = Buffer.create length in
  let add c = Buffer.add_char buffer c in
  let rec go i =
    if i >= length then None
    else match field.[i] with
      | '"' -> if i = length - 1 then Some (Buffer.contents buffer) else None
      | '\\' -> escape (i + 1)
      | c when c < ' ' || c = '\x7f' -> None
      | c -> add c; go (i + 1)
  and escape i =
    if i >= length then None
    else match field.[i] with
      | ('"' | '\\') as c -> add c; go (i + 1)
      | 'n' -> add '\n'; go (i + 1)
      | 't' -> add '\t'; go (i + 1)
      | 'r' -> add '\r'; go (i + 1)
      | 'u' when i + 4 < length && field.[i + 1] = '0' && field.[i + 2] = '0' -> (
          match hex_value field.[i + 3], hex_value field.[i + 4] with
          | Some high, Some low ->
              let code = (high * 16) + low in
              (* Only the control characters that have no escape of their own. *)
              if (code < 32 && code <> 9 && code <> 10 && code <> 13) || code = 127 then begin
                add (Char.chr code);
                go (i + 5)
              end
              else None
          | _ -> None)
      | _ -> None
  in
  match go 1 with
  | Some value when String.is_valid_utf_8 value -> Some value
  | _ -> None

(* The text of a field that starts with a quote, or [None] after noting it malformed. *)
let quoted reading field =
  if field = "" || field.[0] <> '"' then raise Wrong;
  match string_of_printing field with
  | Some value when String.length value <= 4096 -> Some value
  | _ -> reading.malformed <- true; None

let text reading field = Option.value (quoted reading field) ~default:""

let place_of_text value =
  match String.rindex_opt value ':' with
  | None | Some 0 -> raise Wrong
  | Some second -> (
      match String.rindex_from_opt value (second - 1) ':' with
      | None | Some 0 -> raise Wrong
      | Some first ->
          let positive from stop =
            let n = number (String.sub value from (stop - from)) in
            if n < 1 then raise Wrong;
            n
          in
          let line = positive (first + 1) second in
          let column = positive (second + 1) (String.length value) in
          { source = String.sub value 0 first; line; column })

let place reading field =
  if field = "-" then None
  else Option.map place_of_text (quoted reading field)

let is_symbol_character = function
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' -> true
  | '*' | '+' | '!' | '-' | '_' | '\'' | '?' | '<' | '>' | '=' | '.' | '&' | '%' | '$' -> true
  | _ -> false

let is_digit c = c >= '0' && c <= '9'

let rec has_two_dots part from =
  match String.index_from_opt part from '.' with
  | Some i when i + 1 < String.length part ->
      part.[i + 1] = '.' || has_two_dots part (i + 1)
  | _ -> false

(* One part of a keyword, namespace or name. *)
let is_part part =
  let length = String.length part in
  length > 0
  && String.for_all is_symbol_character part
  && (not (is_digit part.[0]))
  && part.[0] <> '\'' && part.[0] <> '.' && part.[length - 1] <> '.'
  && not ((part.[0] = '+' || part.[0] = '-') && length > 1 && is_digit part.[1])
  && not (has_two_dots part 0)

let keyword field =
  let length = String.length field in
  if length < 2 || field.[0] <> ':' then raise Wrong;
  let parts = String.split_on_char '/' (String.sub field 1 (length - 1)) in
  (match parts with
   | ([ _ ] | [ _; _ ]) when List.for_all is_part parts -> ()
   | _ -> raise Wrong);
  field

let word table field =
  match List.assoc_opt field table with Some value -> value | None -> raise Wrong

let classes =
  List.map
    (fun c -> (Format_statement.class_word c, c))
    [ Format_statement.Pass; Format_statement.Failure; Format_statement.Infrastructure_error;
      Format_statement.Timeout ]

(* The events *)

let operation reading = function
  | [ "start"; environment ] -> Start { environment = text reading environment }
  | [ "run"; environment; start; argv ] ->
      let environment = text reading environment in
      let start = number start in
      Run { environment; start; argv = text reading argv }
  | [ "read-file"; environment; start; path ] ->
      let environment = text reading environment in
      let start = number start in
      Read_file { environment; start; path = text reading path }
  | [ "read-bytes"; environment; start; path ] ->
      let environment = text reading environment in
      let start = number start in
      Read_bytes { environment; start; path = text reading path }
  | [ "end"; environment; start ] ->
      let environment = text reading environment in
      End_environment { environment; start = number start }
  | [ "sleep"; milliseconds ] -> Sleep { milliseconds = number milliseconds }
  | _ -> raise Wrong

let streams a b c d =
  let stdout_offset = number a in
  let stdout_length = number b in
  let stderr_offset = number c in
  let stderr_length = number d in
  { stdout_offset; stdout_length; stderr_offset; stderr_length }

let outcome reading = function
  | [ "started"; start ] -> Started { start = number start }
  | [ "exited"; status; a; b; c; d ] ->
      let status = number status in
      Exited { status; streams = streams a b c d }
  | [ "signaled"; signal; a; b; c; d ] ->
      let signal = number signal in
      Signaled { signal; streams = streams a b c d }
  | [ "ok"; bytes ] -> Ok_bytes (number bytes)
  | [ "ok" ] -> Ok_empty
  | [ "error"; category; message ] ->
      let category = keyword category in
      Failed { category; message = text reading message }
  | [ "interrupted" ] -> Interrupted
  | [ "lost" ] -> Lost_operation
  | _ -> raise Wrong

let error reading category message data at =
  let category = keyword category in
  let message = text reading message in
  let data = text reading data in
  { category; message; data; place = place reading at }

(* [Unknown] for a name of no event, [Wrong] for fields that are not those of [name]. *)
let body reading name fields =
  let text = text reading in
  match name, fields with
  | "start", [ scenario; namespace; test; backend ] ->
      let scenario = text scenario in
      let namespace = text namespace in
      let test = text test in
      Start_run { scenario; namespace; test; backend = text backend }
  | "refused", [ message ] -> Refused (text message)
  | "called", [] -> Called
  | "step-begin", [ name ] -> Step_begin (text name)
  | "step-end", [ name; ending ] ->
      let name = text name in
      let ending = word [ ("returned", Returned_step); ("raised", Raised_step) ] ending in
      Step_end { name; ending }
  | "log", [ message ] -> Log (text message)
  | "operation", ordinal :: rest ->
      let ordinal = number ordinal in
      Operation { ordinal; operation = operation reading rest }
  | "done", ordinal :: rest ->
      let ordinal = number ordinal in
      Done { ordinal; outcome = outcome reading rest }
  | "soft-deadline", [] -> Soft_deadline
  | "returned", [] -> Returned
  | "error", [ category; message; data; at ] ->
      Error_ (error reading category message data at)
  | "frame", [ kind; label; site ] ->
      let kind = word [ ("call", Call); ("expansion", Expansion) ] kind in
      let label = text label in
      Frame { kind; label; site = place reading site }
  | "frames-omitted", [ n ] -> Frames_omitted (number n)
  | "cause", [ category; message; data; at ] ->
      Cause (error reading category message data at)
  | "causes-omitted", [ n ] -> Causes_omitted (number n)
  | "limit", [ which ] ->
      Limit
        (word [ ("time", Time); ("memory", Memory); ("depth", Depth); ("grace", Grace) ] which)
  | "lost", [ environment; start; diagnostic ] ->
      let environment = text environment in
      let start = number start in
      Lost { environment; start; diagnostic = text diagnostic }
  | "defect", [ message ] -> Defect (text message)
  | "end", [ class_ ] -> End (word classes class_)
  | ( ("start" | "refused" | "called" | "step-begin" | "step-end" | "log" | "operation"
      | "done" | "soft-deadline" | "returned" | "error" | "frame" | "frames-omitted" | "cause"
      | "causes-omitted" | "limit" | "lost" | "defect" | "end"),
      _ ) ->
      raise Wrong
  | _ -> raise Unknown

(* [before] is the time of the line before, 0 for the first. *)
let event before line =
  match Format_text.cut ' ' line with
  | None -> Error "no time"
  | Some (time, rest) -> (
      match Format_text.number time with
      | None -> Error "no time"
      | Some time when time < before -> Error "time goes back"
      | Some time -> (
          let name, fields =
            match Format_text.cut ' ' rest with
            | None -> (rest, [])
            | Some (name, _) -> (name, fields rest (String.length name + 1))
          in
          let reading = { malformed = false } in
          match body reading name fields with
          | body ->
              if reading.malformed then Error "malformed text"
              else Ok { time; name; body }
          | exception Unknown -> Error "unknown event"
          | exception Wrong -> Error "wrong fields"))

let header = "test-report "

let read bytes =
  match Format_text.line bytes with
  | Some (first, rest) when String.starts_with ~prefix:header first ->
      let n = String.length header in
      let version = String.sub first n (String.length first - n) in
      if not (Format_text.is_decimal version) then Error "not a test report"
      else if version <> "1" then Error ("unknown report version " ^ version)
      else
        (* What follows the last LF was being written. *)
        let lines =
          match List.rev (String.split_on_char '\n' rest) with
          | _ :: whole -> List.rev whole
          | [] -> []
        in
        let fail number message = Error (Printf.sprintf "line %d: %s" number message) in
        let rec go number before ended found = function
          | [] -> Ok { events = List.rev found; finished = ended }
          | line :: others -> (
              match event before line with
              | Error message -> fail number message
              | Ok _ when ended -> fail number "event after the end"
              | Ok event ->
                  let ended = match event.body with End _ -> true | _ -> false in
                  go (number + 1) event.time ended (event :: found) others)
        in
        go 2 0 false [] lines
  | _ -> Error "not a test report"
