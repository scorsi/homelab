(* The lines of the test command: test-cli/docs/cli.md, "Standard output and standard error"
   and "Errors and exit status". *)

type verb = Hit | Pass | Failure | Infrastructure_error | Timeout

type output =
  (* "VERB LABEL TEST KEY"; [test] without its escapes *)
  | Run of { verb : verb; label : string; test : string; key : string }
  (* "unavailable LABEL TEST KEY CAPABILITY" *)
  | Unavailable of { label : string; test : string; key : string; capability : string }
  (* a line of hlab-build or of hlab-package: it starts with no verb of a run *)
  | Other of string

type diagnostic =
  (* "error test LABEL TEST: REASON": [test] without its escapes, [reason] as written *)
  | Run_error of { label : string; test : string; reason : string }
  (* "error CODE TEXT", the text as written; a refusal of planning is of the code "test" *)
  | Error_line of { code : string; text : string }
  (* any other line, as the further lines of the diagnostic of an evaluation *)
  | Other_line of string

(* The lines of a standard output, in order; [Error "line N: ..."] for a line that starts with
   a verb and is not the line of a run, or for bytes that do not end with LF. *)
val output : string -> (output list, string) result

(* The lines of a standard error, in order; [Error] for bytes that do not end with LF. *)
val diagnostics : string -> (diagnostic list, string) result
