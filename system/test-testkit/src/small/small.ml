(* The suite `small` (docs/checks.md): no case is written yet. *)
let suite : Suite.t =
  { name = "small";
    arguments = ["TRACER"; "PROJECTS-TEST"; "REQUEST-TEST"; "PLAN-TEST"; "SOURCES"];
    cases = fun _ -> [] }
