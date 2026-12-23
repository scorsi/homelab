let node_text node = Cas_ref.any_text (Cas_ref.Node node)

let write_lines packages last =
  Failure.without_signal ();
  try
    List.iter (fun (label, node) -> Printf.printf "package %s %s\n" label (node_text node)) packages;
    print_string (last ^ "\n");
    flush stdout
  with Sys_error message -> Failure.fail "system" "%s" message

let rec report : Candidate.failure -> int = function
  | Diagnostic diagnostic -> Failure.write (Package_host.render diagnostic); 1
  | Failed {code; message} -> Failure.report code message; Failure.status code
  | Unremoved {failure; message} ->
      let status = report failure in
      Failure.report "system" message;
      status

let candidate value labels =
  let configuration = Configuration.read (value "config") in
  let request = {
    Candidate.limits = configuration.limits;
    language_library = configuration.language_library;
    namespace_projects = configuration.namespace_projects;
    workspace = value "workspace"; revision = value "revision"; platform = value "platform";
    hlab_build = value "hlab-build"; build_config = value "build-config"; store = value "store";
    index = value "index"; scratch = value "scratch"; trace = value "trace"; work = value "work";
    labels;
  } in
  match Candidate.prepare request with
  | Ok prepared -> write_lines prepared.packages ("candidate " ^ node_text prepared.candidate); 0
  | Error failure -> report failure

let install store candidate root =
  match Installation.install ~store ~candidate ~root with
  | Ok installed -> write_lines installed.packages ("installed " ^ node_text installed.candidate); 0
  | Error failures ->
      List.iter (fun (failure : Installation.failure) -> Failure.report failure.code failure.message)
        failures;
      1

let () =
  let failed code message = Failure.report code message; Failure.status code in
  exit
    (try
       match Arguments.parse (List.tl (Array.to_list Sys.argv)) with
       | Candidate {value; labels} -> candidate value labels
       | Install {store; candidate; root} -> install store candidate root
     with
     | Failure.Error (code, message) -> failed code message
     | Unix.Unix_error (code, call, "") -> failed "system" (call ^ ": " ^ Unix.error_message code)
     | Unix.Unix_error (code, _, path) -> failed "system" (path ^ ": " ^ Unix.error_message code)
     | Out_of_memory -> failed "system" "out of memory"
     (* A defect of this program: it is no usage error, whose status an uncaught one would have. *)
     | defect -> failed "system" (Printexc.to_string defect))
