external now : unit -> int = "hlab_host_clock_now"  (* CLOCK_MONOTONIC, in nanoseconds *)

external spawn_raw :
  string -> string array -> Unix.file_descr * Unix.file_descr * Unix.file_descr -> int ->
  int * int * (string * string) list -> int
  = "hlab_box_spawn"

external collect : int -> bool -> (bool * int) option = "hlab_box_collect"

let await ms look =
  let start = now () in
  let length = if ms > (max_int - start) / 1_000_000 then max_int - start else ms * 1_000_000 in
  let rec again () =
    (* The last look begins when the time has passed. *)
    let late = now () - start >= length in
    if look () then true
    else if late then false
    else (Unix.sleepf 0.01; again ())
  in
  again ()

let pause microseconds =
  let start = now () in
  let length = microseconds * 1000 in
  let rec sleep () =
    let remaining = length - (now () - start) in
    if remaining > 0 then begin
      (try Unix.sleepf (float_of_int remaining /. 1e9)
       with Unix.Unix_error (EINTR, _, _) -> ());
      sleep ()
    end
  in
  sleep ()

let spawn ~program arguments ~input ~output ~error ~mask ~address_space ~data ~bindings =
  let bytes = Option.value ~default:(-1) in
  spawn_raw program (Array.of_list arguments) (input, output, error) mask
    (bytes address_space, bytes data, bindings)

type ending = Exited of int | Signaled of int

let ending (signalled, number) = if signalled then Signaled number else Exited number
let wait pid = ending (Option.get (collect pid true))
let poll pid = Option.map ending (collect pid false)

let signal_names =
  [| "HUP"; "INT"; "QUIT"; "ILL"; "TRAP"; "ABRT"; "BUS"; "FPE"; "KILL"; "USR1"; "SEGV"; "USR2";
     "PIPE"; "ALRM"; "TERM"; "STKFLT"; "CHLD"; "CONT"; "STOP"; "TSTP"; "TTIN"; "TTOU"; "URG";
     "XCPU"; "XFSZ"; "VTALRM"; "PROF"; "WINCH"; "IO"; "PWR"; "SYS" |]

let signal_name number =
  if number >= 1 && number <= Array.length signal_names then "SIG" ^ signal_names.(number - 1)
  else "SIG" ^ string_of_int number

(* The file of /proc, or nothing when the process is gone. *)
let proc pid name =
  let path = Printf.sprintf "/proc/%d/%s" pid name in
  Box_call.on path (fun () ->
    match
      let fd = Unix.openfile path [O_RDONLY; O_CLOEXEC] 0 in
      Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
        let bytes = Bytes.create 4096 in
        Bytes.sub_string bytes 0 (Unix.read fd bytes 0 (Bytes.length bytes)))
    with
    | text -> Some text
    | exception Unix.Unix_error ((ENOENT | ESRCH), _, _) -> None)

(* PID (NAME) STATE ...: the name may hold any byte. The number of threads is the twentieth
   field: a first thread that has ended while others run is not the end of the process. *)
let alive pid =
  match proc pid "stat" with
  | None -> false
  | Some text ->
      let closing = String.rindex text ')' in
      let fields =
        String.split_on_char ' '
          (String.trim (String.sub text (closing + 1) (String.length text - closing - 1)))
      in
      let state = List.nth fields 0 and threads = int_of_string (List.nth fields 17) in
      not ((state = "Z" || state = "X") && threads <= 1)

let writing pid =
  match proc pid "syscall" with
  | None -> false
  | Some text ->
      match String.split_on_char ' ' (String.trim text) with
      | "1" :: "0x1" :: _ -> true
      | _ -> false
