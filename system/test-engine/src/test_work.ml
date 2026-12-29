let ( / ) = Filename.concat

type t = {
  path : string;
  directory : Unix.file_descr;
  mutable released : bool;
  mutable present : present;
}

(* What a work directory has at [WORK/run]. [Partial] is what a [prepare] that failed left. *)
and present = Nothing | Partial | Whole of run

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

(* [attempt name call] makes a system call, again as long as a signal interrupts it. [name] is
   that of the system call, which [Unix] names otherwise. [path] gives the path of what the call
   works on, and is asked only for a diagnostic: it may be very long. *)
let rec attempt ?path name call =
  try call () with
  | Unix.Unix_error (Unix.EINTR, _, _) -> attempt ?path name call
  | Unix.Unix_error (code, _, _) ->
      let words = match path with None -> [name] | Some path -> [name; path ()] in
      raise
        (Failed
           (Printf.sprintf "command: %s: %s" (String.concat " " words) (Unix.error_message code)))

let attempt_on path name call = attempt ~path:(fun () -> path) name call

let guard use = match use () with value -> Ok value | exception Failed text -> Error text

(* Nothing rests on the end of what was only read. *)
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

(* A file of /proc, which one read gives whole. *)
let read_proc path =
  let on name call = attempt_on path name call in
  let file =
    on "openat" (fun () -> Unix.openfile path [Unix.O_RDONLY; Unix.O_CLOEXEC] 0) in
  using file (fun file ->
      let buffer = Bytes.create 4096 in
      let count = on "read" (fun () -> Unix.read file buffer 0 (Bytes.length buffer)) in
      Bytes.sub_string buffer 0 count)

let unexpected path = raise (Failed (Printf.sprintf "command: read %s: unexpected text" path))

let boot_identifier () =
  let path = "/proc/sys/kernel/random/boot_id" in
  match String.split_on_char '\n' (read_proc path) with
  | [boot; ""] when is_boot boot -> boot
  | _ -> unexpected path

(* Field 22: the second, a name in parentheses, may hold spaces and parentheses. *)
let start_time path stat =
  match Option.bind (String.rindex_opt stat ')') (fun at ->
      let rest = String.sub stat (at + 1) (String.length stat - at - 1) in
      List.nth_opt (String.split_on_char ' ' rest) 20) with
  | Some start when is_number start -> start
  | Some _ | None -> unexpected path

(* The process that had the number of the supervisor may have ended since it was opened: its file
   is no longer there, or the system finds no process behind it. *)
let is_supervisor record =
  let path = Printf.sprintf "/proc/%d/stat" record.supervisor in
  match attempt_on path "openat" (fun () ->
      try Some (Unix.openfile path [Unix.O_RDONLY; Unix.O_CLOEXEC] 0)
      with Unix.Unix_error ((Unix.ENOENT | Unix.ESRCH), _, _) -> None) with
  | None -> false
  | Some file ->
      using file (fun file ->
          let buffer = Bytes.create 4096 in
          match attempt_on path "read" (fun () ->
              try Some (Unix.read file buffer 0 (Bytes.length buffer))
              with Unix.Unix_error (Unix.ESRCH, _, _) -> None) with
          | None -> false
          | Some count ->
              start_time path (Bytes.sub_string buffer 0 count) = record.supervisor_start)

(* The longest wait, in seconds, given to one call, which takes no more than 31 bits of them. *)
let longest_wait = 1e9

(* Whether a process ended before the time given. *)
let rec ended_before process until =
  let left = Float.max 0. (until -. Test_linux.monotonic_time ()) in
  match Unix.select [process] [] [] (Float.min longest_wait (left +. 1e-6)) with
  | [], _, _ when left > longest_wait -> ended_before process until
  | ready, _, _ -> ready <> []
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> ended_before process until

let wait_for_end process ~at_most_ms =
  let wait () = match at_most_ms with
    | None -> ignore (Unix.select [process] [] [] (-1.))
    | Some ms ->
        let until = Test_linux.monotonic_time () +. float_of_int ms /. 1000. in
        ignore (ended_before process until) in
  attempt "pselect6" wait

let wait_for record ~at_most_ms =
  if boot_identifier () = record.boot then
    match attempt "pidfd_open" (fun () ->
        try Some (Test_linux.pidfd_open record.supervisor)
        with Unix.Unix_error (Unix.ESRCH, _, _) -> None) with
    | None -> ()
    | Some supervisor ->
        using supervisor (fun supervisor ->
            if is_supervisor record then wait_for_end supervisor ~at_most_ms)

let wait_for_supervisor record ~at_most_ms = guard (fun () -> wait_for record ~at_most_ms)

(* The bytes of a stale record; none for anything that is not a regular file, or that its
   permissions close. The errors are those of a name that is absent, a symbolic link, a mount, a
   socket and a closed file. *)
let stale_record directory path =
  match attempt_on path "openat2" (fun () ->
      try Some (Test_linux.open_beneath directory "supervision" ~read:true) with
      | Unix.Unix_error
          ( ( Unix.ENOENT | Unix.ENOTDIR | Unix.ELOOP | Unix.EXDEV | Unix.ENXIO
            | Unix.EACCES ), _, _ ) -> None) with
  | None -> ""
  | Some file ->
      using file (fun file ->
          let found = attempt_on path "fstat" (fun () -> Unix.fstat file) in
          let buffer = Bytes.create (max_record + 1) in
          let rec fill filled =
            let left = Bytes.length buffer - filled in
            let count =
              if left = 0 then 0
              else attempt_on path "read" (fun () -> Unix.read file buffer filled left) in
            if count = 0 then Bytes.sub_string buffer 0 filled else fill (filled + count) in
          if found.st_kind = Unix.S_REG then fill 0 else "")

(* A test program can have written the record, to name any process: the wait is bounded. The
   supervisor of a true record is ending and needs far less. *)
let stale_wait_ms = 10_000

let wait_for_stale directory ~run_path =
  match read_supervision (stale_record directory (run_path / "supervision")) with
  | No_record | Other_version _ -> ()
  | Record record -> wait_for record ~at_most_ms:(Some stale_wait_ms)

(* Removal *)

let kind mode = mode land 0o170000
let directory_kind = 0o040000

(* Opens a directory and gives it the mode 0700, through its descriptor. One that its own user may
   not open is first given that mode by its name, once it was opened without a permission: that
   refuses a link and a mount, and what was opened is what is changed. [path ()] is its path. *)
let open_private parent name path =
  let on name call = attempt ~path name call in
  let open_it () = Test_linux.open_directory_at parent name in
  let directory =
    match on "openat2" (fun () ->
        try Some (open_it ()) with Unix.Unix_error (Unix.EACCES, _, _) -> None) with
    | Some directory -> directory
    | None ->
        using (on "openat2" (fun () -> Test_linux.open_directory_path_at parent name))
          (fun found -> on "fchmodat" (fun () -> Test_linux.chmod_opened found 0o700));
        on "openat2" open_it in
  try on "fchmod" (fun () -> Unix.fchmod directory 0o700); directory
  with failure -> close_quietly directory; raise failure

(* One directory from the top of the removal to the one being emptied. *)
type level = { name : string; mutable opened : Unix.file_descr option; mutable left : string list }

(* The deepest directories that stay open. One above them is opened again, from the top, once
   what is below it is removed. *)
let open_levels = 32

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
      attempt ~path:(fun () -> path_of (Dynarray.length levels) []) "getdents64"
        (fun () -> Test_linux.names directory);
    let far = Dynarray.length levels - 1 - open_levels in
    if far > 0 then close (Dynarray.get levels far) in
  let open_below parent path at =
    attempt ~path:(fun () -> path_of (at + 1) []) "openat2"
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
    attempt ~path:(fun () -> path_of count [name]) "unlinkat"
      (fun () -> Test_linux.unlink_at parent name ~directory) in
  let rec go () =
    let count = Dynarray.length levels in
    let level = Dynarray.get_last levels in
    match level.left with
    | name :: left ->
        let parent = directory (count - 1) in
        let mode =
          attempt ~path:(fun () -> path_of count [name]) "newfstatat"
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

(* [again ()] is called once the wait for a supervisor is over, before anything is removed. *)
let remove_from ?(again = ignore) work =
  let path = work.path / run_name in
  match attempt_on path "newfstatat" (fun () ->
      try Some (Test_linux.mode_at work.directory run_name)
      with Unix.Unix_error (Unix.ENOENT, _, _) -> None) with
  | None -> ()
  | Some mode when kind mode <> directory_kind -> raise (Failed (path ^ " is not a directory"))
  | Some _ ->
      let top = open_private work.directory run_name (fun () -> path) in
      (try wait_for_stale top ~run_path:path; again () with failure -> close_quietly top; raise failure);
      empty top path;
      attempt_on path "unlinkat" (fun () ->
          Test_linux.unlink_at work.directory run_name ~directory:true)

(* The work directory *)

let changed path = Failed (path ^ " changed while its lock was waited for")

(* Whether [given] still leads to [path], and [path] to the open directory. *)
let is_unchanged given path directory =
  let unless_gone path name call = attempt_on path name (fun () ->
      try Some (call path) with Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> None) in
  let opened = attempt_on path "fstat" (fun () -> Test_linux.identity directory) in
  unless_gone given "realpath" Unix.realpath = Some path
  && match unless_gone path "newfstatat" Unix.lstat with
  | Some found -> (found.st_dev, found.st_ino) = opened
  | None -> false

(* What the check of the caller refused: its code and its text. *)
exception Refused of string * string

let acquire ~check given =
  let take () =
    if Filename.is_relative given || String.contains given '\000' then
      raise (Failed (given ^ ": not an absolute path"));
    let path = attempt_on given "realpath" (fun () -> Unix.realpath given) in
    let directory = attempt_on path "openat" (fun () -> Test_linux.open_directory path) in
    let work = {path; directory; released = false; present = Nothing} in
    try
      attempt_on path "flock" (fun () -> Test_linux.lock_exclusive directory);
      let look () =
        if not (is_unchanged given path directory) then raise (changed path);
        Result.iter_error (fun (code, text) -> raise (Refused (code, text)))
          (check directory path) in
      look ();
      remove_from ~again:look work;
      work
    with failure -> close_quietly directory; raise failure in
  match take () with
  | work -> Ok work
  | exception Failed text -> Error ("work", text)
  | exception Refused (code, text) -> Error (code, text)

let path work = work.path
let directory work = work.directory

let still_there work =
  let opened = Test_linux.identity work.directory in
  match Unix.lstat work.path with
  | found when (found.st_dev, found.st_ino) = opened -> Ok ()
  | _ | exception Unix.Unix_error _ -> Error (work.path ^ " changed while its lock was held")

let check_held name work =
  if work.released then invalid_arg ("Test_work." ^ name ^ ": released work directory")

let has_run work = match work.present with Nothing -> false | Partial | Whole _ -> true

let release work =
  check_held "release" work;
  if has_run work then invalid_arg "Test_work.release: a run directory is left";
  work.released <- true;
  close_quietly work.directory

let prepare work =
  check_held "prepare" work;
  if has_run work then invalid_arg "Test_work.prepare: a run directory is left";
  let run_path = work.path / run_name in
  let make parent name path =
    attempt_on path "mkdirat" (fun () -> Test_linux.make_directory_at parent name 0o700) in
  guard (fun () ->
      make work.directory run_name run_path;
      work.present <- Partial;
      try
        let opened =
          attempt_on run_path "openat2" (fun () ->
              Test_linux.open_directory_at work.directory run_name) in
        (try List.iter (fun name -> make opened name (run_path / name)) ["in"; "work"; "out"]
         with failure -> close_quietly opened; raise failure);
        let run = {work; opened; removed = false} in
        work.present <- Whole run;
        run
      with Failed first ->
        match remove_from work with
        | () -> work.present <- Nothing; raise (Failed first)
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
  | Nothing -> Ok ()
  | Partial -> guard (fun () -> remove_from work; work.present <- Nothing)
  | Whole run ->
      guard (fun () ->
          remove_from work;
          close_quietly run.opened;
          run.removed <- true;
          work.present <- Nothing)
