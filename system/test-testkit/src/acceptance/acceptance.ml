(* The suite `acceptance` (docs/checks.md): its cases and their order. *)

(* The order of the document. *)
let order =
  [ "usage"; "config"; "overlaps"; "work-directory"; "signals"; "planning"; "effects";
    "installed-evaluates"; "ordered-steps"; "fresh-environments"; "build-systemtest"; "capability";
    "corpus"; "cleanup"; "host-paths"; "reuse"; "materialization"; "output-copy"; "distribution" ]

(* The files of cases, each a list of a name and of what the case does once it is laid out.
   The ten cases of runs.ml are added here: [Contract.cases @ Runs.cases]. *)
let written : (string * (Frame.case -> unit)) list = Contract.cases

let suite : Suite.t =
  { name = "acceptance";
    arguments = ["HLAB-BUILD"; "HLAB-PACKAGE"; "TEST-COMMAND"; "TOOLCHAINS"; "CAS-TEST-TOOL";
                 "TRACER"; "WORKSPACE"];
    cases = fun arguments ->
      let inputs = Frame.inputs arguments in
      List.filter_map (fun name ->
        Option.map (fun check ->
          { Suite.name; run = fun ~shared:_ directory -> check (Frame.setup inputs directory) })
          (List.assoc_opt name written))
        order }

(* The mode of the proxy: docs/checks.md, "acceptance". *)
let proxy = Frame.proxy_main
