open Test_run
open Test_support

let input path = { path; executable = true }
let p = input "probe"

let make_checks () =
  let good = fields ["a"; ""; "b\n"] in
  let cases = [
    "relative components", { good with inputs = [p; input "a/../b"] },
      {|invalid input path "a/../b"|};
    "absolute input", { good with inputs = [p; input "/a"] }, {|invalid input path "/a"|};
    "empty component", { good with inputs = [p; input "a//b"] }, {|invalid input path "a//b"|};
    "NUL input", { good with inputs = [p; input "a\000"] }, {|invalid input path "a\000"|};
    "duplicate input", { good with inputs = [p; input "a"; input "a"; p] },
      {|input "a" is given twice|};
    "directory before file", { good with inputs = [p; input "a"; input "a/b"] },
      {|input "a" is a directory of input "a/b"|};
    "directory after file", { good with inputs = [p; input "a/b"; input "a"] },
      {|input "a" is a directory of input "a/b"|};
    "missing program", { good with program = "absent" }, {|program "absent" is not an executable input|};
    "non-executable program", { good with inputs = [{ p with executable = false }] },
      {|program "probe" is not an executable input|};
    "NUL argument", { good with arguments = ["ok"; "\000"; "\000"] }, "argument 2 holds a NUL byte";
    "empty environment name", { good with environment = ["", "v"] }, {|invalid environment name ""|};
    "equals in environment name", { good with environment = ["x=y", "v"] }, {|invalid environment name "x=y"|};
    "NUL environment name", { good with environment = ["x\000", "v"] }, {|invalid environment name "x\000"|};
    "duplicate environment name", { good with environment = ["Z", "a"; "Z", "b"] },
      {|environment name "Z" is given twice|};
    "NUL environment value", { good with environment = ["Z", "a\000"] },
      {|value of environment name "Z" holds a NUL byte|};
    "zero deadline", { good with deadline_ms = 0 }, "deadline is not positive";
    "negative memory bound", { good with memory_bytes = -1 }, "memory bound is not positive";
    "invalid result name", { good with result_files = ["a"; "-b"; "c/D"] },
      {|invalid result file name "-b"|};
    "reserved result name", { good with result_files = ["statement"] },
      {|result file name "statement" is reserved|};
    "duplicate result name", { good with result_files = ["a"; "b"; "b"; "a"] },
      {|result file "b" is given twice|};
  ] in
  List.iter (fun (name, value, reason) ->
    test ("make: " ^ name) (fun () -> refuses reason (make value))) cases;
  test "make: validate fields in the documented order" (fun () ->
    (* Give each rejection a competing fault from the following row, in the same value. *)
    let pairs = [
      { good with inputs = [p; p; input "."] }, {|invalid input path "."|};
      { good with inputs = [p; input "a"; input "a"; input "a/b"] }, {|input "a" is given twice|};
      { good with inputs = [p; input "a"; input "a/b"]; program = "absent" },
        {|input "a" is a directory of input "a/b"|};
      { good with program = "absent"; arguments = ["\000"] },
        {|program "absent" is not an executable input|};
      { good with arguments = ["\000"]; environment = ["", ""] }, "argument 1 holds a NUL byte";
      { good with environment = ["Z", ""; "Z", ""; "", ""] }, {|invalid environment name ""|};
      { good with environment = ["Z", "\000"; "Z", ""] }, {|environment name "Z" is given twice|};
      { good with environment = ["Z", "\000"]; deadline_ms = 0 },
        {|value of environment name "Z" holds a NUL byte|};
      { good with deadline_ms = 0; memory_bytes = 0 }, "deadline is not positive";
      { good with memory_bytes = 0; result_files = ["/"] }, "memory bound is not positive";
      { good with result_files = ["statement"; "/"] }, {|invalid result file name "/"|};
      { good with result_files = ["z"; "z"; "statement"] }, {|result file name "statement" is reserved|};
    ] in
    List.iter (fun (value, reason) -> refuses reason (make value)) pairs);
  test "make: boundaries and preservation of list order" (fun () ->
    let component = String.make 255 'a' in
    let max_path = String.concat "/" (List.init 15 (fun _ -> component) @ [String.make 249 'b']) in
    let longest_result = String.make 255 'z' in
    check "fixture path length" (String.length max_path = 4089);
    let valid = {
      good with program = max_path; inputs = [input max_path; input "x y/\255"; p];
      environment = ["Z", "a=b"; "A", ""; "a b", "line\nbreak"];
      deadline_ms = 1; memory_bytes = 1;
      result_files = [longest_result; "0"; "a._-9"];
    } in
    check "make preserves every field" (Test_run.fields (ok (make valid)) = valid);
    List.iter (fun path ->
      let reason = Printf.sprintf "invalid input path %S" path in
      refuses reason (make { good with inputs = [p; input path] }))
      [max_path ^ "b"; component ^ "a"; ""; "a/"; "a/./b"];
    let long = longest_result ^ "z" in
    refuses (Printf.sprintf "invalid result file name %S" long)
      (make { good with result_files = [long] }))

let stated class_ reason = Stated { Test_statement.class_; reason }

let classify_checks () =
  let raw = ok (make (fields [])) in
  let declares names =
    ok (make { (fields []) with states_class = true; result_files = names })
  in
  let yes = declares [] in
  let pass = stated Pass None and failure = stated Failure (Some "test failed") in
  let plain = [
    "1 refused", raw, Refused "refusal", Not_read, [], Infrastructure_error, Some "refusal";
    "1 lost", yes, Lost "no outcome: the holder exited with status 1", Not_read, [],
      Infrastructure_error, Some "no outcome: the holder exited with status 1";
    "2 failed", raw, Failed "holder: unshare: Operation not permitted", Not_read, [],
      Infrastructure_error, Some "holder: unshare: Operation not permitted";
    "2 not started", yes, Not_started "program: execve ../in/probe: Exec format error",
      Not_read, [], Infrastructure_error, Some "program: execve ../in/probe: Exec format error";
    "3 deadline", yes, Deadline, Not_read, [], Timeout, Some "the program had not ended after 5000 ms";
    "4 status zero", raw, Exited 0, Not_read, [], Pass, None;
    "5 nonzero status", raw, Exited 3, Not_read, [], Failure, Some "the program exited with status 3";
    "6 signal", raw, Signaled 15, Not_read, [], Failure, Some "the program was killed by signal 15";
    "7 no statement after exit", yes, Exited 0, Missing, [], Infrastructure_error,
      Some "the program exited with status 0 without a statement";
    "7 no statement after signal", yes, Signaled 15, Missing, [], Infrastructure_error,
      Some "the program was killed by signal 15 without a statement";
    "8 malformed", yes, Exited 1, Malformed "truncated", [], Infrastructure_error,
      Some "the program exited with status 1 with a malformed statement: truncated";
    "9 unreadable", yes, Exited 0, Unreadable "command: openat2 /work/run/out/statement: not a regular file",
      [], Infrastructure_error, Some "command: openat2 /work/run/out/statement: not a regular file";
    "10 stated pass", yes, Exited 0, pass, [], Pass, None;
    "11 stated failure", yes, Exited 1, failure, [], Failure, Some "test failed";
    "11 stated timeout", yes, Exited 1, stated Timeout None, [], Timeout, None;
    "11 stated infrastructure error", yes, Exited 1, stated Infrastructure_error (Some "lost"),
      [], Infrastructure_error, Some "lost";
    "12 pass with status 1", yes, Exited 1, pass, [], Infrastructure_error,
      Some "the program stated pass and exited with status 1";
    "12 failure with status 0", yes, Exited 0, failure, [], Infrastructure_error,
      Some "the program stated failure and exited with status 0";
    "12 failure with status 2", yes, Exited 2, failure, [], Infrastructure_error,
      Some "the program stated failure and exited with status 2";
    "12 pass with a signal", yes, Signaled 15, pass, [], Infrastructure_error,
      Some "the program stated pass and was killed by signal 15";
  ] in
  let results = declares ["z"; "a"] in
  let files = [
    "13 absent result", results, Exited 0, pass, ["z", Absent; "a", Not_regular],
      Infrastructure_error, Some "result file z is missing";
    "14 non-regular result", results, Exited 0, pass, ["z", Not_regular; "a", Absent],
      Infrastructure_error, Some "result file z is not a regular file";
    "15 unreadable result", results, Exited 0, pass,
      ["z", Unreadable "command: fstat /work/run/out/z: Input/output error"; "a", Absent],
      Infrastructure_error, Some "command: fstat /work/run/out/z: Input/output error";
    "13 first absent result beats a later unreadable result", results, Exited 0, pass,
      ["z", Absent; "a", Unreadable "command: openat2 /work/run/out/a: Input/output error"],
      Infrastructure_error, Some "result file z is missing";
    "11 failing runs retain their class despite missing results", results, Exited 1, failure,
      ["z", Absent; "a", Not_regular], Failure, Some "test failed";
    "10 present result", results, Exited 0, pass,
      ["z", Present "/work/run/out/z"; "a", Present "/work/run/out/a"], Pass, None;
  ] in
  List.iter (fun (name, run, ending, statement, result_files, class_, reason) ->
    test ("classify: " ^ name) (fun () ->
      let actual = classify run ending statement result_files in
      check "class and reason differ from the classification table" (actual = (class_, reason))))
    (plain @ files);
  test "classify: inconsistent arguments are refused" (fun () ->
    invalid_argument (fun () -> classify raw (Exited 0) Missing []);
    invalid_argument (fun () -> classify yes (Exited 0) Not_read []);
    invalid_argument (fun () -> classify yes (Signaled 15) Not_read []);
    invalid_argument (fun () -> classify yes Deadline pass []);
    invalid_argument (fun () -> classify yes (Not_started "program: was killed by signal 9 before execve") Missing []);
    invalid_argument (fun () -> classify results (Exited 0) pass []);
    invalid_argument (fun () -> classify results (Exited 0) pass ["a", Absent; "z", Absent]))

let () =
  make_checks ();
  classify_checks ();
  finish ()
