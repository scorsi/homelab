open Test_backend

external descriptor_of_number : int -> Unix.file_descr = "%identity"
external number_of_descriptor : Unix.file_descr -> int = "%identity"

(* [prctl] with [PR_SET_NO_NEW_PRIVS]: a program of the host that carries capabilities gives
   none to the command. *)
external gain_no_privilege : unit -> unit = "htp_gain_no_privilege"

let ( / ) = Filename.concat

(* Failures *)

exception Stop of failure

let lost text = raise (Stop (Lost (String.map (fun c -> if c = '\n' then ' ' else c) text)))
let refuse refusal = raise (Stop (Refused refusal))
let guard call = match call () with value -> Ok value | exception Stop failure -> Error failure

(* [attempt call] makes a call again as long as a signal interrupts it. [name] is given for a
   function that [Unix] names otherwise than the C library does, [path] for a call that was given
   a path from an open directory. *)
let rec attempt ?name ?path call =
  try call () with
  | Unix.Unix_error (Unix.EINTR, _, _) -> attempt ?name ?path call
  | Unix.Unix_error (code, its_name, argument) ->
      let call = Option.value name ~default:its_name in
      let words = match Option.value path ~default:argument with
        | "" -> call
        | path -> call ^ " " ^ path in
      lost (words ^ ": " ^ Unix.error_message code)

let is_late until = attempt Test_linux.monotonic_time >= until
let check_time until = if is_late until then raise (Stop Expired)

(* Descriptors *)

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
        attempt ~name:"write" ?path (fun () ->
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

(* A directory that is copied from or to: open, with its path. *)
type tree = { top : Unix.file_descr; path : string }

(* A path below a tree is the list of its names, the last one first: the paths of a deep tree
   share what they have in common. *)
let shown names = String.concat "/" (List.rev names)
let path_in tree names = if names = [] then tree.path else tree.path / shown names

(* The most bytes of a path given to one call. *)
let max_path = 4095

(* However deep the directory is, no path is too long and two descriptors are open. *)
let open_below tree names =
  let path = path_in tree names in
  let rec gather gathered length = function
    | name :: rest when length + String.length name <= max_path ->
        gather (name :: gathered) (length + String.length name + 1) rest
    | rest -> shown gathered, rest in
  let rec go parent names =
    let part, rest = gather [] 0 names in
    let opened = attempt ~path (fun () -> Test_linux.open_directory_at parent part) in
    if rest = [] then opened else using opened (fun parent -> go parent rest) in
  go tree.top (if names = [] then ["."] else List.rev names)

let copy_file source source_path target target_path name ~mode ~until =
  using (attempt ~path:source_path (fun () -> Test_linux.open_regular_at source name)) (fun input ->
      let mode = if mode land 0o100 <> 0 then 0o755 else 0o644 in
      let output =
        attempt ~path:target_path (fun () -> Test_linux.create_at target name mode) in
      (try
         let buffer = Bytes.create chunk in
         let rec go () =
           let count =
             attempt ~path:source_path (fun () -> Unix.read input buffer 0 chunk) in
           if count > 0 then begin
             write ~path:target_path ~until output (Bytes.sub_string buffer 0 count);
             go ()
           end in
         go ()
       with failure -> close_quietly output; raise failure);
      close ~path:target_path output)

(* Copies what is in one tree into the other. [other] is called for an entry that is neither a
   directory nor a regular file, with the open directories that hold it and are to hold it. *)
let copy_tree source target ~other ~until =
  let rec copy names =
    let directories =
      using (open_below source names) (fun from ->
          using (open_below target names) (fun into ->
              let entries =
                attempt ~path:(path_in source names) (fun () -> Test_linux.names from) in
              List.filter (fun name ->
                  check_time until;
                  let entry = name :: names in
                  let source_path = path_in source entry and target_path = path_in target entry in
                  let mode =
                    attempt ~path:source_path (fun () -> Test_linux.mode_at from name) in
                  if kind mode = directory then
                    attempt ~path:target_path (fun () ->
                        Test_linux.make_directory_at into name 0o755)
                  else if kind mode = regular then
                    copy_file from source_path into target_path name ~mode ~until
                  else other ~from ~into ~entry ~mode;
                  kind mode = directory)
                (List.sort String.compare entries))) in
    List.iter (fun name -> copy (name :: names)) directories in
  copy []

let with_tree path use =
  using (attempt (fun () -> Test_linux.open_directory path)) (fun top -> use {top; path})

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

(* What the processes of a command are given *)

(* Everything is made before the first process is: a child allocates little. *)
type plan = {
  uid : int;
  gid : int;
  run_path : string;
  hidden : string list;
  empty : string;
  root_path : string;
  input : string;
  output : Unix.file_descr;
  errors : Unix.file_descr;
  report_read : Unix.file_descr;
  report : Unix.file_descr;
  go_read : Unix.file_descr;
  go : Unix.file_descr;
  working_directory : string;
  program : string;
  argument_vector : string array;
  environment_vector : string array;
}

(* The report of a command is a pipe that its processes write and the runner reads: records, each a
   word, a space and a text, ended by a NUL byte, which no path and no message holds.

   first PID          the first process exists; written by the helper
   failed TEXT        a call of one of the three processes failed
   killed SIGNAL      the first process was killed; written by the helper
   not-started TEXT   the program could not be executed; written by the command
   exited STATUS
   signaled SIGNAL    how the command ended; written by the first process *)
let tell report word text = write report (word ^ " " ^ text ^ "\000")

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
  let report = ref plan.report in
  (try
     (* The descriptors that [run] was given may be those that the command has. *)
     let above descriptor =
       if number_of_descriptor descriptor > 2 then descriptor
       else attempt (fun () -> Unix.dup ~cloexec:true descriptor) in
     let output = above plan.output in
     let errors = above plan.errors in
     let duplicate source target =
       attempt (fun () -> Unix.dup2 ~cloexec:false source target) in
     duplicate input Unix.stdin;
     duplicate output Unix.stdout;
     duplicate errors Unix.stderr;
     if number_of_descriptor plan.report <> report_number then
       attempt (fun () -> Test_linux.duplicate_closing plan.report report_number);
     report := descriptor_of_number report_number;
     attempt (fun () -> Test_linux.close_from (report_number + 1));
     ignore (Unix.umask 0o022);
     attempt Test_process_linux.lift_data_limit;
     attempt gain_no_privilege;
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

let is_under above path = String.starts_with ~prefix:(above ^ "/") path

let prepare plan =
  attempt Test_process_linux.make_mounts_private;
  attempt Test_process_linux.make_all_read_only;
  (* Opened here and not by the runner: through its standard input too, the command reaches a
     read-only mount. *)
  let input = attempt (fun () -> Unix.openfile plan.input [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) in
  let empty = attempt (fun () -> Test_process_linux.open_path plan.empty) in
  let root = attempt (fun () -> Test_process_linux.open_path plan.root_path) in
  (* A hidden path may lead to the root through a symbolic link, and hide that link itself. *)
  let real path = attempt (fun () -> Unix.realpath path) in
  let real_root = real plan.root_path in
  let hidden = ref [] in
  let hide path =
    if not (List.exists (fun above -> above = path || is_under above path) !hidden) then
      match attempt (fun () ->
          try Some (Unix.lstat path).st_kind
          with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> None) with
      | None -> ()
      | Some Unix.S_LNK -> lost (Printf.sprintf "hidden path %s is a symbolic link" path)
      | Some Unix.S_DIR ->
          let real_path = real path in
          attempt ~path (fun () -> Test_process_linux.mount_empty_directory real_path);
          if is_under real_path real_root then begin
            let start = String.length real_path + 1 in
            let below = String.sub real_root start (String.length real_root - start) in
            let make name =
              attempt ~path:(path / name) (fun () ->
                  Test_process_linux.make_directory_in_empty real_path name) in
            String.iteri (fun at c -> if c = '/' then make (String.sub below 0 at)) below;
            make below
          end;
          hidden := path :: real_path :: !hidden
      | Some _ -> attempt (fun () -> Test_process_linux.bind empty path ~writable:false) in
  List.iter hide plan.hidden;
  hide plan.run_path;
  attempt (fun () -> Test_process_linux.bind root plan.root_path ~writable:true);
  attempt Test_process_linux.mount_proc;
  input

(* The processes that the command left are the first process's to collect. *)
let rec wait_command pid =
  match attempt (fun () -> Unix.waitpid [] (-1)) with
  | ended, (Unix.WEXITED _ | Unix.WSIGNALED _ as status) when ended = pid -> status
  | _ -> wait_command pid

let first_process plan =
  (try
     attempt Test_linux.die_with_parent;
     (* Nothing is prepared before the runner holds this process. *)
     if attempt (fun () -> Unix.read plan.go_read (Bytes.create 1) 0 1) = 0 then Unix._exit 1;
     let input = prepare plan in
     match attempt Unix.fork with
     | 0 -> start_command plan input
     | command ->
         (match wait_command command with
          | Unix.WEXITED status -> tell plan.report "exited" (string_of_int status)
          | Unix.WSIGNALED signal | Unix.WSTOPPED signal ->
              tell plan.report "signaled" (string_of_int (Test_linux.signal_number signal)));
         Unix._exit 0
   with failure -> tell_failure plan.report failure);
  Unix._exit 1

(* The helper *)

let help plan =
  (try
     (* No handler of the runner is ever called here. *)
     attempt Test_linux.reset_signals;
     close plan.report_read;
     (* The end of this pipe tells the first process that the runner gave up. *)
     close plan.go;
     attempt Test_process_linux.unshare_namespaces;
     write_file "/proc/self/setgroups" [] 0 "deny";
     write_file "/proc/self/gid_map" [] 0 (Printf.sprintf "%d %d 1" plan.gid plan.gid);
     write_file "/proc/self/uid_map" [] 0 (Printf.sprintf "%d %d 1" plan.uid plan.uid);
     match attempt Unix.fork with
     | 0 -> first_process plan
     | first ->
         tell plan.report "first" (string_of_int first);
         (match wait_child first with
          | Unix.WEXITED 0 -> Unix._exit 0
          | Unix.WEXITED _ -> ()
          | Unix.WSIGNALED signal | Unix.WSTOPPED signal ->
              tell plan.report "killed" (string_of_int (Test_linux.signal_number signal)))
   with failure -> tell_failure plan.report failure);
  Unix._exit 1

(* The runner *)

(* A step without which a process could be left is made once more when it fails. *)
let insist step = try step () with Stop _ -> step ()

(* A signal that OCaml noted and whose handler was not called yet would be handled by the child as
   well: the handlers are called before the fork, and no signal comes until it is made.
   [unblock ()] gives the runner its own mask again. *)
let start_helper plan =
  let mask how signals = attempt (fun () -> Unix.sigprocmask how signals) in
  let before = mask Unix.SIG_BLOCK (List.init 64 succ) in
  let unblock () = ignore (insist (fun () -> mask Unix.SIG_SETMASK before)) in
  match attempt Unix.fork with
  | 0 -> (try help plan with _ -> Unix._exit 1)
  | helper -> helper, unblock
  | exception failure -> unblock (); raise failure

(* Those of the descriptors that can be read, none once the time has come. *)
let rec wait_readable ?until descriptors =
  let left = match until with
    | None -> -1.
    (* A time far away is waited for in several calls. *)
    | Some until -> Float.min 1e6 (Float.max 0. (until -. attempt Test_linux.monotonic_time)) in
  match Unix.select descriptors [] [] left with
  | [], _, _ when not (Option.fold until ~none:false ~some:is_late) ->
      wait_readable ?until descriptors
  | ready, _, _ -> ready
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> wait_readable ?until descriptors
  | exception (Unix.Unix_error _ as failure) -> attempt (fun () -> raise failure)


let records report = String.split_on_char '\000' (Buffer.contents report)

let find_record report word =
  let prefix = word ^ " " in
  let start = String.length prefix in
  (* What follows the last NUL byte is no record. *)
  let whole = List.filteri (fun at _ -> at < List.length (records report) - 1) (records report) in
  List.find_opt (String.starts_with ~prefix) whole
  |> Option.map (fun record -> String.sub record start (String.length record - start))

let read_report descriptor report =
  let buffer = Bytes.create 4096 in
  let count = attempt (fun () -> Unix.read descriptor buffer 0 (Bytes.length buffer)) in
  Buffer.add_subbytes report buffer 0 count;
  count > 0

(* The number of the first process, when the helper tells it. *)
let rec first_of plan helper report ~until =
  match find_record report "first" with
  | Some pid -> Some (int_of_string pid)
  | None ->
      let ready = wait_readable ~until [plan.report_read; helper] in
      if ready = [] then raise (Stop Expired);
      if List.mem plan.report_read ready && read_report plan.report_read report then
        first_of plan helper report ~until
      else None

let killed_by signal = Printf.sprintf "the command's helper was killed by signal %d" signal

let ending_of report status =
  let found = find_record report in
  match found "failed", status, found "killed", found "not-started" with
  | Some text, _, _, _ -> lost text
  | None, Unix.WSIGNALED signal, _, _ -> lost (killed_by (Test_linux.signal_number signal))
  | None, _, Some signal, _ -> lost (killed_by (int_of_string signal))
  | None, _, None, Some text -> refuse (Not_started text)
  | None, _, None, None ->
      match found "exited", found "signaled", status with
      | Some status, _, _ -> Exited (int_of_string status)
      | None, Some signal, _ -> Signaled (int_of_string signal)
      | None, None, (Unix.WEXITED status | Unix.WSTOPPED status | Unix.WSIGNALED status) ->
          lost (Printf.sprintf "the command's helper exited with status %d" status)

(* Every process of the command has ended when this returns or raises. *)
let follow plan (pid, unblock) keep release ~until =
  (* Closed first: the report has no end while the runner holds it. [go_read] stays open: a write
     to a first process that has ended is then no signal. *)
  let unclosed = match release plan.report with
    | () -> None
    | exception failure -> Some failure in
  let report = Buffer.create 256 in
  let first = ref None in
  let kill_first () =
    Option.iter (fun first ->
        attempt (fun () ->
            try Test_linux.pidfd_kill first with Unix.Unix_error (Unix.ESRCH, _, _) -> ()))
      !first in
  let failure =
    match
      unblock ();
      Option.iter raise unclosed;
      let helper = keep (attempt (fun () -> Test_linux.pidfd_open pid)) in
      let hold number =
        attempt (fun () ->
            try Some (keep (Test_linux.pidfd_open number))
            (* It was killed, which the helper tells. *)
            with Unix.Unix_error (Unix.ESRCH, _, _) -> None) in
      first := Option.bind (first_of plan helper report ~until) hold;
      if Option.is_some !first then write plan.go "!";
      release plan.go;
      if wait_readable ~until [helper] = [] then raise (Stop Expired)
    with
    | () -> None
    | exception failure -> Some failure in
  let failure = match failure with
    | None -> None
    | Some _ ->
        (* A first process that was not let go ends when it reads the end of this pipe. *)
        match release plan.go; insist kill_first with
        | () -> failure
        | exception later ->
            (* The first process is killed when its parent ends. *)
            (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
            Some later in
  let status = insist (fun () -> wait_child pid) in
  if status <> Unix.WEXITED 0 then begin
    (* The helper did not wait for it, or it is gone already. *)
    (try insist kill_first with Stop _ -> ());
    Option.iter (fun first -> ignore (insist (fun () -> wait_readable [first]))) !first
  end;
  (* To its end: a first process that the helper did not tell of is then ending. *)
  let drain () =
    if Option.is_none unclosed then
      while insist (fun () -> read_report plan.report_read report) do () done in
  match failure with
  | Some failure -> (try drain () with Stop _ -> ()); raise failure
  | None -> drain (); ending_of report status

let run_command started (command : command) ~stdout ~stderr ~until =
  let context = started.backend.context in
  let input =
    if command.input = "" then "/dev/null"
    else begin
      let path = input_file context in
      write_file path [Unix.O_CREAT; Unix.O_TRUNC] 0o600 ~until command.input;
      path
    end in
  let opened = ref [] in
  let keep descriptor = opened := descriptor :: !opened; descriptor in
  let release descriptor =
    if List.mem descriptor !opened then begin
      insist (fun () -> close descriptor);
      opened := List.filter (fun other -> other <> descriptor) !opened
    end in
  let pipe () =
    let read_end, write_end = attempt ~name:"pipe2" (Unix.pipe ~cloexec:true) in
    keep read_end, keep write_end in
  Fun.protect ~finally:(fun () -> List.iter close_quietly !opened) (fun () ->
      let report_read, report = pipe () in
      let go_read, go = pipe () in
      let plan =
        { uid = Unix.geteuid (); gid = Unix.getegid (); run_path = context.run;
          hidden = context.hidden; empty = empty_file context; root_path = started.root; input;
          output = stdout; errors = stderr; report_read; report; go_read; go;
          working_directory = command.directory;
          program = List.hd command.arguments;
          argument_vector = Array.of_list command.arguments;
          environment_vector =
            Array.of_list (List.map (fun (name, value) -> name ^ "=" ^ value) command.environment) }
      in
      follow plan (start_helper plan) keep release ~until)

(* What the runner reads itself *)

let read_file started path ~max ~until =
  with_tree started.root (fun root ->
      let shown = root.path / path in
      let file =
        attempt ~path:shown (fun () ->
            try Test_process_linux.open_beneath root.top path with
            | Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> refuse No_file
            (* A symbolic link, a socket, and any other file that is not regular. *)
            | Unix.Unix_error ((Unix.ELOOP | Unix.ENXIO | Unix.EINVAL), "openat2", _) ->
                refuse Not_a_file) in
      using file (fun file ->
          let size = (attempt ~path:shown (fun () -> Unix.LargeFile.fstat file)).st_size in
          let size = Int64.to_int size in
          if size > max then refuse (Too_large size);
          let bytes = Buffer.create size in
          let rec fill offset =
            if offset < size then begin
              check_time until;
              let length = min (16 * chunk) (size - offset) in
              let read =
                attempt ~path:shown (fun () -> Test_linux.read_at file ~offset ~length) in
              Buffer.add_string bytes read;
              if String.length read = length then fill (offset + length)
            end in
          fill 0;
          Buffer.contents bytes))

let export_directory started path ~into ~until =
  with_tree started.root (fun root ->
      let source_path = if path = "." then root.path else root.path / path in
      let source =
        attempt ~path:source_path (fun () ->
            try Test_linux.open_directory_at root.top path
            with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR | Unix.ELOOP), _, _) ->
              refuse No_directory) in
      using source (fun top ->
          attempt (fun () -> Unix.mkdir into 0o755);
          with_tree into (fun target ->
              copy_tree {top; path = source_path} target ~until
                ~other:(fun ~from ~into ~entry ~mode ->
                    if kind mode <> link then refuse (Not_copied (shown entry));
                    let name = List.hd entry in
                    let link =
                      attempt ~path:(source_path / shown entry) (fun () ->
                          Test_process_linux.read_link_at from name) in
                    attempt ~path:(path_in target entry) (fun () ->
                        Test_process_linux.make_link_at into name link)))))

(* The functions of the contract *)

let environment started =
  let call ~until use =
    if started.ended then invalid_arg "Test_backend_process: the environment has ended";
    guard (fun () -> check_time until; use ()) in
  { run = (fun command ~stdout ~stderr ~until ->
        call ~until (fun () -> run_command started command ~stdout ~stderr ~until));
    read = (fun path ~max ~until -> call ~until (fun () -> read_file started path ~max ~until));
    export = (fun path ~into ~until ->
        call ~until (fun () -> with_mask (fun () -> export_directory started path ~into ~until)));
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
      environment {backend; root; ended = false})

let open_ (context : context) =
  let prepare () =
    with_mask (fun () ->
        write_file (empty_file context) [Unix.O_CREAT; Unix.O_EXCL] 0o444 "";
        attempt (fun () -> Unix.mkdir (environments context) 0o755)) in
  match guard prepare with
  | Ok () -> let backend = {context; starts = 0} in Ok {start = (fun ~name -> start backend ~name)}
  | Error (Lost text) -> Error text
  | Error (Refused _ | Expired) -> assert false

let backend = { name = "process"; capability = "unprivileged-namespaces"; open_ }
