(* The lines of the test command: test-cli/docs/cli.md, "Standard output and standard error"
   and "Errors and exit status". *)

type verb = Hit | Pass | Failure | Infrastructure_error | Timeout

type output =
  (* "VERB LABEL TEST KEY"; [test] without its escapes *)
  | Run of { verb : verb; label : string; test : string; key : string }
  (* "unavailable LABEL TEST KEY CAPABILITY" *)
  | Unavailable of { label : string; test : string; key : string; capability : string }
  (* a line that has not the form of a run: one of hlab-build or of hlab-package *)
  | Other of string

type diagnostic =
  (* "error test LABEL TEST: REASON": [test] without its escapes, [reason] as written *)
  | Run_error of { label : string; test : string; reason : string }
  (* "error CODE TEXT", the text as written; a refusal of planning is of the code "test" *)
  | Error_line of { code : string; text : string }
  (* any other line, as the further lines of the diagnostic of an evaluation *)
  | Other_line of string

(* The lines of a standard output, in order; [Error] for bytes that do not end with LF. Every
   line that has the form of a run is given as one, a line of the build engine included
   ("hit LABEL ACTION KEY"): whoever reads keeps the labels and tests that it asked for. *)
val output : string -> (output list, string) result

(* A standard output, split at its line `planned N`. *)
type request = {
  programs : string list;  (* the whole lines before it *)
  unended : string;  (* what a program left without an end just before it, or "" *)
  planned : int option;  (* N; [None] when there is no such line *)
  runs : output list;  (* the lines after it, each of a run *)
}

(* [request ~status bytes] reads the standard output of a request that ended with this status.
   [Error] for a line after `planned N` that is of no run, for more of them than N and, with the
   status 0, for anything but N runs, one at least, each a hit or a pass. *)
val request : status:int -> string -> (request, string) result

(* The lines of a standard error, in order; [Error] for bytes that do not end with LF. *)
val diagnostics : string -> (diagnostic list, string) result
