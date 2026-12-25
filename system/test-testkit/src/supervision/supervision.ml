(* The suite `supervision` (docs/checks.md): no case is written yet. *)
let suite : Suite.t =
  { name = "supervision";
    arguments = ["TRACER"; "DRIVER"];
    cases = fun _ -> [] }
