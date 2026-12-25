(* The suite `supervision` (docs/checks.md): what test-engine/docs/runs.md says of a test run, its
   processes and its directories, judged from outside. The product is the driver, which makes one
   operation between two marks on its standard output; each case starts it under the tracer, or
   without it where a tracer would change what is shown. *)

let tools ~tracer ~tables ~driver : Supervision_tools.t =
  let read name = Sites.read ~tables ~name in
  let own = List.map (fun phase -> (phase, read phase)) ["run"; "acquire"; "prepare"; "wait"] in
  let remove = read "remove" in
  let by_phase = own @ List.map (fun phase -> (phase, remove)) ["remove"; "wide"; "reopen"] in
  { tracer; driver; outside = Sites.read_outside ~tables;
    table = fun phase -> List.assoc phase by_phase }

let phase tools name : Suite.case list =
  [
    { name = Printf.sprintf "trace the %s fixture" name;
      run = fun ~shared _ -> Supervision_phases.fixture tools ~shared name };
    { name = Printf.sprintf "%s trace agrees call by call with runs.md" name;
      run = fun ~shared _ -> ignore (Supervision_phases.baseline tools ~shared name) };
  ]

let cases = function
  | [tracer; tables; driver] ->
      let tools = tools ~tracer ~tables ~driver in
      List.map Supervision_tools.judged
        (Supervision_cases.live tools
         @ List.concat_map (phase tools) Supervision_phases.names
         @ Supervision_matrix.faults tools
         @ Supervision_matrix.kills tools
         @ Supervision_cases.waits tools
         @ Supervision_cases.deadlines tools
         @ Supervision_cases.others tools)
  | _ -> invalid_arg "supervision: three arguments"

let suite : Suite.t =
  { name = "supervision"; arguments = ["TRACER"; "TABLES"; "DRIVER"]; cases }
