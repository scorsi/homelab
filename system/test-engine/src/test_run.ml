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

type result_file = Present of string | Absent | Not_regular
type class_ = Pass | Failure | Infrastructure_error | Timeout

let class_of_statement : Test_statement.class_ -> class_ = function
  | Pass -> Pass
  | Failure -> Failure
  | Infrastructure_error -> Infrastructure_error
  | Timeout -> Timeout

let classify run ending statement result_files =
  if List.map fst result_files <> run.result_files then
    invalid_arg "Test_run.classify: not the result files of the run";
  if statement <> Not_read && not run.states_class then
    invalid_arg "Test_run.classify: a statement of a program that states no class";
  let broken text = Infrastructure_error, Some text in
  let pass () =
    let fault = function
      | _, Present _ -> None
      | name, Absent -> Some (Printf.sprintf "result file %s is missing" name)
      | name, Not_regular -> Some (Printf.sprintf "result file %s is not a regular file" name) in
    match List.find_map fault result_files with
    | None -> Pass, None
    | Some text -> broken text in
  let stated ending_text status =
    match statement with
    | Not_read -> invalid_arg "Test_run.classify: the statement was not read"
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

let who_name = function
  | Command -> "command"
  | Holder -> "holder"
  | Supervisor -> "supervisor"
  | Program -> "program"

(* [attempt who call] makes a call again as long as a signal interrupts it. [name] is given for
   a function that [Unix] names otherwise than the reference does, [path] for a call that is
   given one. *)
let rec attempt ?name ?path who call =
  try call () with
  | Unix.Unix_error (Unix.EINTR, _, _) -> attempt ?name ?path who call
  | Unix.Unix_error (code, its_name, _) ->
      let words = Option.value name ~default:its_name :: Option.to_list path in
      raise
        (Broken
           (Printf.sprintf "%s: %s: %s" (who_name who) (String.concat " " words)
              (Unix.error_message code)))

(* The system closes a descriptor although it says that a signal interrupted it. *)
let close who descriptor =
  let interrupted = ref false in
  attempt who (fun () ->
      try Unix.close descriptor with
      | Unix.Unix_error (Unix.EINTR, _, _) as failure -> interrupted := true; raise failure
      | Unix.Unix_error (Unix.EBADF, _, _) when !interrupted -> ())

let close_quietly descriptor = try Unix.close descriptor with Unix.Unix_error _ -> ()

(* One call, unless the system takes a part of the bytes only: the next one says why. *)
let write who descriptor text =
  let length = String.length text in
  let rec from at =
    let count =
      attempt ~name:"write" who (fun () ->
          Unix.single_write_substring descriptor text at (length - at)) in
    if at + count < length then from (at + count) in
  from 0

let read_some who descriptor buffer at =
  attempt who (fun () -> Unix.read descriptor buffer at (Bytes.length buffer - at))

let read_to_end who descriptor =
  let text = Buffer.create 256 and buffer = Bytes.create 4096 in
  let rec go () =
    match read_some who descriptor buffer 0 with
    | 0 -> Buffer.contents text
    | count -> Buffer.add_subbytes text buffer 0 count; go () in
  go ()

let rec wait_child who pid =
  match attempt who (fun () -> Unix.waitpid [] pid) with
  | _, (Unix.WEXITED _ | Unix.WSIGNALED _ as status) -> status
  | _, Unix.WSTOPPED _ -> wait_child who pid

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

(* What the processes of a run are given *)

(* Everything is made before the first process is: a child allocates little and reads nothing of
   the run. *)
type plan = {
  command : int;
  uid : int;
  gid : int;
  supervision : Unix.file_descr;
  outcome : Unix.file_descr;
  output : Unix.file_descr;
  errors : Unix.file_descr;
  null : Unix.file_descr;
  working_directory : string;
  started_as : string;
  argument_vector : string array;
  environment_vector : string array;
  deadline : float;  (* in seconds *)
  data_limit : int;
}

(* The program, before it is started *)

external descriptor_of_number : int -> Unix.file_descr = "%identity"

let exec_pipe_number = 3

let start_program plan exec_pipe =
  let report = ref exec_pipe in
  let duplicate source target =
    attempt Program (fun () -> Unix.dup2 ~cloexec:false source target) in
  (try
     duplicate plan.null Unix.stdin;
     duplicate plan.output Unix.stdout;
     duplicate plan.errors Unix.stderr;
     attempt Program (fun () -> Test_linux.duplicate_closing exec_pipe exec_pipe_number);
     report := descriptor_of_number exec_pipe_number;
     attempt Program (fun () -> Test_linux.close_from (exec_pipe_number + 1));
     attempt Program Test_linux.reset_signals;
     ignore (Unix.umask 0o022);
     attempt Program ~path:plan.working_directory (fun () -> Unix.chdir plan.working_directory);
     attempt Program (fun () -> Test_linux.set_data_limit plan.data_limit);
     attempt Program ~path:plan.started_as (fun () ->
         (* The memory bound applies to the copy of the arguments already. *)
         try Unix.execve plan.started_as plan.argument_vector plan.environment_vector
         with Out_of_memory -> raise (Unix.Unix_error (Unix.ENOMEM, "execve", "")))
   with
   | Broken text -> (try write Program !report text with _ -> ())
   | _ -> ());
  Unix._exit 127

(* The supervisor *)

let wait_until_deadline pid deadline =
  let process = attempt Supervisor (fun () -> Test_linux.pidfd_open pid) in
  let now () = attempt Supervisor Test_linux.monotonic_time in
  let rec wait left =
    let ended =
      attempt Supervisor (fun () ->
          match Unix.select [process] [] [] (Float.max 0. left) with
          | ready, _, _ -> ready <> []
          (* Made again below, for the time that is left. *)
          | exception Unix.Unix_error (Unix.EINTR, _, _) -> false) in
    if ended then true
    else
      let left = deadline -. now () in
      left > 0. && wait left in
  wait (deadline -. now ())

let observe plan =
  ignore (attempt Supervisor Unix.setsid);
  let read_end, write_end = attempt ~name:"pipe2" Supervisor (Unix.pipe ~cloexec:true) in
  let deadline = attempt Supervisor Test_linux.monotonic_time +. plan.deadline in
  match attempt Supervisor Unix.fork with
  | 0 -> start_program plan write_end
  | pid ->
      close Supervisor write_end;
      match read_to_end Supervisor read_end with
      | "" when wait_until_deadline pid deadline ->
          (match wait_child Supervisor pid with
           | Unix.WEXITED status -> Exited status
           | Unix.WSIGNALED signal | Unix.WSTOPPED signal ->
               Signaled (Test_linux.signal_number signal))
      | "" -> Deadline
      | text -> Not_started text

let end_everything () =
  attempt Supervisor Test_linux.kill_all;
  let rec collect () =
    let left = attempt Supervisor (fun () ->
        try ignore (Unix.waitpid [] (-1)); true
        with Unix.Unix_error (Unix.ECHILD, _, _) -> false) in
    if left then collect () in
  collect ()

let supervise plan start_read start_write =
  (* A failure is told only once the holder has let the supervisor go: until then the outcome is
     the holder's to write. *)
  let bound = match attempt Supervisor Test_linux.die_with_parent with
    | () -> None
    | exception Broken text -> Some (Failed text) in
  let let_go =
    try close Supervisor start_write; read_some Supervisor start_read (Bytes.create 1) 0 = 1
    with Broken _ -> false in
  if not let_go then Unix._exit 1;
  let observed = match bound with
    | Some failure -> failure
    | None -> (try observe plan with Broken text -> Failed text) in
  let outcome = match end_everything (), observed with
    | (), _ -> observed
    | exception Broken text ->
        (match observed with Failed _ | Not_started _ -> observed | _ -> Failed text) in
  write Supervisor plan.outcome (print_outcome outcome);
  Unix._exit (match outcome with Failed _ -> 1 | _ -> 0)

(* The holder *)

let write_file who path text =
  let file = attempt ~path who (fun () -> Unix.openfile path [Unix.O_WRONLY; Unix.O_CLOEXEC] 0) in
  write who file text;
  close who file

(* A file of /proc, which one read gives whole. *)
let read_proc who path =
  let file = attempt ~path who (fun () -> Unix.openfile path [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) in
  let buffer = Bytes.create 4096 in
  let count = read_some who file buffer 0 in
  close who file;
  Bytes.sub_string buffer 0 count

let supervision_record supervisor =
  let unexpected path =
    raise (Broken (Printf.sprintf "holder: read: unexpected text in %s" path)) in
  let boot_path = "/proc/sys/kernel/random/boot_id" in
  let boot = read_proc Holder boot_path in
  let boot = match String.index_opt boot '\n' with
    | Some at -> String.sub boot 0 at
    | None -> unexpected boot_path in
  let process = Printf.sprintf "/proc/%d" supervisor in
  let stat_path = process / "stat" in
  let stat = read_proc Holder stat_path in
  let supervisor_start =
    (* Field 22. The second one, in parentheses, may hold spaces and parentheses. *)
    match Option.bind (String.rindex_opt stat ')') (fun at ->
        let rest = String.sub stat (at + 1) (String.length stat - at - 1) in
        List.nth_opt (String.split_on_char ' ' rest) 20) with
    | Some start -> start
    | None -> unexpected stat_path in
  let namespace name =
    let path = process / "ns" / name in
    let text = attempt ~path Holder (fun () -> Unix.readlink path) in
    let start = name ^ ":[" in
    let before = String.length start in
    if String.starts_with ~prefix:start text && String.ends_with ~suffix:"]" text then
      String.sub text before (String.length text - before - 1)
    else unexpected path in
  let pid_namespace = namespace "pid" in
  let user_namespace = namespace "user" in
  let ipc_namespace = namespace "ipc" in
  let record =
    { Test_work.boot; holder = Unix.getpid (); supervisor; supervisor_start; pid_namespace;
      user_namespace; ipc_namespace } in
  try Test_work.print_supervision record with Invalid_argument _ -> unexpected process

let start_supervisor plan =
  attempt Holder Test_linux.die_with_parent;
  if Unix.getppid () <> plan.command then Unix._exit 1;
  attempt Holder Test_linux.unshare_namespaces;
  write_file Holder "/proc/self/setgroups" "deny";
  write_file Holder "/proc/self/gid_map" (Printf.sprintf "%d %d 1" plan.gid plan.gid);
  write_file Holder "/proc/self/uid_map" (Printf.sprintf "%d %d 1" plan.uid plan.uid);
  let start_read, start_write = attempt ~name:"pipe2" Holder (Unix.pipe ~cloexec:true) in
  match attempt Holder Unix.fork with
  | 0 -> (try supervise plan start_read start_write with _ -> Unix._exit 1)
  | supervisor ->
      close Holder start_read;
      write Holder plan.supervision (supervision_record supervisor);
      write Holder start_write "!";
      close Holder start_write;
      supervisor

let hold plan =
  (* A signal handler of the command may call [exit], in the supervisor too: none of the exit
     functions of the command is then reached. *)
  at_exit (fun () -> Unix._exit 1);
  match start_supervisor plan with
  | exception Broken text ->
      (try write Holder plan.outcome (print_outcome (Failed text)) with _ -> ());
      Unix._exit 1
  | supervisor ->
      Unix._exit (match wait_child Holder supervisor with
          | Unix.WEXITED 0 -> 0
          | Unix.WEXITED _ | Unix.WSIGNALED _ | Unix.WSTOPPED _ -> 1)

(* The command *)

let kind mode = mode land 0o170000
let regular = 0o100000
let directory = 0o040000

(* Every entry is looked at by its path from the run directory: one directory at a time is
   open. *)
let check_inputs opened run_path run =
  let executable = Hashtbl.create 16 in
  List.iter (fun input -> Hashtbl.replace executable input.path input.executable) run.inputs;
  let needed = needed_directories run.inputs in
  let found = Hashtbl.create 16 in
  let refuse format = Printf.ksprintf (fun text -> raise (Broken text)) format in
  let unnamed path = refuse "input directory holds %S, which no input names" path in
  let rec walk below =
    let here = if below = "" then "in" else "in" / below in
    let path = run_path / here in
    let directory = attempt ~path Command (fun () -> Test_linux.open_directory_at opened here) in
    let names =
      Fun.protect ~finally:(fun () -> close_quietly directory)
        (fun () -> attempt ~path Command (fun () -> Test_linux.names directory)) in
    List.iter (fun name -> look (if below = "" then name else below / name))
      (List.sort String.compare names)
  and look path =
    let mode () =
      attempt ~path:(run_path / "in" / path) Command (fun () ->
          Test_linux.mode_at opened ("in" / path)) in
    match Hashtbl.find_opt executable path with
    | Some expected ->
        let mode = mode () in
        if kind mode <> regular then refuse "input %S is not a regular file" path;
        let is_executable = mode land 0o100 <> 0 in
        if is_executable <> expected then
          refuse "input %S is %sexecutable" path (if is_executable then "" else "not ");
        Hashtbl.replace found path ()
    | None ->
        if Hashtbl.mem needed path && kind (mode ()) = directory then walk path
        else unnamed path in
  walk "";
  List.iter
    (fun {path; _} -> if not (Hashtbl.mem found path) then refuse "input %S is missing" path)
    run.inputs

(* What the command has made of a run so far. *)
type session = {
  mutable opened : Unix.file_descr list;
  mutable outcome_file : Unix.file_descr option;
  mutable stdout_path : string option;
  mutable stderr_path : string option;
  mutable liveness : (Unix.file_descr * Unix.file_descr) option;
  mutable failure : string option;  (* of the first failed call *)
}

let start_holder session run_directory run_path run =
  let keep file = session.opened <- file :: session.opened; file in
  check_inputs run_directory run_path run;
  let create name =
    let path = run_path / name in
    keep (attempt ~path Command (fun () -> Test_linux.create_at run_directory name 0o600)) in
  let supervision = create "supervision" in
  let outcome = create "outcome" in
  session.outcome_file <- Some outcome;
  let output = create "stdout" in
  session.stdout_path <- Some (run_path / "stdout");
  let errors = create "stderr" in
  session.stderr_path <- Some (run_path / "stderr");
  let null =
    keep (attempt ~path:"/dev/null" Command (fun () ->
        Unix.openfile "/dev/null" [Unix.O_RDONLY; Unix.O_CLOEXEC] 0)) in
  let started_as = "../in/" ^ run.program in
  let plan =
    { command = Unix.getpid (); uid = Unix.geteuid (); gid = Unix.getegid ();
      supervision; outcome; output; errors; null; started_as;
      working_directory = run_path / "work";
      argument_vector = Array.of_list (started_as :: run.arguments);
      environment_vector =
        Array.of_list (List.map (fun (name, value) -> name ^ "=" ^ value) run.environment);
      deadline = float_of_int run.deadline_ms /. 1000.;
      data_limit = run.memory_bytes } in
  session.liveness <- Some (attempt ~name:"pipe2" Command (Unix.pipe ~cloexec:true));
  match attempt Command Unix.fork with
  | 0 -> (try hold plan with _ -> Unix._exit 1)
  | holder -> holder

let note session text = if Option.is_none session.failure then session.failure <- Some text

let noting session step =
  match step () with
  | value -> Some value
  | exception Broken text -> note session text; None

(* The steps that wait for the end of the run are made once more after a failure: the run is not
   over before they are. *)
let insist session step =
  match noting session step with
  | Some value -> Some value
  | None -> (try Some (step ()) with Broken _ -> None)

let close_liveness session descriptor =
  match noting session (fun () -> close Command descriptor) with
  | Some () -> true
  | None ->
      (match Unix.close descriptor with
       | () | exception Unix.Unix_error (Unix.EBADF, _, _) -> true
       | exception Unix.Unix_error _ -> false)

let wait_for_end session run_directory run_path holder =
  (* Without it, the pipe has no end to wait for. *)
  let ends = match session.liveness with
    | None -> None
    | Some (read_end, write_end) ->
        let closed = close_liveness session write_end in
        session.liveness <- None;
        session.opened <- read_end :: session.opened;
        if closed then Some read_end else None in
  Option.bind holder (fun holder ->
      let status = insist session (fun () -> wait_child Command holder) in
      Option.iter
        (fun read_end -> ignore (insist session (fun () -> read_to_end Command read_end))) ends;
      ignore (insist session (fun () ->
          match Test_work.wait_for_supervisor run_directory ~run_path with
          | Ok () -> ()
          | Error text -> raise (Broken text)));
      status)

let read_statement run_directory run_path =
  let name = "out/statement" in
  let path = run_path / name in
  match Test_linux.open_regular_at run_directory name with
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> Missing
  (* A symbolic link, a socket, and any other file that is not regular. *)
  | exception Unix.Unix_error ((Unix.ELOOP | Unix.ENXIO | Unix.EINVAL), "openat", _) ->
      Unreadable (Printf.sprintf "command: openat %s: not a regular file" path)
  | exception Unix.Unix_error (code, call, _) ->
      let words = if call = "openat" then call ^ " " ^ path else call in
      Unreadable (Printf.sprintf "command: %s: %s" words (Unix.error_message code))
  | file ->
      let buffer = Bytes.create (Test_statement.max_length + 1) in
      let rec fill filled =
        match read_some Command file buffer filled with
        | 0 -> filled
        | count when filled + count < Bytes.length buffer -> fill (filled + count)
        | count -> filled + count in
      Fun.protect ~finally:(fun () -> close_quietly file) (fun () ->
          match fill 0 with
          | exception Broken text -> Unreadable text
          | length ->
              (match Test_statement.parse (Bytes.sub_string buffer 0 length) with
               | Ok statement -> Stated statement
               | Error message -> Malformed message))

let look_at_result session run_directory run_path name =
  let entry = "out" / name in
  let path = run_path / entry in
  let mode () =
    attempt ~path Command (fun () ->
        try Some (Test_linux.mode_at run_directory entry)
        with Unix.Unix_error (Unix.ENOENT, _, _) -> None) in
  match noting session mode with
  | Some None -> Absent
  | Some (Some mode) when kind mode = regular -> Present path
  | Some (Some _) | None -> Not_regular

type result = {
  class_ : class_;
  reason : string option;
  ending : ending;
  statement : statement;
  stdout : string option;
  stderr : string option;
  result_files : (string * result_file) list;
}

let ending_of session refused status =
  let recorded = match session.outcome_file with
    | None -> Ok None
    | Some file ->
        (match attempt Command (fun () ->
             Test_linux.read_at file ~offset:0 ~length:(max_outcome + 1)) with
         | bytes -> Ok (read_outcome bytes)
         | exception Broken text -> note session text; Error text) in
  match refused, recorded, status with
  | Some reason, _, _ -> Refused reason
  | None, Error reason, _ -> Lost reason
  | None, Ok (Some ending), _ -> ending
  | None, Ok None, Some (Unix.WEXITED status) ->
      Lost (Printf.sprintf "no outcome: the holder exited with status %d" status)
  | None, Ok None, Some (Unix.WSIGNALED signal | Unix.WSTOPPED signal) ->
      Lost (Printf.sprintf "no outcome: the holder was killed by signal %d"
          (Test_linux.signal_number signal))
  | None, Ok None, None -> Lost (Option.get session.failure)

(* The run directories that a run was made in and that are still there. *)
let used = ref []

let claim directory =
  let present other = match Test_work.descriptor other with
    | _ -> true
    | exception Invalid_argument _ -> false in
  used := List.filter present !used;
  if List.memq directory !used then invalid_arg "Test_run.run: a run was already made there";
  used := directory :: !used

let run directory (run : t) =
  let run_directory = Test_work.descriptor directory in
  let run_path = Test_work.run_path directory in
  claim directory;
  let session =
    { opened = []; outcome_file = None; stdout_path = None; stderr_path = None; liveness = None;
      failure = None } in
  let holder = noting session (fun () -> start_holder session run_directory run_path run) in
  let refused = if Option.is_none holder then session.failure else None in
  let status = wait_for_end session run_directory run_path holder in
  let ending = ending_of session refused status in
  let statement = match ending with
    | (Exited _ | Signaled _) when run.states_class -> read_statement run_directory run_path
    | _ -> Not_read in
  (match statement with Unreadable text -> note session text | _ -> ());
  let result_files =
    List.map (fun name -> name, look_at_result session run_directory run_path name)
      run.result_files in
  let class_, reason = match ending, session.failure with
    (* What failed in the other processes failed before the command went on. *)
    | (Refused _ | Failed _ | Not_started _), _ | _, None ->
        classify run ending statement result_files
    | _, Some text -> Infrastructure_error, Some text in
  List.iter close_quietly session.opened;
  { class_; reason; ending; statement; stdout = session.stdout_path; stderr = session.stderr_path;
    result_files }
