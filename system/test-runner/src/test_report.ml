module B = Sexp_budget
module V = Sexp_value

type place = (string * int * int) option
type step_outcome = Returned | Raised
type frame_kind = Call | Expansion
type limit = Time | Memory | Depth | Grace
type class_ = Pass | Failure | Infrastructure_error | Timeout

type operation =
  | Start of { environment : string }
  | Run of { environment : string; start : int; arguments : string }
  | Read_file of { environment : string; start : int; path : string }
  | Read_bytes of { environment : string; start : int; path : string }
  | End of { environment : string; start : int }
  | Sleep of { milliseconds : int }

type range = { offset : int; length : int }

type outcome =
  | Started of { start : int }
  | Exited of { status : int; stdout : range; stderr : range }
  | Signaled of { signal : int; stdout : range; stderr : range }
  | Read of { bytes : int }
  | Ok
  | Error of { category : string; message : string }
  | Interrupted
  | Lost

type event =
  | Start_of_run of { scenario : string; namespace : string; test : string; backend : string }
  | Refused of string
  | Called
  | Step_begin of string
  | Step_end of string * step_outcome
  | Log of string
  | Operation of int * operation
  | Done of int * outcome
  | Soft_deadline
  | Returned_event
  | Error_event of { category : string; message : string; data : string; place : place }
  | Frame of { kind : frame_kind; label : string; site : place }
  | Frames_omitted of int
  | Cause of { category : string; message : string; data : string; place : place }
  | Causes_omitted of int
  | Limit of limit
  | Lost_event of { environment : string; start : int; diagnostic : string }
  | Defect of string
  | End_of_run of class_

let version = "1"
let version_start = "test-report "
let version_line = version_start ^ version ^ "\n"

(* What is printed and read under it is bounded by its length: it never runs out. *)
let budget =
  B.start ~now:(fun () -> 0.) ~time_ms:infinity ~memory_bytes:infinity ~max_depth:max_int

(* Fields *)

let max_text = 4096
let ellipsis = "\u{2026}"

(* A text that has at most [most] bytes, cut when it has to be. *)
let cut most text =
  if String.length text <= most then text
  else
    let rec boundary at =
      if at > 0 && Char.code text.[at] land 0xc0 = 0x80 then boundary (at - 1) else at in
    String.sub text 0 (boundary (most - String.length ellipsis)) ^ ellipsis

let text ?(ending = "") text =
  if not (String.is_valid_utf_8 text) then invalid_arg "Test_report.line: a text is not UTF-8";
  Sexp_printer.to_string budget
    (V.String (cut (max_text - String.length ending) text ^ ending))

let number n =
  if n < 0 then invalid_arg "Test_report.line: a negative number";
  string_of_int n

(* The one value that a field is, when it is written as the language prints it. *)
let value field =
  match Sexp_reader.all budget Sexp_reader.Data ~source:"" field with
  | [_, value] when Sexp_printer.to_string budget value = field -> Some value
  | _ | exception Sexp_reader.Error _ -> None

let is_keyword field = match value field with Some (V.Keyword _) -> true | _ -> false

let keyword category =
  if not (is_keyword category) then invalid_arg "Test_report.line: a category is no keyword";
  category

let place = function
  | None -> "-"
  | Some (source, line, column) ->
      if source = "" || line < 1 || column < 1 then
        invalid_arg "Test_report.line: a place has no source, or a line or a column below 1";
      text source ~ending:(":" ^ number line ^ ":" ^ number column)

(* A word is written and read by one table. *)
let word table value = fst (List.find (fun (_, other) -> other = value) table)

let step_outcomes = ["returned", Returned; "raised", Raised]
let frame_kinds = ["call", Call; "expansion", Expansion]
let limits = ["time", Time; "memory", Memory; "depth", Depth; "grace", Grace]

let classes =
  ["pass", Pass; "failure", Failure; "infrastructure-error", Infrastructure_error;
   "timeout", Timeout]

(* Writing an event *)

let range {offset; length} = [number offset; number length]

let operation_fields = function
  | Start {environment} -> ["start"; text environment]
  | Run {environment; start; arguments} ->
      ["run"; text environment; number start; text arguments]
  | Read_file {environment; start; path} ->
      ["read-file"; text environment; number start; text path]
  | Read_bytes {environment; start; path} ->
      ["read-bytes"; text environment; number start; text path]
  | End {environment; start} -> ["end"; text environment; number start]
  | Sleep {milliseconds} -> ["sleep"; number milliseconds]

let outcome_fields = function
  | Started {start} -> ["started"; number start]
  | Exited {status; stdout; stderr} -> "exited" :: number status :: range stdout @ range stderr
  | Signaled {signal; stdout; stderr} ->
      "signaled" :: number signal :: range stdout @ range stderr
  | Read {bytes} -> ["ok"; number bytes]
  | Ok -> ["ok"]
  | Error {category; message} -> ["error"; keyword category; text message]
  | Interrupted -> ["interrupted"]
  | Lost -> ["lost"]

let fields = function
  | Start_of_run {scenario; namespace; test; backend} ->
      ["start"; text scenario; text namespace; text test; text backend]
  | Refused message -> ["refused"; text message]
  | Called -> ["called"]
  | Step_begin name -> ["step-begin"; text name]
  | Step_end (name, outcome) -> ["step-end"; text name; word step_outcomes outcome]
  | Log message -> ["log"; text message]
  | Operation (ordinal, operation) ->
      "operation" :: number ordinal :: operation_fields operation
  | Done (ordinal, outcome) -> "done" :: number ordinal :: outcome_fields outcome
  | Soft_deadline -> ["soft-deadline"]
  | Returned_event -> ["returned"]
  | Error_event {category; message; data; place = at} ->
      ["error"; keyword category; text message; text data; place at]
  | Frame {kind; label; site} -> ["frame"; word frame_kinds kind; text label; place site]
  | Frames_omitted count -> ["frames-omitted"; number count]
  | Cause {category; message; data; place = at} ->
      ["cause"; keyword category; text message; text data; place at]
  | Causes_omitted count -> ["causes-omitted"; number count]
  | Limit limit -> ["limit"; word limits limit]
  | Lost_event {environment; start; diagnostic} ->
      ["lost"; text environment; number start; text diagnostic]
  | Defect message -> ["defect"; text message]
  | End_of_run class_ -> ["end"; word classes class_]

let line ~time event = String.concat " " (number time :: fields event) ^ "\n"

let print events =
  String.concat "" (version_line :: List.map (fun (time, event) -> line ~time event) events)

(* Reading *)

(* Why a line is no event. *)
exception Fault of string

let is_decimal text =
  text <> "" && String.for_all (fun c -> c >= '0' && c <= '9') text
  && (text = "0" || text.[0] <> '0')

(* A number that an OCaml integer does not hold is none. *)
let decimal text = if is_decimal text then int_of_string_opt text else None

(* The bytes before the first space, and those after it when there is one. *)
let word_and_rest text =
  match String.index_opt text ' ' with
  | None -> text, None
  | Some at -> String.sub text 0 at, Some (String.sub text (at + 1) (String.length text - at - 1))

(* The fields of a line, separated by one space. One that starts with a quote goes on to the quote
   that closes it, whatever it holds. *)
let split rest =
  let length = String.length rest in
  let rec closing at =
    if at >= length then length
    else match rest.[at] with '"' -> at + 1 | '\\' -> closing (at + 2) | _ -> closing (at + 1) in
  let rec go fields start =
    let from = if start < length && rest.[start] = '"' then closing (start + 1) else start in
    match String.index_from_opt rest (min from length) ' ' with
    | None -> List.rev (String.sub rest start (length - start) :: fields)
    | Some at -> go (String.sub rest start (at - start) :: fields) (at + 1) in
  go [] 0

let event_of name fields =
  let wrong () = raise (Fault "wrong fields") in
  (* The fields are all looked at first: a malformed text is reported when nothing else is. *)
  let malformed = ref false in
  (* The string that a field is, whatever its length, or none when it is malformed. *)
  let string field =
    if not (String.starts_with ~prefix:"\"" field) then wrong ();
    let string = match value field with Some (V.String text) -> Some text | _ -> None in
    if Option.fold ~none:true ~some:(fun text -> String.length text > max_text) string then
      malformed := true;
    string in
  let text field = Option.value (string field) ~default:"" in
  let number field = match decimal field with Some n -> n | None -> wrong () in
  let keyword field = if is_keyword field then field else wrong () in
  let one_of table field =
    match List.assoc_opt field table with Some value -> value | None -> wrong () in
  (* A place is split from its end: its source may hold a colon. *)
  let split_place text =
    let from_one text = match decimal text with Some n when n >= 1 -> n | _ -> wrong () in
    match List.rev (String.split_on_char ':' text) with
    | column :: line :: (_ :: _ as source) when source <> [""] ->
        String.concat ":" (List.rev source), from_one line, from_one column
    | _ -> wrong () in
  let place field = if field = "-" then None else Option.map split_place (string field) in
  let range offset length = {offset = number offset; length = number length} in
  let operation = function
    | ["start"; environment] -> Start {environment = text environment}
    | ["run"; environment; start; arguments] ->
        Run {environment = text environment; start = number start; arguments = text arguments}
    | ["read-file"; environment; start; path] ->
        Read_file {environment = text environment; start = number start; path = text path}
    | ["read-bytes"; environment; start; path] ->
        Read_bytes {environment = text environment; start = number start; path = text path}
    | ["end"; environment; start] ->
        End {environment = text environment; start = number start}
    | ["sleep"; milliseconds] -> Sleep {milliseconds = number milliseconds}
    | _ -> wrong () in
  let outcome = function
    | ["started"; start] -> Started {start = number start}
    | ["exited"; status; from_out; out; from_err; err] ->
        Exited {status = number status; stdout = range from_out out; stderr = range from_err err}
    | ["signaled"; signal; from_out; out; from_err; err] ->
        Signaled {signal = number signal; stdout = range from_out out; stderr = range from_err err}
    | ["ok"; bytes] -> Read {bytes = number bytes}
    | ["ok"] -> Ok
    | ["error"; category; message] ->
        Error {category = keyword category; message = text message}
    | ["interrupted"] -> Interrupted
    | ["lost"] -> Lost
    | _ -> wrong () in
  let event =
    match name, fields with
    | "start", [scenario; namespace; test; backend] ->
        Start_of_run
          {scenario = text scenario; namespace = text namespace; test = text test;
           backend = text backend}
    | "refused", [message] -> Refused (text message)
    | "called", [] -> Called
    | "step-begin", [name] -> Step_begin (text name)
    | "step-end", [name; outcome] -> Step_end (text name, one_of step_outcomes outcome)
    | "log", [message] -> Log (text message)
    | "operation", ordinal :: more -> Operation (number ordinal, operation more)
    | "done", ordinal :: more -> Done (number ordinal, outcome more)
    | "soft-deadline", [] -> Soft_deadline
    | "returned", [] -> Returned_event
    | "error", [category; message; data; at] ->
        Error_event
          {category = keyword category; message = text message; data = text data; place = place at}
    | "frame", [kind; label; site] ->
        Frame {kind = one_of frame_kinds kind; label = text label; site = place site}
    | "frames-omitted", [count] -> Frames_omitted (number count)
    | "cause", [category; message; data; at] ->
        Cause
          {category = keyword category; message = text message; data = text data; place = place at}
    | "causes-omitted", [count] -> Causes_omitted (number count)
    | "limit", [limit] -> Limit (one_of limits limit)
    | "lost", [environment; start; diagnostic] ->
        Lost_event
          {environment = text environment; start = number start; diagnostic = text diagnostic}
    | "defect", [message] -> Defect (text message)
    | "end", [class_] -> End_of_run (one_of classes class_)
    | ( "start" | "refused" | "called" | "step-begin" | "step-end" | "log" | "operation" | "done"
      | "soft-deadline" | "returned" | "error" | "frame" | "frames-omitted" | "cause"
      | "causes-omitted" | "limit" | "lost" | "defect" | "end" ), _ -> wrong ()
    | _ -> raise (Fault "unknown event") in
  if !malformed then raise (Fault "malformed text");
  event

let read bytes =
  let foreign = Result.Error "not a test report" in
  match String.index_opt bytes '\n' with
  | None -> foreign
  | Some at ->
      let first = String.sub bytes 0 at in
      let skip = String.length version_start in
      if not (String.starts_with ~prefix:version_start first) then foreign
      else
        match String.sub first skip (at - skip) with
        | other when not (is_decimal other) -> foreign
        | other when other <> version -> Result.Error ("unknown report version " ^ other)
        | _ ->
            let event before line =
              let time, rest = word_and_rest line in
              match decimal time, rest with
              | Some time, Some rest ->
                  if time < before then raise (Fault "time goes back");
                  let name, fields = word_and_rest rest in
                  time, event_of name (Option.fold ~none:[] ~some:split fields)
              | _ -> raise (Fault "no time") in
            (* [ended] is the number of the first line after an end. *)
            let rec go number before events ended start =
              match String.index_from_opt bytes start '\n' with
              | None ->
                  let finished =
                    match events with (_, End_of_run _) :: _ -> true | _ -> false in
                  (match ended with
                   | Some number ->
                       Result.Error (Printf.sprintf "line %d: event after the end" number)
                   | None -> Result.Ok (List.rev events, finished))
              | Some stop ->
                  match event before (String.sub bytes start (stop - start)) with
                  | exception Fault message ->
                      Result.Error (Printf.sprintf "line %d: %s" number message)
                  | time, _ as read ->
                      let ended =
                        match ended, events with
                        | None, (_, End_of_run _) :: _ -> Some number
                        | _ -> ended in
                      go (number + 1) time (read :: events) ended (stop + 1) in
            go 2 0 [] None (at + 1)

(* Writing a report *)

type writer = {
  descriptor : Unix.file_descr;
  now : unit -> int;
  mutable last : int;
  mutable ended : bool;
  mutable writing : bool;
  mutable waiting : event list;
  mutable failure : exn option;
}

(* The system takes an event whole, unless it has no room for it: the next call says why. *)
let append descriptor bytes =
  let length = String.length bytes in
  let rec from at =
    match Unix.single_write_substring descriptor bytes at (length - at) with
    | count -> if at + count < length then from (at + count)
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> from at in
  from 0

let create descriptor ~now =
  append descriptor version_line;
  {descriptor; now; last = 0; ended = false; writing = false; waiting = []; failure = None}

(* A signal handler may write an event at any point of this function. While another event is being
   written, the event of the handler waits for the end of that one: neither lies inside the other,
   and the times never go back. After a failure every event fails: what the report holds is what
   was written before. *)
let rec write writer event =
  if writer.ended then invalid_arg "Test_report.write: the report has ended";
  Option.iter raise writer.failure;
  if writer.writing then writer.waiting <- writer.waiting @ [event]
  else begin
    writer.writing <- true;
    (match
       let time = max writer.last (writer.now ()) in
       let bytes = line ~time event in
       writer.last <- time;
       append writer.descriptor bytes
     with
     | () -> writer.writing <- false
     | exception failure ->
         (match failure with
          | Unix.Unix_error _ -> writer.failure <- Some failure
          | _ -> ());
         writer.writing <- false;
         raise failure);
    match event, writer.waiting with
    | End_of_run _, _ -> writer.ended <- true
    | _, [] -> ()
    | _, next :: more -> writer.waiting <- more; write writer next
  end
