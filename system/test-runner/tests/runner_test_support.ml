let ( / ) = Filename.concat
let read path = In_channel.with_open_bin path In_channel.input_all
let write path bytes = Out_channel.with_open_bin path (fun out -> output_string out bytes)

let names path =
  let fd = Test_linux.open_directory path in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> Test_linux.names fd)

let stat path =
  match Unix.lstat path with
  | info -> Some info
  | exception Unix.Unix_error (Unix.ENOENT, _, _) -> None

let rec mkdir path =
  match stat path with
  | Some { Unix.st_kind = Unix.S_DIR; _ } -> ()
  | Some _ -> failwith (path ^ " is not a directory")
  | None -> mkdir (Filename.dirname path); Unix.mkdir path 0o700

let rec remove path =
  match stat path with
  | None -> ()
  | Some { Unix.st_kind = Unix.S_DIR; _ } ->
    Unix.chmod path 0o700;
    List.iter (fun name -> remove (path / name)) (names path);
    Unix.rmdir path
  | Some _ -> Unix.unlink path

let temporary name f =
  let path = Filename.temp_file ~temp_dir:(Sys.getcwd ()) name ".test" in
  Unix.unlink path;
  Unix.mkdir path 0o700;
  Fun.protect ~finally:(fun () -> remove path) (fun () -> f path)

let failures = ref 0
let passes = ref 0
let test name f =
  match f () with
  | () -> incr passes; Printf.printf "PASS %s\n%!" name
  | exception ex ->
    incr failures;
    Printf.eprintf "FAIL %s: %s\n%!" name (Printexc.to_string ex)

let finish () =
  Printf.printf "%d passed, %d failed\n%!" !passes !failures;
  if !failures <> 0 then exit 1
let check message condition = if not condition then failwith message
let text expected actual =
  if expected <> actual then failwith (Printf.sprintf "expected %S, got %S" expected actual)
let ok = function Ok result -> result | Error message -> failwith message

let now = Test_linux.monotonic_time

let rec wait_until until =
  let remaining = until -. now () in
  if remaining > 0. then (
    (try ignore (Unix.select [] [] [] remaining)
     with Unix.Unix_error (Unix.EINTR, _, _) -> ());
    wait_until until)
