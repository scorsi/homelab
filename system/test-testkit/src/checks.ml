let suites =
  [ Supervision.suite; Passes.suite; Isolation.suite; Runner.suite; Small.suite;
    Acceptance.suite; Tracing.suite; Vectors.suite; Readers.suite ]

let () =
  exit
    (match List.tl (Array.to_list Sys.argv) with
     | "proxy" :: arguments -> Acceptance.proxy arguments
     | arguments -> Suite.main suites arguments)
