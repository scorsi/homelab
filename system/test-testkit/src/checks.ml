let suites =
  [ Supervision.suite; Passes.suite; Isolation.suite; Runner.suite; Small.suite;
    Acceptance.suite; Tracing.suite; Vectors.suite; Readers.suite; Labels.suite ]

(* Started under the name of the proxy, the program is the proxy of the acceptance harness
   (docs/checks.md, "acceptance"): the test command is given a program path and no word. *)
let () =
  let arguments = List.tl (Array.to_list Sys.argv) in
  exit
    (if Filename.basename Sys.argv.(0) = "hlab-build-proxy" then Acceptance.proxy arguments
     else Suite.main suites arguments)
