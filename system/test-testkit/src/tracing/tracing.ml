open Tracing_process

type files = { trace : string; stdout : string; stderr : string }

let files dir = { trace = dir ^ "/trace"; stdout = dir ^ "/stdout"; stderr = dir ^ "/stderr" }

let equal evidence expected seen =
  if expected <> seen then Suite.fail ~expected ~seen ~evidence

let expect evidence expected condition =
  if not condition then Suite.fail ~expected ~seen:(read evidence) ~evidence

let shell command = ["--"; "/bin/sh"; "-c"; command]

let trimmed_diagnostic prefix f =
  let text = read f.stderr in
  expect f.stderr (prefix ^ " followed by a diagnostic")
    (String.starts_with ~prefix text && String.trim text <> String.trim prefix)

let start tracer f args input observe =
  let redirect path = Unix.openfile path [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL; Unix.O_CLOEXEC] 0o600 in
  let spawn () =
    let output = redirect f.stdout in
    Fun.protect ~finally:(fun () -> Unix.close output) (fun () ->
      let error = redirect f.stderr in
      Fun.protect ~finally:(fun () -> Unix.close error) (fun () ->
        Unix.create_process_env tracer (Array.of_list (tracer :: args)) [|"LC_ALL=C"|]
          input output error))
  in
  let pid = spawn () in
  with_pidfd pid (fun fd ->
    let reaped = ref false in
    let finish wanted =
      let seen = wait pid in
      reaped := true;
      equal f.stderr (status (Unix.WEXITED wanted)) (status seen)
    in
    Fun.protect
      ~finally:(fun () ->
        if not !reaped then begin
          (try kill fd with Unix.Unix_error (Unix.ESRCH, _, _) -> ());
          ignore (Unix.waitpid [] pid)
        end)
      (fun () -> observe finish))

let execute tracer f args wanted =
  let input = Unix.openfile "/dev/null" [Unix.O_RDONLY; Unix.O_CLOEXEC] 0 in
  Fun.protect ~finally:(fun () -> Unix.close input) (fun () ->
    start tracer f args input (fun finish -> finish wanted))

let command tracer f options command wanted =
  execute tracer f (["--output"; f.trace] @ options @ shell command) wanted

let events f =
  try Reader.read f.trace with Failure seen ->
    Suite.fail ~expected:"a complete tracer 1 trace" ~seen ~evidence:f.trace

let root_end f ending =
  expect f.trace "the documented root ending"
    (List.mem (Reader.End { place = "0"; ending }) (events f))

let root_status tracer f =
  command tracer f [] "exit 37" 37;
  root_end f (Exited 37)

let signal_status tracer f =
  command tracer f [] "kill -TERM \"$$\"; exit 97" 143;
  root_end f (Signaled "SIGTERM")

let usage tracer f =
  execute tracer f (shell "printf 'was started'") 2;
  expect f.stderr "a command-line diagnostic" (String.trim (read f.stderr) <> "");
  equal f.stdout "" (read f.stdout);
  if Sys.file_exists f.trace then Suite.fail ~expected:"no trace on usage error"
    ~seen:"a trace was created" ~evidence:f.trace

let unstartable tracer f =
  execute tracer f ["--output"; f.trace; "--"; f.trace ^ "-absent"] 125;
  trimmed_diagnostic "tracer: " f;
  let trace = events f in
  expect f.trace "first execve returns ENOENT"
    (match Reader.calls trace "0" with
     | [{ name = "execve"; index = 1; returned = Some (Failed "ENOENT"); _ }] -> true
     | _ -> false);
  expect f.trace "root end after failed execve"
    (match List.rev trace with End { place = "0"; _ } :: _ -> true | _ -> false)

let existing tracer f =
  command tracer f [] "exit 0" 0;
  root_end f (Exited 0);
  let before = read f.trace in
  let second = { f with stdout = f.stdout ^ "-second"; stderr = f.stderr ^ "-second" } in
  command tracer second [] "printf 'was started'" 125;
  equal f.trace before (read f.trace);
  equal second.stdout "" (read second.stdout);
  trimmed_diagnostic "tracer: " second

let calls tracer f =
  command tracer f ["--calls"; "write"] "printf 'abc'" 0;
  let all = Reader.calls (events f) "0" in
  let names = List.map (fun (call : Reader.call) -> call.name) all in
  equal f.trace "write" (String.concat ", " names);
  expect f.trace "no captured buffer bytes without --bytes"
    (List.exists (fun (call : Reader.call) -> List.mem (Reader.Buffer ("", 3)) call.arguments) all);
  equal f.stdout "abc" (read f.stdout)

let bytes tracer f =
  command tracer f ["--calls"; "write"; "--bytes"; "3"] "printf 'abcdef'" 0;
  (match Reader.calls (events f) "0" with
   | [{ name = "write"; arguments = Reader.Descriptor (1, Some target) :: Reader.Buffer ("abc", 6) :: _;
        returned = Some (Value 6L); _ }] when target = Unix.realpath f.stdout -> ()
   | _ -> expect f.trace "one write of six bytes on standard output" false);
  equal f.stdout "abcdef" (read f.stdout)

let inject tracer f =
  let rule = "0:write:1:exit=37" in
  command tracer f ["--calls"; "write"; "--rule"; rule] "printf 'was written'" 37;
  equal f.stdout "" (read f.stdout);
  root_end f (Exited 37);
  match Reader.calls (events f) "0" with
  | [{ index; name = "write"; returned = None; _ }] ->
      let expected = Printf.sprintf "rule 0 %d %s" index rule in
      let actual = List.filter (String.starts_with ~prefix:"rule ") (lines (read f.trace)) in
      equal f.trace expected (String.concat "\n" actual)
  | _ -> expect f.trace "a write that never returned" false

let held tracer f script interact =
  let input, writer = Unix.pipe ~cloexec:true () in
  let writer = ref (Some writer) in
  let eof () = Option.iter Unix.close !writer; writer := None in
  let send text = match !writer with
    | Some fd -> equal f.stderr (string_of_int (String.length text))
        (string_of_int (Unix.write_substring fd text 0 (String.length text)))
    | None -> failwith "control pipe already closed"
  in
  let args = ["--output"; f.trace; "--calls"; "write"; "--rule"; "0:write:1:hold=gate";
              "--control"] @ shell script in
  Fun.protect ~finally:(fun () -> eof (); Unix.close input) (fun () ->
    start tracer f args input (fun finish ->
      let trace = until (fun () ->
        if Sys.file_exists f.trace then
          let trace = lines (read f.trace) in
          if List.exists (String.starts_with ~prefix:"held gate 0 ") trace then Some trace else None
        else None) in
      interact trace send eof finish))

let holding_script = "read input && exit 97; printf 'probe'; exit 31"

let follow tracer f =
  held tracer f holding_script (fun trace send _ finish ->
    equal f.trace "tracer 1" (List.hd trace);
    expect f.trace "a held write before any end" (not (List.exists
      (String.starts_with ~prefix:"end ") trace));
    equal f.stdout "" (read f.stdout);
    send "release gate\n";
    finish 31);
  equal f.stdout "probe" (read f.stdout);
  root_end f (Exited 31)

let release tracer f =
  held tracer f holding_script (fun _ send _ finish ->
    send "release gate\n";
    finish 31);
  equal f.stdout "probe" (read f.stdout);
  root_end f (Exited 31)

let controlled_kill tracer f =
  held tracer f holding_script (fun _ send _ finish ->
    send "kill gate\n";
    finish 137);
  equal f.stdout "" (read f.stdout);
  root_end f (Signaled "SIGKILL")

let process_number f place trace =
  let prefix = "process " ^ place ^ " " in
  match List.filter (String.starts_with ~prefix) trace with
  | [line] -> int_of_string (String.sub line (String.length prefix)
      (String.length line - String.length prefix))
  | _ -> expect f.trace ("one process line for " ^ place) false; assert false

let dead f descriptors =
  let readable, _, _ = Unix.select descriptors [] [] 0. in
  expect f.trace "every observed process has ended" (List.length readable = List.length descriptors)

let detach tracer f =
  let fifo = f.trace ^ "-fifo" in
  Unix.mkfifo fifo 0o600;
  let script = "(read input < " ^ Filename.quote fifo ^ ") & printf 'probe'; wait" in
  held tracer f script (fun trace send _ finish ->
    with_pidfd (process_number f "0" trace) (fun root ->
      with_pidfd (process_number f "0.1" trace) (fun child ->
        send "detach\n";
        finish 125;
        dead f [root; child])));
  equal f.stdout "" (read f.stdout)

let eof tracer f =
  held tracer f holding_script (fun trace _ close finish ->
    with_pidfd (process_number f "0" trace) (fun root ->
      close ();
      finish 125;
      dead f [root]));
  equal f.stdout "" (read f.stdout)

let cases = [
  "the status of the root is the tracer's", root_status;
  "a signal that ends the root is 128 plus its number", signal_status;
  "a wrong command line is 2", usage;
  "a program that cannot be started is 125", unstartable;
  "the output file is new and is refused when it exists", existing;
  "the output is followed while the command runs", follow;
  "--calls records what it names", calls;
  "--bytes bounds a buffer", bytes;
  "a rule of the command line is applied and reported", inject;
  "--control releases a held process", release;
  "--control kills a held process", controlled_kill;
  "detach ends what is traced", detach;
  "the end of standard input with a process held is detach", eof;
]

let suite = {
  Suite.name = "tracer";
  arguments = ["TRACER"];
  cases = (function
    | [tracer] ->
        List.map (fun (name, check) ->
          { Suite.name; run = (fun ~shared:_ dir -> check tracer (files dir)) }) cases
    | _ -> invalid_arg "tracer requires TRACER");
}
