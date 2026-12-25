(* The tool: the store objects of the package manager, read and written by a second hand from
   package-manager/docs/formats.md. This is its command line; each verb is a module of tool/, and
   so is the engine that it stands for when it is started under that name. *)

let usage () =
  prerr_string
    "tool node CAS-TEST-TOOL STORE REF\n\
     tool candidate CAS-TEST-TOOL STORE CASE REF [REF]\n\
     tool vectors CAS-TEST-TOOL DIRECTORY\n";
  exit 2

let reference text =
  match Layout.reference_of_text text with Some reference -> reference | None -> usage ()

let run = function
  | [ "node"; tool; store; node ] -> Node.print tool store (reference node)
  | "candidate" :: tool :: store :: case :: references -> (
      match Candidate.find case (List.map reference references) with
      | Some packages -> Candidate.write tool store packages
      | None -> usage ())
  | [ "vectors"; tool; directory ] -> Vectors.write tool directory
  | _ -> usage ()

let refuse reason =
  prerr_endline ("tool: " ^ reason);
  exit 1

let () =
  (* A test tool that ends before it has read its input is a failed write, not a signal. *)
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let arguments = List.tl (Array.to_list Sys.argv) in
  if Filename.basename Sys.argv.(0) = Engine.name then exit (Engine.run Sys.argv.(0) arguments);
  try
    run arguments;
    flush stdout
  with
  | Store_tool.Failed reason -> refuse reason
  | Unix.Unix_error (error, call, argument) ->
      let place = if argument = "" then call else argument in
      refuse (place ^ ": " ^ Unix.error_message error)
  | Sys_error reason -> refuse reason
