type condition =
  | Given of string  (* when-argument *)
  | Once of string
  | There of string  (* when-file *)

type step =
  | Comment
  | Count of string
  | Say of string
  | Signal of int
  | Signal_parent of string * int
  | Block of condition * step list
  | Argument of string
  | Arguments of string
  | Mark of string
  | Wait of string * int
  | Pid of string
  | Here of string
  | Append of string * string
  | Run of string
  | Run_in of string list * string
  | Link of string * string
  | Exchange of string * string
  | Exec of string
  | Exec_in of string list * string
  | Exit of int

(* The reason of a failure of the stand-in itself. *)
exception Own of string

(* The first words of the lines that take a value. *)
let keys =
  [ "count"; "say"; "signal"; "when-argument"; "argument"; "arguments"; "exec"; "exit"; "mark";
    "wait"; "pid"; "here"; "append"; "once"; "when-file"; "run"; "link"; "exec-in"; "run-in"; "exchange";
    "signal-parent" ]

let parse plan text =
  let wrong number reason = raise (Own (Printf.sprintf "%s:%d: %s" plan number reason)) in
  let lines =
    match List.rev (String.split_on_char '\n' text) with
    | "" :: rest -> List.rev rest
    | all -> List.rev all
  in
  let is_absolute = String.starts_with ~prefix:"/" in
  let absolute number path =
    if is_absolute path then path else wrong number "not an absolute path"
  in
  (* The two parts of a value, at its first space or at its last. *)
  let parts number what find value =
    match find value ' ' with
    | Some at ->
        String.sub value 0 at, String.sub value (at + 1) (String.length value - at - 1)
    | None -> wrong number ("not " ^ what)
  in
  let step number key value =
    let signal () =
      match value with
      | "SIGTERM" -> Sys.sigterm
      | "SIGKILL" -> Sys.sigkill
      | _ -> wrong number ("unknown signal: " ^ value)
    in
    match key with
    | "#" -> Comment
    | "count" -> Count (absolute number value)
    | "say" -> Say value
    | "signal" -> Signal (signal ())
    | "signal-parent" -> Signal_parent (value, signal ())
    | "argument" -> Argument value
    | "arguments" -> Arguments (absolute number value)
    | "mark" -> Mark (absolute number value)
    | "wait" ->
        let path, ms =
          parts number "a path, a space and a number of milliseconds" String.rindex_opt value
        in
        let digits = ms <> "" && String.for_all (fun c -> c >= '0' && c <= '9') ms in
        (match int_of_string_opt ms with
         | Some ms when digits && ms >= 1 -> Wait (absolute number path, ms)
         | _ -> wrong number "not a number of milliseconds from 1")
    | "pid" -> Pid (absolute number value)
    | "here" ->
        if value = "" || value = "." || value = ".." || String.contains value '/' then
          wrong number "not a name";
        Here value
    | "append" ->
        let path, text = parts number "a path, a space and a text" String.index_opt value in
        Append (absolute number path, text)
    | "run" -> Run (absolute number value)
    | "link" ->
        let target, path = parts number "a target, a space and a path" String.index_opt value in
        Link (target, absolute number path)
    | "exec" -> Exec (absolute number value)
    | "exec-in" | "run-in" ->
        let shape = "directories, a space and a name" in
        let paths, name = parts number shape String.index_opt value in
        let directories = String.split_on_char ':' paths in
        if not (List.for_all is_absolute directories) || name = "" || String.contains name '/' then
          wrong number ("not " ^ shape);
        if key = "exec-in" then Exec_in (directories, name) else Run_in (directories, name)
    | "exchange" ->
        let a, b = parts number "two paths" String.index_opt value in
        if not (is_absolute a && is_absolute b) then wrong number "not two paths";
        Exchange (a, b)
    | "exit" ->
        let digits = value <> "" && String.for_all (fun c -> c >= '0' && c <= '9') value in
        (match int_of_string_opt value with
         | Some status when digits && status <= 255 -> Exit status
         | _ -> wrong number "not a status from 0 to 255")
    | _ -> wrong number ("unknown key: " ^ key)
  in
  (* [block] is the open block: its line, its key, its condition and its steps, the last first. *)
  let rec read number steps block ended = function
    | [] ->
        (match block with
         | Some (opened, key, _, _) -> wrong opened (key ^ " without end")
         | None ->
             if not ended then wrong (max 1 (number - 1)) "the plan ends with neither exec nor exit";
             List.rev steps)
    | line :: rest ->
        if ended then wrong number "a line after the last exec or exit";
        let add found =
          match block with
          | Some (opened, key, condition, inner) ->
              read (number + 1) steps (Some (opened, key, condition, found :: inner)) false rest
          | None ->
              let ends = match found with Exec _ | Exec_in _ | Exit _ -> true | _ -> false in
              read (number + 1) (found :: steps) None ends rest
        in
        let opening key condition =
          if block <> None then wrong number ("a " ^ key ^ " inside another");
          read (number + 1) steps (Some (number, key, condition, [])) false rest
        in
        match String.index_opt line ' ' with
        | None when line = "end" ->
            (match block with
             | None -> wrong number "end without when-argument"
             | Some (_, _, condition, inner) ->
                 read (number + 1) (Block (condition, List.rev inner) :: steps) None false rest)
        | None ->
            if List.mem line keys then wrong number ("not a key, a space and a value: " ^ line)
            else wrong number ("unknown key: " ^ line)
        | Some space ->
            let key = String.sub line 0 space in
            let value = String.sub line (space + 1) (String.length line - space - 1) in
            match key with
            | "when-argument" -> opening key (Given value)
            | "once" -> opening key (Once (absolute number value))
            | "when-file" -> opening key (There (absolute number value))
            | _ -> add (step number key value)
  in
  read 1 [] None false lines

let failed path error = raise (Own (path ^ ": " ^ Unix.error_message error))

(* [f] is what a line does to [path]: its failure names the key and the path. *)
let line key path f =
  try f () with
  | Unix.Unix_error (error, _, _) -> failed (key ^ " " ^ path) error
  | Box_call.Failed (_, message) -> raise (Own (key ^ " " ^ path ^ ": " ^ message))

(* The descriptor of a file that gets its mode whatever the mask; the mask of a program that the
   stand-in becomes is left as it was. *)
let create path flags =
  let mask = Unix.umask 0 in
  Fun.protect ~finally:(fun () -> ignore (Unix.umask mask)) (fun () ->
    Unix.openfile path (Unix.O_WRONLY :: O_CREAT :: O_CLOEXEC :: flags) 0o644)

let write_once write path fd text =
  let written = Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> write fd text) in
  if written <> String.length text then raise (Own (path ^ ": short write"))

let one_write path fd text =
  write_once (fun fd text -> Unix.single_write_substring fd text 0 (String.length text)) path fd text

(* Unix.single_write_substring caps a call at 64 KiB, less than an argument record can hold. *)
external write_arguments : Unix.file_descr -> string -> int = "hlab_box_write_arguments"

(* One write at the end of the file. *)
let add_line path text = one_write path (create path [O_APPEND]) (text ^ "\n")

(* Whether this made the empty file: false when something has the name. *)
let make path =
  match create path [O_EXCL] with
  | fd -> Unix.close fd; true
  | exception Unix.Unix_error (EEXIST, _, _) -> false

(* Whoever waits for the file finds it whole: it is written beside and renamed. *)
let replace path text =
  let beside = path ^ "." ^ string_of_int (Unix.getpid ()) in
  one_write path (create beside [O_EXCL]) (text ^ "\n");
  Unix.rename beside path

let find key directories program =
  let candidate directory =
    let path = Filename.concat directory program in
    try
      if (Unix.LargeFile.stat path).st_kind <> S_REG then None
      else (Unix.access path [X_OK]; Some path)
    with
    | Unix.Unix_error ((EACCES | ELOOP | ENOENT | ENOTDIR), _, _) -> None
  in
  match line key program (fun () -> List.find_map candidate directories) with
  | Some path -> path
  | None ->
      raise (Own (Printf.sprintf "%s %s: not found in %s" key program (String.concat ":" directories)))

(* The status with which the stand-in ends. *)
let perform name given steps =
  let added = ref [] in
  let command program = program :: List.rev_append !added given in
  let exec program =
    try Unix.execv program (Array.of_list (command program))
    with Unix.Unix_error (error, _, _) -> failed program error
  in
  let run program =
    line "run" program (fun () ->
      (* A caller that ignores the end of its children would have it collected. *)
      Sys.set_signal Sys.sigchld Sys.Signal_default;
      let mask = Unix.umask 0 in
      ignore (Unix.umask mask);
      Box_process.wait
        (Box_process.spawn ~program (command program) ~input:Unix.stdin
            ~output:Unix.stdout ~error:Unix.stderr ~mask ~address_space:None ~data:None
            ~bindings:[]))
  in
  let rec from = function
    | [] -> None
    | step :: rest ->
        match step with
        | Exit status -> Some status
        | Exec program -> exec program
        | Exec_in (directories, program) -> exec (find "exec-in" directories program)
        | Comment -> from rest
        | Count path ->
            (try add_line path name with Unix.Unix_error (error, _, _) -> failed path error);
            from rest
        | Say text -> prerr_string (text ^ "\n"); flush stderr; from rest
        | Signal signal ->
            (* It is taken as by a program that neither ignores nor blocks it. *)
            if signal <> Sys.sigkill then Sys.set_signal signal Sys.Signal_default;
            ignore (Unix.sigprocmask SIG_UNBLOCK [signal]);
            Unix.kill (Unix.getpid ()) signal;
            from rest
        | Signal_parent (word, signal) ->
            line "signal-parent" word (fun () ->
              let parent = Unix.getppid () in
              (* Linux returns 0 when the parent is outside this PID namespace. *)
              if parent = 0 then failed ("signal-parent " ^ word) ESRCH;
              Unix.kill parent signal);
            from rest
        | Argument text -> added := text :: !added; from rest
        | Arguments path ->
            let text = String.concat "" (List.map (fun argument -> argument ^ "\n") given) in
            line "arguments" path (fun () ->
              write_once write_arguments ("arguments " ^ path) (create path [O_APPEND]) text);
            from rest
        | Mark path -> line "mark" path (fun () -> ignore (make path)); from rest
        | Wait (path, ms) ->
            let there () = Box_call.lstat path <> None in
            if not (line "wait" path (fun () -> Box_process.await ms there)) then
              raise (Own (Printf.sprintf "wait %s: not there after %d ms" path ms));
            from rest
        | Pid path ->
            line "pid" path (fun () -> replace path (string_of_int (Unix.getpid ())));
            from rest
        | Here file ->
            line "here" file (fun () ->
              let directory = Unix.getcwd () in
              replace (Filename.concat directory file) directory);
            from rest
        | Append (path, text) -> line "append" path (fun () -> add_line path text); from rest
        | Link (target, path) -> line "link" path (fun () -> Unix.symlink target path); from rest
        | Exchange (a, b) ->
            line "exchange" a (fun () -> Box_call.exchange (Box_call.last a) (Box_call.last b));
            from rest
        | Run program -> after_run rest program
        | Run_in (directories, program) -> after_run rest (find "run-in" directories program)
        | Block (condition, inner) ->
            let holds =
              match condition with
              | Given text -> List.mem text given
              | Once path -> line "once" path (fun () -> make path)
              | There path -> line "when-file" path (fun () -> Box_call.lstat path <> None)
            in
            match (if holds then from inner else None) with
            | Some status -> Some status
            | None -> from rest
  and after_run rest program =
    match run program with
    | Exited 0 -> from rest
    | Exited status -> Some status
    | Signaled number -> Some (128 + number)
  in
  (* A plan that was read ends with exec or exit. *)
  Option.get (from steps)

let run argv0 arguments =
  let name = Filename.basename argv0 in
  let plan = name ^ ".plan" in
  try
    let path = Filename.concat (Filename.dirname argv0) plan in
    let text =
      try
        let fd = Unix.openfile path [O_RDONLY; O_CLOEXEC] 0 in
        let input = Unix.in_channel_of_descr fd in
        Fun.protect ~finally:(fun () -> close_in input) (fun () -> In_channel.input_all input)
      with
      | Unix.Unix_error (error, _, _) -> raise (Own ("no plan: " ^ Unix.error_message error))
      | Sys_error message -> raise (Own ("no plan: " ^ message))
    in
    perform name arguments (parse plan text)
  with
  | Own reason -> Printf.eprintf "%s: %s\n%!" name reason; 125
  | Unix.Unix_error (error, call, _) ->
      Printf.eprintf "%s: %s: %s\n%!" name call (Unix.error_message error); 125
  | Sys_error message -> Printf.eprintf "%s: %s\n%!" name message; 125
