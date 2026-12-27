open Reader
open Tracing_process

external fixture : string -> string -> string -> 'a = "tracer_fixture"

let self =
  if Filename.is_relative Sys.executable_name then
    Filename.concat (Sys.getcwd ()) Sys.executable_name
  else Sys.executable_name

let expect description condition = if not condition then failwith description

let equal description show expected seen =
  if expected <> seen then
    failwith (Printf.sprintf "%s: expected %s, saw %s" description (show expected) (show seen))

let ending place ending = End { place; ending }

let only description = function
  | [value] -> value
  | values -> failwith (Printf.sprintf "%s: wanted one, got %d" description (List.length values))

let pick predicate events = List.filter_map predicate events

let named events place name =
  Reader.calls events place |> List.filter (fun (call : Reader.call) -> call.name = name)

let call events place name = only (place ^ " " ^ name) (named events place name)

let result expected call = expect ("unexpected return from " ^ call.name) (call.returned = expected)

let require events event = expect "missing expected trace event" (List.mem event events)

let precedes events earlier later =
  let rest = List.drop_while (fun event -> event <> earlier) events in
  expect "trace events missing or out of causal order"
    (match rest with [] -> false | _ :: rest -> List.mem later rest)

let rule ?(place = "0") ?(occurrence = 1) ?(moment = At_entry) call action =
  { place; call; occurrence; action; moment }

let applied events (rule : rule) index =
  require events (Applied { place = rule.place; index; rule })

let run ?calls ?(bytes = 0) ?(rules = []) ?control output name path =
  Engine.run ~output ~calls ~bytes ~rules ~control ~program:self ~arguments:[name; path]

let observe ?calls ?bytes ?rules dir name wanted =
  let output = Filename.concat dir "trace" in
  let path = Filename.concat dir "data" in
  let status = run ?calls ?bytes ?rules output name path in
  equal "Engine.run status" string_of_int wanted status;
  Reader.read output

let data dir = Filename.concat dir "data"

let tree dir =
  write (data dir) "x";
  let events = observe ~bytes:8 dir "tree" 0 in
  let places = pick (function
    | Process { place; pid } -> expect "process has no host number" (pid > 0); Some place
    | _ -> None) events in
  equal "tree places" (String.concat ", ") ["0"; "0.1"; "0.1.1"; "0.2"; "0.3"]
    (List.sort String.compare places);
  List.iter (fun place -> require events (ending place (Exited 0))) places;
  require events (Exec { place = "0"; path = self });
  require events (Exec { place = "0.1.1"; path = self });
  let first = call events "0" "execve" in
  equal "root execve index" string_of_int 1 first.index;
  result (Some (Value 0L)) first;
  precedes events (Enter { place = "0"; index = 1; name = "execve"; arguments = first.arguments })
    (Exec { place = "0"; path = self });
  precedes events (Exec { place = "0"; path = self })
    (Return { place = "0"; index = 1; returned = Value 0L });
  ignore (call events "0.3" "getpgid");
  let fd = only "descriptor of opened fixture file" (pick (fun call ->
    match call.returned with
    | Some (Opened (fd, Some path)) when path = data dir ->
        expect "openat path" (List.mem (Text path) call.arguments);
        Some fd
    | _ -> None) (named events "0" "openat")) in
  let descriptor = Descriptor (fd, Some (data dir)) in
  let on_file name = only (name ^ " on fixture file")
    (List.filter (fun call -> List.mem descriptor call.arguments) (named events "0" name)) in
  result (Some (Value 1L)) (on_file "read");
  let written = on_file "write" in
  result (Some (Value 9L)) written;
  expect "write buffer: eight captured bytes and original length nine"
    (List.mem (Buffer ("A\"\\\n\t\r\001\255", 9)) written.arguments);
  let recorded_write = Printf.sprintf "enter 0 %d write %d<\"%s\"> \"A\\\"\\\\\\n\\t\\r\\x01\\xff\"/9 9"
    written.index fd (data dir) in
  let line = only "raw write line" (List.filter (String.starts_with
    ~prefix:(Printf.sprintf "enter 0 %d write " written.index)) (lines (read (dir ^ "/trace")))) in
  equal "buffer/descriptor text" Fun.id recorded_write line;
  equal "fixture file" Fun.id "xA\"\\\n\t\r\001\255Z" (read (data dir));
  result None (call events "0" "exit_group")

let indexes dir =
  let recorded = [ "getpgid" ] in
  let run_one stem calls =
    let output = Filename.concat dir stem in
    equal "Engine.run status" string_of_int 23 (run ?calls output "indexes" "");
    Reader.read output
  in
  let all = run_one "all" None in
  let filtered = run_one "filtered" (Some recorded) in
  let full = named all "0" "getpgid" in
  let only_calls = Reader.calls filtered "0" in
  equal "filtered call names" (String.concat ", ") ["getpgid"; "getpgid"]
    (List.map (fun call -> call.name) only_calls);
  let indexes = List.map (fun call -> call.index) in
  expect "filter changed call indexes" (indexes full = indexes only_calls);
  match only_calls with
  | [first; second] ->
      equal "one intervening unrecorded getsid" string_of_int 2 (second.index - first.index)
  | _ -> assert false

let thread_exec dir =
  let events = observe ~calls:[] dir "exec-thread" 29 in
  (* Linux changes the numeric identity of a thread that execs. Its creation place is stable. *)
  require events (Exec { place = "0.1"; path = self });
  require events (ending "0.1" (Exited 29));
  (* The leader's numeric identity is taken over: the tracer does not see that leader end. *)
  require events (Lost "0")

let error dir =
  write (data dir) "untouched";
  let fault = rule "unlinkat" (Error "EIO") in
  let events = observe ~calls:["unlinkat"] ~rules:[fault] dir "error" 0 in
  let target = call events "0" "unlinkat" in
  applied events fault target.index;
  result (Some (Failed "EIO")) target;
  equal "failed unlink leaves its file" Fun.id "untouched" (read (data dir))

let close action name dir =
  write (data dir) "x";
  let fault = rule ~place:"0.1" "close" action in
  let events = observe ~calls:["close"; "read"] ~rules:[fault] dir name 0 in
  let target = call events "0.1" "close" in
  applied events fault target.index;
  result (Some (Failed "EIO")) target;
  let after = call events "0.1" "read" in
  let fd = only "close descriptor" (pick (function
    | Descriptor (fd, Some path) when path = data dir -> Some fd | _ -> None) target.arguments) in
  let target, returned = match action with
    | Error _ -> None, Failed "EBADF"
    | _ -> Some (data dir), Value 1L
  in
  expect "unexpected descriptor target at next read"
    (List.mem (Descriptor (fd, target)) after.arguments);
  result (Some returned) after

let replacement dir =
  write (data dir) "untouched";
  let earlier = rule "unlinkat" (Result 3) in
  let fault = rule "unlinkat" (Result 47) in
  let events = observe ~calls:["getpgid"] ~rules:[earlier; fault] dir "result" 0 in
  expect "unselected unlink was recorded" (named events "0" "unlinkat" = []);
  let rules = pick (function Applied { rule; _ } -> Some rule | _ -> None) events in
  expect "rules on unselected call not reported in order" (rules = [earlier; fault]);
  equal "replaced unlink leaves its file" Fun.id "untouched" (read (data dir))

let write_action action moment status returned content dir =
  write (data dir) "";
  let fault = rule ~moment "write" action in
  let events = observe ~calls:["write"] ~rules:[fault] dir "write" status in
  let target = call events "0" "write" in
  applied events fault target.index;
  result returned target;
  Option.iter (fun returned ->
    precedes events (Return { place = "0"; index = target.index; returned })
      (Applied { place = "0"; index = target.index; rule = fault })) returned;
  equal "write effect" Fun.id content (read (data dir));
  let terminal = if status = 137 then Signaled "SIGKILL" else Exited status in
  require events (ending "0" terminal)

let signal moment dir =
  write (data dir) "";
  let fault = rule ~moment "write" (Send "SIGUSR1") in
  let events = observe ~calls:["write"] ~rules:[fault] dir "write" 138 in
  let target = call events "0" "write" in
  applied events fault target.index;
  precedes events (Signal { place = "0"; name = "SIGUSR1" }) (ending "0" (Signaled "SIGUSR1"));
  if moment = At_exit then result (Some (Value 4L)) target

let delay moment dir =
  let first = rule ~moment "getpgid" (Delay 0) in
  let second = rule ~moment "getpgid" (Delay 120) in
  let events = observe ~calls:["getpgid"] ~rules:[first; second] dir "delay" 0 in
  let target = call events "0" "getpgid" in
  let event rule = Applied { place = "0"; index = target.index; rule } in
  precedes events (event first) (event second)

let rank dir =
  let fault = rule ~place:"0.2" ~occurrence:2 "getpgid" (Error "EIO") in
  let events = observe ~calls:["getpgid"] ~rules:[fault] dir "rank" 0 in
  let results place = List.map (fun call -> call.returned) (named events place "getpgid") in
  (match results "0.1", results "0.2", named events "0.2" "getpgid" with
   | [Some (Value a); Some (Value b)], [Some (Value c); Some (Failed "EIO")], [_; target] ->
       expect "untargeted getpgid did not succeed" (a > 0L && b > 0L && c > 0L);
       applied events fault target.index
   | _ -> failwith "getpgid results differ from the selected place and occurrence");
  let rules = pick (function Applied { rule; _ } -> Some rule | _ -> None) events in
  expect "expected exactly one applied rule" (rules = [fault])

let unused dir =
  let first = rule ~place:"0.9" "write" Kill in
  let second = rule ~occurrence:3 "getpgid" Kill in
  let events = observe ~calls:["getpgid"] ~rules:[first; second] dir "indexes" 23 in
  expect "both unused rules must follow the end"
    (match List.rev events with
     | Unused b :: Unused a :: End { place = "0"; ending = Exited 23 } :: _ ->
         List.sort compare [a; b] = List.sort compare [first; second]
      | _ -> false)

let onward_rules dir =
  let entry = rule ~occurrence:(Reader.onward 2) "getpgid" (Error "EIO") in
  let leave = rule ~occurrence:(Reader.onward 2) ~moment:At_exit "getpgid" (Delay 0) in
  let unused = rule ~occurrence:(Reader.onward 4) "getpgid" Kill in
  let events = observe ~calls:["getpgid"] ~rules:[entry; leave; unused] dir "onward" 0 in
  match named events "0" "getpgid" with
  | [first; second; third] ->
      expect "occurrence before 2+ must succeed"
        (match first.returned with Some (Value n) -> n > 0L | _ -> false);
      List.iter (result (Some (Failed "EIO"))) [second; third];
      let raw = lines (read (dir ^ "/trace")) in
      let before = Printf.sprintf "exit 0 %d " first.index in
      let effects = List.filter (fun line ->
        String.starts_with ~prefix:"rule " line ||
        (String.starts_with ~prefix:"exit " line && not (String.starts_with ~prefix:before line)) ||
        String.starts_with ~prefix:"unused " line) raw in
      let fault_lines call =
        [ Printf.sprintf "rule 0 %d 0:getpgid:2+:error=EIO" call.index;
          Printf.sprintf "exit 0 %d error EIO" call.index;
          Printf.sprintf "rule 0 %d 0:getpgid:2+:delay=0@exit" call.index ] in
      equal "onward rules and affected returns" (String.concat "\n")
        (fault_lines second @ fault_lines third @ ["unused 0:getpgid:4+:kill"]) effects;
      precedes events (ending "0" (Exited 0)) (Unused unused)
  | _ -> failwith "expected three getpgid calls"

let onward_hold dir =
  let output = dir ^ "/trace" in
  let hold = rule ~occurrence:(Reader.onward 2) "getpgid" (Hold "gate") in
  (* Supply control so its absence cannot account for the refusal. *)
  let control = Unix.openfile "/dev/null" [Unix.O_RDONLY; Unix.O_CLOEXEC] 0 in
  Fun.protect ~finally:(fun () -> Unix.close control) (fun () ->
    match run ~rules:[hold] ~control output "leaf" "" with
    | _ -> failwith "hold with 2+ did not raise Invalid_argument"
    | exception Invalid_argument _ -> ());
  expect "invalid hold created output" (not (Sys.file_exists output))

let open_how dir =
  let output = dir ^ "/trace" in
  equal "openat2 fixture status" string_of_int 0 (run ~calls:["openat2"] output "open-how" dir);
  match named (Reader.read output) "0" "openat2" with
  | [opened; unreadable] ->
      (* Linux x86-64: O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0640,
         RESOLVE_NO_SYMLINKS | RESOLVE_BENEATH. *)
      let third = Open_how { flags = 524481L; mode = 416L; resolve = 12L } in
      expect "openat2 third argument must be 524481/416/12" (List.nth opened.arguments 2 = third);
      expect "successful openat2 did not name the created file"
        (match opened.returned with Some (Opened (_, Some path)) -> path = data dir | _ -> false);
      expect "unreadable open_how must be written as -" (List.nth unreadable.arguments 2 = Undecoded);
      result (Some (Failed "EFAULT")) unreadable
  | _ -> failwith "expected two openat2 calls"

let snapshot output =
  match Unix.openfile output [Unix.O_RDONLY; Unix.O_CLOEXEC] 0 with
  | fd ->
      let input = Unix.in_channel_of_descr fd in
      Fun.protect ~finally:(fun () -> close_in input)
        (fun () -> lines (In_channel.input_all input))
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> []

let await_line output predicate =
  until (fun () -> List.find_opt predicate (snapshot output))

let process_number output place =
  let prefix = "process " ^ place ^ " " in
  let line = await_line output (String.starts_with ~prefix) in
  int_of_string (String.sub line (String.length prefix) (String.length line - String.length prefix))

let worker ?control ?input task observe =
  match Unix.fork () with
  | 0 ->
      Option.iter Unix.close input;
      ignore (Unix.alarm 15);
      (try Unix._exit (task ()) with exn ->
        prerr_endline (Printexc.to_string exn);
        Unix._exit 124)
  | pid ->
      Option.iter Unix.close control;
      with_pidfd pid (fun fd ->
        let reaped = ref false in
        let finish wanted =
          let seen = wait pid in
          reaped := true;
          equal "tracer worker status" status (Unix.WEXITED wanted) seen
        in
        Fun.protect
          ~finally:(fun () ->
            if not !reaped then begin
              (try kill fd with Unix.Unix_error (Unix.ESRCH, _, _) -> ());
              ignore (Unix.waitpid [] pid)
            end)
          (fun () -> observe finish))

type commands = Live of string | Before of string | Close_at_hold

let control ?(single = false) moment commands wanted dir =
  let output = dir ^ "/trace" in
  let control, writer = Unix.pipe ~cloexec:true () in
  let input = ref (Some writer) in
  let close_input () = Option.iter Unix.close !input; input := None in
  let send text = equal "whole command sent" string_of_int (String.length text)
    (Unix.write_substring writer text 0 (String.length text)) in
  let rendezvous = match commands with
    | Live text | Before text -> String.starts_with ~prefix:"release gate when " text
    | _ -> false in
  let name = if single then "single-hold" else if rendezvous then "rendezvous" else "control" in
  let hold = rule ~moment "getpgid" (Hold "gate") in
  Fun.protect ~finally:close_input (fun () ->
    (match commands with Before text -> send text; close_input () | _ -> ());
    worker ~control ?input:!input
      (fun () -> run ~calls:["getpgid"; "getgid"] ~rules:[hold] ~control output name (data dir))
      (fun finish ->
        let pid = process_number output "0" in
        let line = await_line output (String.starts_with ~prefix:"held gate 0 ") in
        if single then
          with_pidfd pid (fun fd ->
            (* Give an erroneous automatic detach time to finish before sending a command. *)
            let readable, _, _ = Unix.select [fd] [] [] 0.1 in
            expect "held root ended although control is still open" (readable = []));
        (match commands with
         | Live text -> send text
         | Close_at_hold -> close_input ()
         | _ -> ());
        if rendezvous then write (data dir) "";
        if not single && not rendezvous && wanted <> 125 then begin
          ignore (await_line output (String.starts_with ~prefix:"end 0 "));
          write (data dir) ""
        end;
        finish wanted;
        let events = Reader.read output in
        let target = call events "0" "getpgid" in
        equal "held line" Fun.id (Printf.sprintf "held gate 0 %d" target.index) line;
        applied events hold target.index;
        if wanted = 0 then begin
          ignore (call events "0" "getgid");
          require events (ending "0" (Exited 0))
        end;
        if wanted = 137 then begin
          result None target;
          require events (ending "0" (Signaled "SIGKILL"))
        end;
        if wanted = 125 then begin
          result None target;
          expect "detached root is still present" (not (Sys.file_exists (Printf.sprintf "/proc/%d" pid)));
          expect "no terminal event for detached root"
            (List.mem (Lost "0") events || List.mem (ending "0" (Signaled "SIGKILL")) events)
        end;
        if rendezvous then begin
          let child = call events "0.1" "getpgid" in
          let after = call events "0" "getgid" in
          let returned = Option.get child.returned in
          let entered = Enter { place = "0"; index = after.index; name = after.name;
                                arguments = after.arguments } in
          precedes events (Held { label = "gate"; place = "0"; index = target.index })
            (Return { place = "0.1"; index = child.index; returned });
          precedes events (Return { place = "0.1"; index = child.index; returned }) entered
        end))

let deadlocked dir =
  let output = dir ^ "/trace" in
  let input = dir ^ "/commands" in
  write input ("release gate when 0.1:getpgid:1@exit\n" ^
               "release other when 0:getpgid:1@exit\n");
  let control = Unix.openfile input [Unix.O_RDONLY; Unix.O_CLOEXEC] 0 in
  let hold = rule "getpgid" (Hold "gate") in
  let other = rule ~place:"0.1" "getpgid" (Hold "other") in
  worker ~control
    (fun () -> run ~calls:["getpgid"] ~rules:[hold; other] ~control output "rendezvous" (data dir))
    (fun finish ->
      ignore (await_line output (String.starts_with ~prefix:"held gate 0 "));
      write (data dir) "";
      finish 125;
      let events = Reader.read output in
      List.iter (fun (place, label) ->
        let target = call events place "getpgid" in
        require events (Held { label; place; index = target.index });
        result None target;
        expect ("held process " ^ place ^ " did not terminate")
          (List.mem (Lost place) events || List.mem (ending place (Signaled "SIGKILL")) events))
        ["0", "gate"; "0.1", "other"])

let outside_kill dir =
  let output = dir ^ "/trace" in
  let path = data dir in
  Unix.mkfifo path 0o600;
  worker (fun () -> run ~calls:["read"] output "blocked" path) (fun finish ->
    let pid = process_number output "0" in
    let on_fifo = function Descriptor (_, Some target) -> target = path | _ -> false in
    ignore (await_line output (fun line ->
      String.starts_with ~prefix:"enter 0 " line &&
      match Reader.event_of_line line with
      | Enter { name = "read"; arguments; _ } -> List.exists on_fifo arguments
      | _ -> false));
    with_pidfd pid (fun fd ->
      (* Read is x86-64 syscall 0. The FIFO is open read-write with no bytes and no writer. *)
      until (fun () ->
        if String.starts_with ~prefix:"0 " (read (Printf.sprintf "/proc/%d/syscall" pid))
        then Some () else None);
      kill fd);
    finish 137;
    let events = Reader.read output in
    let target = only "blocked read" (List.filter (fun call -> List.exists on_fifo call.arguments)
      (named events "0" "read")) in
    result None target;
    require events (ending "0" (Signaled "SIGKILL")))

type restart = Uninterrupted | Kernel | Same_arguments | Unused_argument | Changed_arguments

let read_restart mode dir =
    let fixture = match mode with
      | Uninterrupted -> "uninterrupted" | Kernel -> "restart"
       | Same_arguments -> "same-retry" | Unused_argument -> "unused-argument-retry"
       | Changed_arguments -> "changed-retry"
    in
    let output = dir ^ "/" ^ fixture in
    let path = dir ^ "/" ^ fixture ^ "-fifo" in
    let place = "0.1" in
    let first = rule ~place "read" (Delay 0) in
    let leave = rule ~place ~moment:At_exit "read" (Delay 0) in
    let second = rule ~place ~occurrence:2 "read" (Error "EIO") in
    let entry line =
      match String.split_on_char ' ' line with
      | (("enter" | "again") as kind) :: "0.1" :: index :: "read" :: _ ->
          Some (kind, int_of_string index)
      | _ -> None in
    let entries trace = pick entry trace in
    Unix.mkfifo path 0o600;
    worker (fun () -> run ~calls:["read"; "getpgid"] ~rules:[first; leave; second] output fixture path)
      (fun finish ->
        let pid = process_number output place in
        ignore (await_line output (fun line -> entry line <> None));
        if mode <> Uninterrupted then begin
          with_pidfd pid (fun fd ->
            until (fun () ->
              if String.starts_with ~prefix:"0 " (read (Printf.sprintf "/proc/%d/syscall" pid))
              then Some () else None);
            interrupt fd);
          let prefix = until (fun () ->
            match entries (snapshot output) with
            | (first, _) :: (second, _) :: _ -> Some [first; second]
            | _ -> None) in
          let wanted = if mode = Changed_arguments then "enter" else "again" in
          equal "interrupted read and retry line kinds" (String.concat ", ") ["enter"; wanted] prefix
        end;
        if mode <> Changed_arguments then begin
          let fifo = Unix.openfile path [Unix.O_WRONLY; Unix.O_NONBLOCK; Unix.O_CLOEXEC] 0 in
          Fun.protect ~finally:(fun () -> Unix.close fifo) (fun () ->
            equal "fixture bytes sent" string_of_int 2 (Unix.write_substring fifo "xy" 0 2))
        end;
        let wanted = match mode with
          | Uninterrupted | Changed_arguments -> ["enter"; "enter"]
           | Kernel | Same_arguments | Unused_argument -> ["enter"; "again"; "enter"] in
        finish 0;
        let trace = lines (read output) in
        equal "read line kinds" (String.concat ", ") wanted (List.map fst (entries trace));
        let events = Reader.read output in
        let first_index, successful, failed = match mode, List.map snd (entries trace) with
          | Uninterrupted, [successful; failed] -> successful, Some successful, failed
          | Changed_arguments, [first; failed] -> first, None, failed
           | (Kernel | Same_arguments | Unused_argument), [first; successful; failed] ->
               first, Some successful, failed
          | _ -> assert false
        in
        if mode <> Uninterrupted then begin
          let raw = Printf.sprintf "exit 0.1 %d error ERESTARTSYS" first_index in
          expect "restart code was not written" (List.mem raw trace);
          let kernel_exit = Return { place; index = first_index; returned = Failed "ERESTARTSYS" } in
          require events (Signal { place; name = "SIGUSR1" });
          let handler = call events place "getpgid" in
          expect "handler call must be between interruption and retry"
            (first_index < handler.index && handler.index < Option.value ~default:failed successful);
          precedes events kernel_exit
            (Return { place; index = handler.index; returned = Option.get handler.returned })
        end;
        let after_first = match successful with
          | Some index ->
              require events (Return { place; index; returned = Value 1L });
              [index, leave; failed, second]
          | None -> [failed, second]
        in
        require events (Return { place; index = failed; returned = Failed "EIO" });
        let applied = pick (function Applied { index; rule; _ } -> Some (index, rule) | _ -> None) events in
        expect "entry rule ran more than once, exit rule ran at a restart, or rank shifted"
          (applied = (first_index, first) :: after_first);
        let grouped = named events place "read" in
        let first_return = if mode = Changed_arguments then Failed "ERESTARTSYS" else Value 1L in
        expect "trace reader did not preserve the two read occurrences"
          (List.map (fun call -> call.index, call.returned) grouped =
           [first_index, Some first_return; failed, Some (Failed "EIO")]))

let orphan dir =
  let output = dir ^ "/trace" in
  worker (fun () -> run ~calls:["getpgid"] output "orphan" (data dir)) (fun finish ->
    ignore (await_line output ((=) "end 0 exited 23"));
    write (data dir) "";
    finish 23;
    let events = Reader.read output in
    ignore (call events "0.1" "getpgid");
    precedes events (ending "0" (Exited 23)) (ending "0.1" (Exited 17)))

let short_lived_creators dir =
  let output = dir ^ "/trace" in
  worker (fun () -> run ~calls:["getpgid"] output "short-lived-creators" (data dir)) (fun finish ->
    ignore (await_line output ((=) "end 0 exited 23"));
    (* All grandchildren are still waiting at the gate when the root ends. *)
    write (data dir) "";
    finish 23;
    let events = Reader.read output in
    let places = pick (function Process { place; _ } -> Some place | _ -> None) events in
    let ends = pick (function End { place; ending } -> Some (place, ending) | _ -> None) events in
    equal "root, 24 creators and 24 grandchildren" string_of_int 49 (List.length places);
    equal "every reported process ended" (String.concat ", ")
      (List.sort String.compare places) (List.sort String.compare (List.map fst ends));
    let grandchildren = pick (function place, Exited 17 -> Some place | _ -> None) ends in
    equal "all grandchildren passed the gate" string_of_int 24 (List.length grandchildren);
    List.iter (fun place -> ignore (call events place "getpgid")) grandchildren)

let invalid dir =
  let output = dir ^ "/trace" in
  (match run ~bytes:65537 output "leaf" "" with
   | _ -> failwith "out-of-range bytes did not raise Invalid_argument"
   | exception Invalid_argument _ -> ());
  expect "invalid request created an output file" (not (Sys.file_exists output))

(* docs/tracer.md, "--writing-opens". The flags are those of Linux on x86-64. *)
let opening_calls = ["open"; "openat"; "openat2"]

type opening = { syscall : string; given : string; flags : int64 option; writes : bool }

(* The openings of the fixture "writing-opens", in its order. *)
let openings dir =
  let at syscall given flags writes = { syscall; given; flags = Some flags; writes } in
  let file = data dir and made leaf = Filename.concat dir leaf in
  let unreadable = { syscall = "openat2"; given = "data"; flags = None; writes = true } in
  [ at "open" file 0L false;                             (* to read *)
    at "openat" file 0L false;
    at "openat" file 657408L false;                      (* NONBLOCK, NOFOLLOW, CLOEXEC *)
    at "openat" dir 65536L false;                        (* DIRECTORY, a part of O_TMPFILE *)
    at "openat" (made "absent") 0L false;                (* fails *)
    at "openat" file 1L true;                            (* to write *)
    at "open" file 1L true;
    at "openat" file 2L true;
    at "openat" file 3L true;                            (* access mode 3 *)
    at "open" file 3L true;
    at "openat" (made "made-openat") 64L true;           (* to create *)
    at "open" (made "made-open") 193L true;
    at "openat" file 1024L true;                         (* to append *)
    at "openat" file 1025L true;
    at "openat" file 512L true;                          (* to truncate *)
    at "openat" dir 4259840L true;                       (* O_TMPFILE alone, refused *)
    at "openat" dir 4259842L true;
    at "openat" (made "absent") 1L true;                 (* fails *)
    at "openat2" "data" 0L false;
    at "openat2" "data" 524288L false;
    at "openat2" "data" 1L true;
    at "openat2" "data" 2L true;
    at "openat2" "made-openat2" 64L true;
    at "openat2" "data" 1024L true;
    at "openat2" "data" 512L true;
    unreadable;                                          (* a null address *)
    unreadable ]                                         (* an unmapped page *)

let opening syscall arguments =
  let given, flags = match syscall, arguments with
    | "open", Text path :: Number flags :: _ -> path, Some flags
    | "openat", _ :: Text path :: Number flags :: _ -> path, Some flags
    | "openat2", _ :: Text path :: Open_how how :: _ -> path, Some how.flags
    | "openat2", _ :: Text path :: Undecoded :: _ -> path, None
    | _ -> failwith ("undecoded arguments of " ^ syscall)
  in
  syscall, given, flags

let show_openings list =
  String.concat "; " (List.map (fun (syscall, given, flags) ->
    Printf.sprintf "%s %s %s" syscall given
      (Option.fold ~none:"-" ~some:Int64.to_string flags)) list)

(* An O_TMPFILE file has no name: its descriptor shows its inode number. *)
let unnumbered line =
  match String.split_on_char '#' line with
  | first :: rest ->
      let digit c = c >= '0' && c <= '9' in
      let strip part =
        let n = ref 0 in
        while !n < String.length part && digit part.[!n] do incr n done;
        String.sub part !n (String.length part - !n) in
      String.concat "#" (first :: List.map strip rest)
  | [] -> line

(* The lines of a trace, without what differs from a run to the next: the host's numbers, the inodes. *)
let stable_lines output =
  match lines (read output) with
  | first :: rest ->
      let pid = only "root process line" (List.filter_map (fun line ->
        match Reader.event_of_line line with
        | Process { place = "0"; pid } -> Some (string_of_int pid)
        | _ -> None) rest) in
      let own = "/proc/" ^ pid ^ "/" in
      let width = String.length own in
      let rec replace line from =
        if from + width > String.length line then line
        else if String.sub line from width = own then
          String.sub line 0 from ^ "/proc/self/" ^
          String.sub line (from + width) (String.length line - from - width)
        else replace line (from + 1) in
      first :: List.map (fun line ->
        if String.starts_with ~prefix:"process 0 " line then "process 0 1"
        else unnumbered (replace line 0)) rest
  | [] -> failwith "empty trace"

let remove dir leaves =
  List.iter (fun leaf ->
    let file = Filename.concat dir leaf in
    if Sys.file_exists file then Unix.unlink file) leaves

(* Runs a fixture without the option, then with it, on the same files. *)
let both ?calls ?(rules = []) ~prepare dir name =
  let one stem runner =
    prepare ();
    let output = Filename.concat dir stem in
    remove dir [stem];
    equal (name ^ " status, " ^ stem) string_of_int 0
      (runner ~output ~calls ~bytes:0 ~rules ~control:None ~program:self ~arguments:[name; dir]);
    ignore (Reader.read output);
    stable_lines output
  in
  let without = one "all" Engine.run in
  let with_option = one "filtered" Engine.run_writing_opens in
  without, with_option

(* The entries of the root, [again] ones included: index, name, arguments. *)
let entries trace =
  pick (fun line -> match Reader.event_of_line line with
    | Enter { place = "0"; index; name; arguments } -> Some (index, name, arguments)
    | Again { place = "0"; index; name; arguments } -> Some (index, name, arguments)
    | _ -> None) (List.tl trace)

(* The trace without the [enter], [again] and [exit] lines of the given entries. *)
let without_entries indexes trace =
  List.filter (fun line ->
    match String.split_on_char ' ' line with
    | ("enter" | "again" | "exit") :: "0" :: index :: _ ->
        not (List.mem (int_of_string index) indexes)
    | _ -> true) trace

let same_lines description expected seen =
  equal description (String.concat "\n") expected seen

(* The index of the getpgid that opens the fixture's part of the trace. *)
let marker entries =
  match List.filter (fun (_, name, _) -> name = "getpgid") entries with
  | (index, _, _) :: _ -> index
  | [] -> failwith "no getpgid marks the start of the fixture"

let made = ["made-openat"; "made-open"; "made-openat2"]
let fresh dir () = remove dir made; write (data dir) "x"

let writing_opens dir =
  let wanted = openings dir in
  let full, filtered = both ~calls:("getpgid" :: opening_calls) ~prepare:(fresh dir)
    dir "writing-opens" in
  let all_entries = entries full in
  let start = marker all_entries in
  let opened = List.filter (fun (_, name, _) -> List.mem name opening_calls) all_entries in
  let startup, own = List.partition (fun (index, _, _) -> index < start) opened in
  let show_one (w : opening) = w.syscall, w.given, w.flags in
  equal "openings without the option" show_openings (List.map show_one wanted)
    (List.map (fun (_, name, arguments) -> opening name arguments) own);
  let unrecorded =
    List.map (fun (index, _, _) -> index) startup @
    pick Fun.id (List.map2 (fun w (index, _, _) -> if w.writes then None else Some index)
      wanted own) in
  equal "openings with the option" show_openings
    (List.map show_one (List.filter (fun w -> w.writes) wanted))
    (List.filter_map (fun (_, name, arguments) ->
      if List.mem name opening_calls then Some (opening name arguments) else None)
      (entries filtered));
  same_lines "only the lines of read-only openings are left out, indexes unchanged"
    (without_entries unrecorded full) filtered;
  remove dir made

(* With every call recorded, and with --calls naming one of the three. *)
let writing_opens_selection dir =
  let summary trace = List.map (fun (index, name, _) -> index, name) (entries trace) in
  let show list = String.concat " " (List.map (fun (i, n) -> Printf.sprintf "%d:%s" i n) list) in
  let full, filtered = both ~prepare:(fresh dir) dir "writing-opens" in
  let start = marker (entries full) in
  let own = List.filter (fun (i, name, _) -> i > start && List.mem name opening_calls)
    (entries full) in
  let writing = List.map2 (fun w (index, _, _) -> index, w.writes) (openings dir) own in
  let expected = List.filter (fun (index, name) ->
    not (List.mem name opening_calls) || List.assoc_opt index writing = Some true)
    (summary full) in
  equal "every other call is recorded as without the option" show expected (summary filtered);
  let full, filtered = both ~calls:["open"; "getpgid"] ~prepare:(fresh dir) dir "writing-opens" in
  let start = marker (entries full) in
  let expected = List.filter (fun (index, name, _) ->
    name = "getpgid" || (index > start &&
      List.assoc_opt index writing = Some true && name = "open")) (entries full) in
  equal "--calls open records only the writing calls of open" show
    (List.map (fun (i, n, _) -> i, n) expected) (summary filtered);
  remove dir made

let ruled_opens dir =
  let fail_open = rule "open" (Error "EIO") in
  let fail_openat2 = rule "openat2" (Error "EIO") in
  let delay_second = rule ~occurrence:2 ~moment:At_exit "open" (Delay 0) in
  let full, filtered = both ~calls:("getpgid" :: opening_calls)
    ~rules:[fail_open; fail_openat2; delay_second] ~prepare:(fresh dir) dir "ruled-opens" in
  let start = marker (entries full) in
  match List.filter (fun (index, _, _) -> index > start) (entries full) with
  | [(first, "open", _); (second, "openat2", _); (third, "open", _); (_, "open", _)] ->
      let startup = pick (fun (index, name, _) ->
        if index < start && name <> "getpgid" then Some index else None) (entries full) in
      same_lines "a rule keeps its line on an opening that has none"
        (without_entries (first :: second :: third :: startup) full) filtered;
      equal "rule and unused lines" (String.concat "\n")
        [ Printf.sprintf "rule 0 %d 0:open:1:error=EIO" first;
          Printf.sprintf "rule 0 %d 0:openat2:1:error=EIO" second;
          Printf.sprintf "rule 0 %d 0:open:2:delay=0@exit" third ]
        (List.filter (fun line -> String.starts_with ~prefix:"rule " line ||
           String.starts_with ~prefix:"unused " line) filtered)
  | _ -> failwith "expected open, openat2, open, open after the marker"

let restarted_opens dir =
  let fifos = ["read-fifo"; "write-fifo"] in
  let prepare () =
    remove dir fifos;
    List.iter (fun leaf -> Unix.mkfifo (Filename.concat dir leaf) 0o600) fifos in
  let full, filtered = both ~calls:("getpgid" :: opening_calls) ~prepare dir "restarted-opens" in
  let start = marker (entries full) in
  let own = List.filter (fun (index, _, _) -> index > start) (entries full) in
  let kinds trace = pick (fun line -> match Reader.event_of_line line with
    | Again { name; arguments = Text path :: _; _ } -> Some (name ^ " " ^ Filename.basename path)
    | _ -> None) (List.tl trace) in
  equal "restarted openings without the option" (String.concat ", ")
    ["open read-fifo"; "open write-fifo"] (kinds full);
  equal "restarted openings with the option" (String.concat ", ")
    ["open write-fifo"] (kinds filtered);
  let read_only =
    pick (fun (index, name, arguments) ->
      match name, arguments with
      | "open", Text path :: _ when Filename.basename path = "read-fifo" -> Some index
      | _ -> None) own @
    pick (fun (index, name, _) ->
      if index < start && name <> "getpgid" then Some index else None) (entries full) in
  equal "entry and again of the reading open" string_of_int 2
    (List.length (List.filter (fun (index, _, _) -> List.mem index read_only) own));
  same_lines "an unrecorded opening has no again line and no exit line"
    (without_entries read_only full) filtered;
  remove dir fifos

let cases = [
  "forks, exec, thread and arguments", tree;
  "thread exec retains its place", thread_exec;
  "filtered indexes", indexes;
  "error suppresses a call", error;
  "failed close closes", close (Error "EIO") "close";
  "negative result on close leaves it open", close (Result (-5)) "result-close";
  "result on an unrecorded call", replacement;
  "exit replaces a call", write_action (Exit_with 37) At_entry 37 None "";
  "kill at entry", write_action Kill At_entry 137 None "";
  "kill at exit", write_action Kill At_exit 137 (Some (Value 4L)) "done";
  "signal at entry", signal At_entry;
  "signal at exit", signal At_exit;
  "delays at entry in rule order", delay At_entry;
  "delays at exit in rule order", delay At_exit;
  "place and occurrence", rank;
  "unused rules", unused;
  "onward rules apply at entry and exit and can be unused", onward_rules;
  "onward occurrence is invalid with hold", onward_hold;
  "openat2 shows its third argument or an unreadable address", open_how;
  "release at entry", control At_entry (Live "release gate\n") 0;
  "release at exit when another call returns",
    control At_exit (Live "release gate when 0.1:getpgid:1@exit\n") 0;
  "kill held call", control At_entry (Live "kill gate\n") 137;
  "detach held call", control At_entry (Live "detach\n") 125;
  "EOF with held call", control At_entry Close_at_hold 125;
  "release before hold", control At_entry (Before "release gate\n") 0;
  "kill before hold", control At_entry (Before "kill gate\n") 137;
  "command file ends with pending when",
    control At_exit (Before "release gate when 0.1:getpgid:1@exit\n") 0;
  "every held process waits while control is open",
    control ~single:true At_entry (Live "release gate\n") 0;
  "EOF with all holds waiting for an unreachable when", deadlocked;
  "uninterrupted read occurrences", read_restart Uninterrupted;
  "kernel-restarted read keeps its occurrence", read_restart Kernel;
  "EINTR retry with the same arguments keeps its occurrence", read_restart Same_arguments;
  "EINTR retry changing an unused argument keeps its occurrence", read_restart Unused_argument;
  "EINTR retry with different arguments advances the occurrence", read_restart Changed_arguments;
  "outside kill inside a call", outside_kill;
  "wait for surviving child", orphan;
  "collect the children of short-lived creators", short_lived_creators;
  "invalid request does not create output", invalid;
  "writing opens: read, write, create, append, truncate, mode 3, openat2", writing_opens;
  "writing opens: the other calls and --calls", writing_opens_selection;
  "writing opens: rules on openings that are not recorded", ruled_opens;
  "writing opens: a restarted opening", restarted_opens;
]

let () =
  if Array.length Sys.argv = 3 then fixture self Sys.argv.(1) Sys.argv.(2);
  let directory = Filename.temp_file ~temp_dir:(Sys.getcwd ()) "tracer-test-" "" in
  Unix.unlink directory;
  Unix.mkdir directory 0o700;
  let failures = List.fold_left (fun count (name, test) ->
    let path = directory ^ "/" ^ name in
    Unix.mkdir path 0o700;
    match test path with
    | () -> Printf.printf "PASS %s\n%!" name; count
    | exception exn ->
        Printf.printf "FAIL %s\n%!" name;
        Printf.eprintf "%s: %s\nEvidence: %s\n%!" name (Printexc.to_string exn) path;
        count + 1) 0 cases in
  Printf.printf "%d passed, %d failed\n%!" (List.length cases - failures) failures;
  if failures <> 0 then exit 1;
  List.iter (fun (name, _) ->
    let path = directory ^ "/" ^ name in
    List.iter (fun leaf ->
      let file = path ^ "/" ^ leaf in
      if Sys.file_exists file then Unix.unlink file)
      ["trace"; "data"; "all"; "filtered"; "commands"; "uninterrupted"; "uninterrupted-fifo";
         "restart"; "restart-fifo"; "same-retry"; "same-retry-fifo"; "changed-retry"; "changed-retry-fifo";
         "unused-argument-retry"; "unused-argument-retry-fifo"];
    Unix.rmdir path) cases;
  Unix.rmdir directory
