(* A failure of the command line: [error CODE TEXT], with exit status 2 for [usage] and
   [config], and 1 for the others. *)
exception Error of string * string

let fail code fmt = Printf.ksprintf (fun message -> raise (Error (code, message))) fmt

let status code = if code = "usage" || code = "config" then 2 else 1

(* A closed pipe is an error of the write and not a signal. It is asked for when the command
   writes, and not when it starts: hlab-build would inherit it. *)
let without_signal () = Sys.set_signal Sys.sigpipe Sys.Signal_ignore

(* A diagnostic that nobody can read is lost: it changes no exit status. *)
let write text =
  without_signal ();
  try prerr_string text; flush stderr with Sys_error _ -> ()

let report code text =
  write ("error " ^ code ^ " " ^ String.concat "\\n" (String.split_on_char '\n' text) ^ "\n")
