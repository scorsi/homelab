(* The test host of the library on tests with parameters and on the shapes around them.

   Each case is a directory [tests/host-parameters/NAME] that holds a test namespace,
   [walk-test.sexp], and [report], the complete standard output expected of the host for it. The
   program starts itself again as the host of [lang_test.ml], with that directory as TESTS_ROOT,
   so that each case has the exit status and the streams of a host of its own.

   Two things of a report are not specified and are not compared: the indentation of the trace
   lines, which [report] leaves out, and the text that [MESSAGE] stands for in a line of [report],
   which may be any but the refusal of a test with parameters.

   Run from the project directory. *)

(* The name of each case, and the exit status expected of the host. *)
let cases =
  [ "pure", 0;
    "parameters", 1;
    "one-parameter", 1;
    "first-arglist", 1;
    "vector-arglists", 0;
    "vector-arglists-call", 1;
    "false-test-marker", 0;
    "kernel-only", 0;
    "kernel-only-call", 1;
    "not-a-function", 1 ]

let placeholder = "MESSAGE"
let refusal = "the test has parameters, which this host does not hand"

let read path = In_channel.with_open_bin path In_channel.input_all

(* The position of the first occurrence of [part] in [text]. *)
let find text part =
  let last = String.length text - String.length part in
  let rec from i =
    if i > last then None
    else if String.sub text i (String.length part) = part then Some i
    else from (i + 1) in
  from 0

let unindented line =
  let n = String.length line in
  let rec start i = if i < n && (line.[i] = ' ' || line.[i] = '\t') then start (i + 1) else i in
  let i = start 0 in
  let rest = String.sub line i (n - i) in
  if String.starts_with ~prefix:"in " rest || String.starts_with ~prefix:"expanding " rest then rest
  else line

let line_matches expected actual =
  match find expected placeholder with
  | None -> expected = actual
  | Some i ->
    let prefix = String.sub expected 0 i in
    let after = i + String.length placeholder in
    let suffix = String.sub expected after (String.length expected - after) in
    String.length actual > String.length prefix + String.length suffix
    && String.starts_with ~prefix actual
    && String.ends_with ~suffix actual
    && find actual refusal = None

let report_matches expected actual =
  let expected = String.split_on_char '\n' expected in
  let actual = List.map unindented (String.split_on_char '\n' actual) in
  List.equal line_matches expected actual

(* Run the host on [tests_root], its streams in the two files. *)
let host tests_root ~stdout ~stderr =
  let create path = Unix.openfile path [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL; Unix.O_CLOEXEC ] 0o600 in
  let out = create stdout and err = create stderr in
  let program = Sys.executable_name in
  let pid = Unix.create_process program [| program; tests_root; "modules" |] Unix.stdin out err in
  Unix.close out;
  Unix.close err;
  snd (Unix.waitpid [] pid)

let show_status = function
  | Unix.WEXITED n -> Printf.sprintf "exit status %d" n
  | Unix.WSIGNALED n -> Printf.sprintf "signal %d" n
  | Unix.WSTOPPED n -> Printf.sprintf "stopped by signal %d" n

(* Whether the case passes; what differs is printed. *)
let run_case (name, expected_status) =
  let root = "tests/host-parameters/" ^ name in
  let expected = read (root ^ "/report") in
  let stdout = name ^ ".stdout" and stderr = name ^ ".stderr" in
  let status = host root ~stdout ~stderr in
  let report = read stdout and errors = read stderr in
  let differences =
    (if status = Unix.WEXITED expected_status then []
     else [ Printf.sprintf "%s, expected exit status %d" (show_status status) expected_status ])
    @ (if errors = "" then [] else [ "standard error is not empty:\n" ^ errors ])
    @ (if report_matches expected report then []
       else [ "report expected:\n" ^ expected ^ "report of the host:\n" ^ report ]) in
  Sys.remove stdout;
  Sys.remove stderr;
  match differences with
  | [] -> Printf.printf "PASS: %s\n%!" name; true
  | _ ->
    Printf.printf "FAIL: %s\n" name;
    List.iter print_endline differences;
    flush Stdlib.stdout;
    false

let () =
  (* The walk of [lang_test.ml] is called here, in the process of a case only. *)
  Lang_test.taken_over := true;
  match Sys.argv with
  | [| _ |] ->
    let failures = List.length (List.filter (fun case -> not (run_case case)) cases) in
    Printf.printf "%d cases, %d failures\n" (List.length cases) failures;
    exit (if failures = 0 then 0 else 1)
  | _ -> Lang_test.main ()
