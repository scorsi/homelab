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

(* A work directory taken by a caller that has nothing to check; the text of a refusal. *)
let acquire work = Result.map_error snd (Test_work.acquire ~check:(fun _ _ -> Ok ()) work)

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

(* On x86-64 Linux, syscall 73 is flock. Observe the blocked call instead of assuming that the
   process was scheduled before some arbitrary sleep. *)
let wait_for_flock pid =
  let deadline = Unix.gettimeofday () +. 10. in
  let rec look () =
    if not (String.starts_with ~prefix:"73 " (read (Printf.sprintf "/proc/%d/syscall" pid))) then begin
      check "the process never entered flock" (Unix.gettimeofday () < deadline);
      Unix.sleepf 0.01;
      look ()
    end in
  look ()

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

(* Subprocess fixtures following plan_test.ml: one scripted response per exec, and a
   separate record of the arguments, environment and stdin actually passed to it. *)
module Request_tools = struct
  let list_text items = String.concat " " (List.map (Printf.sprintf "%S") items)

  type answer =
    | Report of string
    | Exit of int * string
    | Output of string
    | Empty_install

  let invocation args env input =
    Printf.sprintf "%s\n  environment: %s\n  stdin: %S\n" (list_text args) (list_text env) input

  let helper () =
    let args = Array.to_list Sys.argv in
    let control = Filename.dirname Sys.argv.(0) in
    let log = control / "calls" in
    let previous = read log in
    let count = Int.div (List.length (String.split_on_char '\n' previous)) 3 in
    let record = invocation args (Array.to_list (Unix.environment ()))
        (Unix.readlink "/proc/self/fd/0") in
    write log (previous ^ record);
    let answer : answer =
      In_channel.with_open_bin (control / string_of_int count) Marshal.from_channel in
    let rec option name = function
      | key :: value :: _ when key = name -> value
      | _ :: rest -> option name rest
      | [] -> failwith ("missing fixture option " ^ name) in
    let report bytes =
      write (option "--emit" args) bytes;
      print_endline "hit fixture" in
    match answer with
    | Report bytes -> report bytes
    | Exit (status, diagnostic) -> prerr_string diagnostic; exit status
    | Output bytes -> print_string bytes; flush stdout
    | Empty_install ->
      Unix.mkdir (option "--root" args) 0o555;
      print_endline "install output is private"

  let script control answers =
    List.iteri (fun i answer ->
      Out_channel.with_open_bin (control / string_of_int i) (fun out ->
        Marshal.to_channel out answer [])) answers

  let commands control expected =
    text (String.concat "" (List.map (fun args -> invocation args [] "/dev/null") expected))
      (read (control / "calls"))

  let capture ?(merge = false) directory run =
    let redirect fd replace =
      let original = Unix.dup ~cloexec:true fd in
      replace ();
      fun () -> Unix.dup2 original fd; Unix.close original in
    let file path fd () =
      let file = Unix.openfile path [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC] 0o600 in
      Unix.dup2 file fd;
      Unix.close file in
    let output = directory / "stdout" and errors = directory / "stderr" in
    flush_all ();
    let restore_stdout = redirect Unix.stdout (file output Unix.stdout) in
    let result = Fun.protect ~finally:restore_stdout (fun () ->
      let replace = if merge then (fun () -> Unix.dup2 Unix.stdout Unix.stderr)
        else file errors Unix.stderr in
      let restore_stderr = redirect Unix.stderr replace in
      Fun.protect ~finally:(fun () -> flush_all (); restore_stderr ()) run) in
    result, read output, (if merge then "" else read errors)

  (* HBLD 7/1: the format's writer, independent of the report decoder. *)
  let uint bytes value =
    String.init bytes (fun i -> Char.chr ((value lsr (8 * i)) land 255))
  let bstr s = uint 4 (String.length s) ^ s
  let array l = uint 4 (List.length l) ^ String.concat "" l

  let report consumer target runner =
    let artifact = bstr "run" ^ "\001" ^ bstr "fixture" ^ "\000\001"
      ^ Cas_ref.wire runner ^ array [] in
    let target = bstr target ^ "\001" ^ bstr "fixture" ^ bstr "x86_64-linux" ^ array [artifact] in
    "HBLD\007\001" ^ bstr consumer ^ array [target]
end
