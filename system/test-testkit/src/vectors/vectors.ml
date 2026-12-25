(* The suite `vectors` (docs/checks.md): no case is written yet. *)
let suite : Suite.t =
  { name = "vectors";
    arguments = ["CAS-TEST-TOOL"; "SOURCES"];
    cases = fun _ -> [] }
