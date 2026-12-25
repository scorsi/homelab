(* One supervised operation of the backend, driven by the test executable under the tracer, and
   what is seen of it from outside: its trace, its result, and what it left. *)

let ( / ) = Filename.concat

type arguments = {
  tracer : string;
  test : string;  (* the test executable of the backend *)
  probe : string;
  toolchains : string;
  workspace : string;
  store : string;
}

(* The places of the processes of the table that the suite names by itself. *)
let command = "0"
let holder = "0.1"
let supervisor = "0.1.1"
let runner = "0.1.1.1"
let helper = "0.1.1.1.1"
let first = "0.1.1.1.1.1"

let rule place call occurrence ?(moment = Reader.At_entry) action : Reader.rule =
  { place; call; occurrence; action; moment }

let read path = In_channel.with_open_bin path In_channel.input_all
let write path bytes = Out_channel.with_open_bin path (fun channel -> output_string channel bytes)
let lines text = String.split_on_char '\n' text

let fail = Suite.fail
let shown list = if list = [] then "nothing" else String.concat " | " list

let create_in directory name =
  Unix.openfile (directory / name) [O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC] 0o600

(* What the case directory holds: "work", which the driver is given, with its "run"; "fixtures",
   which nothing may change; and the evidence. *)
type t = {
  directory : string;
  run : string;
  backend : string;
  environment : string;
  operation : string;
  events : Reader.event list;
  calls : Reader.place -> Reader.call list;
  elapsed_ms : int;
}

let trace_of directory = directory / "trace"
let run_of directory = directory / "work/run"

(* ---- before and after ---- *)

let rec state path name =
  let stat = Unix.lstat path in
  let line bytes =
    Printf.sprintf "%s %o %d %.9f %.9f %s" name stat.st_perm stat.st_size stat.st_mtime
      stat.st_ctime
      (Digest.to_hex (Digest.string bytes))
  in
  match stat.st_kind with
  | S_DIR ->
      line "directory"
      :: List.concat_map (fun entry -> state (path / entry) (name / entry))
           (List.sort compare (Suite.entries path))
  | S_REG -> [line (read path)]
  | _ -> [line "neither a file nor a directory"]

type before = { fixtures : string list; mounts : Host_mounts.t list }

let prepare directory =
  let fixtures = directory / "fixtures" in
  List.iter (fun path -> Unix.mkdir path 0o755)
    [directory / "work"; fixtures; fixtures / "hidden-directory"; fixtures / "outside"];
  write (fixtures / "hidden-directory/marker") "hidden directory\n";
  write (fixtures / "hidden-file") "hidden file\n";
  write (fixtures / "outside/sentinel") "outside the run\n";
  { fixtures = state fixtures "fixtures"; mounts = Host_mounts.all () }

let record directory =
  match Format_supervision.read (read (run_of directory / "supervision")) with
  | Record record -> record
  | Other_version _ | No_record ->
      fail ~expected:"a whole supervision record" ~seen:"none"
        ~evidence:(run_of directory / "supervision")

(* No process of the run lives: the reaper, which every process of it descends from, said so
   already. Its supervisor was collected too, and nothing outside the run was touched. *)
let check_clean directory before =
  let run = run_of directory in
  let left = run / "work/child-left-after-run" in
  if Sys.file_exists left then
    fail ~expected:"a runner without a child after `run`" ~seen:(String.trim (read left))
      ~evidence:left;
  let record = record directory in
  (match Host_process.find { pid = record.supervisor; start = int_of_string record.start } with
   | None -> ()
   | Some found ->
       fail ~expected:"the recorded supervisor collected" ~seen:(Host_process.describe found)
         ~evidence:(run / "supervision"));
  let mounts = Host_mounts.difference ~before:before.mounts ~after:(Host_mounts.all ()) in
  let named sign list = List.map (fun (mount : Host_mounts.t) -> sign ^ mount.line) list in
  (match named "+" mounts.added @ named "-" mounts.removed with
   | [] -> ()
   | list -> fail ~expected:"the mounts of the host as before" ~seen:(shown list)
       ~evidence:directory);
  (match List.sort compare (Suite.entries (directory / "work")) with
   | ["run"] -> ()
   | names -> fail ~expected:"the run alone in the work directory" ~seen:(shown names)
                ~evidence:(directory / "work"));
  let after = state (directory / "fixtures") "fixtures" in
  if after <> before.fixtures then
    fail ~expected:("the fixtures as before: " ^ shown before.fixtures) ~seen:(shown after)
      ~evidence:(directory / "fixtures")

(* ---- the trace ---- *)

let descriptor = function
  | Reader.Descriptor (_, Some path) -> path
  | _ -> ""

let text = function
  | Reader.Text text -> text
  | _ -> ""

let argument (call : Reader.call) n =
  match List.nth_opt call.arguments n with
  | Some argument -> argument
  | None -> Reader.Undecoded

let below path base = path = base || String.starts_with ~prefix:(base ^ "/") path

let normal path =
  let add parts = function
    | "" | "." -> parts
    | ".." -> (match parts with [] -> [] | _ :: rest -> rest)
    | part -> part :: parts
  in
  "/" ^ String.concat "/" (List.rev (List.fold_left add [] (String.split_on_char '/' path)))

let identity_files = ["setgroups"; "uid_map"; "gid_map"]

(* Whether the path is a file by which a process maps the users of its namespace, under
   /proc/self or /proc/PID. *)
let identity_file path =
  match String.split_on_char '/' path with
  | [""; "proc"; process; name] ->
      List.mem name identity_files
      && (process = "self" || String.for_all (fun c -> c >= '0' && c <= '9') process)
  | _ -> false

(* The paths that a successful call wrote, made or removed. [cwd] is that of the process. *)
let written cwd (call : Reader.call) =
  let from base path = if Filename.is_relative path then base / path else path in
  let plain n = [from cwd (text (argument call n))] in
  let at d n = [from (descriptor (argument call d)) (text (argument call n))] in
  let opened () =
    match call.returned with
    | Some (Opened (_, Some path)) -> [path]
    | _ -> ["a descriptor without a path"]
  in
  let flags n =
    (* O_WRONLY, O_RDWR, O_CREAT and O_TRUNC *)
    match argument call n with
    | Number flags -> Int64.logand flags 0o1103L <> 0L
    | _ -> true
  in
  match call.name with
  | "open" -> if flags 1 then opened () else []
  | "openat" -> if flags 2 then opened () else []
  (* The flags of openat2 are in memory, which the trace does not have: all are looked at. *)
  | "creat" | "openat2" -> opened ()
  | "write" | "writev" | "pwrite64" | "pwritev" | "pwritev2" | "ftruncate"
  | "fchmod" | "fallocate" ->
      let path = descriptor (argument call 0) in
      if String.starts_with ~prefix:"/" path then [path] else []
  | "mkdir" | "mknod" | "unlink" | "rmdir" | "chmod" | "truncate" -> plain 0
  | "rename" | "link" -> plain 0 @ plain 1
  | "symlink" -> plain 1
  | "mkdirat" | "mknodat" | "unlinkat" | "fchmodat" | "fchmodat2" -> at 0 1
  | "renameat" | "renameat2" | "linkat" -> at 0 1 @ at 2 3
  | "symlinkat" -> at 1 2
  | _ -> []

(* Every file that any process of the operation wrote lies in the run. *)
let check_writes directory events =
  let run = run_of directory in
  let cwd = Hashtbl.create 8 and entered = Hashtbl.create 8 in
  (* The kernel names no descriptor of a path of more than 4,095 bytes: its path is then the one
     that it was opened by. *)
  let unnamed = Hashtbl.create 8 in
  let named place = function
    | Reader.Descriptor (fd, None) -> Reader.Descriptor (fd, Hashtbl.find_opt unnamed (place, fd))
    | argument -> argument
  in
  let opened place (call : Reader.call) =
    match call.name, call.returned with
    | ("openat" | "openat2"), Some (Opened (fd, None)) when descriptor (argument call 0) <> "" ->
        let path = descriptor (argument call 0) / text (argument call 1) in
        Hashtbl.replace unnamed (place, fd) path;
        { call with returned = Some (Opened (fd, Some path)) }
    | _, Some (Opened (fd, Some _)) -> Hashtbl.remove unnamed (place, fd); call
    | _ -> call
  in
  Hashtbl.replace cwd command directory;
  let allowed place path =
    let path = normal path in
    below path run || path = "/dev/null"
    || (identity_file path && (place = helper || place = holder))
    || (List.mem place [command; holder; supervisor]
        && (path = directory / "output" || path = directory / "error"))
  in
  List.iter (function
    | Reader.Process { place; _ } when place <> command ->
        let creator = String.sub place 0 (String.rindex place '.') in
        Hashtbl.replace cwd place (Hashtbl.find cwd creator)
    | Enter { place; index; name; arguments } | Again { place; index; name; arguments } ->
        Hashtbl.replace entered place { Reader.index; name; arguments; returned = None }
    | Return { returned = Failed _; _ } -> ()
    | Return { place; returned; _ } ->
        let entry : Reader.call = Hashtbl.find entered place in
        let call =
          opened place { entry with returned = Some returned; arguments =
            List.map (named place) entry.arguments } in
        let here = Hashtbl.find cwd place in
        if call.name = "chdir" then begin
          let path = text (argument call 0) in
          Hashtbl.replace cwd place (if Filename.is_relative path then here / path else path)
        end;
        List.iter (fun path ->
          if not (allowed place path) then
            fail ~expected:("every written path under " ^ run)
              ~seen:(Printf.sprintf "%s %s %s" place call.name path) ~evidence:(trace_of directory))
          (written here call)
    | _ -> ())
    events

let writes_text prefix = function
  | Reader.Enter { place; name = "write"; arguments = Descriptor (1, _) :: Buffer (bytes, _) :: _;
      _ } ->
      place = runner && String.starts_with ~prefix bytes
  | _ -> false

(* The calls of the runner between its two marks: the first and the last. *)
let span t =
  let mark word =
    match List.find_opt (writes_text (Printf.sprintf "%s %s\n" word t.operation)) t.events with
    | Some (Enter { index; _ }) -> index
    | _ -> fail ~expected:("the mark \"" ^ word ^ " " ^ t.operation ^ "\"") ~seen:"none"
             ~evidence:(trace_of t.directory)
  in
  mark "begin" + 1, mark "end" - 1

let runner_calls t =
  let first, last = span t in
  List.filter (fun (call : Reader.call) -> call.index >= first && call.index <= last)
    (t.calls runner)

let named name = List.filter (fun (call : Reader.call) -> call.name = name)

(* The rank, among all the calls of its name that the runner made, of the [nth] that it makes in
   the operation. *)
let rank t name nth =
  let first, _ = span t in
  let before =
    List.filter (fun (call : Reader.call) -> call.index < first) (named name (t.calls runner))
  in
  List.length before + nth

(* What ended, and what did not, when the operation returned. The runner makes several calls
   between its return and the line of its result: an end that the tracer was told of late is
   before that line, and only the end of the runner could have ended a process that was left. *)
let ended_at_result t =
  let rec go seen ended = function
    | [] -> fail ~expected:"the line of a result" ~seen:"none" ~evidence:(trace_of t.directory)
    | event :: _ when writes_text "result " event -> seen, ended
    | Reader.Process { place; _ } :: rest when below_runner place -> go (place :: seen) ended rest
    | End { place; _ } :: rest when below_runner place -> go seen (place :: ended) rest
    | _ :: rest -> go seen ended rest
  and below_runner place = String.starts_with ~prefix:(runner ^ ".") place in
  let seen, ended = go [] [] t.events in
  List.filter (fun place -> not (List.mem place ended)) (List.rev seen)

let check_no_process t =
  match ended_at_result t with
  | [] -> ()
  | left ->
      fail ~expected:"no process of the command when the operation returned" ~seen:(shown left)
        ~evidence:(trace_of t.directory)

let applied t (rule : Reader.rule) =
  List.find_map (function
    | Reader.Applied { place; index; rule = met } when met = rule ->
        List.find_opt (fun (call : Reader.call) -> call.index = index) (t.calls place)
    | _ -> None)
    t.events

let check_applied t rules =
  List.iter (fun rule ->
    if applied t rule = None then
      fail ~expected:("the rule " ^ Reader.rule_text rule ^ " applied") ~seen:"never met"
        ~evidence:(trace_of t.directory))
    rules

(* ---- the result ---- *)

let check_supervised t line =
  let file = t.directory / "output" in
  if not (List.mem line (lines (read file))) then
    fail ~expected:line ~seen:(shown (lines (String.trim (read file)))) ~evidence:file

let check_result t result =
  let phase name = Printf.sprintf "begin %s\nend %s\n" name name in
  let expected =
    phase "open" ^ (if t.operation =
      "open" then "" else phase t.operation) ^ "result " ^ result ^ "\n"
  in
  let file = t.run / "stdout" in
  let seen = read file in
  if seen <> expected then
    fail ~expected:(String.escaped expected) ~seen:(String.escaped seen) ~evidence:file;
  check_supervised t "supervised class: pass"

(* ---- one operation ---- *)

let limit_ms = 45_000

(* Drive one operation and wait for its end. [during] is applied while it runs. What is common to
   every operation is checked before the trace is given: the status, what was left, what was
   written. *)
let drive arguments ~directory ~operation ~variant ?(rules = []) ?control ?(during = ignore) () =
  let before = prepare directory in
  let options =
    ["--output"; trace_of directory; "--bytes"; "64"]
    @ List.concat_map (fun rule -> ["--rule"; Reader.rule_text rule]) rules
    @ (if control = None then [] else ["--control"])
    @ ["--"; arguments.test; "--drive"; directory / "work"; operation; variant;
      directory / "fixtures"]
  in
  let create = create_in directory in
  let stdin, commands =
    match control with
    | None -> Unix.openfile "/dev/null" [O_RDONLY; O_CLOEXEC] 0, None
    | Some text ->
        let reader, writer = Unix.pipe ~cloexec:true () in
        ignore (Unix.write_substring writer text 0 (String.length text));
        reader, Some writer
  in
  let stdout = create "output" in
  let stderr = create "error" in
  let started = Host_clock.now () in
  let ending =
    (* The writer of the commands stays open to the end: a tracer whose commands are over ends what
       it holds. *)
    Fun.protect ~finally:(fun () ->
      List.iter Unix.close (stdin :: stdout :: stderr :: Option.to_list commands))
      (fun () ->
        Host_reaper.run ~grace_ms:10_000
          { program = arguments.tracer; arguments = options; environment = []; directory; stdin;
            stdout;
            stderr; ignored = [] }
          (fun reaper ->
            during reaper;
            match Host_reaper.wait reaper ~until:(Host_clock.after started limit_ms) with
            | Some ending -> ending
            | None ->
                fail ~expected:(Printf.sprintf "an end within %d ms" limit_ms) ~seen:"none"
                  ~evidence:(trace_of directory)))
  in
  if ending.status <> WEXITED 0 then
    fail ~expected:"a driver that exits 0" ~seen:(String.trim (read (directory / "error")))
      ~evidence:(directory / "error");
  let events = Reader.read (trace_of directory) in
  let known = Hashtbl.create 8 in
  let calls place =
    match Hashtbl.find_opt known place with
    | Some calls -> calls
    | None ->
        let calls = Reader.calls events place in
        Hashtbl.replace known place calls;
        calls
  in
  let run = run_of directory in
  let t =
    { directory; run; backend = run / "work/backend"; environment =
      run / "work/backend/environments/1";
      operation; events; calls; elapsed_ms =
        Int.div ((ending.at :> int) - (started :> int)) 1_000_000 }
  in
  check_clean directory before;
  check_writes directory events;
  t

(* An operation that returned, with its result and no process left. *)
let returned arguments ~directory ~operation ~variant ?(rules = []) ?(others = []) ?control result =
  let t = drive arguments ~directory ~operation ~variant ~rules:(others @ rules) ?control () in
  check_applied t rules;
  check_result t result;
  check_no_process t;
  t

(* Remove the files of a run that passed, three copies of the test executable; the evidence stays.
   Each directory is entered: "deep" has paths that are longer than the kernel takes. *)
let discard t =
  let rec remove name =
    match (Unix.lstat name).st_kind with
    | S_DIR ->
        Unix.chdir name;
        List.iter remove (Suite.entries ".");
        Unix.chdir "..";
        Unix.rmdir name
    | _ -> Unix.unlink name
  in
  let here = Unix.getcwd () in
  Fun.protect ~finally:(fun () -> Unix.chdir here) (fun () ->
    Unix.chdir t.directory;
    remove "work")

(* The two streams of the command, whole. *)
let check_streams t expected =
  List.iter (fun (stream, bytes) ->
    let file = t.run / "out" / ("environment-sample." ^ stream) in
    let seen = read file in
    if seen <> bytes then
      let part text =
        Printf.sprintf "%d bytes, \"%s\"" (String.length text)
          (String.escaped (String.sub text 0 (min 64 (String.length text))))
      in
      fail ~expected:(part bytes) ~seen:(part seen) ~evidence:file)
    expected
