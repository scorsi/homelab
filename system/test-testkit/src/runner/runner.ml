(* The suite `runner` (docs/checks.md): no case is written yet. *)
let suite : Suite.t =
  { name = "runner";
    arguments = ["TRACER"; "RUNNER-TEST"];
    cases = fun _ -> [] }
