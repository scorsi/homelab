open Reader

let check expected seen =
  if expected <> seen then failwith "decoded value differs from the expected fields"

let trace lines = String.concat "\n" ("tracer 1" :: lines) ^ "\n"

let text_cases () =
  let encoded = {|"/a b\"\\\n\t\r\x00\x1f\x7F\xFF"|} in
  let decoded = "/a b\"\\\n\t\r\000\031\127\255" in
  let bytes = {|enter 0 3 write 4<"/tmp/a b"> "hi\n"/12 12 -|} in
  let no_path = {|enter 0 4 call-999 -100<"/here"> 8<> -9223372036854775808 18446744073709551615|} in
  let stop = "enter 0.1 1 exit_group 4" in
  let lines =
    ["process 0 42"; "enter 0 1 execve " ^ encoded; "exec 0 " ^ encoded;
     "exit 0 1 ok 0"; "enter 0 2 clone -"; "process 0.1 101"; "exit 0 2 ok 101";
     bytes; "rule 0 3 0:write:1:hold=gate"; "held gate 0 3"; "exit 0 3 error EIO";
     no_path; "exit 0 4 error E530";
     "enter 0 7 openat -100<\"/here\"> \"abc\" 0 0"; "exit 0 7 ok 4<\"/here/abc\">";
     "signal 0 SIGCHLD"; "signal 0 SIG34"; stop; "end 0.1 exited 4";
     "enter 0 8 pselect6 -"; "rule 0 8 0:pselect6:1:kill"; "end 0 signaled SIGKILL";
     "process 0.1.1 202"; "lost 0.1.1";
     "unused 0:read:9:error=EIO"; "unused 0:read:10:signal=SIGINT@exit"]
  in
  let place = "0" in
  let write = [Descriptor (4, Some "/tmp/a b"); Buffer ("hi\n", 12); Number 12L; Undecoded] in
  let numbers =
    [Descriptor (-100, Some "/here"); Descriptor (8, None); Number Int64.min_int; Number (-1L)]
  in
  let openat = [Descriptor (-100, Some "/here"); Text "abc"; Number 0L; Number 0L] in
  let expected =
    [Process {place; pid = 42};
     Enter {place; index = 1; name = "execve"; arguments = [Text decoded]};
     Exec {place; path = decoded};
     Return {place; index = 1; returned = Value 0L};
     Enter {place; index = 2; name = "clone"; arguments = [Undecoded]};
     Process {place = "0.1"; pid = 101};
     Return {place; index = 2; returned = Value 101L};
     Enter {place; index = 3; name = "write"; arguments = write};
     Applied {place; index = 3;
              rule = {place; call = "write"; occurrence = 1; action = Hold "gate"; moment = At_entry}};
     Held {label = "gate"; place; index = 3};
     Return {place; index = 3; returned = Failed "EIO"};
     Enter {place; index = 4; name = "call-999"; arguments = numbers};
     Return {place; index = 4; returned = Failed "E530"};
     Enter {place; index = 7; name = "openat"; arguments = openat};
     Return {place; index = 7; returned = Opened (4, Some "/here/abc")};
     Signal {place; name = "SIGCHLD"};
     Signal {place; name = "SIG34"};
     Enter {place = "0.1"; index = 1; name = "exit_group"; arguments = [Number 4L]};
     End {place = "0.1"; ending = Exited 4};
     Enter {place; index = 8; name = "pselect6"; arguments = [Undecoded]};
     Applied {place; index = 8;
              rule = {place; call = "pselect6"; occurrence = 1; action = Kill; moment = At_entry}};
     End {place; ending = Signaled "SIGKILL"};
     Process {place = "0.1.1"; pid = 202};
     Lost "0.1.1";
     Unused {place; call = "read"; occurrence = 9; action = Error "EIO"; moment = At_entry};
     Unused {place; call = "read"; occurrence = 10; action = Send "SIGINT"; moment = At_exit}]
  in
  List.iter2 (fun line event -> check event (event_of_line line)) lines expected;
  let events = of_text ~file:"events.trace" (trace lines) in
  check expected events;
  check
    [{index = 1; name = "execve"; arguments = [Text decoded]; returned = Some (Value 0L)};
     {index = 2; name = "clone"; arguments = [Undecoded]; returned = Some (Value 101L)};
     {index = 3; name = "write"; arguments = write; returned = Some (Failed "EIO")};
     {index = 4; name = "call-999"; arguments = numbers; returned = Some (Failed "E530")};
     {index = 7; name = "openat"; arguments = openat; returned = Some (Opened (4, Some "/here/abc"))};
     {index = 8; name = "pselect6"; arguments = [Undecoded]; returned = None}]
    (calls events "0");
  check [{index = 1; name = "exit_group"; arguments = [Number 4L]; returned = None}]
    (calls events "0.1")

let restart_codes () =
  List.iter
    (fun errno ->
      check (Return {place = "0"; index = 3; returned = Failed errno})
        (event_of_line ("exit 0 3 error " ^ errno)))
    ["ERESTARTSYS"; "ERESTARTNOINTR"; "ERESTARTNOHAND"; "ERESTART_RESTARTBLOCK"]

let restarted_call () =
  let again = "again 0 7 restart_syscall" in
  let resumed = Again {place = "0"; index = 7; name = "restart_syscall"; arguments = []} in
  check resumed (event_of_line again);
  let events = of_text ~file:"restart.trace" (trace
    ["process 0 42"; "enter 0 2 pselect6 4 - - - - -";
     "exit 0 2 error ERESTART_RESTARTBLOCK"; "signal 0 SIGCHLD";
     "enter 0 5 getpid"; "exit 0 5 ok 42"; again; "exit 0 7 error ERESTARTSYS";
     "again 0 8 pselect6 4 - - - - -"; "exit 0 8 ok 1";
     "enter 0 9 pselect6 4 - - - - -"; "exit 0 9 ok 0"; "end 0 exited 0"])
  in
  if not (List.mem resumed events) then failwith "whole trace lost the restart record";
  let arguments = [Number 4L; Undecoded; Undecoded; Undecoded; Undecoded; Undecoded] in
  check
    [{index = 2; name = "pselect6"; arguments; returned = Some (Value 1L)};
     {index = 5; name = "getpid"; arguments = []; returned = Some (Value 42L)};
     {index = 9; name = "pselect6"; arguments; returned = Some (Value 0L)}]
    (calls events "0")

let rule_forms () =
  List.iter
    (fun (suffix, action, moment) ->
      let expected = {place = "0.1"; call = "close"; occurrence = 2; action; moment} in
      let text = "0.1:close:2:" ^ suffix in
      check expected (rule_of_text text);
      if rule_text expected <> text then failwith ("rule does not print " ^ text))
    ["error=EIO", Error "EIO", At_entry;
     "result=-9", Result (-9), At_entry;
     "kill", Kill, At_entry;
     "kill@exit", Kill, At_exit;
     "signal=SIG34@exit", Send "SIG34", At_exit;
     "delay=20@exit", Delay 20, At_exit;
     "exit=23", Exit_with 23, At_entry;
     "hold=gate@exit", Hold "gate", At_exit]

let refused line text =
  let location = Printf.sprintf "invalid.trace:%d: " line in
  match of_text ~file:"invalid.trace" text with
  | _ -> failwith "accepted an invalid trace"
  | exception Failure message ->
      if not (String.starts_with ~prefix:location message) || message = location then
        failwith (Printf.sprintf "expected a reason at %s; saw %S" location message)

let document_refusals =
  let root = "process 0 42" in
  let enter = "enter 0 2 read 5<> - 1" in
  let at line lines () = refused line (trace lines) in
  ["wrong header", (fun () -> refused 1 "tracer 2\n");
   "missing final line feed", (fun () -> refused 2 ("tracer 1\n" ^ root));
   "missing process", at 2 [enter];
   "duplicate process", at 3 [root; "process 0 43"];
   "after end", at 4 [root; "end 0 exited 0"; "signal 0 SIGCHLD"];
   "after lost", at 4 [root; "lost 0"; "end 0 exited 0"];
   "decreasing index", at 5 [root; enter; "exit 0 2 ok 0"; "enter 0 1 read 5<> - 1"];
   "repeated index", at 5 [root; enter; "exit 0 2 ok 0"; enter];
   "exit of another index", at 4 [root; enter; "exit 0 1 ok 0"];
   "exit without entry", at 3 [root; "exit 0 2 ok 0"];
   "duplicate exit", at 5 [root; enter; "exit 0 2 ok 0"; "exit 0 2 ok 0"];
   "again without interruption", at 5 [root; enter; "exit 0 2 error EINTR"; "again 0 3 read 5<> - 1"];
   "again repeats an index", at 5 [root; enter; "exit 0 2 error ERESTARTSYS"; "again 0 2 read 5<> - 1"];
   "exit must answer the again index",
   at 6 [root; enter; "exit 0 2 error ERESTARTSYS"; "again 0 3 read 5<> - 1"; "exit 0 2 ok 0"];
   "event after unused", at 4 [root; "unused 0:read:2:kill"; "end 0 exited 0"];
   "colon in held label", at 4 [root; enter; "held a:b 0 2"];
   "at sign in held label", at 4 [root; enter; "held a@b 0 2"];
   "space in held label", at 4 [root; enter; "held a b 0 2"];
   "extra separator", at 2 ["process  0 42"];
   "tab separator", at 2 ["process\t0 42"];
   "unescaped control", at 3 [root; "exec 0 \"a\tb\""];
   "noncanonical newline escape", at 3 [root; {|exec 0 "a\x0ab"|}];
   "noncanonical printable escape", at 3 [root; {|exec 0 "\x41"|}];
   "unrecognized escape", at 3 [root; {|exec 0 "\q"|}];
   "unterminated quoted field", at 3 [root; {|exec 0 "abc|}];
   "argument above unsigned 64-bit range", at 3 [root; "enter 0 2 call-999 18446744073709551616"];
   "argument below signed 64-bit range", at 3 [root; "enter 0 2 call-999 -9223372036854775809"];
   "buffer sample longer than the buffer", at 3 [root; {|enter 0 2 write 5<> "abc"/2 2|}];
   "error rule at exit", at 4 [root; enter; "rule 0 2 0:read:1:error=EIO@exit"];
   "result rule at exit", at 4 [root; enter; "rule 0 2 0:read:1:result=0@exit"];
   "exit rule at exit", at 4 [root; enter; "rule 0 2 0:read:1:exit=0@exit"]]

let onward_rules () =
  List.iter
    (fun (text, action, moment) ->
      let expected = {place = "0.1"; call = "close"; occurrence = onward 3; action; moment} in
      check expected (rule_of_text text);
      check true (is_onward expected);
      check 3 (first_occurrence expected);
      if rule_text expected <> text then failwith ("rule does not print " ^ text))
    ["0.1:close:3+:error=EIO", Error "EIO", At_entry;
     "0.1:close:3+:kill@exit", Kill, At_exit;
     "0.1:close:3+:delay=5", Delay 5, At_entry];
  let single = rule_of_text "0:close:3:kill" in
  check false (is_onward single);
  check 3 (first_occurrence single)

let onward_lines () =
  let rule =
    {place = "0"; call = "unlinkat"; occurrence = onward 1; action = Error "EPERM";
     moment = At_entry}
  in
  check (Applied {place = "0"; index = 4; rule})
    (event_of_line "rule 0 4 0:unlinkat:1+:error=EPERM");
  check (Unused rule) (event_of_line "unused 0:unlinkat:1+:error=EPERM");
  let events = of_text ~file:"onward.trace" (trace
    ["process 0 42"; "enter 0 1 unlinkat -"; "rule 0 1 0:unlinkat:1+:error=EPERM";
     "exit 0 1 error EPERM"; "enter 0 2 unlinkat -"; "rule 0 2 0:unlinkat:1+:error=EPERM";
     "exit 0 2 error EPERM"; "end 0 exited 0"])
  in
  check 2 (List.length (List.filter (function
    | Applied {rule = other; _} -> other = rule
    | _ -> false) events))

let openat2_argument () =
  let how = Open_how {flags = 2228224L; mode = 0L; resolve = 13L} in
  let arguments = [Descriptor (3, Some "/d"); Text "f"; how; Number 24L] in
  let line = {|enter 0 1 openat2 3<"/d"> "f" 2228224/0/13 24|} in
  check (Enter {place = "0"; index = 1; name = "openat2"; arguments}) (event_of_line line);
  let resumed = {|again 0 2 openat2 3<"/d"> "f" 2228224/0/13 24|} in
  check (Again {place = "0"; index = 2; name = "openat2"; arguments}) (event_of_line resumed);
  let large =
    Open_how {flags = Int64.min_int; mode = -1L; resolve = 0L}
  in
  check (Enter {place = "0"; index = 1; name = "openat2";
                arguments = [Number 3L; Text "f"; large; Number 24L]})
    (event_of_line
       {|enter 0 1 openat2 3 "f" 9223372036854775808/18446744073709551615/0 24|})

let onward_and_openat2_refusals =
  let root = "process 0 42" in
  let enter = "enter 0 2 read 5<> - 1" in
  let at line lines () = refused line (trace lines) in
  ["hold with N+", at 4 [root; enter; "rule 0 2 0:read:1+:hold=gate"];
   "occurrence 0+", at 4 [root; enter; "rule 0 2 0:read:0+:kill"];
   "plus before the number", at 4 [root; enter; "rule 0 2 0:read:+1:kill"];
   "two plus signs", at 4 [root; enter; "rule 0 2 0:read:1++:kill"];
   "error at exit with N+", at 4 [root; enter; "rule 0 2 0:read:1+:error=EIO@exit"];
   "two numbers of openat2", at 3 [root; {|enter 0 1 openat2 3<> "f" 0/0 24|}];
   "four numbers of openat2", at 3 [root; {|enter 0 1 openat2 3<> "f" 0/0/0/0 24|}];
   "an empty number of openat2", at 3 [root; {|enter 0 1 openat2 3<> "f" 0//0 24|}];
   "the form in another position", at 3 [root; {|enter 0 1 openat2 3<> 0/0/0 - 24|}];
   "the form in another call", at 3 [root; {|enter 0 1 openat 3<> "f" 0/0/0 0|}]]

let request_output () =
  let read status bytes = Format_command.request ~status bytes in
  let run = "pass a:b t by-name\n" in
  (match read 0 ("by-name a:c\nunended\nplanned 1\n" ^ run) with
   | Ok { programs = ["by-name a:c"]; unended = "unended"; planned = Some 1; runs = [Run _] } -> ()
   | _ -> failwith "a request after a line without its end");
  List.iter (fun bytes -> assert (Result.is_error (read 0 bytes)))
    [""; "\nplanned 0\n"; "\nplanned 2\n" ^ run; "\nplanned 1\nfailure a:b t by-name\n"]

let () =
  let cases =

    ["all trace events and their fields", text_cases; "all restart codes", restart_codes;
     "an interrupted call has one occurrence", restarted_call;
     "rule syntax and actions", rule_forms; "rules of N+", onward_rules;
     "rule and unused lines of N+", onward_lines;
     "the third argument of openat2", openat2_argument;
     "status 0 is of a request whose every run passed", request_output]
    @ document_refusals @ onward_and_openat2_refusals
  in
  let failed =
    List.fold_left
      (fun failed (name, check) ->
        match check () with
        | () -> Printf.printf "PASS %s\n%!" name; failed
        | exception error ->
            Printf.printf "FAIL %s\n%!" name;
            Printf.eprintf "%s: %s\n%!" name (Printexc.to_string error);
            failed + 1)
      0 cases
  in
  Printf.printf "%d passed, %d failed\n%!" (List.length cases - failed) failed;
  if failed <> 0 then exit 1
