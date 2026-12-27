open Box_call

type program = {
  name : string;
  pid : int;
  mutable collected : bool;
  mutable pipe : (Unix.file_descr * int) option;
  (* Of a [start-blocked] that was not drained: the end that is read, and the bytes that the box
     filled it with. *)
}

type output = File | Blocked | Full | Closed

type t = {
  mutable mask : int;
  mutable programs : program list;
  mutable address_space : int option;  (* the limits of the programs started from now on *)
  mutable data : int option;
  mutable bindings : (string * string) list;  (* most recent first *)
}

let create ~mask =
  (* A caller that ignores the end of its children would have the kernel collect them. *)
  Sys.set_signal Sys.sigchld Sys.Signal_default;
  { mask; programs = []; address_space = None; data = None; bindings = [] }

let new_file path =
  on path (fun () -> Unix.openfile path [O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC] 0o644)

let write_new path text =
  let fd = new_file path in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
    on path (fun () -> ignore (Unix.write_substring fd text 0 (String.length text))))

(* Fill the pipe until it takes not one byte more: the next write of a program does not return. *)
let fill fd =
  let zeros = Bytes.make 4096 '\000' in
  let rec put size total =
    match Unix.single_write fd zeros 0 size with
    | written -> put size (total + written)
    | exception Unix.Unix_error ((EAGAIN | EWOULDBLOCK), _, _) -> total
  in
  Unix.set_nonblock fd;
  let total = put 1 (put 4096 0) in
  Unix.clear_nonblock fd;
  total

(* [f ()] with [SIGPIPE] as a program has it that neither ignores nor blocks it, whatever the box
   was started with: what [f] starts is ended by a write that nobody will read. The box has its
   own back after. *)
let with_default_pipe_signal f =
  let behaviour = Sys.signal Sys.sigpipe Sys.Signal_default in
  let blocked = Unix.sigprocmask SIG_UNBLOCK [Sys.sigpipe] in
  Fun.protect ~finally:(fun () ->
    ignore (Unix.sigprocmask SIG_SETMASK blocked);
    Sys.set_signal Sys.sigpipe behaviour) f

let start t ~output:kind name command =
  let failed_as path error =
    raise (Failed_as ("start", path, Unix.error_message error))
  in
  let file ending = name ^ ending in
  List.iter (fun ending ->
    if lstat (file ending) <> None then failed_as (file ending) EEXIST)
    [".pid"; ".out"; ".err"; ".status"];
  let program = List.hd command in
  let closing = ref [] in
  let keep fd = closing := fd :: !closing; fd in
  Fun.protect ~finally:(fun () -> List.iter Unix.close !closing) (fun () ->
    let input = keep (on "/dev/null" (fun () -> Unix.openfile "/dev/null" [O_RDONLY; O_CLOEXEC] 0)) in
    let out = keep (new_file (file ".out")) in
    let err = keep (new_file (file ".err")) in
    let output, pipe =
      match kind with
      | File -> out, None
      | Blocked ->
          on (file ".out") (fun () ->
            let read, write = Unix.pipe ~cloexec:true () in
            ignore (keep write);
            write, Some (read, fill write))
      | Full ->
          let full () = Unix.openfile "/dev/full" [O_WRONLY; O_CLOEXEC] 0 in
          keep (try full () with Unix.Unix_error (error, _, _) -> failed_as "/dev/full" error), None
      | Closed ->
          on (file ".out") (fun () ->
            let read, write = Unix.pipe ~cloexec:true () in
            ignore (keep write);
            Unix.close read;
            write, None)
    in
    (* A name without a "/" is a file of the working directory, not one that is looked for. *)
    let path = if String.contains program '/' then program else "./" ^ program in
    let spawn () =
      Box_process.spawn ~program:path command ~input ~output ~error:err ~mask:t.mask
        ~address_space:t.address_space ~data:t.data ~bindings:(List.rev t.bindings)
    in
    match if kind = Closed then with_default_pipe_signal spawn else spawn () with
    | exception Unix.Unix_error (error, _, _) ->
        Option.iter (fun (read, _) -> Unix.close read) pipe;
        failed_as program error
    | pid ->
        t.programs <- { name; pid; collected = false; pipe } :: t.programs;
        write_new (file ".pid") (string_of_int pid ^ "\n"))

(* The program of that name, the last that was given it. *)
let named t name =
  match List.find_opt (fun program -> program.name = name) t.programs with
  | Some program -> program
  | None -> refuse name ESRCH

let running t name =
  let program = named t name in
  if program.collected then refuse name ESRCH;
  program

let drain t name =
  let program = named t name in
  match program.pipe with
  | None -> refuse name EINVAL
  | Some (read, filled) ->
      let path = name ^ ".out" in
      let out = on path (fun () -> Unix.openfile path [O_WRONLY; O_APPEND; O_CLOEXEC] 0) in
      Fun.protect ~finally:(fun () -> Unix.close out) (fun () ->
        let buffer = Bytes.create 65536 in
        let rec next skip =
          match on name (fun () -> Unix.read read buffer 0 (Bytes.length buffer)) with
          | 0 -> ()
          | count ->
              let skipped = min skip count in
              on path (fun () -> ignore (Unix.write out buffer skipped (count - skipped)));
              next (skip - skipped)
        in
        next filled);
      Unix.close read;
      program.pipe <- None

let collect program = program.collected <- true

let kill program =
  if not program.collected then begin
    Unix.kill program.pid Sys.sigkill;
    ignore (Box_process.wait program.pid);
    collect program
  end

let wait t name ms =
  let program = running t name in
  let found = ref None in
  let ended () = found := Box_process.poll program.pid; !found <> None in
  let status = name ^ ".status" in
  if Box_process.await ms ended then begin
    collect program;
    write_new status
      (match Option.get !found with
       | Exited number -> Printf.sprintf "exited %d\n" number
       | Signaled number -> Printf.sprintf "signaled %s\n" (Box_process.signal_name number))
  end else begin
    kill program;
    write_new status "signaled SIGKILL\n";
    raise (Failed_as ("wait", name, Printf.sprintf "not ended after %d ms" ms))
  end

let signal t name signal =
  let program = running t name in
  on name (fun () -> Unix.kill program.pid signal)

let await_file path ms =
  if not (Box_process.await ms (fun () -> lstat path <> None)) then
    raise (Failed (path, Printf.sprintf "not there after %d ms" ms))

let await_blocked t name ms =
  let program = running t name in
  let blocked () =
    if not (Box_process.alive program.pid) then refuse name ESRCH;
    Box_process.writing program.pid
  in
  if not (Box_process.await ms blocked) then
    raise (Failed (name, Printf.sprintf "not blocked after %d ms" ms))

let limit_address_space t bytes = t.address_space <- Some bytes
let limit_data t bytes = t.data <- Some bytes
let set_mask t mask = t.mask <- mask
let bound t source target = t.bindings <- (last source, last target) :: t.bindings

let finish t =
  List.iter (fun program ->
    kill program;
    Option.iter (fun (read, _) -> Unix.close read) program.pipe;
    program.pipe <- None) t.programs
