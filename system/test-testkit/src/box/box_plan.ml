type step =
  | Comment
  | Count of string
  | Say of string
  | Signal of int
  | When of string * step list
  | Argument of string
  | Exec of string
  | Exit of int

(* The reason of a failure of the stand-in itself. *)
exception Own of string

let parse plan text =
  let wrong number reason = raise (Own (Printf.sprintf "%s:%d: %s" plan number reason)) in
  let lines =
    match List.rev (String.split_on_char '\n' text) with
    | "" :: rest -> List.rev rest
    | all -> List.rev all
  in
  let absolute number path =
    if String.starts_with ~prefix:"/" path then path else wrong number "not an absolute path"
  in
  let step number key value =
    match key with
    | "#" -> Comment
    | "count" -> Count (absolute number value)
    | "say" -> Say value
    | "signal" ->
        Signal (match value with
          | "SIGTERM" -> Sys.sigterm
          | "SIGKILL" -> Sys.sigkill
          | _ -> wrong number ("unknown signal: " ^ value))
    | "argument" -> Argument value
    | "exec" -> Exec (absolute number value)
    | "exit" ->
        let digits = value <> "" && String.for_all (fun c -> c >= '0' && c <= '9') value in
        (match int_of_string_opt value with
         | Some status when digits && status <= 255 -> Exit status
         | _ -> wrong number "not a status from 0 to 255")
    | _ -> wrong number ("unknown key: " ^ key)
  in
  (* [block] is the open when-argument: its line, its text and its steps, the last first. *)
  let rec read number steps block ended = function
    | [] ->
        (match block with
         | Some (opened, _, _) -> wrong opened "when-argument without end"
         | None ->
             if not ended then wrong (max 1 (number - 1)) "the plan ends with neither exec nor exit";
             List.rev steps)
    | line :: rest ->
        if ended then wrong number "a line after the last exec or exit";
        let add found =
          match block with
          | Some (opened, text, inner) ->
              read (number + 1) steps (Some (opened, text, found :: inner)) false rest
          | None ->
              let ends = match found with Exec _ | Exit _ -> true | _ -> false in
              read (number + 1) (found :: steps) None ends rest
        in
        match String.index_opt line ' ' with
        | None when line = "end" ->
            (match block with
             | None -> wrong number "end without when-argument"
             | Some (_, text, inner) ->
                 read (number + 1) (When (text, List.rev inner) :: steps) None false rest)
        | None -> wrong number ("not a key, a space and a value: " ^ line)
        | Some space ->
            let key = String.sub line 0 space in
            let value = String.sub line (space + 1) (String.length line - space - 1) in
            if key = "when-argument" then begin
              if block <> None then wrong number "a when-argument inside another";
              read (number + 1) steps (Some (number, value, [])) false rest
            end else add (step number key value)
  in
  read 1 [] None false lines

let failed path error = raise (Own (path ^ ": " ^ Unix.error_message error))

(* One write at the end of the file, which gets its mode whatever the mask; the mask of a program
   that the stand-in becomes is left as it was. *)
let count path name =
  let line = name ^ "\n" in
  try
    let mask = Unix.umask 0 in
    let fd =
      Fun.protect ~finally:(fun () -> ignore (Unix.umask mask)) (fun () ->
        Unix.openfile path [O_WRONLY; O_APPEND; O_CREAT; O_CLOEXEC] 0o644)
    in
    let written = Unix.single_write_substring fd line 0 (String.length line) in
    Unix.close fd;
    if written <> String.length line then raise (Own (path ^ ": short write"))
  with Unix.Unix_error (error, _, _) -> failed path error

(* The status with which the stand-in ends. *)
let perform name given steps =
  let added = ref [] in
  let rec from = function
    | [] -> None
    | step :: rest ->
        match step with
        | Exit status -> Some status
        | Exec program ->
            let argv = program :: List.rev_append !added given in
            (try Unix.execv program (Array.of_list argv)
             with Unix.Unix_error (error, _, _) -> failed program error)
        | Comment -> from rest
        | Count path -> count path name; from rest
        | Say text -> prerr_string (text ^ "\n"); flush stderr; from rest
        | Signal signal ->
            (* It is taken as by a program that neither ignores nor blocks it. *)
            if signal <> Sys.sigkill then Sys.set_signal signal Sys.Signal_default;
            ignore (Unix.sigprocmask SIG_UNBLOCK [signal]);
            Unix.kill (Unix.getpid ()) signal;
            from rest
        | Argument text -> added := text :: !added; from rest
        | When (text, inner) ->
            match (if List.mem text given then from inner else None) with
            | Some status -> Some status
            | None -> from rest
  in
  (* A plan that was read ends with exec or exit. *)
  Option.get (from steps)

let run argv0 arguments =
  let name = Filename.basename argv0 in
  let plan = name ^ ".plan" in
  try
    let path = Filename.concat (Filename.dirname argv0) plan in
    let text =
      try In_channel.with_open_bin path In_channel.input_all
      with Sys_error message -> raise (Own ("no plan: " ^ message))
    in
    perform name arguments (parse plan text)
  with
  | Own reason -> Printf.eprintf "%s: %s\n%!" name reason; 125
  | Unix.Unix_error (error, call, _) ->
      Printf.eprintf "%s: %s: %s\n%!" name call (Unix.error_message error); 125
  | Sys_error message -> Printf.eprintf "%s: %s\n%!" name message; 125
