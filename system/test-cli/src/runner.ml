(* The runner ([system/test-runner/docs/runner.md]) with its backends. *)

let () = Test_runner.main ~backends:Backends.all (List.tl (Array.to_list Sys.argv))
