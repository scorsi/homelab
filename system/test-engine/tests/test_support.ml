let passed = ref 0
let failed = ref 0

let test name run =
  match run () with
  | () -> incr passed; Printf.printf "PASS %s\n%!" name
  | exception failure ->
    incr failed;
    Printf.eprintf "FAIL %s: %s\n%!" name (Printexc.to_string failure)

let finish () =
  Printf.printf "%d passed, %d failed\n%!" !passed !failed;
  if !failed <> 0 then exit 1

let check description holds = if not holds then failwith description
let text expected actual =
  if expected <> actual then failwith (Printf.sprintf "expected %S, got %S" expected actual)

let ok = function Ok result -> result | Error message -> failwith message
let refuses expected = function
  | Error message -> text expected message
  | Ok _ -> failwith ("accepted: expected " ^ expected)

let invalid_argument run =
  match run () with
  | exception Invalid_argument _ -> ()
  | _ -> failwith "expected Invalid_argument"

let read path = In_channel.with_open_bin path In_channel.input_all
let write path contents = Out_channel.with_open_bin path (fun out -> output_string out contents)
let ( / ) = Filename.concat

let absent path =
  match Unix.lstat path with
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> true
  | _ -> false

let directory_names path =
  let descriptor = Test_linux.open_directory path in
  Fun.protect ~finally:(fun () -> Unix.close descriptor) (fun () -> Test_linux.names descriptor)

(* A fixture cleanup works even if the operation under test refused the tree. Each lookup
   uses a short relative path, so this also handles fixtures beyond the absolute path limit. *)
let rec erase path =
  match Unix.lstat path with
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> ()
  | { Unix.st_kind = Unix.S_DIR; _ } ->
    Unix.chmod path 0o700;
    Unix.chdir path;
    Fun.protect ~finally:(fun () -> Unix.chdir "..") (fun () ->
      List.iter erase (directory_names "."));
    Unix.rmdir path
  | _ -> Unix.unlink path

let temporary name run =
  let path = Filename.temp_file ~temp_dir:(Sys.getcwd ()) name ".test" in
  Unix.unlink path;
  Unix.mkdir path 0o700;
  let cwd = Sys.getcwd () in
  Fun.protect ~finally:(fun () -> Unix.chdir cwd; erase path) (fun () -> run path)

let create_deep_tree ?(levels = 320) directory =
  let component = String.make 64 'd' in
  let cwd = Sys.getcwd () in
  Fun.protect ~finally:(fun () -> Unix.chdir cwd) (fun () ->
    Unix.chdir directory;
    for _ = 1 to levels do
      Unix.mkdir component 0o700;
      Unix.chdir component
    done;
    write "leaf" "deep")

let fields arguments : Test_run.fields = {
  program = "probe";
  arguments;
  inputs = [{ path = "probe"; executable = true }];
  environment = [];
  deadline_ms = 5_000;
  memory_bytes = 128 * 1024 * 1024;
  states_class = false;
  result_files = [];
}

let words line = String.split_on_char ' ' (String.trim line) |> List.filter ((<>) "")

(* /proc is mounted in the command's PID namespace. stat's comm field may contain
   spaces and parentheses, including a closing parenthesis. *)
let stat_fields line =
  let close = String.rindex line ')' in
  words (String.sub line (close + 1) (String.length line - close - 1))

let start_time line = List.nth (stat_fields line) (22 - 3)

let proc_stat pid = read (Printf.sprintf "/proc/%d/stat" pid)

let boot_id () = String.trim (read "/proc/sys/kernel/random/boot_id")

let supervision_record ~boot ~pid ~start =
  let namespace kind =
    let link = Unix.readlink (Printf.sprintf "/proc/%d/ns/%s" pid kind) in
    let bracket = String.index link '[' + 1 in
    String.sub link bracket (String.length link - bracket - 1)
  in
  Printf.sprintf
    "test-supervision 1\nboot %s\nholder %d\nsupervisor %d %s\npid-namespace %s\nuser-namespace %s\nipc-namespace %s\n"
    boot (Unix.getpid ()) pid start (namespace "pid") (namespace "user") (namespace "ipc")

let wait_readable fd seconds =
  let ready, _, _ = Unix.select [fd] [] [] seconds in
  check "timed out waiting for fixture pipe" (ready = [fd])

let send fd =
  check "write one fixture byte" (Unix.single_write_substring fd "!" 0 1 = 1)

let receive fd =
  wait_readable fd 10.;
  check "read one fixture byte" (Unix.read fd (Bytes.create 1) 0 1 = 1)

let reap pid =
  match Unix.waitpid [] pid with
  | _, Unix.WEXITED 0 -> ()
  | _ -> failwith "fixture child did not exit successfully"

let stop pid =
  match Unix.waitpid [Unix.WNOHANG] pid with
  | exception Unix.Unix_error (Unix.ECHILD, _, _) -> ()
  | 0, _ ->
    (try Unix.kill pid Sys.sigkill with Unix.Unix_error (Unix.ESRCH, _, _) -> ());
    ignore (Unix.waitpid [] pid)
  | _ -> ()

let outcome expected_class expected_reason (result : Test_run.result) =
  let class_name : Test_run.class_ -> string = function
    | Pass -> "pass" | Failure -> "failure"
    | Infrastructure_error -> "infrastructure-error" | Timeout -> "timeout"
  in
  text (class_name expected_class) (class_name result.class_);
  match expected_reason, result.reason with
  | None, None -> ()
  | Some expected, Some actual -> text expected actual
  | None, Some reason -> failwith ("unexpected reason: " ^ reason)
  | Some reason, None -> failwith ("missing reason: " ^ reason)
