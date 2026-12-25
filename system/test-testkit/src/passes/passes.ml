(* The suite `passes` (docs/checks.md): no case is written yet. *)
let suite : Suite.t =
  { name = "passes";
    arguments = ["TRACER"; "PROBE"; "CAS-TEST-TOOL"];
    cases = fun _ -> [] }
