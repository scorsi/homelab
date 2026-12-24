let ( / ) = Filename.concat

type input = { path : string; executable : bool }

type fields = {
  program : string;
  arguments : string list;
  inputs : input list;
  environment : (string * string) list;
  deadline_ms : int;
  memory_bytes : int;
  states_class : bool;
  result_files : string list;
}

type t = fields

let fields run = run

(* The run *)

let holds_nul text = String.contains text '\000'

(* The program is started as [../in/PATH], and the system takes paths of 4,095 bytes. *)
let is_input_path path =
  let is_component name =
    not (List.mem name [""; "."; ".."]) && String.length name <= 255 && not (holds_nul name) in
  String.length path <= 4089 && List.for_all is_component (String.split_on_char '/' path)

let is_result_name name =
  let is_first = function 'a' .. 'z' | '0' .. '9' -> true | _ -> false in
  name <> "" && String.length name <= 255 && is_first name.[0]
  && String.for_all (fun c -> is_first c || c = '.' || c = '_' || c = '-') name

(* The first element that a list holds already. *)
let repeated names =
  let seen = Hashtbl.create 16 in
  List.find_opt
    (fun name -> Hashtbl.mem seen name || (Hashtbl.add seen name (); false))
    names

(* Every directory that an input needs, with the first input that needs it. *)
let needed_directories inputs =
  let needed = Hashtbl.create 16 in
  List.iter
    (fun {path; _} ->
      String.iteri
        (fun at c ->
          let directory = if c = '/' then String.sub path 0 at else "" in
          if c = '/' && not (Hashtbl.mem needed directory) then Hashtbl.add needed directory path)
        path)
    inputs;
  needed

let make run =
  let (let*) = Result.bind in
  let none_of find text = match find with None -> Ok () | Some value -> Error (text value) in
  let check condition text = if condition then Ok () else Error text in
  let paths = List.map (fun input -> input.path) run.inputs in
  let names = List.map fst run.environment in
  let* () =
    none_of (List.find_opt (fun path -> not (is_input_path path)) paths)
      (Printf.sprintf "invalid input path %S") in
  let* () = none_of (repeated paths) (Printf.sprintf "input %S is given twice") in
  let needed = needed_directories run.inputs in
  let* () =
    none_of
      (List.find_map
         (fun path -> Option.map (fun other -> path, other) (Hashtbl.find_opt needed path)) paths)
      (fun (path, other) -> Printf.sprintf "input %S is a directory of input %S" path other) in
  let* () =
    check (List.mem {path = run.program; executable = true} run.inputs)
      (Printf.sprintf "program %S is not an executable input" run.program) in
  let* () =
    none_of (List.find_index holds_nul run.arguments)
      (fun index -> Printf.sprintf "argument %d holds a NUL byte" (index + 1)) in
  let* () =
    none_of (List.find_opt (fun n -> n = "" || String.contains n '=' || holds_nul n) names)
      (Printf.sprintf "invalid environment name %S") in
  let* () = none_of (repeated names) (Printf.sprintf "environment name %S is given twice") in
  let* () =
    none_of (List.find_opt (fun (_, value) -> holds_nul value) run.environment)
      (fun (name, _) -> Printf.sprintf "value of environment name %S holds a NUL byte" name) in
  let* () = check (run.deadline_ms >= 1) "deadline is not positive" in
  let* () = check (run.memory_bytes >= 1) "memory bound is not positive" in
  let* () =
    none_of (List.find_opt (fun name -> not (is_result_name name)) run.result_files)
      (Printf.sprintf "invalid result file name %S") in
  let* () =
    check (not (List.mem "statement" run.result_files))
      "result file name \"statement\" is reserved" in
  let* () =
    none_of (repeated run.result_files) (Printf.sprintf "result file %S is given twice") in
  Ok run

(* Classification *)

type ending =
  | Refused of string
  | Lost of string
  | Failed of string
  | Not_started of string
  | Deadline
  | Exited of int
  | Signaled of int

type statement =
  | Not_read
  | Missing
  | Unreadable of string
  | Malformed of string
  | Stated of Test_statement.t

type result_file = Present of string | Absent | Not_regular | Unreadable of string
type class_ = Pass | Failure | Infrastructure_error | Timeout

let class_of_statement : Test_statement.class_ -> class_ = function
  | Pass -> Pass
  | Failure -> Failure
  | Infrastructure_error -> Infrastructure_error
  | Timeout -> Timeout

let classify run ending (statement : statement) result_files =
  if List.map fst result_files <> run.result_files then
    invalid_arg "Test_run.classify: not the result files of the run";
  let read = run.states_class && match ending with
    | Exited _ | Signaled _ -> true
    | Refused _ | Lost _ | Failed _ | Not_started _ | Deadline -> false in
  if read <> (statement <> Not_read) then
    invalid_arg "Test_run.classify: not a statement that the run reads";
  let broken text = Infrastructure_error, Some text in
  let pass () =
    let fault : string * result_file -> string option = function
      | _, Present _ -> None
      | name, Absent -> Some (Printf.sprintf "result file %s is missing" name)
      | name, Not_regular -> Some (Printf.sprintf "result file %s is not a regular file" name)
      | _, Unreadable text -> Some text in
    match List.find_map fault result_files with
    | None -> Pass, None
    | Some text -> broken text in
  let stated ending_text status =
    match statement with
    | Not_read -> assert false (* refused above *)
    | Missing -> broken (Printf.sprintf "the program %s without a statement" ending_text)
    | Malformed message ->
        broken (Printf.sprintf "the program %s with a malformed statement: %s" ending_text message)
    | Unreadable text -> broken text
    | Stated {class_ = Pass; _} when status = Some 0 -> pass ()
    | Stated {class_; reason} when class_ <> Pass && status = Some 1 ->
        class_of_statement class_, reason
    | Stated {class_; _} ->
        broken
          (Printf.sprintf "the program stated %s and %s" (Test_statement.class_name class_)
             ending_text) in
  let ended text status =
    if run.states_class then stated text status
    else if status = Some 0 then pass ()
    else Failure, Some ("the program " ^ text) in
  match ending with
  | Refused text | Lost text | Failed text | Not_started text -> broken text
  | Deadline ->
      Timeout, Some (Printf.sprintf "the program had not ended after %d ms" run.deadline_ms)
  | Exited status -> ended (Printf.sprintf "exited with status %d" status) (Some status)
  | Signaled signal -> ended (Printf.sprintf "was killed by signal %d" signal) None

(* Failed calls *)

(* The text of a failure: the diagnostic of a call, or why the inputs are not those of the run. *)
exception Broken of string

type who = Command | Holder | Supervisor | Program

let diagnostic who ?path name message =
  let who = match who with
    | Command -> "command"
    | Holder -> "holder"
    | Supervisor -> "supervisor"
    | Program -> "program" in
  Printf.sprintf "%s: %s: %s" who (String.concat " " (name :: Option.to_list path)) message

(* [attempt who name call] makes a system call, again as long as a signal interrupts it. [name]
   is that of the system call, which [Unix] names otherwise, and [path] that of what the call
   works on. *)
let rec attempt ?path who name call =
  try call () with
  | Unix.Unix_error (Unix.EINTR, _, _) -> attempt ?path who name call
  | Unix.Unix_error (code, _, _) ->
      raise (Broken (diagnostic who ?path name (Unix.error_message code)))

let unexpected ~path who name = raise (Broken (diagnostic who ~path name "unexpected text"))

(* The system closes a descriptor although it says that a signal interrupted it. *)
let close who descriptor =
  let interrupted = ref false in
  attempt who "close" (fun () ->
      try Unix.close descriptor with
      | Unix.Unix_error (Unix.EINTR, _, _) as failure -> interrupted := true; raise failure
      | Unix.Unix_error (Unix.EBADF, _, _) when !interrupted -> ())

(* Nothing rests on the end of what was only read, nor of what a process closes as it returns. *)
let close_quietly descriptor = try Unix.close descriptor with Unix.Unix_error _ -> ()

(* One call, unless the system takes a part of the bytes only: the next one says why. *)
let write ?path who descriptor text =
  let length = String.length text in
  let rec from at =
    let count =
      attempt ?path who "write" (fun () ->
          Unix.single_write_substring descriptor text at (length - at)) in
    if at + count < length then from (at + count) in
  from 0

let read_some ?path who descriptor buffer at =
  attempt ?path who "read" (fun () -> Unix.read descriptor buffer at (Bytes.length buffer - at))

(* What a pipe gives until its end. [read] fills a buffer from its start. *)
let read_to_end read =
  let text = Buffer.create 256 and buffer = Bytes.create 4096 in
  let rec go () =
    match read buffer with
    | 0 -> Buffer.contents text
    | count -> Buffer.add_subbytes text buffer 0 count; go () in
  go ()

(* One byte of a pipe, or nothing at its end. *)
let read_byte who descriptor =
  let buffer = Bytes.create 1 in
  Bytes.sub_string buffer 0 (read_some who descriptor buffer 0)

let wait_child who pid = snd (attempt who "wait4" (fun () -> Unix.waitpid [] pid))

(* How a process ended. *)
let ended : Unix.process_status -> string = function
  | WEXITED status -> Printf.sprintf "exited with status %d" status
  | WSIGNALED signal | WSTOPPED signal ->
      Printf.sprintf "was killed by signal %d" (Test_linux.signal_number signal)

(* The outcome record *)

let max_outcome = 8192
let outcome_start = "test-outcome 1\n"

let print_outcome ending =
  let diagnostic word text =
    let room = max_outcome - String.length outcome_start - String.length word - 2 in
    let rec boundary at =
      if at > 0 && Char.code text.[at] land 0xc0 = 0x80 then boundary (at - 1) else at in
    let text = if String.length text <= room then text else String.sub text 0 (boundary room) in
    word ^ " " ^ text in
  let line = match ending with
    | Exited status -> Printf.sprintf "exited %d" status
    | Signaled signal -> Printf.sprintf "signaled %d" signal
    | Deadline -> "deadline"
    | Not_started text -> diagnostic "not-started" text
    | Failed text -> diagnostic "failed" text
    | Refused _ | Lost _ -> invalid_arg "Test_run.print_outcome" in
  outcome_start ^ line ^ "\n"

let read_outcome bytes =
  let length = String.length bytes and start = String.length outcome_start in
  if length > max_outcome || length < start + 2 || bytes.[length - 1] <> '\n'
     || not (String.starts_with ~prefix:outcome_start bytes)
  then None
  else
    let line = String.sub bytes start (length - start - 1) in
    let word, rest = match String.index_opt line ' ' with
      | None -> line, None
      | Some at ->
          String.sub line 0 at, Some (String.sub line (at + 1) (String.length line - at - 1)) in
    let number low high text = match int_of_string_opt text with
      | Some n when n >= low && n <= high && string_of_int n = text -> Some n
      | Some _ | None -> None in
    match word, rest with
    | "exited", Some text -> Option.map (fun n -> Exited n) (number 0 255 text)
    | "signaled", Some text -> Option.map (fun n -> Signaled n) (number 1 64 text)
    | "deadline", None -> Some Deadline
    | "not-started", Some text when text <> "" -> Some (Not_started text)
    | "failed", Some text when text <> "" -> Some (Failed text)
    | _ -> None

(* The holder and the supervisor end with status 0, but after a failure of supervision. *)
let status_of_outcome = function Failed _ -> 1 | _ -> 0

(* What the processes of a run are given *)

(* Everything is made before the first process is: a child allocates little and reads nothing of
   the run. *)
type plan = {
  command : int;
  uid : int;
  gid : int;
  supervision : Unix.file_descr;
  supervision_path : string;
  outcome : Unix.file_descr;
  outcome_path : string;
  output : Unix.file_descr;
  errors : Unix.file_descr;
  null : Unix.file_descr;
  liveness : Unix.file_descr;  (* the end that is written *)
  working_directory : string;
  started_as : string;
  argument_vector : string array;
  environment_vector : string array;
  deadline : float;  (* in seconds *)
  data_limit : int;
}

let ready = "!"
let go = "!"
let starting = "x"

(* The program, before it is started *)

external descriptor_of_number : int -> Unix.file_descr = "%identity"

let exec_pipe_number = 3

let start_program plan exec_pipe =
  let report = ref exec_pipe in
  let duplicate source target =
    attempt Program "dup3" (fun () -> Unix.dup2 ~cloexec:false source target) in
  (try
     duplicate plan.null Unix.stdin;
     duplicate plan.output Unix.stdout;
     duplicate plan.errors Unix.stderr;
     attempt Program "dup3" (fun () -> Test_linux.duplicate_closing exec_pipe exec_pipe_number);
     report := descriptor_of_number exec_pipe_number;
     attempt Program "close_range" (fun () -> Test_linux.close_from (exec_pipe_number + 1));
     Test_linux.reset_signals ~ignore_pipe:false;
     ignore (Unix.umask 0o022);
     attempt Program ~path:plan.working_directory "chdir" (fun () ->
         Unix.chdir plan.working_directory);
     let execve call = attempt Program ~path:plan.started_as "execve" call in
     (* Before the memory bound, which is for the program and not for this copy. *)
     let execution =
       execve (fun () ->
           try
             Test_linux.prepare_execution plan.started_as plan.argument_vector
               plan.environment_vector
           with Out_of_memory -> raise (Unix.Unix_error (Unix.ENOMEM, "execve", ""))) in
     attempt Program "prlimit64" (fun () -> Test_linux.set_data_limit plan.data_limit);
     write Program !report starting;
     execve (fun () -> Test_linux.execute execution)
   with
   | Broken text -> (try write Program !report text with _ -> ())
   | _ -> ());
  Unix._exit 127

(* The supervisor *)

(* The longest wait, in seconds, given to one call, which takes no more than 31 bits of them. *)
let longest_wait = 1e9

(* Whether a descriptor was seen readable before the deadline. Nothing says when it became so: the
   clock is read again once it is, and a wait that would start after the deadline is not made. *)
let rec readable descriptor deadline =
  let left = deadline -. Test_linux.monotonic_time () in
  left > 0. &&
  (* The call takes whole microseconds: one more, not to wait less than what is left. *)
  match Unix.select [descriptor] [] [] (Float.min longest_wait (left +. 1e-6)) with
  | [], _, _ -> left > longest_wait && readable descriptor deadline
  | _ -> Test_linux.monotonic_time () < deadline
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> readable descriptor deadline

let wait_readable descriptor deadline =
  attempt Supervisor "pselect6" (fun () -> readable descriptor deadline)

exception At_deadline

let observe plan =
  ignore (attempt Supervisor "setsid" Unix.setsid);
  let read_end, write_end = attempt Supervisor "pipe2" (Unix.pipe ~cloexec:true) in
  let deadline = Test_linux.monotonic_time () +. plan.deadline in
  match attempt Supervisor "clone" Unix.fork with
  | 0 -> start_program plan write_end
  | pid ->
      close Supervisor write_end;
      let before_deadline descriptor =
        if not (wait_readable descriptor deadline) then raise At_deadline in
      let status () =
        before_deadline (attempt Supervisor "pidfd_open" (fun () -> Test_linux.pidfd_open pid));
        wait_child Supervisor pid in
      try
        let said =
          read_to_end (fun buffer ->
              before_deadline read_end; read_some Supervisor read_end buffer 0) in
        if said = "" then
          Not_started (Printf.sprintf "program: %s before execve" (ended (status ())))
        else if said = starting then
          match status () with
          | Unix.WEXITED status -> Exited status
          | Unix.WSIGNALED signal | Unix.WSTOPPED signal ->
              Signaled (Test_linux.signal_number signal)
        else
          let skipped = if String.starts_with ~prefix:starting said then 1 else 0 in
          Not_started (String.sub said skipped (String.length said - skipped))
      with At_deadline -> Deadline

let end_everything () =
  attempt Supervisor "kill" Test_linux.kill_all;
  let rec collect () =
    let left = attempt Supervisor "wait4" (fun () ->
        try ignore (Unix.waitpid [] (-1)); true
        with Unix.Unix_error (Unix.ECHILD, _, _) -> false) in
    if left then collect () in
  collect ()

let supervise plan ~start:(start_read, start_write) ~report:(report_read, report) =
  let tell outcome = write Supervisor report (print_outcome outcome) in
  match
    attempt Supervisor "prctl" Test_linux.die_with_parent;
    close Supervisor start_write;
    close Supervisor report_read;
    write Supervisor report ready;
    read_byte Supervisor start_read
  with
  | exception Broken text -> tell (Failed text); Unix._exit 1
  | "" -> Unix._exit 1
  | _ ->
      let observed = try observe plan with Broken text -> Failed text in
      let outcome = match end_everything (), observed with
        | (), _ -> observed
        | exception Broken text ->
            (match observed with Failed _ | Not_started _ -> observed | _ -> Failed text) in
      tell outcome;
      Unix._exit (status_of_outcome outcome)

(* The holder *)

let write_file path text =
  let file =
    attempt ~path Holder "openat" (fun () ->
        Unix.openfile path [Unix.O_WRONLY; Unix.O_CLOEXEC] 0) in
  write ~path Holder file text;
  close_quietly file

(* A file of /proc, which one read gives whole. *)
let read_proc path =
  let file =
    attempt ~path Holder "openat" (fun () ->
        Unix.openfile path [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) in
  let buffer = Bytes.create 4096 in
  let count = read_some ~path Holder file buffer 0 in
  close_quietly file;
  Bytes.sub_string buffer 0 count

let supervision_record supervisor =
  let process = Printf.sprintf "/proc/%d" supervisor in
  let boot_path = "/proc/sys/kernel/random/boot_id" and stat_path = process / "stat" in
  (* The record takes its fields one after the other, and refuses a text that is not one. *)
  let taken ~path name (record : Test_work.supervision) =
    match Test_work.print_supervision record with
    | _ -> record
    | exception Invalid_argument _ -> unexpected ~path Holder name in
  let boot = match String.split_on_char '\n' (read_proc boot_path) with
    | [boot; ""] -> boot
    | _ -> unexpected ~path:boot_path Holder "read" in
  let record =
    taken ~path:boot_path "read"
      { Test_work.boot; holder = 1; supervisor; supervisor_start = "0"; pid_namespace = "0";
        user_namespace = "0"; ipc_namespace = "0" } in
  let stat = read_proc stat_path in
  let supervisor_start =
    (* Field 22. The second one, in parentheses, may hold spaces and parentheses. *)
    Option.bind (String.rindex_opt stat ')') (fun at ->
        let rest = String.sub stat (at + 1) (String.length stat - at - 1) in
        List.nth_opt (String.split_on_char ' ' rest) 20)
    |> Option.value ~default:"" in
  let record = taken ~path:stat_path "read" { record with supervisor_start } in
  let namespace name record_with =
    let path = process / "ns" / name in
    let text = attempt ~path Holder "readlink" (fun () -> Unix.readlink path) in
    let start = name ^ ":[" in
    let before = String.length start in
    let number =
      if String.starts_with ~prefix:start text && String.ends_with ~suffix:"]" text then
        String.sub text before (String.length text - before - 1)
      else "" in
    taken ~path "readlink" (record_with number) in
  let record = namespace "pid" (fun pid_namespace -> { record with pid_namespace }) in
  let record = namespace "user" (fun user_namespace -> { record with user_namespace }) in
  let record = namespace "ipc" (fun ipc_namespace -> { record with ipc_namespace }) in
  Test_work.print_supervision { record with holder = Unix.getpid () }

(* The bytes of the outcome: what the supervisor reported, when its end agrees with it. *)
let outcome_of_report report (status : Unix.process_status) =
  match read_outcome report, status with
  | Some (Failed _ as outcome), _ | Some outcome, WEXITED 0 -> outcome
  | _ -> Failed ("supervisor: " ^ ended status)

(* What the holder does once the supervisor is ready: it lets it go, when nothing failed. *)
let let_go plan supervisor start_write =
  let record = supervision_record supervisor in
  write ~path:plan.supervision_path Holder plan.supervision record;
  write Holder plan.liveness record;
  write Holder start_write go

(* What the supervisor reported, when it failed and ended before it was let go: the holder then
   met its absence, and what it reported says why. *)
let reported_failure start_write read_report =
  match close Holder start_write; read_outcome (read_report ()) with
  | Some (Failed _ as outcome) -> Some outcome
  | Some _ | None | exception Broken _ -> None

let supervised plan =
  attempt Holder "setpgid" Test_linux.leave_process_group;
  Test_linux.reset_signals ~ignore_pipe:true;
  attempt Holder "prctl" Test_linux.die_with_parent;
  if Unix.getppid () <> plan.command then Unix._exit 1;
  attempt Holder "unshare" Test_linux.unshare_namespaces;
  write_file "/proc/self/setgroups" "deny";
  write_file "/proc/self/gid_map" (Printf.sprintf "%d %d 1" plan.gid plan.gid);
  write_file "/proc/self/uid_map" (Printf.sprintf "%d %d 1" plan.uid plan.uid);
  let pipe () = attempt Holder "pipe2" (Unix.pipe ~cloexec:true) in
  let report_read, report_write as report = pipe () in
  let start_read, start_write as start = pipe () in
  match attempt Holder "clone" Unix.fork with
  | 0 -> (try supervise plan ~start ~report with _ -> Unix._exit 1)
  | supervisor ->
      close Holder report_write;
      close Holder start_read;
      let first = read_byte Holder report_read in
      let read_report () = read_to_end (fun buffer -> read_some Holder report_read buffer 0) in
      let finish report = outcome_of_report report (wait_child Holder supervisor) in
      if first <> ready then finish (first ^ read_report ())
      else
        match let_go plan supervisor start_write with
        | () -> close Holder start_write; finish (read_report ())
        | exception (Broken _ as failure) ->
            (match reported_failure start_write read_report with
             | Some outcome -> outcome
             | None -> raise failure)

let hold plan =
  (* Whatever makes a process of the run call [exit], none of the exit functions of the command
     is reached. *)
  at_exit (fun () -> Unix._exit 1);
  let outcome = try supervised plan with Broken text -> Failed text in
  write ~path:plan.outcome_path Holder plan.outcome (print_outcome outcome);
  Unix._exit (status_of_outcome outcome)

(* The command *)

let kind mode = mode land 0o170000
let regular = 0o100000
let directory = 0o040000

(* What the command has made of a run so far. *)
type session = {
  directory : Unix.file_descr;  (* RUN *)
  run_path : string;
  mutable opened : Unix.file_descr list;  (* in the order in which they were opened *)
  mutable entry : Unix.file_descr;  (* one that was just opened, or that is soon closed *)
  mutable ends : Unix.file_descr * Unix.file_descr;  (* of a pipe that was just made *)
  mutable mask : Test_linux.signal_mask option;  (* that of the command, from C6 to C8 *)
  mutable files : (string * Unix.file_descr) list;  (* those of C2 *)
  mutable failure : string option;  (* of the first failed call since the holder exists *)
}

(* A handler of the command may raise wherever the runtime allocates. What a call did is noted by
   a store alone, right after it: nothing can come in between. *)

let no_entry = descriptor_of_number (-1)

let keep_entry session =
  session.opened <- session.opened @ [session.entry];
  session.entry <- no_entry

let keep_ends session =
  session.opened <- session.opened @ [fst session.ends; snd session.ends];
  session.ends <- no_entry, no_entry

let close_kept session descriptor =
  session.opened <- List.filter (fun kept -> kept <> descriptor) session.opened

let close_entry session =
  if session.entry <> no_entry then begin
    close_quietly session.entry;
    session.entry <- no_entry
  end

let rec close_opened session =
  close_entry session;
  if fst session.ends <> no_entry then keep_ends session;
  match session.opened with
  | [] -> ()
  | descriptor :: rest ->
      close_quietly descriptor;
      session.opened <- rest;
      close_opened session

(* A holder that exists, and what was done of the steps C9 to C12, which wait for its end. *)
type started = {
  holder : int;
  mask : Test_linux.signal_mask;  (* that of the command *)
  liveness_read : Unix.file_descr;
  liveness : Unix.file_descr;
  mutable is_open : bool;  (* the end that is written *)
  mutable waited : int * Unix.process_status;  (* of the holder once C10 gave it *)
  mutable is_gone : bool;  (* there is no holder to wait for, nor to kill *)
  received : bytes;
  mutable count : int;  (* of the bytes received *)
  mutable is_whole : bool;
  mutable is_over : bool;  (* the supervisor was waited for *)
}

let status_of started =
  if fst started.waited = started.holder then Some (snd started.waited) else None

(* Every entry is looked at by its path from the run directory: one directory at a time is
   open. *)
let check_inputs session run =
  let run_path = session.run_path in
  let executable = Hashtbl.create 16 in
  List.iter (fun input -> Hashtbl.replace executable input.path input.executable) run.inputs;
  let needed = needed_directories run.inputs in
  let found = Hashtbl.create 16 in
  let refuse format = Printf.ksprintf (fun text -> raise (Broken text)) format in
  let rec walk below =
    let here = if below = "" then "in" else "in" / below in
    let path = run_path / here in
    attempt ~path Command "openat2" (fun () ->
        session.entry <- Test_linux.open_directory_at session.directory here);
    let names =
      attempt ~path Command "getdents64" (fun () -> Test_linux.names session.entry) in
    close_entry session;
    List.iter (fun name -> look (if below = "" then name else below / name))
      (List.sort String.compare names)
  and look path =
    let mode =
      attempt ~path:(run_path / "in" / path) Command "newfstatat" (fun () ->
          Test_linux.mode_at session.directory ("in" / path)) in
    match Hashtbl.find_opt executable path with
    | Some expected ->
        if kind mode <> regular then refuse "input %S is not a regular file" path;
        let is_executable = mode land 0o100 <> 0 in
        if is_executable <> expected then
          refuse "input %S is %sexecutable" path (if is_executable then "" else "not ");
        Hashtbl.replace found path ()
    | None ->
        if Hashtbl.mem needed path && kind mode = directory then walk path
        else refuse "input directory holds %S, which no input names" path in
  walk "";
  List.iter
    (fun {path; _} -> if not (Hashtbl.mem found path) then refuse "input %S is missing" path)
    run.inputs

(* The steps C1 to C7. Every signal is still blocked when a holder exists. *)
let start_holder session (run : t) =
  let in_run name = session.run_path / name in
  check_inputs session run;
  let opened path call =
    attempt ~path Command "openat" (fun () -> session.entry <- call ());
    let file = session.entry in
    keep_entry session;
    file in
  let create name =
    let file =
      opened (in_run name) (fun () -> Test_linux.create_at session.directory name 0o600) in
    session.files <- (name, file) :: session.files;
    file in
  let supervision = create "supervision" in
  let outcome = create "outcome" in
  let output = create "stdout" in
  let errors = create "stderr" in
  let null =
    opened "/dev/null" (fun () ->
        Unix.openfile "/dev/null" [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) in
  let gid = Unix.getegid () in
  let uid = Unix.geteuid () in
  let command = Unix.getpid () in
  attempt Command "pipe2" (fun () -> session.ends <- Unix.pipe ~cloexec:true ());
  let liveness_read, liveness = session.ends in
  keep_ends session;
  let started_as = "../in/" ^ run.program in
  let plan =
    { command; uid; gid; supervision; supervision_path = in_run "supervision"; outcome;
      outcome_path = in_run "outcome"; output; errors; null; liveness; started_as;
      working_directory = in_run "work";
      argument_vector = Array.of_list (started_as :: run.arguments);
      environment_vector =
        Array.of_list (List.map (fun (name, value) -> name ^ "=" ^ value) run.environment);
      deadline = float_of_int run.deadline_ms /. 1000.;
      data_limit = run.memory_bytes } in
  let mask = Test_linux.block_signals () in
  session.mask <- Some mask;
  match Test_linux.run_noted_handlers (); attempt Command "clone" Unix.fork with
  | 0 -> (try hold plan with _ -> Unix._exit 1)
  | holder ->
      { holder; mask; liveness_read; liveness; is_open = true; waited = 0, Unix.WEXITED 0;
        is_gone = false; received = Bytes.create 4096; count = 0; is_whole = false;
        is_over = false }
  (* Any other exception is that of a handler: the mask is given back once the run is ended. *)
  | exception (Broken _ as failure) ->
      Test_linux.restore_signals mask;
      session.mask <- None;
      raise failure

let note session text = if Option.is_none session.failure then session.failure <- Some text

let noting session call =
  match call () with
  | value -> Some value
  | exception Broken text -> note session text; None

(* A call that waits for the end of the run is made a second time when it fails: the run is not
   over before it is made. *)
let twice session call =
  match noting session call with
  | Some value -> Some value
  | None -> noting session call

(* The step C9. A descriptor whose closing failed may be closed. *)
let close_liveness session started =
  let close_it () = close Command started.liveness; started.is_open <- false in
  (match noting session close_it with
   | Some () -> ()
   | None ->
       (match Unix.close started.liveness with
        | () | exception Unix.Unix_error (Unix.EBADF, _, _) -> started.is_open <- false
        | exception Unix.Unix_error _ -> ()));
  if not started.is_open then close_kept session started.liveness

let wait_for_holder started () =
  attempt Command "wait4" (fun () ->
      started.waited <-
        (try Unix.waitpid [] started.holder
         with Unix.Unix_error (Unix.ECHILD, _, _) as failure ->
           started.is_gone <- true; raise failure))

let receive started () =
  let count = read_some Command started.liveness_read started.received started.count in
  started.count <- started.count + count;
  if count = 0 then started.is_whole <- true

(* The steps C10 to C12, those that were not made. [make] makes a call and tells whether it
   succeeded. *)
let collect started make =
  if Option.is_none (status_of started) && not started.is_gone then
    ignore (make (wait_for_holder started));
  (* While the command holds the end that is written, the pipe has no end. *)
  if not started.is_open then
    while not started.is_whole && make (receive started) do () done;
  if not started.is_over then
    match Test_work.read_supervision (Bytes.sub_string started.received 0 started.count) with
    | No_record | Other_version _ -> ()
    | Record record ->
        started.is_over <-
          make (fun () ->
              match Test_work.wait_for_supervisor record ~at_most_ms:None with
              | Ok () -> ()
              | Error text -> raise (Broken text))

(* The steps E1 to E5 but the last raise: a handler of the command raised, before a holder existed
   and after. *)
let end_before_holder session =
  let mask = Test_linux.block_signals () in
  close_opened session;
  Test_linux.restore_signals (Option.value session.mask ~default:mask)

let end_run session started =
  ignore (Test_linux.block_signals ());
  if Option.is_none (status_of started) && not started.is_gone then
    (try Unix.kill started.holder Sys.sigkill with Unix.Unix_error _ -> ());
  if started.is_open then close_liveness session started;
  collect started (fun call -> match call () with () -> true | exception Broken _ -> false);
  close_opened session;
  Test_linux.restore_signals started.mask

(* A stream is given only when its name still leads to the file that the program wrote, and
   readable, whatever the program did to its mode. *)
let find_stream session name =
  let path = session.run_path / name in
  let file = List.assoc name session.files in
  let same () =
    let created = attempt ~path Command "fstat" (fun () -> Test_linux.identity file) in
    let found =
      attempt ~path Command "newfstatat" (fun () ->
          try Some (Test_linux.identity_at session.directory name)
          with Unix.Unix_error (Unix.ENOENT, _, _) -> None) in
    if found <> Some created then
      raise (Broken (path ^ " is no longer the file that was created")) in
  noting session (fun () ->
      same ();
      attempt ~path Command "fchmod" (fun () -> Unix.fchmod file 0o600);
      path)

let ending_of session status recorded =
  match status, recorded, session.failure with
  | Some (Unix.WEXITED 1), Some (Failed _ as ending), _ -> ending
  | Some (Unix.WEXITED 0), Some (Not_started _ | Deadline | Exited _ | Signaled _ as ending), None
    -> ending
  | Some (Unix.WEXITED 0), _, Some text | None, _, Some text -> Lost text
  | Some status, _, _ -> Lost ("no outcome: the holder " ^ ended status)
  | None, _, None -> assert false (* the call that would have given it failed *)

(* What a program left below RUN/out. *)
type left = Nothing | Other | Regular of Unix.file_descr

(* The errors of a link and of a mount in the way, and that of a socket, are those of an entry
   that is not a regular file. *)
let open_left session path name =
  match
    attempt ~path Command "openat2" (fun () ->
        try
          session.entry <- Test_linux.open_beneath session.directory name ~read:true;
          None
        with
        | Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> Some Nothing
        | Unix.Unix_error ((Unix.ELOOP | Unix.EXDEV | Unix.ENXIO), _, _) -> Some Other)
  with
  | Some left -> left
  | None ->
      (match attempt ~path Command "fstat" (fun () -> Unix.fstat session.entry) with
       | {st_kind = Unix.S_REG; _} -> Regular session.entry
       | _ -> close_entry session; Other
       | exception (Broken _ as failure) -> close_entry session; raise failure)

let read_statement session : statement =
  let name = "out/statement" in
  let path = session.run_path / name in
  match open_left session path name with
  | exception Broken text -> Unreadable text
  | Nothing -> Missing
  | Other -> Unreadable (diagnostic Command ~path "openat2" "not a regular file")
  | Regular file ->
      let buffer = Bytes.create (Test_statement.max_length + 1) in
      let rec fill filled =
        if filled = Bytes.length buffer then filled
        else
          match read_some ~path Command file buffer filled with
          | 0 -> filled
          | count -> fill (filled + count) in
      let read : statement =
        match fill 0 with
        | exception Broken text -> Unreadable text
        | length ->
            (match Test_statement.parse (Bytes.sub_string buffer 0 length) with
             | Ok statement -> Stated statement
             | Error message -> Malformed message) in
      close_entry session;
      read

let look_at_result session name : result_file =
  let entry = "out" / name in
  let path = session.run_path / entry in
  match open_left session path entry with
  | Regular _ -> close_entry session; Present path
  | Other -> Not_regular
  | Nothing -> Absent
  | exception Broken text -> Unreadable text

type result = {
  class_ : class_;
  reason : string option;
  ending : ending;
  statement : statement;
  stdout : string option;
  stderr : string option;
  result_files : (string * result_file) list;
}

(* The run directories that a run was made in and that are still there. *)
let used = ref []

let claim directory =
  let present other = match Test_work.descriptor other with
    | _ -> true
    | exception Invalid_argument _ -> false in
  used := List.filter present !used;
  if List.memq directory !used then invalid_arg "Test_run.run: a run was already made there";
  used := directory :: !used

(* A handler that raises while a descriptor is closed on the way out of a function is told so by the
   library of OCaml: what leaves is what the handler raised. *)
let rec raise_again = function
  | Fun.Finally_raised failure -> raise_again failure
  | failure -> raise failure

let run directory (run : t) =
  let session =
    { directory = Test_work.descriptor directory; run_path = Test_work.run_path directory;
      opened = []; entry = no_entry; ends = (no_entry, no_entry); mask = None;
      files = []; failure = None } in
  claim directory;
  let result ending statement ~stdout ~stderr result_files =
    let class_, reason = classify run ending statement result_files in
    close_opened session;
    { class_; reason; ending; statement; stdout; stderr; result_files } in
  let refused reason =
    (* Nothing was started: RUN/out is still empty. *)
    let created name =
      if List.mem_assoc name session.files then Some (session.run_path / name) else None in
    result (Refused reason) Not_read ~stdout:(created "stdout") ~stderr:(created "stderr")
      (List.map (fun name -> name, Absent) run.result_files) in
  match
    match start_holder session run with
    | started -> Ok started
    | exception Broken reason -> Error (refused reason)
  with
  | exception failure -> end_before_holder session; raise_again failure
  | Error result -> result
  | Ok started ->
      let finish () =
        Test_linux.restore_signals started.mask;
        close_liveness session started;
        collect started (fun call -> Option.is_some (twice session call));
        let status = status_of started in
        let outcome = List.assoc "outcome" session.files in
        let recorded =
          noting session (fun () ->
              attempt ~path:(session.run_path / "outcome") Command "pread64" (fun () ->
                  Test_linux.read_at outcome ~offset:0 ~length:(max_outcome + 1))) in
        let stdout = find_stream session "stdout" in
        let stderr = find_stream session "stderr" in
        let ending = ending_of session status (Option.bind recorded read_outcome) in
        let statement = match ending with
          | (Exited _ | Signaled _) when run.states_class -> read_statement session
          | _ -> Not_read in
        let result_files =
          List.map (fun name -> name, look_at_result session name) run.result_files in
        result ending statement ~stdout ~stderr result_files in
      (match finish () with
       | result -> result
       | exception failure -> end_run session started; raise_again failure)
