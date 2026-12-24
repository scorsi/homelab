module B = Sexp_budget
module E = Sexp_eval
module C = Sexp_eval.Capability
module N = Sexp_number
module R = Test_report
module V = Sexp_value

exception Lost of { environment : string; start : int; diagnostic : string }

type session = {
  budget : B.t;
  opened : Test_backend.opened;
  report : R.writer;
  now : unit -> int;
  soft_deadline_ms : int;
  grace_ms : int;
  staging : string;
  streams : string -> Unix.file_descr * Unix.file_descr;
  mutable came : bool;  (* the soft deadline *)
  mutable lost : bool;  (* an environment was: the soft deadline comes no more *)
  mutable operations : int;
  mutable starts : int;
  mutable staged : int;
  mutable steps : string list;  (* those in progress, the innermost first *)
  mutable made : C.t list;
}

(* A started environment. [handed] is its capability and those of its directories. *)
type started = {
  session : session;
  name : string;
  start : int;
  held : Test_backend.environment;
  mutable handed : C.t list;
}

type C.resource +=
  | Environment of session * string
  | Started of started
  | Directory of started * string
  | Log of session
  | Clock of session

let session ~budget ~opened ~report ~now ~soft_deadline_ms ~grace_ms ~staging ~streams =
  {budget; opened; report; now; soft_deadline_ms; grace_ms; staging; streams; came = false;
   lost = false; operations = 0; starts = 0; staged = 0; steps = []; made = []}

let capability session name resource =
  let made = C.create ~name resource in
  session.made <- made :: session.made;
  made

let environment session name =
  C.value (capability session ("environment " ^ name) (Environment (session, name)))

let log session = C.value (capability session "log" (Log session))
let clock session = C.value (capability session "clock" (Clock session))
let revoke_all session = List.iter C.revoke session.made

(* The soft deadline *)

let soft_deadline session =
  if not (session.came || session.lost) then begin
    session.came <- true;
    R.write session.report R.Soft_deadline;
    B.cancel session.budget ~grace_ms:(float_of_int session.grace_ms)
  end

let soft_deadline_came session = session.came

(* Errors *)

(* What a message shows is bounded by what it is made of: this budget never runs out, so that no
   limit is met between the two events of an operation. *)
let unlimited =
  B.start ~now:(fun () -> 0.) ~time_ms:infinity ~memory_bytes:infinity ~max_depth:max_int

let quoted text = Sexp_printer.to_string unlimited (V.String text)
let keyword name = V.Keyword { V.namespace = None; name }
let integer n = V.Number (N.of_int n)

let map entries =
  List.fold_left (fun map (name, value) -> V.Map.add unlimited (keyword name) value map)
    V.Map.empty entries

(* A name of the system need not be text. *)
let readable text =
  if String.is_valid_utf_8 text then text
  else String.map (fun c -> if c < '\x80' then c else '?') text

let error ?(data = []) category fmt =
  Printf.ksprintf (fun message -> E.error ~category ~data:(map data) message) fmt

let refuse category fmt =
  Printf.ksprintf (fun text -> raise (E.Raised (error category "%s" text))) fmt
let invalid name fmt = Printf.ksprintf (fun text -> refuse "test/invalid" "%s: %s" name text) fmt

(* The kind of an argument *)

let type_name = function
  | V.Nil -> "nil"
  | V.Bool _ -> "boolean"
  | V.Number (N.Integer _) -> "integer"
  | V.Number (N.Ratio _) -> "ratio"
  | V.Number (N.Double _) -> "double"
  | V.String _ -> "string"
  | V.Keyword _ -> "keyword"
  | V.Symbol _ -> "symbol"
  | V.List _ -> "list"
  | V.Vector _ -> "vector"
  | V.Map _ -> "map"
  | V.Set _ -> "set"
  | V.Function _ -> "function"
  | V.Error _ -> "error"
  | V.Opaque x -> V.Opaque.name (V.Opaque.kind_of x)

let expected name n what got =
  refuse "type" "%s: argument %d: expected %s, got %s" name n what got

let string_of name n = function
  | V.String text -> text
  | x -> expected name n "a string" (type_name x)
let map_of name n = function
  | V.Map (map, _) -> map
  | x -> expected name n "a map" (type_name x)

let keyword_of name n = function
  | V.Keyword keyword -> keyword
  | x -> expected name n "a keyword" (type_name x)

let integer_of name n = function
  | V.Number (N.Integer number) -> number
  | x -> expected name n "an integer" (type_name x)

let is_capability = function
  | V.Opaque x -> V.Opaque.name (V.Opaque.kind_of x) = "capability"
  | _ -> false

(* What a capability of the kind that [take] accepts holds. One that is revoked says so, whatever
   its kind: nothing else can be known of it. *)
let held e name n what take x =
  if not (is_capability x) then expected name n what (type_name x);
  match take (C.check e x) with
  | Some resource -> resource
  | None -> expected name n what (Sexp_printer.to_string unlimited x)

let environment_of e name n =
  held e name n "an environment" (function Environment (s, name) -> Some (s, name) | _ -> None)

let started_of e name n =
  held e name n "a started environment" (function Started started -> Some started | _ -> None)

let log_of e name n = held e name n "the log" (function Log session -> Some session | _ -> None)
let clock_of e name n = held e name n "the clock" (function Clock s -> Some s | _ -> None)

(* The value of an argument *)

let max_wait_ms = 86_400_000

let wait_of name what number =
  match N.Integer.to_int number with
  | Some ms when ms >= 1 && ms <= max_wait_ms -> ms
  | _ ->
      invalid name "the %s is %s ms, not from 1 to %d" what
        (N.Integer.to_decimal unlimited number) max_wait_ms

let timeout_of name = wait_of name "timeout"

let check_path name path =
  if not (Test_declaration.is_environment_path path) then
    invalid name "%s is not an environment path" (quoted path)

(* Operations that wait *)

(* Why an operation did not give its result. *)
type stop =
  | Fault of V.error
  | Out_of_time
  | Gone of { environment : string; start : int; diagnostic : string }

(* A system call is made again when a signal, that of the soft deadline, interrupted it. *)
let rec uninterrupted call =
  try call () with Unix.Unix_error (Unix.EINTR, _, _) -> uninterrupted call

let rec wait_until time =
  let left = time -. Test_linux.monotonic_time () in
  if left > 0. then begin
    (try ignore (Unix.select [] [] [] left) with Unix.Unix_error (Unix.EINTR, _, _) -> ());
    wait_until time
  end

(* An operation that ends for the soft deadline says that it came, whether its signal did or not,
   once the clock reads it: the backend was given a little less, at most a millisecond. *)
let rec meet_soft_deadline session =
  if session.came || session.now () >= session.soft_deadline_ms then soft_deadline session
  else begin
    wait_until (Test_linux.monotonic_time () +. 0.0001);
    meet_soft_deadline session
  end

(* [operate session operation ms ~late work] writes that an operation begins, does [work] until
   its own end, [ms] from now, or until the soft deadline when it comes first, and writes how it
   ended. [work] gives the outcome and what makes the result, which may meet a limit of the
   evaluation: the operation then has no end in the report. [late] is what the operation gives at
   its own end. *)
let operate session operation ms ~late work =
  (* A cancellation that was asked for is met before anything begins. *)
  B.check session.budget;
  (* Read before the clock of the session: whatever time passes between the two, the end is never
     past the soft deadline. *)
  let called = Test_linux.monotonic_time () in
  let own_end = called +. (float_of_int ms /. 1000.) in
  let in_grace = B.cancelled session.budget in
  (* The clock counts whole milliseconds: one less is never past the deadline. *)
  let left = float_of_int (session.soft_deadline_ms - session.now () - 1) /. 1000. in
  let soft_end = if in_grace then infinity else called +. left in
  session.operations <- session.operations + 1;
  let ordinal = session.operations in
  let finish outcome = R.write session.report (R.Done (ordinal, outcome)) in
  R.write session.report (R.Operation (ordinal, operation));
  let ended =
    match work ~until:(Float.min own_end soft_end) with
    | Error Out_of_time when not (soft_end <= own_end || (session.came && not in_grace)) -> late ()
    | ended -> ended in
  match ended with
  | Ok (outcome, result) ->
      (match result () with
       | value -> finish outcome; value
       (* The operation was done: its result is made again, under the grace, before it is said. *)
       | exception B.Cancelled -> ignore (result ()); finish outcome; raise B.Cancelled)
  | Error (Fault error) ->
      let category = Sexp_printer.to_string unlimited (V.Keyword error.V.category) in
      finish (R.Error {category; message = error.V.message});
      raise (E.Raised error)
  | Error Out_of_time ->
      meet_soft_deadline session;
      finish R.Interrupted;
      B.check session.budget;
      raise B.Cancelled
  | Error (Gone {environment; start; diagnostic}) ->
      session.lost <- true;
      finish R.Lost;
      R.write session.report (R.Lost_event {environment; start; diagnostic});
      raise (Lost {environment; start; diagnostic})

let timed_out name ms () =
  Error
    (Fault
       (error "test/timeout" "%s: not done after %d ms" name ms
          ~data:["operation", V.String name; "timeout-ms", integer ms]))

(* What a call of a backend gave. [refused] is the error of a refusal that the operation has. *)
let answer ~environment ~start ~refused = function
  | Ok value -> Ok value
  | Error Test_backend.Expired -> Error Out_of_time
  | Error (Test_backend.Lost diagnostic) ->
      Error (Gone {environment; start; diagnostic = readable diagnostic})
  | Error (Test_backend.Refused refusal) ->
      match refused refusal with
      | Some error -> Error (Fault error)
      | None -> failwith "the backend gave a refusal that the call does not have"

let on started ~refused = answer ~environment:started.name ~start:started.start ~refused
let nothing_refused _ = None
let nil () = V.Nil

(* start *)

let is_inside path other = String.starts_with ~prefix:(other ^ "/") path

(* The directories passed to a start, by their paths there. *)
let passed e directories =
  let entry = function
    | V.String path, value when is_capability value ->
        (match C.check e value with
         | Directory (started, there) -> Some (path, started, there)
         | _ -> None)
    | _ -> None in
  let entry binding =
    match entry binding with
    | Some passed -> passed
    | None -> invalid "start" "directories: expected a map from paths to directories" in
  let entries = List.map entry (V.Map.bindings unlimited directories) in
  let paths = List.map (fun (path, _, _) -> path) entries in
  List.iter (check_path "start") paths;
  if List.mem "." paths then invalid "start" "\".\" is the root of the environment";
  List.iter
    (fun path ->
      match List.find_opt (is_inside path) paths with
      | Some other -> invalid "start" "%s lies inside %s" (quoted path) (quoted other)
      | None -> ())
    paths;
  entries

(* A copy of each directory, for the backend to take. *)
let rec stage session ~until = function
  | [] -> Ok []
  | (path, started, there) :: more ->
      let (let*) = Result.bind in
      session.staged <- session.staged + 1;
      let into = Filename.concat session.staging (string_of_int session.staged) in
      let shown = Printf.sprintf "%s of %s#%d" there started.name started.start in
      let refused = function
        | Test_backend.No_directory ->
            Some (error "test/no-directory" "start: %s is not a directory" shown)
        | Test_backend.Not_copied entry ->
            Some
              (error "test/not-copied"
                 "start: %s holds %s, which is neither a file, a directory nor a symbolic link"
                 shown (quoted (readable entry)))
        | Test_backend.No_access entry ->
            Some
              (error "test/no-access" "start: %s holds %s, which its permissions close" shown
                 (quoted (readable entry)))
        | _ -> None in
      let* () = on started ~refused (started.held.Test_backend.export there ~into ~until) in
      let* staged = stage session ~until more in
      Ok ((path, into) :: staged)

let start e environment directories timeout =
  let session, name = environment_of e "start" 1 environment in
  let directories = map_of "start" 2 directories in
  let timeout = integer_of "start" 3 timeout in
  let directories = passed e directories in
  let ms = timeout_of "start" timeout in
  let start = session.starts + 1 in
  let refused = function
    | Test_backend.Exists path ->
        Some (error "test/exists" "start: %s is in the contents of the environment" (quoted path))
    | _ -> None in
  operate session (R.Start {environment = name}) ms ~late:(timed_out "start" ms) (fun ~until ->
      let (let*) = Result.bind in
      let* directories = stage session ~until directories in
      let* held =
        answer ~environment:name ~start ~refused
          (session.opened.Test_backend.start ~name ~directories ~until) in
      session.starts <- start;
      let started = {session; name; start; held; handed = []} in
      let made =
        capability session (Printf.sprintf "started %s#%d" name start) (Started started) in
      started.handed <- [made];
      Ok (R.Started {start}, fun () -> C.value made))

(* end *)

let end_ e started timeout =
  let started = started_of e "end" 1 started in
  let ms = timeout_of "end" (integer_of "end" 2 timeout) in
  List.iter C.revoke started.handed;
  let operation = R.End {environment = started.name; start = started.start} in
  operate started.session operation ms ~late:(timed_out "end" ms) (fun ~until ->
      on started ~refused:nothing_refused (started.held.Test_backend.stop ~until)
      |> Result.map (fun () -> R.Ok, nil))

(* run *)

let max_string = 1_048_576

let command_keys = [":arguments"; ":directory"; ":environment"; ":input"]

let command_of command =
  let invalid fmt = invalid "run" fmt in
  let keys, values =
    List.split
      (List.map
         (fun (key, value) -> Sexp_printer.to_string unlimited key, value)
         (V.Map.bindings unlimited command)) in
  let string = function V.String text -> Some text | _ -> None in
  (* Every item, or none when one is of another kind. *)
  let all take items =
    let taken = List.map take items in
    if List.for_all Option.is_some taken then Some (List.filter_map Fun.id taken) else None in
  let expect key what = function
    | Some value -> value
    | None -> invalid "%s: expected %s" key what in
  match keys, values with
  | keys, [arguments; directory; environment; input] when keys = command_keys ->
      let arguments =
        expect ":arguments" "a vector of strings"
          (match arguments with
           | V.Vector (items, _) -> all string (V.Vector.to_list unlimited items)
           | _ -> None) in
      let directory = expect ":directory" "a string" (string directory) in
      let environment =
        expect ":environment" "a map from strings to strings"
          (match environment with
           | V.Map (map, _) ->
               all
                 (function V.String name, V.String value -> Some (name, value) | _ -> None)
                 (V.Map.bindings unlimited map)
           | _ -> None) in
      let input =
        expect ":input" "a string or nil"
          (match input with V.Nil -> Some "" | V.String text -> Some text | _ -> None) in
      if arguments = [] then invalid ":arguments is empty";
      List.iter
        (fun (name, _) ->
          if name = "" || String.contains name '=' then
            invalid "%s is not the name of an environment variable" (quoted name))
        environment;
      List.iter
        (fun (key, texts) ->
          if List.exists (fun text -> String.contains text '\000') texts then
            invalid "%s holds a NUL character" key)
        [":arguments", arguments; ":directory", [directory];
         ":environment", List.concat_map (fun (name, value) -> [name; value]) environment;
         ":input", [input]];
      if String.length input > max_string then
        invalid ":input has %d bytes, more than %d" (String.length input) max_string;
      check_path "run" directory;
      {Test_backend.arguments; directory; environment; input}
  | _ -> invalid "command: expected exactly :arguments, :directory, :environment and :input"

let size descriptor = (Unix.fstat descriptor).Unix.st_size

(* What a command wrote to a stream file, when a string may hold it. *)
let stream budget descriptor { R.offset; length } =
  if length > max_string then V.Nil
  else begin
    B.reserve budget (float_of_int length);
    let bytes = uninterrupted (fun () -> Test_linux.read_at descriptor ~offset ~length) in
    if String.is_valid_utf_8 bytes then V.String bytes else V.Nil
  end

let run e started command timeout =
  let started = started_of e "run" 1 started in
  let command = map_of "run" 2 command in
  let timeout = integer_of "run" 3 timeout in
  let command = command_of command in
  let ms = timeout_of "run" timeout in
  let session = started.session in
  let vector =
    V.Vector.of_list session.budget
      (List.map (fun text -> V.String text) command.Test_backend.arguments) in
  let arguments = Sexp_printer.to_string session.budget (V.Vector (vector, V.no_annotation)) in
  let program = List.hd command.Test_backend.arguments in
  let refused = function
    | Test_backend.Not_started message ->
        Some
          (error "test/not-started" "run: %s: %s" (quoted program) (readable message)
             ~data:["program", V.String program])
    | _ -> None in
  let operation = R.Run {environment = started.name; start = started.start; arguments} in
  operate session operation ms ~late:(timed_out "run" ms) (fun ~until ->
      let stdout, stderr = session.streams started.name in
      let from_out = size stdout and from_err = size stderr in
      on started ~refused (started.held.Test_backend.run command ~stdout ~stderr ~until)
      |> Result.map (fun ending ->
          let range descriptor offset = {R.offset; length = size descriptor - offset} in
          let out = range stdout from_out and err = range stderr from_err in
          let outcome, exit, signal =
            match ending with
            | Test_backend.Exited status ->
                R.Exited {status; stdout = out; stderr = err}, integer status, V.Nil
            | Test_backend.Signaled signal ->
                R.Signaled {signal; stdout = out; stderr = err}, V.Nil, integer signal in
          outcome, fun () ->
            let stdout = stream session.budget stdout out in
            let stderr = stream session.budget stderr err in
            V.Map
              ( map
                  ["exit", exit; "signal", signal; "stdout", stdout; "stderr", stderr;
                   "stdout-bytes", integer out.R.length; "stderr-bytes", integer err.R.length],
                V.no_annotation )))

(* read-file and read-bytes *)

let hexadecimal budget bytes =
  B.reserve budget (float_of_int (2 * String.length bytes));
  String.init (2 * String.length bytes) (fun at ->
      let byte = Char.code bytes.[at / 2] in
      "0123456789abcdef".[if at land 1 = 0 then byte lsr 4 else byte land 15])

let read e name started path timeout ~operation ~result =
  let started = started_of e name 1 started in
  let path = string_of name 2 path in
  let timeout = integer_of name 3 timeout in
  check_path name path;
  if path = "." then invalid name "\".\" is not a file";
  let ms = timeout_of name timeout in
  let shown = quoted path in
  let refused = function
    | Test_backend.No_file -> Some (error "test/no-file" "%s: %s does not exist" name shown)
    | Test_backend.Not_a_file ->
        Some (error "test/not-a-file" "%s: %s is not a regular file" name shown)
    | Test_backend.No_access _ ->
        Some (error "test/no-access" "%s: %s is closed by its permissions" name shown)
    | Test_backend.Too_large bytes ->
        Some
          (error "test/too-large" "%s: %s has %d bytes, more than %d" name shown bytes max_string
             ~data:["bytes", integer bytes])
    | _ -> None in
  let operation = operation ~environment:started.name ~start:started.start ~path in
  operate started.session operation ms ~late:(timed_out name ms) (fun ~until ->
      Result.bind
        (on started ~refused (started.held.Test_backend.read path ~max:max_string ~until))
        (fun bytes ->
          result started.session.budget shown bytes
          |> Result.map (fun value -> R.Read {bytes = String.length bytes}, value)))

let read_file e started path timeout =
  read e "read-file" started path timeout
    ~operation:(fun ~environment ~start ~path -> R.Read_file {environment; start; path})
    ~result:(fun _ shown bytes ->
      if String.is_valid_utf_8 bytes then Ok (fun () -> V.String bytes)
      else Error (Fault (error "test/not-text" "read-file: %s is not valid UTF-8" shown)))

let read_bytes e started path timeout =
  read e "read-bytes" started path timeout
    ~operation:(fun ~environment ~start ~path -> R.Read_bytes {environment; start; path})
    ~result:(fun budget _ bytes -> Ok (fun () -> V.String (hexadecimal budget bytes)))

(* directory *)

let directory e started path =
  let started = started_of e "directory" 1 started in
  let path = string_of "directory" 2 path in
  check_path "directory" path;
  let name = Printf.sprintf "directory %s#%d:%s" started.name started.start path in
  let made = capability started.session name (Directory (started, path)) in
  started.handed <- made :: started.handed;
  C.value made

(* The log and the steps *)

let write_log e log message =
  let session = log_of e "log" 1 log in
  R.write session.report (R.Log (string_of "log" 2 message));
  V.Nil

let check_step name step =
  if step = "" || String.length step > 255 then
    invalid name "the name of a step has 1 to 255 bytes"

let begin_step e log step =
  let session = log_of e "begin-step" 1 log in
  let step = string_of "begin-step" 2 step in
  check_step "begin-step" step;
  session.steps <- step :: session.steps;
  R.write session.report (R.Step_begin step);
  V.Nil

let end_step e log step outcome =
  let session = log_of e "end-step" 1 log in
  let step = string_of "end-step" 2 step in
  let outcome = keyword_of "end-step" 3 outcome in
  check_step "end-step" step;
  let outcome =
    match outcome with
    | { V.namespace = None; name = "returned" } -> R.Returned
    | { V.namespace = None; name = "raised" } -> R.Raised
    | _ -> invalid "end-step" "expected :returned or :raised" in
  match session.steps with
  | [] -> refuse "test/step" "end-step: no step is in progress"
  | innermost :: _ when innermost <> step ->
      refuse "test/step" "end-step: %s is not the step in progress, which is %s" (quoted step)
        (quoted innermost)
  | _ :: outer ->
      session.steps <- outer;
      R.write session.report (R.Step_end (step, outcome));
      V.Nil

(* The clock *)

let now e clock =
  let session = clock_of e "now" 1 clock in
  integer
    (if session.came then session.soft_deadline_ms
     else min (session.now ()) session.soft_deadline_ms)

let sleep e clock duration =
  let session = clock_of e "sleep" 1 clock in
  let ms = wait_of "sleep" "duration" (integer_of "sleep" 2 duration) in
  operate session (R.Sleep {milliseconds = ms}) ms
    ~late:(fun () -> Ok (R.Ok, nil))
    (fun ~until -> wait_until until; Error Out_of_time)

(* The interface *)

(* The evaluator checks the counts before the call. *)
let one name call =
  { E.name; arities = [E.Exactly 1];
    call = (fun e -> function [a] -> call e a | _ -> invalid_arg name) }

let two name call =
  { E.name; arities = [E.Exactly 2];
    call = (fun e -> function [a; b] -> call e a b | _ -> invalid_arg name) }

let three name call =
  { E.name; arities = [E.Exactly 3];
    call = (fun e -> function [a; b; c] -> call e a b c | _ -> invalid_arg name) }

let interface =
  { E.namespace = "test.native";
    natives =
      [three "start" start; two "end" end_; three "run" run; three "read-file" read_file;
       three "read-bytes" read_bytes; two "directory" directory; two "log" write_log;
       two "begin-step" begin_step; three "end-step" end_step; one "now" now; two "sleep" sleep] }
