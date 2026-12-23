(* A failure of the command line: [error CODE TEXT], with exit status 2 for [usage] and
   [config], and 1 for the others. *)
exception Error of string * string

let fail code fmt = Printf.ksprintf (fun message -> raise (Error (code, message))) fmt

let status code = if code = "usage" || code = "config" then 2 else 1

let report code text =
  prerr_string ("error " ^ code ^ " " ^ String.concat "\\n" (String.split_on_char '\n' text) ^ "\n");
  flush stderr
