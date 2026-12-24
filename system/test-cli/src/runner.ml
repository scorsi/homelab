(* The runner ([system/test-runner/docs/runner.md]) with its backends: the list is the same as in
   [command.ml]. *)

let backends = [Test_backend_process.backend]

let () = Test_runner.main ~backends (List.tl (Array.to_list Sys.argv))
