(* The test command ([docs/cli.md]): step 1 of a request, then [Test_request.run]. *)

let declaration (run : Test_plan.declaration) =
  let {Test_file.depth; memory_bytes; processor_ms} = run.limits in
  Test_declaration.print {
    backend = run.backend; environments = run.environments; grace_ms = run.grace_ms;
    limits = {depth; memory_bytes; processor_ms}; namespace = run.namespace;
    scenario = run.scenario; soft_deadline_ms = run.soft_deadline_ms; test = run.test;
  }

let runner = {
  Test_plan.interface = Test_native.interface;
  handed = ["log"; "clock"];
  backends =
    List.map (fun (backend : Test_backend.t) -> backend.name, backend.capability) Backends.all;
  declaration;
  host_paths = Test_declaration.print_host_paths;
  module_path = Test_declaration.module_path;
}

(* A diagnostic that nobody can read is lost: it changes no exit status. *)
let refuse code message =
  (try
     prerr_string
       (Test_projects.render {code; file = None; location = None; message; chain = []});
     flush stderr
   with Sys_error _ -> ());
  match code with "usage" | "config" -> 2 | _ -> 1

let run arguments =
  match Arguments.parse arguments with
  | Error message -> refuse "usage" message
  | Ok ({config; request; places; labels} as given) ->
      match Configuration.read config with
      | Error message -> refuse "config" message
      | Ok configuration ->
          match Arguments.check_places given with
          | Error message -> refuse "usage" message
          | Ok () -> Test_request.run ~runner configuration request places labels

let () =
  (* An ignored one, inherited from the caller, would make every wait fail. *)
  Sys.set_signal Sys.sigchld Sys.Signal_default;
  (* A closed pipe is an error of the write and not the end of the command. A handler, where an
     ignored signal would stay ignored in hlab-build and hlab-package: execve resets a handler. *)
  Sys.set_signal Sys.sigpipe (Sys.Signal_handle ignore);
  exit
    (try run (List.tl (Array.to_list Sys.argv)) with
     | Unix.Unix_error (code, _, _) -> refuse "system" (Unix.error_message code)
     | Out_of_memory -> refuse "system" "out of memory"
     (* A defect of this program: it is no usage error, whose status an uncaught one would have. *)
     | defect -> refuse "system" (Printexc.to_string defect))
