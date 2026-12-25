(* The tool as an engine that stands in, when it is started under the name hlab-build: it does
   what the plan beside it says, and judges nothing. *)

open Layout

(* The reason of a failure of the stand-in itself. *)
exception Own of string

let own format = Printf.ksprintf (fun reason -> raise (Own reason)) format

type report = Empty_outputs | Consumer | Different_labels | More_labels | No_target

type step =
  | Record of string
  | Say_output of string
  | Say_error of string
  | Replace_private of string
  | Report of report
  | Signal of int
  | Exit of int

(* The plan. It is read whole before any of its lines is done, and its reasons are those of the
   box (test-testkit/docs/box.md). *)

let keys = [ "record"; "say-output"; "say-error"; "replace-private"; "report"; "signal"; "exit" ]

let parse plan text =
  let wrong number format =
    Printf.ksprintf (fun reason -> own "%s:%d: %s" plan number reason) format
  in
  let absolute number path =
    if String.starts_with ~prefix:"/" path then path else wrong number "not an absolute path"
  in
  let step number key value =
    match key with
    | "record" -> Record (absolute number value)
    | "say-output" -> Say_output value
    | "say-error" -> Say_error value
    | "replace-private" -> Replace_private (absolute number value)
    | "report" ->
        Report
          (match value with
           | "empty-outputs" -> Empty_outputs
           | "consumer" -> Consumer
           | "different-labels" -> Different_labels
           | "more-labels" -> More_labels
           | "no-target" -> No_target
           | _ -> wrong number "unknown report case: %s" value)
    | "signal" ->
        if value = "SIGTERM" then Signal Sys.sigterm else wrong number "unknown signal: %s" value
    | "exit" -> (
        let digits = String.for_all (function '0' .. '9' -> true | _ -> false) value in
        match int_of_string_opt value with
        | Some status when digits && status <= 255 -> Exit status
        | _ -> wrong number "not a status from 0 to 255")
    | _ -> wrong number "unknown key: %s" key
  in
  let line number text =
    match String.index_opt text ' ' with
    | Some space ->
        let after = space + 1 in
        step number (String.sub text 0 space)
          (String.sub text after (String.length text - after))
    | None when List.mem text keys -> wrong number "not a key, a space and a value: %s" text
    | None -> wrong number "unknown key: %s" text
  in
  let rec read number = function
    | [] | [ "" ] -> wrong (max 1 (number - 1)) "the plan ends with neither exec nor exit"
    | text :: rest -> (
        match line number text with
        | Exit _ as last ->
            if rest <> [] && rest <> [ "" ] then
              wrong (number + 1) "a line after the last exec or exit";
            [ last ]
        | step -> step :: read (number + 1) rest)
  in
  read 1 (String.split_on_char '\n' text)

(* The start: "artifacts", options with their values, then labels. *)

type start = { arguments : string list; options : (string * string) list; labels : string list }

let read_start arguments =
  let rec read options = function
    | [ option ] when String.starts_with ~prefix:"--" option -> own "no value for %s" option
    | option :: value :: rest when String.starts_with ~prefix:"--" option ->
        read ((option, value) :: options) rest
    | labels -> { arguments; options; labels }
  in
  match arguments with
  | "artifacts" :: rest -> read [] rest
  | _ -> own "expected artifacts"

let value start option =
  match List.filter (fun (name, _) -> name = option) start.options with
  | [ (_, value) ] -> value
  | [] -> own "missing %s" option
  | _ -> own "%s is given twice" option

let report_path start = value start "--emit"
let private_directory start = Filename.dirname (report_path start)

(* What the plan needs of the start is there before any line is done. *)
let check start = function
  | Record _ | Replace_private _ -> ignore (report_path start)
  | Report case ->
      ignore (report_path start);
      ignore (value start "--consumer");
      if case = Different_labels && start.labels = [] then own "no label to replace"
  | Say_output _ | Say_error _ | Signal _ | Exit _ -> ()

(* The lines. A file that the stand-in makes is new, and has its mode whatever the mask is. *)

let create path bytes = Store_tool.create_file path 0o644 bytes

let record path start =
  let variables = List.sort String.compare (Array.to_list (Unix.environment ())) in
  let input = Unix.read Unix.stdin (Bytes.create 65536) 0 65536 in
  let directory =
    match Unix.stat (private_directory start) with
    | { st_kind = S_DIR; st_perm; _ } -> Printf.sprintf "%o" st_perm
    | _ -> own "%s is not a directory" (private_directory start)
    | exception Unix.Unix_error (ENOENT, _, _) -> "absent"
  in
  let lines =
    List.map (( ^ ) "argument ") start.arguments
    @ List.map (( ^ ) "environment ") variables
    @ [ "input " ^ string_of_int input; "report-directory " ^ directory ]
  in
  create path (String.concat "" (List.map (fun line -> line ^ "\n") lines))

let replace_private aside start =
  let directory = private_directory start in
  (* A rename would take the place of an empty directory without a word. *)
  (match Unix.lstat aside with
   | _ -> own "%s exists" aside
   | exception Unix.Unix_error (ENOENT, _, _) -> ());
  create (Filename.concat directory "owned") "";
  Unix.rename directory aside;
  Unix.mkdir directory 0o700;
  Unix.chmod directory 0o700;
  create (Filename.concat directory "sentinel") "foreign"

(* build-engine/docs/formats.md, "Artifact report": header(7, 1), the consumer, the targets
   sorted by label, each once, with their producer and no artifact. *)
let encode consumer labels =
  let target label =
    str label ^ u8 1 ^ str "ocaml" ^ str "x86_64-unknown-linux-gnu" ^ list []
  in
  "HBLD" ^ u8 7 ^ u8 1 ^ str consumer
  ^ list (List.map target (List.sort_uniq String.compare labels))

let report case start =
  let consumer = value start "--consumer" in
  let unexpected = "build-cli:unexpected" in
  create (report_path start)
    (match case with
     | Empty_outputs -> encode consumer start.labels
     | Consumer -> encode "other" start.labels
     | Different_labels -> encode consumer (unexpected :: List.tl (List.rev start.labels))
     | More_labels -> encode consumer (unexpected :: start.labels)
     | No_target -> encode consumer [])

(* The signal is taken as by a program that neither ignores nor blocks it. *)
let signal number =
  Sys.set_signal number Sys.Signal_default;
  ignore (Unix.sigprocmask SIG_UNBLOCK [ number ]);
  Unix.kill (Unix.getpid ()) number

let rec perform start = function
  | [] -> assert false (* a plan that was read ends with exit *)
  | Exit status :: _ -> status
  | step :: rest ->
      (match step with
       | Record path -> record path start
       | Say_output text -> print_endline text
       | Say_error text -> prerr_endline text
       | Replace_private aside -> replace_private aside start
       | Report case -> report case start
       | Signal number -> signal number
       | Exit _ -> ());
      perform start rest

let read_plan path =
  try In_channel.with_open_bin path In_channel.input_all
  with Sys_error message ->
    (* The message of an open that fails starts with the path. *)
    let prefix = path ^ ": " in
    let from = if String.starts_with ~prefix message then String.length prefix else 0 in
    own "no plan: %s" (String.sub message from (String.length message - from))

let name = "hlab-build"

(* The status with which the stand-in that was started by [path] ends. *)
let run path arguments =
  let plan = name ^ ".plan" in
  let failed reason =
    prerr_endline (name ^ ": " ^ reason);
    125
  in
  try
    let steps = parse plan (read_plan (Filename.concat (Filename.dirname path) plan)) in
    let start = read_start arguments in
    List.iter (check start) steps;
    perform start steps
  with
  | Own reason | Sys_error reason -> failed reason
  | Unix.Unix_error (error, call, argument) ->
      failed ((if argument = "" then call else argument) ^ ": " ^ Unix.error_message error)
