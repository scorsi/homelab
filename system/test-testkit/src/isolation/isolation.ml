(* The suite `isolation` (docs/checks.md): no case is written yet. *)
let suite : Suite.t =
  { name = "isolation";
    arguments = ["TRACER"; "ISOLATION-TEST"; "RELOCATABLE-PROBE"; "TOOLCHAINS"; "WORKSPACE"; "STORE"];
    cases = fun _ -> [] }
