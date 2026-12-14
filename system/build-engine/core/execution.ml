open Common

type code = Runner | Execution | Store | Corrupt
type failure = { code : code; message : string }
exception Failed of failure

let reject code message = raise (Failed {code; message})
let code_text = function Runner -> "runner" | Execution -> "execution" | Store -> "store" | Corrupt -> "corrupt"

let rec ensure_parent root = function
  | [] | [_] -> ()
  | component :: rest ->
      let dir = root / component in
      ignore (mkdir dir);
      ensure_parent dir rest

let check_paths files =
  let all = List.fold_left (fun seen (path, _, _) ->
      if not (relative path) || Set.mem path seen then reject Execution ("invalid or duplicate input " ^ path);
      Set.add path seen) Set.empty files in
  let rec check prefix = function
    | [] | [_] -> ()
    | part :: rest ->
        let parent = path prefix part in
        if Set.mem parent all then reject Execution ("input is also a parent directory: " ^ parent);
        check parent rest
  in
  Set.iter (fun path -> check "" (components path)) all

let materialize store work files =
  check_paths files;
  List.iter (fun (path, executable, reference) ->
      ensure_parent work (components path);
      let dest = work / path in
      Store.materialize store reference dest executable;
      Unix.chmod dest (if executable then 0o755 else 0o644)) files

let stderr_tail file =
  In_channel.with_open_bin file (fun channel ->
      let length = In_channel.length channel in
      let n = min length 65536L in
      In_channel.seek channel (Int64.sub length n);
      really_input_string channel (Int64.to_int n))

let rec wait pid =
  try snd (Unix.waitpid [] pid) with Unix.Unix_error (Unix.EINTR, _, _) -> wait pid

let spawn launcher argv environment ~work ~stdout ~stderr =
  let capture = [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL] in
  let pid =
    with_fd "/dev/null" [Unix.O_RDONLY] 0 (fun input ->
        with_fd stdout capture 0o600 (fun output ->
            with_fd stderr capture 0o600 (fun errors ->
                (* The build engine runs actions sequentially on its only thread.
                   create_process_env never calls back into OCaml in the child. *)
                let cwd = Unix.getcwd () in
                Unix.chdir work;
                match Unix.create_process_env launcher argv environment input output errors with
                | exception cause -> Unix.chdir cwd; raise cause
                | pid ->
                    (match Unix.chdir cwd with
                     | () -> pid
                     | exception cause -> ignore (wait pid); raise cause))))
  in
  match wait pid with
  | Unix.WEXITED 0 -> ()
  | status ->
      let text = match status with
        | Unix.WEXITED n -> Printf.sprintf "exited with status %d" n
        | Unix.WSIGNALED n | Unix.WSTOPPED n -> Printf.sprintf "terminated by signal %d" n
      in
      reject Execution (text ^ "\n" ^ stderr_tail stderr)

let perform store scratch launcher (action : Action.t) =
  let runner =
    try Store.hash_file launcher with Store.Error (_, msg) -> reject Runner msg
  in
  if not (Cas_ref.equal runner action.runner) then reject Runner ("launcher reference changed: " ^ launcher);
  let directory = Scratch.fresh_action scratch in
  let work = directory / "work" and out = directory / "out" in
  Unix.mkdir work 0o700;
  Unix.mkdir out 0o700;
  materialize store work (action.inputs @ action.consumed);
  let stdout = directory / "stdout" and stderr = directory / "stderr" in
  let env = List.map (fun (name, value) -> name ^ "=" ^ value) action.environment |> Array.of_list in
  spawn launcher (Array.of_list (launcher :: action.operation.argv)) env ~work ~stdout ~stderr;
  (* Legacy Rust tests still compile and run under one key. *)
  if action.operation.run_generated_program then
    spawn (directory / "test") [|"../test"|] env ~work ~stdout:(out / "stdout") ~stderr:(out / "stderr");
  let outputs = List.map (fun name ->
      let output = out / name in
      match stat_opt output with
      | Some st when st.st_kind = Unix.S_REG -> name, st.st_perm land 0o100 <> 0, output
      | _ -> reject Execution ("missing or non-regular declared output " ^ name))
      action.output_names in
  List.map (fun (name, executable, output) ->
      name, executable, Store.put_file store output) outputs

let append_trace fd line =
  let bytes = Bytes.of_string (line ^ "\n") in
  let rec append () =
    match Unix.single_write fd bytes 0 (Bytes.length bytes) with
    | n when n = Bytes.length bytes -> ()
    | _ -> fail "execution" "short trace write"
    | exception Unix.Unix_error (Unix.EINTR, _, _) -> append ()
  in append ()

let run ~store ~scratch ~trace ~launcher ~key action =
  let key = Action_key.hex key in
  with_fd trace [Unix.O_WRONLY; Unix.O_APPEND; Unix.O_CREAT] 0o600 (fun fd ->
      Scratch.with_action_lock scratch (fun () ->
          append_trace fd (Printf.sprintf "request %s %s" key action.Action.operation.command);
          let result =
            try Ok (perform store scratch launcher action) with
            | Failed err -> Error err
            | Error ("execution", message) -> Error {code = Execution; message}
            | Store.Error (status, message) -> Error {code = (if status = 3 then Corrupt else Store); message}
            | Unix.Unix_error (err, op, file) ->
                Error {code = Execution; message = Printf.sprintf "%s %s: %s" op file (Unix.error_message err)}
            | Sys_error message -> Error {code = Execution; message}
          in
          (* Record completion before unlocking, so a shared trace orders actions. *)
          (match result with
           | Ok _ -> append_trace fd ("result " ^ key ^ " ok")
           | Error err -> append_trace fd ("result " ^ key ^ " error " ^ code_text err.code));
          result))
