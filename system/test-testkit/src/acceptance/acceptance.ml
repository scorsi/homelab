(* The suite `acceptance` (docs/checks.md): no case is written yet. *)
let suite : Suite.t =
  { name = "acceptance";
    arguments = ["HLAB-BUILD"; "HLAB-PACKAGE"; "TEST-COMMAND"; "TOOLCHAINS"; "CAS-TEST-TOOL";
                 "TRACER"; "WORKSPACE"];
    cases = fun _ -> [] }

(* The mode `checks proxy ARGUMENT...`; the exit status. Not written yet. *)
let proxy (_ : string list) =
  prerr_endline "checks: proxy is not written yet";
  1
