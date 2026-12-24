open Runner_test_support
module F = Fake_backend
module B = Test_backend

(* These are filesystem scripts for the shared fixtures, not a command
   interpreter. Only the roles used in the fake's conformance groups belong here. *)
let run = function
  | F.Run {root; command; _} ->
    let cwd = if command.directory = "." then root else root / command.directory in
    let succeeded ?stdout () = F.reply ?stdout (Ok (B.Exited 0)) in
    (match stat cwd with
     | Some {Unix.st_kind=Unix.S_DIR; st_perm; _} when st_perm land 0o100 <> 0 ->
       (match command.arguments with
        | [_; "list"; path] ->
          let listing = List.sort String.compare (names (cwd / path)) in
          succeeded ~stdout:(String.concat "" (List.map (fun entry -> entry ^ "\n") listing)) ()
        | [_; "mutate"] ->
          write (cwd / "new") "new bytes\n";
          write (cwd / "change") "changed\n";
          Unix.unlink (cwd / "remove");
          Unix.unlink (cwd / "replace");
          Unix.symlink "change" (cwd / "replace");
          succeeded ()
        | [_; "tree"] ->
          mkdir (cwd / "tree/sub");
          write (cwd / "tree/sub/item") "exported\n";
          Unix.chmod (cwd / "tree/sub/item") 0o700;
          Unix.symlink "../change" (cwd / "tree/link");
          Unix.symlink "change" (cwd / "file-link");
          Unix.symlink "tree" (cwd / "dir-link");
          succeeded ()
        | [_; "fifo"] -> Unix.mkfifo (cwd / "tree/pipe") 0o600; succeeded ()
        | [_; "write"; path; bytes] -> write (cwd / path) bytes; succeeded ()
        | _ :: "chmod" :: paths ->
          List.iter (fun path -> Unix.chmod (cwd / path) 0) paths;
          succeeded ()
        | [_; "restore"; path] -> Unix.chmod (cwd / path) 0o755; succeeded ()
        | _ :: "modes" :: paths ->
          let modes = List.map (fun path -> Printf.sprintf "%04o\n" (Unix.stat (cwd / path)).st_perm) paths in
          succeeded ~stdout:(String.concat "" modes) ()
        | arguments -> failwith ("unscripted conformance command: " ^ String.concat " " arguments))
     | _ -> F.reply (Error (B.Refused (Not_started "working directory is not accessible"))))
  | _ -> assert false

let () =
  temporary "fake-conformance" (fun work ->
    let run_directory = work / "run" in
    List.iter mkdir [run_directory / "work"; run_directory / "out"];
    let backend, _ = F.create {F.script with run} in
    let failures =
      Conformance.run backend
        ~groups:[Conformance.Start; Read_and_export; Time_and_loss]
        ~run_directory ~helper_executable:(Unix.realpath Sys.executable_name)
        ~hidden:[]
    in
    Printf.printf "%d conformance failures\n%!" failures;
    if failures <> 0 then exit 1)
