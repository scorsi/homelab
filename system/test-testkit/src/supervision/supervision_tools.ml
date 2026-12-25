type t = {
  tracer : string;
  driver : string;
  outside : string list;
  table : string -> Sites.table;
}

external die_with : int -> unit = "hlab_supervision_die_with"
external fail_one_byte_reads : int -> unit = "hlab_supervision_fail_one_byte_reads"
external unshare : unit -> unit = "hlab_supervision_unshare_mounts"
external bind_ : string -> string -> unit = "hlab_supervision_bind"
external unmount : string -> unit = "hlab_supervision_unmount"
external limit_descriptors : int -> unit = "hlab_supervision_limit_descriptors"
external pidfd_open : int -> Unix.file_descr = "hlab_supervision_pidfd_open"
external terminate_group_of : Unix.file_descr -> unit = "hlab_supervision_terminate_group"

let bind ~source ~destination = bind_ source destination

exception Unexpected of { expected : string; seen : string; evidence : string }

let fail ~expected ~seen ~evidence = raise (Unexpected { expected; seen; evidence })

let within what f =
  try f ()
  with Unexpected { expected; seen; evidence } ->
    fail ~expected:(Printf.sprintf "at %s, %s" what expected) ~seen ~evidence

let judged (case : Suite.case) : Suite.case =
  { case with
    run = fun ~shared dir ->
      try case.run ~shared dir
      with Unexpected { expected; seen; evidence } -> Suite.fail ~expected ~seen ~evidence }

let ( / ) = Filename.concat
let read path = In_channel.with_open_bin path In_channel.input_all
let write path text = Out_channel.with_open_bin path (fun out -> output_string out text)
let mkdir path = Unix.mkdir path 0o700

let absent path =
  match Unix.lstat path with
  | _ -> false
  | exception Unix.Unix_error (ENOENT, _, _) -> true

let in_ms ms = Host_clock.after (Host_clock.now ()) ms

let equal ~what ~evidence expected seen =
  if expected <> seen then
    fail ~expected:(Printf.sprintf "%s to be %S" what expected)
      ~seen:(Printf.sprintf "%S" seen) ~evidence

let holds ~what ~evidence condition =
  if not condition then fail ~expected:what ~seen:"the contrary" ~evidence

let field out key =
  String.split_on_char '\n' (read out)
  |> List.find_map (fun line ->
    match String.index_opt line '\t' with
    | Some at when String.sub line 0 at = key ->
        Some (String.sub line (at + 1) (String.length line - at - 1))
    | _ -> None)

let has ~out key expected =
  let seen = field out key in
  if seen <> expected then begin
    let text = function None -> "no line " ^ key | Some value -> Printf.sprintf "%s %S" key value in
    fail ~expected:(text expected) ~seen:(text seen) ~evidence:out
  end

(* How long a drive may take: more than any fixture, on a loaded host. *)
let patience = 30_000

type session = {
  reaper : Host_reaper.t;
  mutable control : Unix.file_descr option;
  trace : string;
  out : string;
  mutable file : Unix.file_descr option;
  partial : Buffer.t;
  mutable first : bool;  (* the first line of the trace is still to come *)
  mutable events : Reader.event list;  (* the last first *)
}

let out session = session.out
let trace session = session.trace
let events session = List.rev session.events
let out_of ~dir ~name = dir / (name ^ ".out")
let trace_of ~dir ~name = dir / (name ^ ".trace")

(* The lines written since the last look, oldest first. *)
let follow session =
  if session.file = None then
    session.file <-
      (match Unix.openfile session.trace [O_RDONLY; O_CLOEXEC] 0 with
       | file -> Some file
       | exception Unix.Unix_error (ENOENT, _, _) -> None);
  match session.file with
  | None -> []
  | Some file ->
      let bytes = Bytes.create 65536 in
      let rec more fresh =
        match Unix.read file bytes 0 (Bytes.length bytes) with
        | 0 -> List.rev fresh
        | count ->
            let fresh = ref fresh in
            for i = 0 to count - 1 do
              match Bytes.get bytes i with
              | '\n' ->
                  let line = Buffer.contents session.partial in
                  Buffer.clear session.partial;
                  if session.first then session.first <- false
                  else fresh := Reader.event_of_line line :: !fresh
              | byte -> Buffer.add_char session.partial byte
            done;
            more !fresh
      in
      let fresh = more [] in
      session.events <- List.rev_append fresh session.events;
      fresh

let status = function
  | Unix.WEXITED status -> status
  | WSIGNALED signal | WSTOPPED signal ->
      (* The numbers of the module Sys are negative for the signals that it names. *)
      if signal = Sys.sigkill then 137 else if signal = Sys.sigterm then 143 else 128 + abs signal

let await session what f =
  let until = in_ms patience in
  ignore (follow session);
  let first = ref true in
  let look () =
    let candidates =
      if !first then (first := false; events session) else follow session
    in
    match List.find_map f candidates with
    | Some _ as found -> found
    | None ->
        if Host_reaper.wait session.reaper ~until:(Host_clock.now ()) = None then None
        else
          match List.find_map f (follow session) with
          | Some _ as found -> found
          | None -> fail ~expected:what ~seen:"the end of the drive" ~evidence:session.trace
  in
  match Host_clock.look ~every_ms:1 ~until look with
  | Some seen -> seen
  | None ->
      fail ~expected:(what ^ " within 30 seconds") ~seen:"nothing" ~evidence:session.trace

let command session text =
  match session.control with
  | None -> invalid_arg "Supervision_tools.command: the session was joined"
  | Some control ->
      let line = text ^ "\n" in
      if Unix.write_substring control line 0 (String.length line) <> String.length line then
        failwith "a command to the tracer was cut short"

let held session label =
  await session ("a process held under " ^ label) (function
    | Reader.Held { label = seen; _ } when seen = label -> Some ()
    | _ -> None)

let ended session at =
  await session ("the end of the process " ^ at) (function
    | Reader.End { place; ending } when place = at -> Some ending
    | _ -> None)

let pid session at =
  (await session ("the process " ^ at) (function
     | Reader.Process { place; pid } when place = at -> Some pid
     | _ -> None)).value

let living session = Host_reaper.others session.reaper

let blocked session at name =
  let pid = pid session at in
  let asleep () =
    ignore (follow session);
    let last =
      List.find_map (function
        | Reader.Enter { place; name; arguments; _ } when place = at ->
            Some (Some (name, arguments))
        | Reader.Return { place; _ } | Reader.Held { place; _ } | Reader.End { place; _ }
          when place = at -> Some None
        | _ -> None) session.events
    in
    match last with
    | Some (Some (entered, arguments)) when entered = name ->
        (match Host_process.read pid with
         | Some { state = 'S'; _ } -> Some arguments
         | _ -> None)
    | _ -> None
  in
  match Host_clock.look ~every_ms:2 ~until:(in_ms patience) asleep with
  | Some seen -> seen.value
  | None ->
      fail ~expected:(Printf.sprintf "%s asleep in %s" at name)
        ~seen:"another state after 30 seconds" ~evidence:session.trace

(* "NUMBER 0xARGUMENT..." of a process that is in a call. *)
let registers pid =
  let path = Printf.sprintf "/proc/%d/syscall" pid in
  match String.split_on_char ' ' (read path) with
  | _ :: a :: b :: c :: d :: e :: f :: _ -> Array.map int_of_string [| a; b; c; d; e; f |]
  | _ -> failwith (path ^ ": the process is in no call")

let words pid ~address ~count =
  let memory = Unix.openfile (Printf.sprintf "/proc/%d/mem" pid) [O_RDONLY; O_CLOEXEC] 0 in
  Fun.protect ~finally:(fun () -> Unix.close memory) (fun () ->
    let bytes = Bytes.create (8 * count) in
    ignore (Unix.lseek memory address SEEK_SET);
    if Unix.read memory bytes 0 (8 * count) <> 8 * count then failwith "a short read of memory";
    Array.init count (fun i -> Int64.to_int (Bytes.get_int64_ne bytes (8 * i))))

let create path = Unix.openfile path [O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC] 0o600

(* The files of a drive are given to it and closed here. *)
let with_streams ~dir ~name stdin f =
  let stdout = create (out_of ~dir ~name) in
  Fun.protect ~finally:(fun () -> Unix.close stdout) (fun () ->
    let stderr = create (dir / (name ^ ".err")) in
    Fun.protect ~finally:(fun () -> Unix.close stderr) (fun () -> f stdin stdout stderr))

let request ~dir program arguments stdin stdout stderr : Host_reaper.command =
  { program; arguments; environment = []; directory = dir; stdin; stdout; stderr; ignored = [] }

let grace_ms = 20_000

let hush f = try f () with Unix.Unix_error _ -> ()

let traced tools ~dir ~name rules arguments f =
  let trace = trace_of ~dir ~name in
  let options =
    ["--output"; trace; "--bytes"; "1024"; "--control"]
    @ List.concat_map (fun rule -> ["--rule"; Reader.rule_text rule]) rules
    @ ("--" :: tools.driver :: "drive" :: arguments)
  in
  let stdin, control = Unix.pipe ~cloexec:true () in
  with_streams ~dir ~name stdin (fun stdin stdout stderr ->
    Host_reaper.run (request ~dir tools.tracer options stdin stdout stderr) ~grace_ms
      (fun reaper ->
        Unix.close stdin;
        let session =
          { reaper; control = Some control; trace; out = out_of ~dir ~name; file = None;
            partial = Buffer.create 256; first = true; events = [] }
        in
        Fun.protect (fun () -> f session) ~finally:(fun () ->
          Option.iter Unix.close session.file;
          Option.iter Unix.close session.control;
          session.control <- None)))

let join session =
  Option.iter (fun control -> hush (fun () -> Unix.close control)) session.control;
  session.control <- None;
  match Host_reaper.wait session.reaper ~until:(in_ms patience) with
  | None ->
      fail ~expected:"the end of the drive within 30 seconds" ~seen:"none"
        ~evidence:session.trace
  | Some ending ->
      ignore (follow session);
      if ending.status = WEXITED 125 then
        fail ~expected:"a trace" ~seen:"a failure of the tracer (125)"
          ~evidence:session.trace;
      status ending.status

let drive tools ~dir ~name rules arguments =
  traced tools ~dir ~name rules arguments (fun session ->
    let status = join session in
    (status, Reader.read session.trace))

let untraced_status ~evidence reaper =
  match Host_reaper.wait reaper ~until:(in_ms patience) with
  | Some ending -> status ending.status
  | None ->
      fail ~expected:"the end of the drive within 30 seconds" ~seen:"none" ~evidence

let untraced tools ~dir ~name arguments =
  let empty = Unix.openfile "/dev/null" [O_RDONLY; O_CLOEXEC] 0 in
  Fun.protect ~finally:(fun () -> Unix.close empty) (fun () ->
    with_streams ~dir ~name empty (fun stdin stdout stderr ->
      Host_reaper.run (request ~dir tools.driver ("drive" :: arguments) stdin stdout stderr)
        ~grace_ms (untraced_status ~evidence:(out_of ~dir ~name))))

(* The driver with a gate: what [go] writes is its standard input. *)
let gated tools ~dir ~name arguments f =
  let stdin, gate = Unix.pipe ~cloexec:true () in
  Fun.protect ~finally:(fun () -> Unix.close gate) (fun () ->
    with_streams ~dir ~name stdin (fun stdin stdout stderr ->
      Host_reaper.run (request ~dir tools.driver ("drive" :: arguments) stdin stdout stderr)
        ~grace_ms (fun reaper ->
          Unix.close stdin;
          f ~go:(fun text -> ignore (Unix.write_substring gate text 0 (String.length text)))
            ~join:(fun () -> untraced_status ~evidence:(out_of ~dir ~name) reaper))))

let rec retry f = try f () with Unix.Unix_error (EINTR, _, _) -> retry f

let apart f =
  let parent = Unix.getpid () in
  let ready, report = Unix.pipe ~cloexec:true () in
  flush_all ();
  match Unix.fork () with
  | 0 ->
      let said : (string * string * string, string) result option =
        try die_with parent; Unix.close ready; f (); None
        with
        | Unexpected { expected; seen; evidence } -> Some (Ok (expected, seen, evidence))
        | Unix.Unix_error (error, call, argument) ->
            Some (Error (Printf.sprintf "%s %s: %s" call argument (Unix.error_message error)))
        | Failure text -> Some (Error text)
        | exception_ -> Some (Error (Printexc.to_string exception_))
      in
      Option.iter (fun said ->
        let bytes = Marshal.to_bytes said [] in
        hush (fun () -> ignore (Unix.write report bytes 0 (Bytes.length bytes)))) said;
      flush_all ();
      Unix._exit (if said = None then 0 else 1)
  | child ->
      Unix.close report;
      let text = In_channel.input_all (Unix.in_channel_of_descr ready) in
      Unix.close ready;
      (match retry (fun () -> Unix.waitpid [] child) with
       | _, WEXITED 0 -> ()
       | _ when text = "" -> failwith "the process set apart was killed"
       | _ ->
           match (Marshal.from_string text 0 : (string * string * string, string) result) with
           | Ok (expected, seen, evidence) -> fail ~expected ~seen ~evidence
           | Error text -> failwith text)

let unshare_mounts () =
  let user = Unix.geteuid () and group = Unix.getegid () in
  unshare ();
  let map name text =
    let file = Unix.openfile ("/proc/self" / name) [O_WRONLY; O_CLOEXEC] 0 in
    Fun.protect ~finally:(fun () -> Unix.close file) (fun () ->
      ignore (Unix.write_substring file text 0 (String.length text)))
  in
  map "setgroups" "deny";
  map "gid_map" (Printf.sprintf "%d %d 1" group group);
  map "uid_map" (Printf.sprintf "%d %d 1" user user)

let terminate_group (identity : Host_process.identity) =
  let fd = pidfd_open identity.pid in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
    match Host_process.find identity with
    | Some { ended = false; group; _ } when group = identity.pid -> terminate_group_of fd
    | _ -> failwith "the command does not lead a group of its own: nothing was sent")

let boot_id () = String.trim (read "/proc/sys/kernel/random/boot_id")

let record_of (subject : Host_process.identity) =
  let own = Host_namespaces.own () in
  let number name =
    let opening = String.index name '[' in
    String.sub name (opening + 1) (String.length name - opening - 2)
  in
  Printf.sprintf
    "test-supervision 1\nboot %s\nholder %d\nsupervisor %d %d\npid-namespace %s\n\
     user-namespace %s\nipc-namespace %s\n"
    (boot_id ()) (Unix.getpid ()) subject.pid subject.start (number own.pid) (number own.user)
    (number own.ipc)

let with_subject ~live f =
  let parent = Unix.getpid () in
  let release, gate = Unix.pipe ~cloexec:true () in
  flush_all ();
  match Unix.fork () with
  | 0 ->
      (try
         die_with parent;
         Unix.close gate;
         if live then ignore (Unix.read release (Bytes.create 1) 0 1)
       with _ -> Unix._exit 1);
      Unix._exit 0
  | pid ->
      Unix.close release;
      let collected = ref false in
      let collect () =
        Unix.close gate;
        if not !collected then begin
          collected := true;
          snd (retry (fun () -> Unix.waitpid [] pid))
        end
        else Unix.WEXITED 0
      in
      let subject () =
        match Host_process.read pid with
        | Some found when found.ended <> live -> Some found.identity
        | _ -> None
      in
      (match
         match Host_clock.look ~every_ms:2 ~until:(in_ms patience) subject with
         | None -> failwith "the subject of the record did not reach its state"
         | Some { value = identity; _ } ->
             let result = f identity (record_of identity) in
             if live then begin
               match Unix.waitpid [WNOHANG; WUNTRACED] pid with
               | 0, _ -> ()
               | _, status ->
                   (match status with WSTOPPED _ -> () | _ -> collected := true);
                   failwith "the live process that the record names was stopped or ended"
             end;
             result
       with
       | exception exception_ ->
           (match Host_process.read pid with
            | Some found when not !collected ->
                ignore (Host_process.signal found.identity Sys.sigkill)
            | _ -> ());
           ignore (collect ());
           raise exception_
       | result ->
           if collect () <> WEXITED 0 then failwith "the subject of the record ended badly";
           result)

(* What is left. *)

let no_mounts work =
  match Host_mounts.under work (Host_mounts.all ()) with
  | [] -> ()
  | mount :: _ -> fail ~expected:"no mount under the work directory" ~seen:mount.line
                    ~evidence:work

let supervisor_ended ~evidence bytes =
  if bytes <> "" then
    match Format_supervision.read bytes with
    | Record record ->
        equal ~what:"the boot of the record" ~evidence (boot_id ()) record.boot;
        let identity : Host_process.identity =
          { pid = record.supervisor; start = int_of_string record.start } in
        (match Host_process.find identity with
         | Some found when not found.ended ->
             fail ~expected:"the end of the supervisor of the record"
               ~seen:(Host_process.describe found) ~evidence
         | _ -> ())
    | Other_version _ | No_record ->
        fail ~expected:"a complete supervision record" ~seen:(Printf.sprintf "%S" bytes)
          ~evidence

let nothing_left work =
  let record = work / "run" / "supervision" in
  (* A run that fails at C1 or C2 has no such file yet. *)
  supervisor_ended ~evidence:record (if absent record then "" else read record);
  no_mounts work

let reacquire ?(name = "acquire") tools ~dir work =
  let status = untraced tools ~dir ~name ["acquire"; work] in
  let out = out_of ~dir ~name in
  equal ~what:"the status of the next acquire" ~evidence:out "0" (string_of_int status);
  has ~out "acquired" (Some work);
  holds ~what:"no run directory after the next acquire" ~evidence:work (absent (work / "run"))

(* Reading a trace. *)

let rule ?(moment = Reader.At_entry) place call occurrence action : Reader.rule =
  { place; call; occurrence; action; moment }

(* The text that a call writes on the driver's standard output. *)
let printed (call : Reader.call) =
  match call.name, call.arguments with
  | "write", Descriptor (1, _) :: Buffer (text, _) :: _ -> Some text
  | _ -> None

let prints name call =
  match printed call with
  | None -> false
  | Some text -> List.mem ("phase\t" ^ name) (String.split_on_char '\n' text)

let mark ~trace name calls =
  match List.find_opt (prints name) calls with
  | Some (call : Reader.call) -> call.index
  | None -> fail ~expected:("the driver's mark of " ^ name) ~seen:"none" ~evidence:trace

let marks ~trace calls name =
  let first = mark ~trace name calls in
  let after = List.filter (fun (call : Reader.call) -> call.index > first) calls in
  (first, mark ~trace "returned" after)

let mark_rank ~trace calls name =
  let at = mark ~trace name calls in
  List.length
    (List.filter (fun (call : Reader.call) -> call.name = "write" && call.index <= at) calls)

let paths calls =
  let found = Hashtbl.create 256 in
  let descriptors = Hashtbl.create 16 in
  let base descriptor target =
    match Hashtbl.find_opt descriptors descriptor with
    | Some path -> Some path
    | None ->
        (match target with
         | Some path when String.starts_with ~prefix:"/" path -> Some path
         | _ -> None)
  in
  List.iter (fun (call : Reader.call) ->
    let path =
      match call.name, call.arguments with
      | ("openat" | "openat2" | "mkdirat" | "newfstatat" | "unlinkat" | "fchmodat"),
        Descriptor (descriptor, target) :: Text name :: _ ->
          if String.starts_with ~prefix:"/" name then Some name
          else Option.map (fun directory -> directory / name) (base descriptor target)
      | ("readlink" | "chdir" | "execve"), Text path :: _ -> Some path
      | ("read" | "pread64" | "write" | "fstat" | "fchmod" | "getdents64" | "lseek" | "flock"
        | "close"),
        Descriptor (descriptor, target) :: _ -> base descriptor target
      | _ -> None
    in
    Option.iter (Hashtbl.replace found call.index) path;
    match call.name, call.arguments, call.returned with
    | ("openat" | "openat2"), _, Some (Opened (descriptor, _)) ->
        (match path with
         | Some path -> Hashtbl.replace descriptors descriptor path
         | None -> Hashtbl.remove descriptors descriptor)
    | "close", Descriptor (descriptor, _) :: _, _ -> Hashtbl.remove descriptors descriptor
    | _ -> ()) calls;
  fun (call : Reader.call) -> Hashtbl.find_opt found call.index

let diagnostic ~who calls (call : Reader.call) =
  (* A close that is a failure is of the end of a pipe, and the path of no other is given. *)
  match if call.name = "close" then None else paths calls call with
  | Some path -> Printf.sprintf "%s: %s %s: Input/output error" who call.name path
  | None -> Printf.sprintf "%s: %s: Input/output error" who call.name

let injected ~trace events (rule : Reader.rule) =
  let applied =
    List.filter_map (function
      | Reader.Applied { index; rule = seen; _ } when seen = rule -> Some index
      | _ -> None) events
  in
  match applied with
  | [index] ->
      List.find (fun (call : Reader.call) -> call.index = index)
        (Reader.calls events rule.place)
  | _ ->
      fail ~expected:("one application of " ^ Reader.rule_text rule)
        ~seen:(string_of_int (List.length applied)) ~evidence:trace
