external pidfd_open : int -> Unix.file_descr = "tracing_pidfd_open"
external kill : Unix.file_descr -> unit = "tracing_pidfd_kill"
external interrupt : Unix.file_descr -> unit = "tracing_pidfd_interrupt"
external monotonic : unit -> float = "tracing_monotonic"

let read path = In_channel.with_open_bin path In_channel.input_all
let write path text = Out_channel.with_open_bin path (fun out -> output_string out text)

let lines text =
  match List.rev (String.split_on_char '\n' text) with
  | "" :: rest -> List.rev rest
  | _ -> failwith "trace line without a final line feed"

let until observe =
  (* Synchronisation uses observed events; ten seconds is a watchdog for broken fixtures. *)
  let deadline = monotonic () +. 10. in
  let rec loop () =
    match observe () with
    | Some value -> value
    | None ->
        if monotonic () >= deadline then failwith "timed out waiting for fixture";
        Unix.sleepf 0.01;
        loop ()
  in
  loop ()

let start_time pid =
  let stat = read (Printf.sprintf "/proc/%d/stat" pid) in
  let opening = String.index stat '(' in
  let closing = String.rindex stat ')' in
  if String.sub stat 0 (opening - 1) <> string_of_int pid then
    failwith "process number changed";
  (* Field 22, after the name in parentheses; field 3 is the first of this list. *)
  List.nth (String.split_on_char ' ' (String.sub stat (closing + 2)
    (String.length stat - closing - 2))) 19

let with_pidfd pid f =
  let start = start_time pid in
  let fd = pidfd_open pid in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
    if start_time pid <> start then failwith "process start time changed";
    f fd)

let wait pid =
  until (fun () ->
    match Unix.waitpid [Unix.WNOHANG] pid with
    | 0, _ -> None
    | _, status -> Some status)

let status = function
  | Unix.WEXITED n -> Printf.sprintf "exited %d" n
  | Unix.WSIGNALED n -> Printf.sprintf "signaled %d" n
  | Unix.WSTOPPED n -> Printf.sprintf "stopped %d" n
