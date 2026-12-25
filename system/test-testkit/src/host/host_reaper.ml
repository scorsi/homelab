type command = {
  program : string;
  arguments : string list;
  environment : string list;
  directory : string;
  stdin : Unix.file_descr;
  stdout : Unix.file_descr;
  stderr : Unix.file_descr;
  ignored : int list;
}

type ending = { status : Unix.process_status; at : Host_clock.instant }

type t = {
  reaper : Host_process.identity;
  started : Host_process.identity;
  control : Unix.file_descr;
  mutable ending : ending option;
  mutable released : bool;
}

type streams = Unix.file_descr * Unix.file_descr * Unix.file_descr

external start_reaper :
  string * string array * string array * string * streams * int list ->
  int * Unix.file_descr * Unix.file_descr = "hlab_host_reaper_start"

external receive : Unix.file_descr -> int -> int * int * int = "hlab_host_reaper_receive"
external go : Unix.file_descr -> unit = "hlab_host_reaper_go"

(* The kinds of a message, as host_stubs.c numbers them. *)
let nothing = 0
let closed = 1
let started_ = 2
let exited = 3
let signaled = 4

(* The calls that may fail before the program runs, as host_stubs.c numbers them. *)
let steps =
  [| "prctl PR_SET_CHILD_SUBREAPER"; "signalfd"; "fork"; "prctl PR_SET_PDEATHSIG"; "setpgid";
     "dup2"; "chdir"; "close_range"; "execve" |]

external unix_error_of_code : int -> Unix.error = "hlab_host_error_of_code"

let rec retry f = try f () with Unix.Unix_error (EINTR, _, _) -> retry f

(* What the reaper or the command wrote before it failed to start; nothing at an [execve] that
   succeeded, which closes the last copy of the pipe. *)
let read_failure fd =
  let bytes = Bytes.create 8 in
  match retry (fun () -> Unix.read fd bytes 0 8) with
  | 0 -> None
  | 8 ->
      let number at = Int32.to_int (Bytes.get_int32_ne bytes at) in
      Some (steps.(number 0), unix_error_of_code (number 4))
  | _ -> failwith "the reaper: a failure cut short"

let collect pid = ignore (retry (fun () -> Unix.waitpid [] pid))

let check command =
  let bad what = invalid_arg ("Host_reaper.start: " ^ what) in
  if Filename.is_relative command.program then bad "the program is not an absolute path";
  if Filename.is_relative command.directory then bad "the directory is not an absolute path";
  List.iter (fun text -> if String.contains text '\000' then bad "a string with a NUL byte")
    (command.program :: command.directory :: command.arguments @ command.environment)

let start command =
  check command;
  let pid, control, failure =
    start_reaper
      ( command.program, Array.of_list (command.program :: command.arguments),
        Array.of_list command.environment, command.directory,
        (command.stdin, command.stdout, command.stderr), command.ignored )
  in
  let give_up exception_ =
    (* The reaper ends at the end of the socket, and the command with the reaper. *)
    Unix.close control;
    collect pid;
    raise exception_
  in
  match
    Fun.protect ~finally:(fun () -> Unix.close failure) (fun () ->
      let identify pid =
        match Host_process.read pid with
        | Some found -> found.identity
        | None -> failwith (Printf.sprintf "the reaper: process %d is not in /proc" pid)
      in
      let rec first () =
        match receive control (-1) with
        | kind, _, _ when kind = nothing -> first ()
        | kind, pid, _ when kind = started_ -> Some (identify pid)
        | _ -> None
      in
      let started = first () in
      match read_failure failure, started with
      | Some (call, error), _ ->
          let argument =
            match call with
            | "execve" -> command.program
            | "chdir" -> command.directory
            | _ -> ""
          in
          raise (Unix.Unix_error (error, call, argument))
      | None, None -> failwith "the reaper ended before it started the command"
      | None, Some started ->
          let reaper = identify pid in
          go control;
          { reaper; started; control; ending = None; released = false })
  with
  | reaper -> reaper
  | exception exception_ -> give_up exception_

let started reaper = reaper.started

let check_held reaper name =
  if reaper.released then invalid_arg ("Host_reaper." ^ name ^ ": the reaper was released")

let wait reaper ~(until : Host_clock.instant) =
  check_held reaper "wait";
  let rec next () =
    if reaper.ending = None then begin
      let left = (until :> int) - (Host_clock.now () :> int) in
      (* Rounded up, so that the last wait does not end before [until]. *)
      let timeout = max 0 (min 1_000_000 ((left + 999_999) / 1_000_000)) in
      let kind, value, at = receive reaper.control timeout in
      let ended status =
        reaper.ending <- Some { status; at = Host_clock.of_nanoseconds at } in
      if kind = exited then ended (WEXITED value)
      else if kind = signaled then ended (WSIGNALED value)
      else if kind = closed then failwith "the reaper has ended: something killed it"
      else if left > 0 then next ()
    end
  in
  next ();
  reaper.ending

let descendants reaper =
  check_held reaper "descendants";
  Host_process.descendants reaper.reaper

let others reaper =
  List.filter (fun (found : Host_process.t) -> found.identity <> reaper.started)
    (descendants reaper)

let traced reaper ~until =
  check_held reaper "traced";
  let child () =
    if not (Host_process.lives reaper.started) then None
    else
      match Host_process.children reaper.started with
      | [] -> None
      | first :: rest ->
          let older (a : Host_process.t) (b : Host_process.t) =
            if compare (a.identity.start, a.identity.pid) (b.identity.start, b.identity.pid) <= 0
            then a else b
          in
          Some (List.fold_left older first rest).identity
      (* It ended between the two looks. *)
      | exception Failure _ when not (Host_process.lives reaper.started) -> None
  in
  Option.map (fun (seen : _ Host_clock.seen) -> seen.value)
    (Host_clock.look ~every_ms:20 ~until child)

let end_descendants reaper ~until =
  let ended = Hashtbl.create 8 in
  let none_lives () =
    match descendants reaper with
    | [] -> Some ()
    | living ->
        List.iter (fun (found : Host_process.t) ->
          match Host_process.signal found.identity Sys.sigkill with
          | Sent ->
              if not (Hashtbl.mem ended found.identity) then
                Hashtbl.replace ended found.identity found
          | Ended | Another _ -> ())
          living;
        None
  in
  match Host_clock.look ~every_ms:20 ~until none_lives with
  | Some _ ->
      List.of_seq (Hashtbl.to_seq_values ended)
      |> List.sort (fun (a : Host_process.t) (b : Host_process.t) -> compare a.identity b.identity)
  | None ->
      failwith
        ("processes that SIGKILL did not end: "
         ^ String.concat "; " (List.map Host_process.describe (descendants reaper)))

let let_go reaper =
  reaper.released <- true;
  Unix.close reaper.control;
  collect reaper.reaper.pid

let release reaper =
  match descendants reaper with
  | [] -> let_go reaper
  | living ->
      failwith
        ("the reaper has descendants that live: "
         ^ String.concat "; " (List.map Host_process.describe living))

let run command ~grace_ms f =
  let reaper = start command in
  let clean () =
    if not reaper.released then begin
      ignore (end_descendants reaper ~until:(Host_clock.after (Host_clock.now ()) grace_ms));
      release reaper
    end
  in
  match f reaper with
  | exception exception_ ->
      let trace = Printexc.get_raw_backtrace () in
      (try clean ()
       with cleanup ->
         Printf.eprintf "host: cleaning up after a failure: %s\n%!" (Printexc.to_string cleanup));
      Printexc.raise_with_backtrace exception_ trace
  | result ->
      let left =
        if reaper.released then []
        else List.map Host_process.describe (descendants reaper)
      in
      clean ();
      if left <> [] then failwith ("processes left: " ^ String.concat "; " left);
      result
