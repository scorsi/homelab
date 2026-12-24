open Test_report

let passed = ref 0
let failed = ref 0

let test name run =
  match run () with
  | () ->
    incr passed;
    Printf.printf "PASS %s\n%!" name
  | exception failure ->
    incr failed;
    Printf.eprintf "FAIL %s: %s\n%!" name (Printexc.to_string failure)

let check description holds = if not holds then failwith description

let text expected actual =
  if expected <> actual then failwith (Printf.sprintf "expected %S, got %S" expected actual)

let equal_bytes expected actual =
  if expected <> actual then
    failwith (Printf.sprintf "bytes differ (expected %d, got %d)" (String.length expected)
      (String.length actual))

let hex_digit = function
  | '0' .. '9' as digit -> Char.code digit - Char.code '0'
  | 'a' .. 'f' as digit -> Char.code digit - Char.code 'a' + 10
  | digit -> failwith (Printf.sprintf "invalid lowercase hexadecimal digit %C" digit)

let unhex = function
  | "-" -> ""
  | hex ->
    let length = String.length hex in
    check "hex field must be nonempty and have even length" (length > 0 && length mod 2 = 0);
    String.init (length / 2) (fun i ->
      Char.chr ((hex_digit hex.[2 * i] lsl 4) lor hex_digit hex.[2 * i + 1]))

let count text =
  match int_of_string_opt text with
  | Some n when n >= 0 && string_of_int n = text -> n
  | _ -> failwith "expected a canonical nonnegative decimal count"

let valid_name name =
  name <> "" && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) name

let read_vectors file convert =
  let contents = In_channel.with_open_bin (Filename.concat "tests/vectors" file) In_channel.input_all in
  check "vector file is empty" (contents <> "");
  let lines =
    match List.rev (String.split_on_char '\n' contents) with
    | "" :: lines -> List.rev lines
    | _ -> failwith "missing final LF"
  in
  let previous = ref "" in
  List.mapi (fun index line ->
    try
      match String.split_on_char '\t' line with
      | name :: fields ->
        check "invalid vector name" (valid_name name);
        check "vector names are not in strictly increasing bytewise order"
          (String.compare !previous name < 0);
        previous := name;
        name, convert fields
      | [] -> failwith "missing vector name"
    with Failure message -> failwith (Printf.sprintf "line %d: %s" (index + 1) message)
  ) lines

let check_vectors file convert check_vector =
  let rows = ref [] in
  test file (fun () -> rows := read_vectors file convert);
  List.iter (fun (name, row) -> test name (fun () -> check_vector name row)) !rows

let accepted_fields = function
  | [bytes; number; ("finished" | "unfinished" as ended)] when bytes <> "-" ->
    unhex bytes, count number, ended = "finished"
  | _ -> failwith "expected a nonempty byte field, a count and finished or unfinished"

let refused_fields = function
  | [bytes; message] ->
    check "message must be nonempty UTF-8 without a tab or LF"
      (message <> "" && String.is_valid_utf_8 message
        && not (String.contains message '\t' || String.contains message '\n'));
    unhex bytes, message
  | _ -> failwith "expected a byte field and a message"

let escapes = "\"\\\n\t\r" ^
  (List.init 32 Fun.id |> List.filter (fun code -> not (List.mem code [9; 10; 13]))
    |> List.map (fun code -> String.make 1 (Char.chr code)) |> String.concat "") ^ "\x7f"

let mixed_utf8 = "\xc3\xa9\xe2\x82\xac\xf0\x9f\x98\x80"
let ellipsis = "\xe2\x80\xa6"
let over_bound_utf8 = String.make 4092 'x' ^ "\xf0\x9f\x98\x80z"
let place_prefix = "source:part:"
let place_source count = place_prefix ^ String.make count 's'
let error_at place =
  Error_event { category = ":type"; message = "error"; data = "{}"; place = Some place }
let cause_at place =
  Cause { category = ":type"; message = "cause"; data = "{}"; place = Some place }
let short_report = [0, Called; 1, Log "a b\n"; 2, End_of_run Pass]
let version = "test-report 1\n"

let boundary_event large name =
  let max = 4_611_686_018_427_387_903 in
  let number = if large then max else 0 in
  let positive = if large then max else 1 in
  let long = String.make 4096 'x' in
  let choose small = if large then long else small in
  let message = choose "" and environment = choose "a" in
  let place =
    if large then Some (String.make 4056 's', max, max) else None in
  let category = if large then ":test/failure" else ":a" in
  let data = if large then "{:a \"" ^ String.make 4089 'x' ^ "\"}" else "{}" in
  let arguments = if large then "[\"" ^ String.make 4092 'x' ^ "\"]" else "[]" in
  let stream = { offset = number; length = number } in
  let event =
    match name with
    | "start" ->
      Start_of_run { scenario = choose "a:b"; namespace = choose "a.b"; test = choose "t";
        backend = choose "a" }
    | "refused" -> Refused message
    | "called" -> Called
    | "step-begin" -> Step_begin message
    | "step-end" -> Step_end (message, if large then Raised else Returned)
    | "log" -> Log message
    | "operation-start" -> Operation (positive, Start { environment })
    | "operation-run" -> Operation (positive, Run { environment; start = positive; arguments })
    | "operation-read-file" ->
      Operation (positive, Read_file { environment; start = positive; path = choose "." })
    | "operation-read-bytes" ->
      Operation (positive, Read_bytes { environment; start = positive; path = choose "." })
    | "operation-end" -> Operation (positive, End { environment; start = positive })
    | "operation-sleep" -> Operation (positive, Sleep { milliseconds = number })
    | "done-started" -> Done (positive, Started { start = positive })
    | "done-exited" -> Done (positive, Exited { status = number; stdout = stream; stderr = stream })
    | "done-signaled" ->
      Done (positive, Signaled { signal = positive; stdout = stream; stderr = stream })
    | "done-ok-bytes" -> Done (positive, Read { bytes = number })
    | "done-ok-unit" -> Done (positive, Ok)
    | "done-error" -> Done (positive, Error { category; message })
    | "done-interrupted" -> Done (positive, Interrupted)
    | "done-lost" -> Done (positive, Lost)
    | "soft-deadline" -> Soft_deadline
    | "returned" -> Returned_event
    | "error" -> Error_event { category; message; data; place }
    | "frame" -> Frame { kind = (if large then Expansion else Call); label = message; site = place }
    | "frames-omitted" -> Frames_omitted positive
    | "cause" -> Cause { category; message; data; place }
    | "causes-omitted" -> Causes_omitted positive
    | "limit" -> Limit (if large then Memory else Time)
    | "lost" -> Lost_event { environment; start = positive; diagnostic = message }
    | "defect" -> Defect message
    | "end" -> End_of_run (if large then Timeout else Pass)
    | _ -> failwith ("no expected event for " ^ name)
  in
  [number, event]

let trace difference =
  let error = Error_event { category = ":type"; message = "error"; data = "{}"; place = None } in
  let lower = min difference 0 in
  let frames = List.init (64 + lower) (fun i ->
    Frame { kind = Call; label = Printf.sprintf "f%d" (i + 1); site = None }) in
  let causes = List.init (8 + lower) (fun i ->
    [Cause { category = ":type"; message = Printf.sprintf "cause%d" (i + 1);
      data = "{}"; place = None };
     Frame { kind = Expansion; label = Printf.sprintf "cause-frame%d" (i + 1); site = None }])
    |> List.concat in
  let omit event = if difference > 0 then [event] else [] in
  [error] @ frames @ omit (Frames_omitted 1) @ causes @ omit (Causes_omitted 1)
  @ [End_of_run Failure] |> List.map (fun event -> 0, event)

let unbounded_trace =
  [0, Error_event { category = ":type"; message = "error"; data = "{}"; place = None }]
  @ List.init 65 (fun i ->
      0, Frame { kind = Call; label = Printf.sprintf "f%d" (i + 1); site = None })
  @ List.init 9 (fun i ->
      0, Cause { category = ":type"; message = Printf.sprintf "cause%d" (i + 1);
        data = "{}"; place = None })
  @ [0, End_of_run Failure]

let strip_suffix name suffix =
  String.sub name 0 (String.length name - String.length suffix)

let expected_events name =
  if String.ends_with ~suffix:"-minimum" name then boundary_event false (strip_suffix name "-minimum")
  else if String.ends_with ~suffix:"-maximum" name then boundary_event true (strip_suffix name "-maximum")
  else if String.ends_with ~suffix:"-lf-replaced-at-eof" name then []
  else if String.starts_with ~prefix:"short-cut-" name then
    let size = count (String.sub name 10 (String.length name - 10)) in
    let complete = if size < 23 then 0 else if size < 37 then 1 else 2 in
    List.take complete short_report
  else
    match name with
    | "header-only" -> []
    | "other-limits" -> [0, Limit Depth; 1, Limit Grace]
    | "end-failure" -> [0, End_of_run Failure]
    | "end-infrastructure-error" -> [0, End_of_run Infrastructure_error]
    | "mixed-escaped-text" -> [0, Log (escapes ^ mixed_utf8)]
    | "canonical-field-values" ->
      [2, Operation (3, Run { environment = "a"; start = 1;
        arguments = "[\"a b\" \"x\\n\" \"" ^ mixed_utf8 ^ "\"]" });
       4, Error_event { category = ":test/failure"; message = "one\ntwo";
         data = "{:a 1 :z [-9 [\"" ^ mixed_utf8 ^ "\"]] :a/b \"\\u0000\"}";
         place = Some ("source:part", 1, 2) }]
    | "distinct-numeric-fields" ->
      [1, Done (2, Exited { status = 3; stdout = { offset = 5; length = 7 };
        stderr = { offset = 11; length = 13 } });
       2, Done (17, Signaled { signal = 19; stdout = { offset = 23; length = 29 };
        stderr = { offset = 31; length = 37 } });
       3, Done (41, Started { start = 43 });
       4, Lost_event { environment = "a"; start = 47; diagnostic = "diagnostic" }]
    | "text-4095-bytes" -> [0, Log (String.make 4095 'x')]
    | "text-4096-bytes-before-escaping" -> [0, Log (String.make 4096 '\x00')]
    | "text-4097-bytes-cut-inside-scalar" -> [0, Log (String.make 4092 'x' ^ ellipsis)]
    | "text-4097-ascii-bytes-cut" -> [0, Log (String.make 4093 'x' ^ ellipsis)]
    | "place-at-4096-bytes" ->
      [0, Frame { kind = Call; label = "frame"; site = Some (place_source 4077, 12, 345) }]
    | "place-4097-ascii-bytes-cut" -> [0, error_at (place_source 4074 ^ ellipsis, 12, 345)]
    | "place-4097-bytes-cut-inside-scalar" ->
      [0, cause_at (place_source 4072 ^ ellipsis, 12, 345)]
    | "short-complete" | "tail-after-end" -> short_report
    | "trace-below-both-bounds" -> trace (-1)
    | "trace-at-both-bounds" -> trace 0
    | "trace-over-both-bounds" -> trace 1
    | "trace-unbounded-by-format" -> unbounded_trace
    | _ -> failwith ("no expected report for " ^ name)

let read_accepted bytes =
  match read bytes with
  | Result.Error message -> failwith ("refused: " ^ message)
  | Result.Ok result -> result

let check_cuts bytes expected =
  let header_length = String.length version in
  let completed = ref [] in
  let remaining = ref expected in
  let finished = ref false in
  for length = 0 to String.length bytes do
    let prefix = String.sub bytes 0 length in
    try
      if length < header_length then
        match read prefix with
        | Result.Error message -> text "not a test report" message
        | Result.Ok _ -> failwith "accepted an incomplete header"
      else begin
        if length > header_length && bytes.[length - 1] = '\n' then begin
          match !remaining with
          | [] -> failwith "vector has more complete lines than events"
          | ((_, event) as timed) :: rest ->
            remaining := rest;
            completed := timed :: !completed;
            finished := (match event with End_of_run _ -> true | _ -> false)
        end;
        let events, ended = read_accepted prefix in
        check "prefix events differ" (events = List.rev !completed);
        check "prefix finished flag differs" (ended = !finished)
      end
    with Failure message -> failwith (Printf.sprintf "cut at byte %d: %s" length message)
  done;
  check "vector has fewer complete lines than events" (!remaining = [])

let check_accepted name (bytes, expected_count, expected_finished) =
  let expected = expected_events name in
  check "vector count differs from the fixture" (List.length expected = expected_count);
  let events, finished = read_accepted bytes in
  check "decoded event values differ" (events = expected);
  check "finished flag differs" (finished = expected_finished);
  let complete = String.sub bytes 0 (1 + String.rindex bytes '\n') in
  equal_bytes complete (print expected);
  equal_bytes complete (print events);
  let writer_input =
    match name with
    | "text-4097-bytes-cut-inside-scalar" -> [0, Log over_bound_utf8]
    | "text-4097-ascii-bytes-cut" -> [0, Log (String.make 4097 'x')]
    | "place-4097-ascii-bytes-cut" -> [0, error_at (place_source 4078, 12, 345)]
    | "place-4097-bytes-cut-inside-scalar" ->
      [0, cause_at (place_source 4072 ^ "\xf0\x9f\x98\x80xy", 12, 345)]
    | _ -> expected
  in
  equal_bytes complete (print writer_input);
  check_cuts bytes expected

let check_refused _name (bytes, expected) =
  match read bytes with
  | Result.Error actual -> text expected actual
  | Result.Ok _ -> failwith (Printf.sprintf "accepted: expected %S" expected)

let () =
  test "report version line" (fun () -> text version version_line);
  check_vectors "report-accepted.tsv" accepted_fields check_accepted;
  check_vectors "report-refused.tsv" refused_fields check_refused;
  List.iter (fun (name, place) ->
    test ("writer refuses " ^ name) (fun () ->
      match line ~time:0 (error_at place) with
      | exception Invalid_argument _ -> ()
      | _ -> failwith "writer accepted an invalid place"))
    ["empty place source", ("", 1, 1); "zero place line", ("source", 0, 1);
     "zero place column", ("source", 1, 0)];
  Printf.printf "%d passed, %d failed\n%!" !passed !failed;
  if !failed <> 0 then exit 1
