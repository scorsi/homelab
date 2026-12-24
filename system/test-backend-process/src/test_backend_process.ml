open Test_backend

external descriptor_of_number : int -> Unix.file_descr = "%identity"
external number_of_descriptor : Unix.file_descr -> int = "%identity"

let ( / ) = Filename.concat

(* Failures *)

exception Stop of failure

let lost text = raise (Stop (Lost (String.map (fun c -> if c = '\n' then ' ' else c) text)))
let refuse refusal = raise (Stop (Refused refusal))
let guard call = match call () with value -> Ok value | exception Stop failure -> Error failure

(* The system call that a function of [Unix] makes, when it does not bear its name. *)
let system_call = function
  | "fork" -> "clone"
  | "waitpid" -> "wait4"
  | "pipe" -> "pipe2"
  | "dup2" -> "dup3"
  | "select" -> "pselect6"
  | "open" -> "openat"
  | "single_write" -> "write"
  | "set_nonblock" -> "fcntl"
  | name -> name

(* [attempt call] makes a call again as long as a signal interrupts it. [path] is given when what
   the call works on is not the path that it was given. [closed] is the refusal of a call that
   permissions stop, when they are not a failure. *)
let rec attempt ?path ?closed call =
  try call () with
  | Unix.Unix_error (Unix.EINTR, _, _) -> attempt ?path ?closed call
  | Unix.Unix_error (Unix.EACCES, _, _) when Option.is_some closed -> refuse (Option.get closed)
  | Unix.Unix_error (code, name, argument) ->
      let words = match Option.value path ~default:argument with
        | "" -> system_call name
        | path -> system_call name ^ " " ^ path in
      lost (words ^ ": " ^ Unix.error_message code)

let is_late until = Test_linux.monotonic_time () >= until
let check_time until = if is_late until then raise (Stop Expired)

(* Descriptors *)

(* Nothing rests on the end of what was only read. *)
let close_quietly descriptor = try Unix.close descriptor with Unix.Unix_error _ -> ()

let using descriptor use =
  Fun.protect ~finally:(fun () -> close_quietly descriptor) (fun () -> use descriptor)

(* The system closes a descriptor although it says that a signal interrupted it. *)
let close ?path descriptor =
  let interrupted = ref false in
  attempt ?path (fun () ->
      try Unix.close descriptor with
      | Unix.Unix_error (Unix.EINTR, _, _) as failure -> interrupted := true; raise failure
      | Unix.Unix_error (Unix.EBADF, _, _) when !interrupted -> ())

let chunk = 65536

(* One call for each chunk, unless the system takes a part of it only. *)
let write ?path ?until descriptor text =
  let length = String.length text in
  let rec from at =
    if at < length then begin
      Option.iter check_time until;
      let count =
        attempt ?path (fun () ->
            Unix.single_write_substring descriptor text at (min chunk (length - at))) in
      from (at + count)
    end in
  from 0

let write_file path flags mode ?until text =
  let flags = Unix.O_WRONLY :: Unix.O_CLOEXEC :: flags in
  let file = attempt (fun () -> Unix.openfile path flags mode) in
  (try write ~path ?until file text with failure -> close_quietly file; raise failure);
  close ~path file

(* The files of an environment are made with the modes of the reference whatever the mask of the
   caller is. *)
let with_mask use =
  let before = Unix.umask 0o022 in
  Fun.protect ~finally:(fun () -> ignore (Unix.umask before)) use

(* Copies *)

let kind mode = mode land 0o170000
let regular = 0o100000
let directory = 0o040000
let link = 0o120000

(* A directory that is copied from or to: open, with its path, how it is opened once more, and the
   refusal of a call that the permissions of an entry stop, if it is one. *)
type tree = {
  top : Unix.file_descr;
  path : string;
  again : unit -> Unix.file_descr;
  closed : string list -> refusal option;
}

(* A path below a tree is the list of its names, the last one first: the paths of a deep tree
   share what they have in common. *)
let shown names = String.concat "/" (List.rev names)
let path_in tree names = if names = [] then tree.path else tree.path / shown names

(* A call on an entry of a tree. *)
let attempt_in tree names call =
  attempt ~path:(path_in tree names) ?closed:(tree.closed names) call

(* The most bytes of a path given to one call. *)
let max_path = 4095

(* However deep the directory is, no path is too long and two descriptors are open. *)
let open_below tree names =
  let rec gather gathered length = function
    | name :: rest when length + String.length name <= max_path ->
        gather (name :: gathered) (length + String.length name + 1) rest
    | rest -> shown gathered, rest in
  let rec go parent left =
    let part, rest = gather [] 0 left in
    let opened = attempt_in tree names (fun () -> Test_linux.open_directory_at parent part) in
    if rest = [] then opened else using opened (fun parent -> go parent rest) in
  if names = [] then attempt_in tree [] tree.again else go tree.top (List.rev names)

let copy_file source from target into entry ~mode ~until =
  let name = List.hd entry in
  let opened =
    attempt_in source entry (fun () -> Test_process_linux.open_regular_at from name) in
  using opened (fun input ->
      let mode = if mode land 0o100 <> 0 then 0o755 else 0o644 in
      let output = attempt_in target entry (fun () -> Test_linux.create_at into name mode) in
      let path = path_in target entry in
      (try
         let buffer = Bytes.create chunk in
         let rec go () =
           let count = attempt_in source entry (fun () -> Unix.read input buffer 0 chunk) in
           if count > 0 then begin
             write ~path ~until output (Bytes.sub_string buffer 0 count);
             go ()
           end in
         go ()
       with failure -> close_quietly output; raise failure);
      close ~path output)

(* Copies what is in one tree into the other. [other] is called for an entry that is neither a
   directory nor a regular file, with the open directories that hold it and are to hold it. *)
let copy_tree source target ~other ~until =
  let rec copy names =
    let directories =
      using (open_below source names) (fun from ->
          using (open_below target names) (fun into ->
              let entries = attempt_in source names (fun () -> Test_linux.names from) in
              List.filter (fun name ->
                  check_time until;
                  let entry = name :: names in
                  let mode = attempt_in source entry (fun () -> Test_linux.mode_at from name) in
                  if kind mode = directory then
                    attempt_in target entry (fun () ->
                        Test_linux.make_directory_at into name 0o755)
                  else if kind mode = regular then
                    copy_file source from target into entry ~mode ~until
                  else other ~from ~into ~entry ~mode;
                  kind mode = directory)
                (List.sort String.compare entries))) in
    List.iter (fun name -> copy (name :: names)) directories in
  copy []

let with_tree ?(closed = fun _ -> None) path use =
  using (attempt ?closed:(closed []) (fun () -> Test_linux.open_directory path))
    (fun top ->
        use {top; path; again = (fun () -> Test_linux.open_directory_at top "."); closed})

(* The backend *)

type backend = { context : context; mutable starts : int }
type started = { backend : backend; root : string; mutable ended : bool }

let empty_file (context : context) = context.directory / "empty"
let input_file (context : context) = context.directory / "input"
let environments (context : context) = context.directory / "environments"

(* The contents, then the staged directories *)

let copy_contents name contents root ~until =
  with_tree contents (fun source ->
      with_tree root (fun target ->
          copy_tree source target ~until ~other:(fun ~from:_ ~into:_ ~entry ~mode:_ ->
              lost
                (Printf.sprintf "contents of %s hold %s, which is neither a file nor a directory"
                   name (shown entry)))))

let place root path staged =
  let mode_of below =
    attempt ~path:(root.path / below) (fun () ->
        try Some (kind (Test_linux.mode_at root.top below))
        with Unix.Unix_error (Unix.ENOENT, _, _) -> None) in
  String.iteri (fun at c ->
      if c = '/' then begin
        let above = String.sub path 0 at in
        match mode_of above with
        | Some found -> if found <> directory then refuse (Exists path)
        | None ->
            attempt ~path:(root.path / above) (fun () ->
                Test_linux.make_directory_at root.top above 0o755)
      end) path;
  if Option.is_some (mode_of path) then refuse (Exists path);
  let target = root.path / path in
  (* A path of an environment may be as long as a path of the system is. *)
  let reached =
    if String.length target <= max_path then target
    else Printf.sprintf "/proc/self/fd/%d/%s" (number_of_descriptor root.top) path in
  attempt ~path:target (fun () -> Unix.rename staged reached)

(* Hidden paths *)

let is_under above path = String.starts_with ~prefix:(above ^ "/") path

(* Opens what a path leads to, to name it; none when it leads nowhere or cannot be reached. *)
let open_hidden path =
  attempt (fun () ->
      try Some (Test_process_linux.open_path ~follow:true path)
      with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR | Unix.ELOOP | Unix.EACCES), _, _) -> None)

(* The path of what a hidden path leads to, unless it is one that cannot be hidden. *)
let real_path path found =
  let name = Printf.sprintf "/proc/self/fd/%d" (number_of_descriptor found) in
  let real = attempt (fun () -> Unix.readlink name) in
  if real = "/" then lost (Printf.sprintf "hidden path %s leads to /" path);
  if real = "/proc" || is_under "/proc" real then
    lost (Printf.sprintf "hidden path %s is under /proc" path);
  real

(* What the processes of a command are given *)

(* A descriptor that the runner opened, and whether it still is: the system gives its number again
   once it is closed. *)
type owned = {
  descriptor : Unix.file_descr;
  of_pipe : bool;
  mutable is_open : bool;
  mutable failed : bool;  (* a [close] of it did *)
}

type pipe = { read_end : Unix.file_descr; write_end : Unix.file_descr; writer : owned }

(* Everything is made before the first process is: a child allocates little. *)
type plan = {
  uid : int;
  gid : int;
  run_path : string;
  hidden : string list;
  empty : string;
  root_path : string;
  input : string;
  report : pipe;
  go : pipe;
  output : pipe;
  errors : pipe;
  working_directory : string;
  program : string;
  argument_vector : string array;
  environment_vector : string array;
}

(* The report of a command: records, each a word, a space and a text, ended by a NUL byte, which no
   path and no message holds. *)
let tell report word text = write report (word ^ " " ^ text ^ "\000")

(* The last word of a process: when it cannot be written, the end of the process tells it. *)
let tell_last report word text = try tell report word text with Stop _ -> ()

(* What a process that failed says of it, before it ends. *)
let tell_failure report failure =
  let text = match failure with
    | Stop (Lost text) -> text
    | failure -> Printexc.to_string failure in
  try tell report "failed" text with _ -> ()

let rec wait_child pid =
  match attempt (fun () -> Unix.waitpid [] pid) with
  | _, (Unix.WEXITED _ | Unix.WSIGNALED _ as status) -> status
  | _, Unix.WSTOPPED _ -> wait_child pid

(* The command, before it is started *)

let report_number = 3

let start_command plan input =
  let report = ref plan.report.write_end in
  (try
     let duplicate source target =
       attempt (fun () -> Unix.dup2 ~cloexec:false source target) in
     duplicate input Unix.stdin;
     duplicate plan.output.write_end Unix.stdout;
     duplicate plan.errors.write_end Unix.stderr;
     if number_of_descriptor !report <> report_number then
       attempt (fun () -> Test_linux.duplicate_closing !report report_number);
     report := descriptor_of_number report_number;
     attempt (fun () -> Test_linux.close_from (report_number + 1));
     ignore (Unix.umask 0o022);
     attempt Test_process_linux.lift_data_limit;
     attempt Test_process_linux.no_new_privileges;
     (* With those of the first process, it would enter directories that are closed to it. *)
     attempt Test_process_linux.drop_capabilities;
     let rec start call =
       try call () with
       | Unix.Unix_error (Unix.EINTR, _, _) -> start call
       | Unix.Unix_error (code, _, _) ->
           tell !report "not-started" (Unix.error_message code);
           Unix._exit 127 in
     start (fun () -> Unix.chdir plan.root_path);
     start (fun () -> Unix.chdir plan.working_directory);
     start (fun () -> Unix.execve plan.program plan.argument_vector plan.environment_vector)
   with failure -> tell_failure !report failure);
  Unix._exit 127

(* The first process *)

(* Hides what a path leads to, unless it lies in one of the directories [hidden], which are hidden
   already. The result is the directories hidden then. *)
let hide plan empty hidden path =
  match open_hidden path with
  | None -> hidden
  | Some found ->
      using found (fun found ->
          let kind = (attempt ~path (fun () -> Unix.fstat found)).st_kind in
          let real = real_path path found in
          if List.exists (fun above -> above = real || is_under above real) hidden then hidden
          else if kind = Unix.S_DIR then begin
            attempt (fun () -> Test_process_linux.mount_empty_directory real);
            if is_under real plan.root_path then begin
              let start = String.length real + 1 in
              let below = String.sub plan.root_path start (String.length plan.root_path - start) in
              let make name =
                attempt (fun () -> Test_process_linux.make_directory_in_empty real name) in
              String.iteri (fun at c -> if c = '/' then make (String.sub below 0 at)) below;
              make below
            end;
            real :: hidden
          end
          else begin
            attempt (fun () -> Test_process_linux.bind empty real ~writable:false);
            hidden
          end)

let prepare plan =
  attempt Test_process_linux.make_mounts_private;
  attempt Test_process_linux.make_all_read_only;
  (* Opened here and not by the runner: through its standard input too, the command reaches a
     read-only mount. *)
  let input = attempt (fun () -> Unix.openfile plan.input [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) in
  let named path = attempt (fun () -> Test_process_linux.open_path ~follow:false path) in
  let empty = named plan.empty in
  let root = named plan.root_path in
  ignore (List.fold_left (hide plan empty) [] (plan.hidden @ [plan.run_path]));
  attempt (fun () -> Test_process_linux.bind root plan.root_path ~writable:true);
  attempt Test_process_linux.mount_proc;
  input

(* The processes that the command left are the first process's to collect. *)
let rec wait_command pid =
  match attempt (fun () -> Unix.waitpid [] (-1)) with
  | ended, (Unix.WEXITED _ | Unix.WSIGNALED _ as status) when ended = pid -> status
  | _ -> wait_command pid

let first_process plan =
  let report = plan.report.write_end in
  (try
     attempt Test_linux.die_with_parent;
     (* Nothing is prepared before the runner holds this process. *)
     if attempt (fun () -> Unix.read plan.go.read_end (Bytes.create 1) 0 1) = 0 then
       Unix._exit 1;
     let input = prepare plan in
     match attempt Unix.fork with
     | 0 -> start_command plan input
     | command ->
         (match wait_command command with
          | Unix.WEXITED status -> tell_last report "exited" (string_of_int status)
          | Unix.WSIGNALED signal | Unix.WSTOPPED signal ->
              tell_last report "signaled" (string_of_int (Test_linux.signal_number signal)));
         Unix._exit 0
   with failure -> tell_failure report failure);
  Unix._exit 1

(* The helper *)

let help plan =
  let report = plan.report.write_end in
  (try
     (* No handler of the runner is ever called here. *)
     Test_linux.reset_signals ~ignore_pipe:false;
     close plan.report.read_end;
     (* The end of this pipe tells the first process that the runner gave up. *)
     close plan.go.write_end;
     attempt Test_process_linux.unshare_namespaces;
     write_file "/proc/self/setgroups" [] 0 "deny";
     write_file "/proc/self/gid_map" [] 0 (Printf.sprintf "%d %d 1" plan.gid plan.gid);
     write_file "/proc/self/uid_map" [] 0 (Printf.sprintf "%d %d 1" plan.uid plan.uid);
     match attempt Unix.fork with
     | 0 -> first_process plan
     | first ->
         tell report "first" (string_of_int first);
         (match wait_child first with
          | Unix.WEXITED 0 -> Unix._exit 0
          | Unix.WEXITED _ -> ()
          | Unix.WSIGNALED signal | Unix.WSTOPPED signal ->
              tell_last report "killed" (string_of_int (Test_linux.signal_number signal)))
   with failure -> tell_failure report failure);
  Unix._exit 1

(* The runner *)

(* A signal that the runtime noted before, and whose handler was not called yet, would be handled
   by the helper too: the runner runs that handler first. *)
let start_helper plan =
  let mask = Test_linux.block_signals () in
  Fun.protect ~finally:(fun () -> Test_linux.restore_signals mask) (fun () ->
      Test_linux.run_noted_handlers ();
      match attempt Unix.fork with
      | 0 -> (try help plan with _ -> Unix._exit 1)
      | helper -> helper)

(* A command that the runner follows to its end. *)
type session = {
  mutable opened : owned list;  (* the last one first *)
  mutable failure : failure option;  (* of the first failed call, or [Expired] *)
  records : Buffer.t;
}

let note session failure = match session.failure, failure with
  | None, _ | Some Expired, Lost _ -> session.failure <- Some failure
  | Some _, _ -> ()

let noting session step =
  match step () with
  | value -> Some value
  | exception Stop failure -> note session failure; None

(* A step without which a process could be left, or bytes lost, is made once more when it fails. *)
let insist session step =
  match noting session step with
  | Some value -> Some value
  | None -> noting session step

let own session ~of_pipe descriptor =
  let owned = { descriptor; of_pipe; is_open = true; failed = false } in
  session.opened <- owned :: session.opened;
  owned

let keep session ~of_pipe descriptor = (own session ~of_pipe descriptor).descriptor

(* The system closes a descriptor although it says that the call failed: made again, the call then
   says that there is none. *)
let release owned =
  if owned.is_open then begin
    attempt (fun () ->
        try Unix.close owned.descriptor with
        | Unix.Unix_error (Unix.EBADF, _, _) when owned.failed -> ()
        | Unix.Unix_error _ as failure -> owned.failed <- true; raise failure);
    owned.is_open <- false
  end

let make_pipe session =
  let read_end, write_end = attempt (Unix.pipe ~cloexec:true) in
  let read_end = keep session ~of_pipe:true read_end in
  { read_end; write_end; writer = own session ~of_pipe:true write_end }

(* Those of the descriptors that can be read, none once the time has come. *)
let rec wait_readable ?until descriptors =
  let left = match until with
    | None -> -1.
    (* A time far away is waited for in several calls. *)
    | Some until -> Float.min 1e6 (Float.max 0. (until -. Test_linux.monotonic_time ())) in
  match attempt (fun () ->
      try Some (Unix.select descriptors [] [] left)
      with Unix.Unix_error (Unix.EINTR, _, _) -> None) with
  (* The time may have come while the system gave descriptors that were ready before. *)
  | Some _ when Option.fold until ~none:false ~some:is_late -> []
  | Some ((_ :: _ as ready), _, _) -> ready
  | Some ([], _, _) | None -> wait_readable ?until descriptors

type given = Bytes of string | Nothing_yet | End

let read_pipe descriptor =
  let buffer = Bytes.create chunk in
  match attempt (fun () ->
      try Some (Unix.read descriptor buffer 0 chunk)
      with Unix.Unix_error ((Unix.EAGAIN | Unix.EWOULDBLOCK), _, _) -> None) with
  | None -> Nothing_yet
  | Some 0 -> End
  | Some count -> Bytes (Bytes.sub_string buffer 0 count)

let find_record session word =
  let prefix = word ^ " " in
  let start = String.length prefix in
  let rec find = function
    (* What follows the last NUL byte is no record. *)
    | [] | [_] -> None
    | record :: _ when String.starts_with ~prefix record ->
        Some (String.sub record start (String.length record - start))
    | _ :: rest -> find rest in
  find (String.split_on_char '\000' (Buffer.contents session.records))

(* Whether the pipe may give more. *)
let read_report session plan =
  match read_pipe plan.report.read_end with
  | Bytes bytes -> Buffer.add_string session.records bytes; true
  | Nothing_yet -> true
  | End -> false

(* The number of the first process, when the helper tells it. *)
let rec first_of session plan helper ~until =
  match find_record session "first" with
  | Some pid -> Some (int_of_string pid)
  | None ->
      let ready = wait_readable ~until [plan.report.read_end; helper] in
      if ready = [] then raise (Stop Expired);
      if List.mem plan.report.read_end ready && read_report session plan then
        first_of session plan helper ~until
      else None

(* A stream of the command: the pipe that it is read from, the file that it is written to, and
   what was read and is not written yet, which a failed call leaves there. *)
type stream = { pipe : Unix.file_descr; file : Unix.file_descr; mutable pending : string }

(* The path of a file that was opened by the caller of [run]: only the system knows it. *)
let path_of descriptor =
  let name = Printf.sprintf "/proc/self/fd/%d" (number_of_descriptor descriptor) in
  match attempt (fun () -> Unix.readlink name) with
  | path when String.starts_with ~prefix:"/" path -> Some path
  | _ | exception Stop _ -> None

let rec flush stream =
  let length = String.length stream.pending in
  if length > 0 then begin
    let count =
      try Unix.single_write_substring stream.file stream.pending 0 length with
      | Unix.Unix_error (Unix.EINTR, _, _) -> 0
      | Unix.Unix_error _ as failure ->
          attempt ?path:(path_of stream.file) (fun () -> raise failure) in
    stream.pending <- String.sub stream.pending count (length - count);
    flush stream
  end

(* Copies what the pipes give until the helper has ended. A pipe that has reached its end, as that
   of a stream that the command closed, is waited for no more. *)
let rec follow session plan helper streams pipes ~until =
  let ready = wait_readable ~until (pipes @ [helper]) in
  let is_ready descriptor = List.mem descriptor ready in
  let goes_on pipe =
    not (is_ready pipe)
    || if pipe = plan.report.read_end then read_report session plan
       else match read_pipe pipe with
         | Bytes bytes ->
             let stream = List.find (fun stream -> stream.pipe = pipe) streams in
             stream.pending <- bytes;
             flush stream;
             true
         | Nothing_yet -> true
         | End -> false in
  let pipes = List.filter goes_on pipes in
  if not (is_ready helper) then begin
    (* The pipes of a command that never stops writing are always ready. *)
    check_time until;
    follow session plan helper streams pipes ~until
  end

let close_pipe_ends session =
  List.iter (fun owned ->
      if owned.of_pipe then ignore (insist session (fun () -> release owned))
      else if owned.is_open then begin
        close_quietly owned.descriptor;
        owned.is_open <- false
      end)
    (List.rev session.opened)

let try_to call = try attempt call with Stop _ -> ()

(* The wait of the last resort for the helper: one that does not block, after [before], every
   10 ms, as many times as [tries]. The result is how the helper ended, if it did. *)
let rec collect ~before pid tries =
  if tries = 0 then None
  else begin
    before ();
    match attempt (fun () -> Unix.waitpid [Unix.WNOHANG] pid) with
    | ended, status when ended = pid -> Some status
    | _ | exception Stop _ ->
        try_to (fun () -> Unix.sleepf 0.01);
        collect ~before pid (tries - 1)
  end

(* When neither the first process nor the helper could be killed, both are tried again. *)
let end_by_force ~first pid =
  collect pid 100 ~before:(fun () ->
      try_to (fun () -> Option.iter Test_process_linux.pidfd_kill first);
      try_to (fun () -> Unix.kill pid Sys.sigkill))

let killed who signal = Printf.sprintf "the command's %s was killed by signal %d" who signal

let ending_of session status =
  let found = find_record session in
  match session.failure, found "failed", status, found "killed", found "not-started" with
  | Some failure, _, _, _, _ -> raise (Stop failure)
  | None, Some text, _, _, _ -> lost text
  | None, None, Some (Unix.WSIGNALED signal), _, _ ->
      lost (killed "helper" (Test_linux.signal_number signal))
  | None, None, _, Some signal, _ -> lost (killed "first process" (int_of_string signal))
  | None, None, _, None, Some text -> refuse (Not_started text)
  | None, None, _, None, None ->
      match found "exited", found "signaled", status with
      | Some status, _, _ -> Exited (int_of_string status)
      | None, Some signal, _ -> Signaled (int_of_string signal)
      | None, None, Some (Unix.WEXITED status) ->
          lost (Printf.sprintf "the command's helper exited with status %d" status)
      | None, None, (None | Some (Unix.WSIGNALED _ | Unix.WSTOPPED _)) -> assert false

(* Every process of the command has ended when this returns or raises, unless none could be
   killed. *)
let run_plan session plan ~stdout ~stderr ~until =
  let pid = start_helper plan in
  List.iter (fun pipe -> ignore (insist session (fun () -> release pipe.writer)))
    [plan.report; plan.output; plan.errors];
  let streams =
    [ {pipe = plan.output.read_end; file = stdout; pending = ""};
      {pipe = plan.errors.read_end; file = stderr; pending = ""} ] in
  let first = ref None in
  let hold number =
    attempt (fun () ->
        try Some (keep session ~of_pipe:false (Test_linux.pidfd_open number))
        (* It was killed, which the helper tells. *)
        with Unix.Unix_error (Unix.ESRCH, _, _) -> None) in
  if Option.is_none session.failure then
    ignore (noting session (fun () ->
        let helper =
          keep session ~of_pipe:false (attempt (fun () -> Test_linux.pidfd_open pid)) in
        first := Option.bind (first_of session plan helper ~until) hold;
        if Option.is_some !first then begin
          (* The runner holds the other end too: this is no [SIGPIPE] when the process ended. *)
          write plan.go.write_end "!";
          release plan.go.writer;
          let pipes = plan.report.read_end :: List.map (fun stream -> stream.pipe) streams in
          follow session plan helper streams pipes ~until
        end));
  (* A first process that was not let go ends when it reads the end of this pipe. *)
  let closed = insist session (fun () -> release plan.go.writer) in
  let unkilled = ref None in
  let killing call =
    try attempt call with
    | Stop (Lost text) as failure when Option.is_none !unkilled ->
        unkilled := Some text;
        raise failure in
  let kill_first () =
    insist session (fun () ->
        Option.iter (fun first ->
            killing (fun () ->
                try Test_process_linux.pidfd_kill first
                with Unix.Unix_error (Unix.ESRCH, _, _) -> ())) !first) in
  let ends =
    not (Option.is_none closed
         || Option.is_some session.failure && Option.is_none (kill_first ()))
    (* The first process is killed when its parent ends. *)
    || Option.is_some
         (noting session (fun () -> killing (fun () -> Unix.kill pid Sys.sigkill))) in
  let status =
    if not ends then end_by_force ~first:!first pid
    else match insist session (fun () -> wait_child pid) with
      | Some status -> Some status
      | None -> collect pid 100 ~before:ignore in
  if ends || Option.is_some status then begin
    if status <> Some (Unix.WEXITED 0) then
      Option.iter (fun first ->
          (* The helper did not wait for it, or it is gone already. *)
          ignore (kill_first ());
          ignore (insist session (fun () -> wait_readable [first]))) !first;
    (* To its end: a first process that the helper did not tell of is then ending. *)
    let rec drain_report () = if read_report session plan then drain_report () in
    if not plan.report.writer.is_open then ignore (insist session drain_report);
    List.iter (fun stream ->
        let rec drain () =
          flush stream;
          match read_pipe stream.pipe with
          | Bytes bytes -> stream.pending <- bytes; drain ()
          | Nothing_yet | End -> () in
        ignore (insist session drain)) streams
  end;
  close_pipe_ends session;
  if is_late until then note session Expired;
  match !unkilled with
  | Some text when not ends && Option.is_none status ->
      lost ("the command could not be ended: " ^ text)
  | _ -> ending_of session status

let close_all session =
  List.iter (fun owned -> if owned.is_open then close_quietly owned.descriptor)
    (List.rev session.opened)

let run_command started (command : command) ~stdout ~stderr ~until =
  let context = started.backend.context in
  let input =
    if command.input = "" then "/dev/null"
    else begin
      let path = input_file context in
      write_file path [Unix.O_CREAT; Unix.O_TRUNC] 0o600 ~until command.input;
      path
    end in
  let session = { opened = []; failure = None; records = Buffer.create 256 } in
  Fun.protect ~finally:(fun () -> close_all session) (fun () ->
      let report = make_pipe session in
      let go = make_pipe session in
      let output = make_pipe session in
      let errors = make_pipe session in
      List.iter (fun pipe -> attempt (fun () -> Unix.set_nonblock pipe.read_end)) [output; errors];
      let uid = Unix.geteuid () in
      let gid = Unix.getegid () in
      let plan =
        { uid; gid; run_path = context.run; hidden = context.hidden; empty = empty_file context;
          root_path = started.root; input; report; go; output; errors;
          working_directory = command.directory;
          program = List.hd command.arguments;
          argument_vector = Array.of_list command.arguments;
          environment_vector =
            Array.of_list (List.map (fun (name, value) -> name ^ "=" ^ value) command.environment) }
      in
      run_plan session plan ~stdout ~stderr ~until)

(* What the runner reads itself *)

let read_file started path ~max ~until =
  let closed = No_access path in
  with_tree ~closed:(fun _ -> Some closed) started.root (fun root ->
      let below = path in
      let path = root.path / below in
      let file =
        attempt ~path ~closed (fun () ->
            try Test_process_linux.open_beneath root.top below with
            | Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> refuse No_file
            (* A symbolic link, a socket, and any other file that is not regular. *)
            | Unix.Unix_error ((Unix.ELOOP | Unix.ENXIO | Unix.EINVAL), "openat2", _) ->
                refuse Not_a_file) in
      using file (fun file ->
          let size = (attempt ~path (fun () -> Unix.LargeFile.fstat file)).st_size in
          let size = Int64.to_int size in
          if size > max then refuse (Too_large size);
          check_time until;
          attempt ~path (fun () -> Test_linux.read_at file ~offset:0 ~length:size)))

let export_directory started path ~into ~until =
  let closed names = Some (No_access (if names = [] then "." else shown names)) in
  with_tree ~closed started.root (fun root ->
      let source_path = if path = "." then root.path else root.path / path in
      let top =
        attempt ~path:source_path ?closed:(closed []) (fun () ->
            try Test_linux.open_directory_at root.top path
            with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR | Unix.ELOOP), _, _) ->
              refuse No_directory) in
      using top (fun top ->
          (* From the root: a directory that can be listed and not entered is opened so. *)
          let again () = Test_linux.open_directory_at root.top path in
          let source = {top; path = source_path; again; closed} in
          attempt (fun () -> Unix.mkdir into 0o755);
          with_tree into (fun target ->
              (* Without the set-group-ID bit that it may have inherited. *)
              attempt ~path:into (fun () -> Unix.fchmod target.top 0o755);
              copy_tree source target ~until ~other:(fun ~from ~into ~entry ~mode ->
                  if kind mode <> link then refuse (Not_copied (shown entry));
                  let name = List.hd entry in
                  let link =
                    attempt_in source entry (fun () -> Test_process_linux.read_link_at from name) in
                  attempt_in target entry (fun () ->
                      Test_process_linux.make_link_at into name link)))))

(* The functions of the contract *)

let environment started =
  let call ~until use =
    if started.ended then invalid_arg "Test_backend_process: the environment has ended";
    guard (fun () -> check_time until; use ()) in
  let in_time ~until use =
    call ~until (fun () -> let value = use () in check_time until; value) in
  { run = (fun command ~stdout ~stderr ~until ->
        call ~until (fun () -> run_command started command ~stdout ~stderr ~until));
    read = (fun path ~max ~until ->
        in_time ~until (fun () -> read_file started path ~max ~until));
    export = (fun path ~into ~until ->
        in_time ~until (fun () ->
            with_mask (fun () -> export_directory started path ~into ~until)));
    stop = (fun ~until -> call ~until (fun () -> started.ended <- true)) }

let start backend ~name ~directories ~until =
  guard (fun () ->
      backend.starts <- backend.starts + 1;
      check_time until;
      let root = environments backend.context / string_of_int backend.starts in
      with_mask (fun () ->
          attempt (fun () -> Unix.mkdir root 0o755);
          Option.iter (fun contents -> copy_contents name contents root ~until)
            (backend.context.contents name);
          with_tree root (fun root ->
              List.iter (fun (path, staged) -> check_time until; place root path staged)
                (List.sort (fun (a, _) (b, _) -> String.compare a b) directories)));
      check_time until;
      environment {backend; root; ended = false})

let open_ (context : context) =
  let prepare () =
    List.iter (fun path ->
        Option.iter (fun found -> using found (fun found -> ignore (real_path path found)))
          (open_hidden path)) context.hidden;
    with_mask (fun () ->
        write_file (empty_file context) [Unix.O_CREAT; Unix.O_EXCL] 0o444 "";
        attempt (fun () -> Unix.mkdir (environments context) 0o755);
        (* Without the set-group-ID bit that it may have inherited: no root has it then. *)
        attempt (fun () -> Unix.chmod (environments context) 0o755)) in
  match guard prepare with
  | Ok () -> let backend = {context; starts = 0} in Ok {start = (fun ~name -> start backend ~name)}
  | Error (Lost text) -> Error text
  | Error (Refused _ | Expired) -> assert false

let backend = { name = "process"; capability = "unprivileged-namespaces"; open_ }
