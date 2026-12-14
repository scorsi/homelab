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

let spawn program argv environment ~work ~stdin ~stdout ~stderr =
  let capture = [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL] in
  let pid =
    with_fd stdin [Unix.O_RDONLY] 0 (fun input ->
        with_fd stdout capture 0o600 (fun output ->
            with_fd stderr capture 0o600 (fun errors ->
                (* The build engine runs actions sequentially on its only thread.
                   create_process_env never calls back into OCaml in the child. *)
                let cwd = Unix.getcwd () in
                Unix.chdir work;
                match Unix.create_process_env program argv environment input output errors with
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

let verify_runner launcher expected =
  let runner =
    try Store.hash_file launcher with Store.Error (_, msg) -> reject Runner msg
  in
  if not (Cas_ref.equal runner expected) then reject Runner ("launcher reference changed: " ^ launcher)

let perform store scratch launcher (action : Action.t) =
  verify_runner launcher action.runner;
  let directory = Scratch.fresh_action scratch in
  let action_path path =
    if not (relative path) then reject Execution ("invalid action path " ^ path);
    directory / path
  in
  let work = directory / "work" in
  Unix.mkdir work 0o700;
  Unix.mkdir (directory / "out") 0o700;
  let files = action.inputs @ action.consumed in
  materialize store work files;
  let env = List.map (fun (name, value) -> name ^ "=" ^ value) action.environment |> Array.of_list in
  List.iteri (fun i (step : Action.step) ->
      let program, argv0 = match step.program with
        | Launcher ->
            if i <> 0 then verify_runner launcher action.runner;
            launcher, launcher
        | Produced {path; argv0} ->
            let program = action_path path in
            let invalid () = reject Execution ("not a program produced by an earlier step: " ^ path) in
            if i = 0 || List.exists (fun (input, _, _) -> path = "work/" ^ input) files then invalid ();
            (match stat_opt program with
             | None -> () (* Preserve the process error if the program is missing. *)
             | Some st when st.st_kind = Unix.S_REG && Unix.realpath program = program -> ()
             | Some _ -> invalid ());
            program, argv0
      in
      let work = if step.cwd = "." then directory else action_path step.cwd in
      let stdin = match step.stdin with Null -> "/dev/null" | From_file path -> action_path path in
      let stdout = action_path step.stdout and stderr = action_path step.stderr in
      spawn program (Array.of_list (argv0 :: step.argv)) env ~work ~stdin ~stdout ~stderr)
    action.operation.steps;
  let outputs = List.map (fun ((spec : Artifact.spec), path) ->
      let name = spec.name and output = action_path path in
      match stat_opt output with
      | Some st when st.st_kind = Unix.S_REG -> name, st.st_perm land 0o100 <> 0, output
      | _ -> reject Execution ("missing or non-regular declared output " ^ name))
      action.operation.outputs in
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
          append_trace fd (Printf.sprintf "request %s %s" key action.Action.operation.trace_name);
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
