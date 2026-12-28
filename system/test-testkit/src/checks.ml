(* Each suite with the number of its cases (docs/checks.md, "The frame of a suite"). The number
   is written here and never computed: whoever adds or removes a case changes it. *)
let suites =
  [ Supervision.suite, 260; Passes.suite, 157; Isolation.suite, 264; Runner.suite, 22;
    Small.suite, 17; Acceptance.suite, 19; Tracing.suite, 13; Vectors.suite, 6;
    Readers.suite, 12; Labels.suite, 3 ]

(* Started under the name of the proxy, the program is the proxy of the acceptance harness
   (docs/checks.md, "acceptance"): the test command is given a program path and no word. *)
let () =
  let arguments = List.tl (Array.to_list Sys.argv) in
  exit
    (if Filename.basename Sys.argv.(0) = "hlab-build-proxy" then Acceptance.proxy arguments
     else Suite.main suites arguments)
