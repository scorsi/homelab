(* What the suites `runner` and `small` share: a process started under a reaper with its streams
   in files, the same under the tracer, and the ways a case reads a trace. *)

let ( / ) = Filename.concat
let read path = In_channel.with_open_bin path In_channel.input_all

let write path bytes =
  Out_channel.with_open_bin path (fun channel -> output_string channel bytes)

let contains text fragment =
  let n = String.length text and m = String.length fragment in
  let rec at i = i + m <= n && (String.sub text i m = fragment || at (i + 1)) in
  at 0

let status_text = function
  | Unix.WEXITED status -> Printf.sprintf "exited %d" status
  | Unix.WSIGNALED signal -> Printf.sprintf "signaled %d" signal
  | Unix.WSTOPPED signal -> Printf.sprintf "stopped %d" signal

let check ~evidence expected holds seen =
  if not holds then Suite.fail ~expected ~seen ~evidence

let status ~evidence expected seen =
  check ~evidence (status_text expected) (seen = expected) (status_text seen)

let text ~evidence expected seen =
  check ~evidence (Printf.sprintf "%S" expected) (seen = expected) (Printf.sprintf "%S" seen)

(* The command of a case, its streams in the two new files. *)
let command ~program ~arguments ~directory ~stdout ~stderr f =
  let create path =
    Unix.openfile path [ O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC ] 0o600
  in
  let input = Unix.openfile "/dev/null" [ O_RDONLY; O_CLOEXEC ] 0 in
  let output = create stdout in
  let error = create stderr in
  let close () = List.iter Unix.close [ input; output; error ] in
  Fun.protect ~finally:close (fun () ->
    f
      { Host_reaper.program; arguments; environment = Array.to_list (Unix.environment ());
        directory; stdin = input; stdout = output; stderr = error; ignored = [] })

(* The end of the started process, which must come within [timeout_ms]. *)
let wait ~evidence ~timeout_ms reaper =
  match Host_reaper.wait reaper ~until:(Host_clock.after (Host_clock.now ()) timeout_ms) with
  | Some ending -> ending.status
  | None ->
    Suite.fail ~expected:(Printf.sprintf "an end within %d ms" timeout_ms)
      ~seen:"a process that still runs" ~evidence

let run ~program ~arguments ~directory ~stdout ~stderr ~timeout_ms =
  command ~program ~arguments ~directory ~stdout ~stderr (fun command ->
    Host_reaper.run command ~grace_ms:2000 (wait ~evidence:stderr ~timeout_ms))

(* [program] under the tracer. The status is that of the tracer, which is the program's. *)
let traced ~tracer ~trace ~calls ~bytes ~rules ~program ~arguments ~directory ~stdout ~stderr
    ~timeout_ms =
  let options =
    [ "--output"; trace; "--calls"; String.concat "," calls; "--bytes"; string_of_int bytes ]
    @ List.concat_map (fun rule -> [ "--rule"; Reader.rule_text rule ]) rules
  in
  let ended =
    run ~program:tracer ~arguments:(options @ ("--" :: program :: arguments)) ~directory ~stdout
      ~stderr ~timeout_ms
  in
  check ~evidence:stderr "a trace" (Sys.file_exists trace)
    ("the tracer " ^ status_text ended ^ " and wrote none");
  ended, Reader.read trace

let rule ?(moment = Reader.At_entry) call occurrence action =
  { Reader.place = "0"; call; occurrence; action; moment }

let restarts =
  [ "ERESTARTSYS"; "ERESTARTNOINTR"; "ERESTARTNOHAND"; "ERESTART_RESTARTBLOCK" ]

(* The calls of that name of the root, each with its occurrence: an entry that follows a restart
   code is the same occurrence ("A call that the kernel starts again"). *)
let occurrences events name =
  let calls =
    List.filter (fun (call : Reader.call) -> call.name = name) (Reader.calls events "0")
  in
  let number (count, again, found) (call : Reader.call) =
    let count = if again then count else count + 1 in
    let again =
      match call.returned with
      | Some (Failed error) -> List.mem error restarts
      | _ -> false
    in
    count, again, (count, call) :: found
  in
  let _, _, found = List.fold_left number (0, false, []) calls in
  List.rev found

(* The calls of the root that a rule was applied to, in the order of the trace. *)
let applied events =
  let calls = Reader.calls events "0" in
  List.filter_map
    (function
      | Reader.Applied { place = "0"; index; rule } ->
        List.find_opt (fun (call : Reader.call) -> call.index = index) calls
        |> Option.map (fun call -> rule, call)
      | _ -> None)
    events

let descriptor_path (call : Reader.call) =
  match call.arguments with
  | Descriptor (_, path) :: _ -> path
  | _ -> None

(* The path that [name] leads to from [directory], by its words alone. *)
let resolve directory name =
  let absolute = if Filename.is_relative name then directory / name else name in
  let step stack = function
    | "" | "." -> stack
    | ".." -> (match stack with [] -> [] | _ :: rest -> rest)
    | part -> part :: stack
  in
  "/"
  ^ String.concat "/"
      (List.rev (List.fold_left step [] (String.split_on_char '/' absolute)))

(* The paths that the call names, each from its descriptor, or from [cwd]. *)
let named_paths ~cwd (call : Reader.call) =
  let rec paths = function
    | Reader.Descriptor (_, base) :: Reader.Text name :: rest ->
      resolve (Option.value ~default:cwd base) name :: paths rest
    | Reader.Text name :: rest -> resolve cwd name :: paths rest
    | _ :: rest -> paths rest
    | [] -> []
  in
  paths call.arguments
