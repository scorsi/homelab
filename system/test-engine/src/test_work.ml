let ( / ) = Filename.concat

type t = {
  path : string;
  directory : Unix.file_descr;
  mutable released : bool;
  mutable present : run option;
}

and run = { work : t; opened : Unix.file_descr; mutable removed : bool }

type supervision = {
  boot : string;
  holder : int;
  supervisor : int;
  supervisor_start : string;
  pid_namespace : string;
  user_namespace : string;
  ipc_namespace : string;
}

type supervision_file = Record of supervision | No_record | Other_version of string

(* Failures *)

exception Failed of string

let located path call = "command: " ^ call ^ " " ^ path

(* [attempt shown call] makes a call again as long as a signal interrupts it. [shown] writes who
   made the call, its name and its path. *)
let rec attempt shown call =
  try call () with
  | Unix.Unix_error (Unix.EINTR, _, _) -> attempt shown call
  | Unix.Unix_error (code, name, _) ->
      raise (Failed (shown name ^ ": " ^ Unix.error_message code))

let guard use = match use () with value -> Ok value | exception Failed text -> Error text

(* Nothing is lost when the descriptor of a file that was read is not closed cleanly. *)
let close_quietly descriptor = try Unix.close descriptor with Unix.Unix_error _ -> ()

let using descriptor use =
  Fun.protect ~finally:(fun () -> close_quietly descriptor) (fun () -> use descriptor)

(* The supervision record *)

let max_record = 512
let max_pid = 4_194_304
let version = "1"

let is_decimal text =
  text <> "" && String.for_all (fun c -> c >= '0' && c <= '9') text
  && (text = "0" || text.[0] <> '0')

let is_number text = is_decimal text && String.length text <= 20
let is_pid number = number >= 1 && number <= max_pid

let is_boot text =
  String.length text = 36
  && String.for_all (function '0' .. '9' | 'a' .. 'f' | '-' -> true | _ -> false) text

let print_supervision r =
  let valid =
    is_boot r.boot && is_pid r.holder && is_pid r.supervisor
    && List.for_all is_number
         [r.supervisor_start; r.pid_namespace; r.user_namespace; r.ipc_namespace] in
  if not valid then invalid_arg "Test_work.print_supervision";
  Printf.sprintf
    "test-supervision %s\nboot %s\nholder %d\nsupervisor %d %s\n\
     pid-namespace %s\nuser-namespace %s\nipc-namespace %s\n"
    version r.boot r.holder r.supervisor r.supervisor_start
    r.pid_namespace r.user_namespace r.ipc_namespace

let read_supervision bytes =
  let pid text = if is_decimal text && String.length text <= 7 then int_of_string text else 0 in
  match List.map (String.split_on_char ' ') (String.split_on_char '\n' bytes) with
  | ["test-supervision"; other] :: _ :: _ when is_decimal other && other <> version ->
      Other_version other
  | [["test-supervision"; _]; ["boot"; boot]; ["holder"; holder];
     ["supervisor"; supervisor; supervisor_start]; ["pid-namespace"; pid_namespace];
     ["user-namespace"; user_namespace]; ["ipc-namespace"; ipc_namespace]; [""]] ->
      let record =
        {boot; holder = pid holder; supervisor = pid supervisor; supervisor_start;
         pid_namespace; user_namespace; ipc_namespace} in
      (match print_supervision record with
       | printed when printed = bytes -> Record record
       | _ | exception Invalid_argument _ -> No_record)
  | _ -> No_record

(* Waiting for the supervisor *)

(* A file of /proc is read whole by one read; none when it, or its process, is not there. *)
let proc_file path =
  let shown = located path in
  let unless_gone call = attempt shown (fun () ->
      try Some (call ()) with Unix.Unix_error ((Unix.ENOENT | Unix.ESRCH), _, _) -> None) in
  match unless_gone (fun () -> Unix.openfile path [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) with
  | None -> None
  | Some descriptor ->
      using descriptor (fun descriptor ->
          let buffer = Bytes.create 4096 in
          unless_gone (fun () -> Unix.read descriptor buffer 0 (Bytes.length buffer))
          |> Option.map (Bytes.sub_string buffer 0))

(* Field 22: the second, a name in parentheses, may hold spaces and parentheses. *)
let start_time stat =
  Option.bind (String.rindex_opt stat ')') (fun at ->
      let rest = String.sub stat (at + 1) (String.length stat - at - 1) in
      List.nth_opt (String.split_on_char ' ' rest) 20)

let kill_and_wait record =
  let bare call = "command: " ^ call in
  match attempt bare (fun () ->
      try Some (Test_linux.pidfd_open record.supervisor)
      with Unix.Unix_error (Unix.ESRCH, _, _) -> None) with
  | None -> ()
  | Some supervisor ->
      using supervisor (fun supervisor ->
          let stat = proc_file (Printf.sprintf "/proc/%d/stat" record.supervisor) in
          if Option.bind stat start_time = Some record.supervisor_start then begin
            (* It may have been collected since: the descriptor is then readable. *)
            attempt bare (fun () ->
                try Test_linux.pidfd_kill supervisor
                with Unix.Unix_error (Unix.ESRCH, _, _) -> ());
            ignore (attempt bare (fun () -> Unix.select [supervisor] [] [] (-1.)))
          end)

let wait_for directory ~run_path =
  let path = run_path / "supervision" in
  let shown = located path in
  let bytes =
    match attempt shown (fun () ->
        try Some (Test_linux.open_regular_at directory "supervision")
        with Unix.Unix_error (Unix.ENOENT, _, _) -> None) with
    | None -> ""
    | Some file ->
        using file (fun file ->
            attempt shown (fun () ->
                Test_linux.read_at file ~offset:0 ~length:(max_record + 1))) in
  match read_supervision bytes with
  | No_record -> ()
  | Other_version other ->
      raise (Failed (Printf.sprintf "%s: unknown supervision version %s" path other))
  | Record record ->
      if proc_file "/proc/sys/kernel/random/boot_id" = Some (record.boot ^ "\n") then
        kill_and_wait record

let wait_for_supervisor directory ~run_path = guard (fun () -> wait_for directory ~run_path)

(* Removal *)

let kind mode = mode land 0o170000
let directory_kind = 0o040000

(* Opens a directory that its own user may not be able to read, and gives it the mode 0700. It is
   opened first: what is mounted on it is then refused before its mode is changed, because the
   system looks at the mount before the permission. [path ()] is its path. *)
let open_private parent name path =
  let shown call = located (path ()) call in
  let make_private () = attempt shown (fun () -> Test_linux.chmod_at parent name 0o700) in
  let open_it () = Test_linux.open_directory_at parent name in
  match attempt shown (fun () ->
      try Some (open_it ()) with Unix.Unix_error (Unix.EACCES, _, _) -> None) with
  | None -> make_private (); attempt shown open_it
  | Some directory ->
      (try make_private () with failure -> close_quietly directory; raise failure);
      directory

(* One directory from the top of the removal to the one being emptied. *)
type level = { name : string; mutable opened : Unix.file_descr option; mutable left : string list }

(* The deepest directories that stay open. One above them is opened again, from the top, once
   what is below it is removed. *)
let open_levels = 64

(* The most bytes of a path given to one call. *)
let max_path = 4095

let empty top top_path =
  let levels = Dynarray.create () in
  let path_of count name =
    let names = List.init count (fun at -> (Dynarray.get levels at).name) in
    String.concat "/" ((top_path :: List.tl names) @ name) in
  let close level = Option.iter close_quietly level.opened; level.opened <- None in
  let push name directory =
    let level = {name; opened = Some directory; left = []} in
    Dynarray.add_last levels level;
    level.left <-
      attempt (fun call -> located (path_of (Dynarray.length levels) []) call)
        (fun () -> Test_linux.names directory);
    let far = Dynarray.length levels - 1 - open_levels in
    if far > 0 then close (Dynarray.get levels far) in
  let open_below parent path at =
    attempt (fun call -> located (path_of (at + 1) []) call)
      (fun () -> Test_linux.open_directory_at parent path) in
  (* The directory of level [at], from that of level [from]; [parent] is closed when it is one
     opened on the way. *)
  let rec reach parent ~passing from at =
    let rec gather path next =
      if next > at then path, next
      else
        let longer = path / (Dynarray.get levels next).name in
        if String.length longer > max_path then path, next else gather longer (next + 1) in
    let path, next = gather (Dynarray.get levels (from + 1)).name (from + 2) in
    let reached = Fun.protect ~finally:(fun () -> if passing then close_quietly parent)
        (fun () -> open_below parent path (next - 1)) in
    if next > at then reached else reach reached ~passing:true (next - 1) at in
  (* When a level is closed, so is each one above it but the top. *)
  let directory at =
    let level = Dynarray.get levels at in
    if Option.is_none level.opened then begin
      let first = max 1 (at - open_levels + 1) in
      let opened = ref (reach top ~passing:false 0 first) in
      (Dynarray.get levels first).opened <- Some !opened;
      for next = first + 1 to at do
        let level = Dynarray.get levels next in
        opened := open_below !opened level.name next;
        level.opened <- Some !opened
      done
    end;
    Option.get level.opened in
  let remove parent name count ~directory =
    attempt (fun call -> located (path_of count [name]) call)
      (fun () -> Test_linux.unlink_at parent name ~directory) in
  let rec go () =
    let count = Dynarray.length levels in
    let level = Dynarray.get_last levels in
    match level.left with
    | name :: left ->
        let parent = directory (count - 1) in
        let mode =
          attempt (fun call -> located (path_of count [name]) call)
            (fun () -> Test_linux.mode_at parent name) in
        level.left <- left;
        if kind mode = directory_kind then
          push name (open_private parent name (fun () -> path_of count [name]))
        else remove parent name count ~directory:false;
        go ()
    | [] when count = 1 -> ()
    | [] ->
        close level;
        Dynarray.remove_last levels;
        remove (directory (count - 2)) level.name (count - 1) ~directory:true;
        go () in
  Fun.protect ~finally:(fun () -> Dynarray.iter close levels) (fun () -> push "" top; go ())

let run_name = "run"

let remove_from work =
  let path = work.path / run_name in
  let shown = located path in
  match attempt shown (fun () ->
      try Some (Test_linux.mode_at work.directory run_name)
      with Unix.Unix_error (Unix.ENOENT, _, _) -> None) with
  | None -> ()
  | Some mode when kind mode <> directory_kind -> raise (Failed (path ^ " is not a directory"))
  | Some _ ->
      let top = open_private work.directory run_name (fun () -> path) in
      (try wait_for top ~run_path:path with failure -> close_quietly top; raise failure);
      empty top path;
      attempt shown (fun () -> Test_linux.unlink_at work.directory run_name ~directory:true)

(* The work directory *)

let changed path = Failed (path ^ " changed while its lock was waited for")

let is_at_its_path directory path =
  let opened = attempt (fun call -> "command: " ^ call) (fun () -> Test_linux.identity directory) in
  let there call = attempt (located path) (fun () ->
      try Some (call path) with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> None) in
  there Unix.realpath = Some path
  && match there Unix.lstat with
  | Some found -> (found.st_dev, found.st_ino) = opened
  | None -> false

let acquire given =
  guard (fun () ->
      if Filename.is_relative given || String.contains given '\000' then
        raise (Failed (given ^ ": not an absolute path"));
      let path = attempt (located given) (fun () -> Unix.realpath given) in
      let shown = located path in
      let directory = attempt shown (fun () -> Test_linux.open_directory path) in
      let work = {path; directory; released = false; present = None} in
      try
        attempt shown (fun () -> Test_linux.lock_exclusive directory);
        if not (is_at_its_path directory path) then raise (changed path);
        remove_from work;
        work
      with failure -> close_quietly directory; raise failure)

let path work = work.path

let check_held name work =
  if work.released then invalid_arg ("Test_work." ^ name ^ ": released work directory")

let release work =
  check_held "release" work;
  if Option.is_some work.present then invalid_arg "Test_work.release: a run directory is left";
  work.released <- true;
  close_quietly work.directory

let prepare work =
  check_held "prepare" work;
  if Option.is_some work.present then invalid_arg "Test_work.prepare: a run directory is left";
  let run_path = work.path / run_name in
  let make parent name path =
    attempt (located path) (fun () -> Test_linux.make_directory_at parent name 0o700) in
  guard (fun () ->
      make work.directory run_name run_path;
      try
        let opened =
          attempt (located run_path) (fun () ->
              Test_linux.open_directory_at work.directory run_name) in
        (try List.iter (fun name -> make opened name (run_path / name)) ["in"; "work"; "out"]
         with failure -> close_quietly opened; raise failure);
        let run = {work; opened; removed = false} in
        work.present <- Some run;
        run
      with Failed first ->
        match remove_from work with
        | () -> raise (Failed first)
        | exception Failed second -> raise (Failed (first ^ "; " ^ second)))

let check_present name run =
  if run.removed then invalid_arg ("Test_work." ^ name ^ ": removed run directory")

let work run = check_present "work" run; run.work
let run_path run = check_present "run_path" run; run.work.path / run_name
let inputs run = check_present "inputs" run; run.work.path / run_name / "in"
let descriptor run = check_present "descriptor" run; run.opened

let remove work =
  check_held "remove" work;
  match work.present with
  | None -> Ok ()
  | Some run ->
      guard (fun () ->
          remove_from work;
          close_quietly run.opened;
          run.removed <- true;
          work.present <- None)
