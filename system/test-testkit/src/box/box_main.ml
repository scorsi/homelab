(* The command line was wrong: nothing was done. *)
exception Usage

let digits base text =
  text <> "" && String.for_all (fun c -> c >= '0' && c < Char.chr (Char.code '0' + base)) text

let count text =
  match int_of_string_opt text with
  | Some count when digits 10 text && count >= 1 -> count
  | _ -> raise Usage

let permissions text =
  let length = String.length text in
  if (length = 3 || length = 4) && digits 8 text then int_of_string ("0o" ^ text) else raise Usage

(* A verb: its name, its arguments as its line shows them, and what reads them and gives what is
   to be done, so that a wrong line is refused before anything. *)
let verbs : (string * string * (string list -> unit -> unit)) list =
  let one f = function [a] -> fun () -> f a | _ -> raise Usage in
  let two f = function [a; b] -> fun () -> f a b | _ -> raise Usage in
  let several f = function [] -> raise Usage | paths -> fun () -> List.iter f paths in
  [ "write", "PATH TEXT", two Box_files.write;
    "append", "PATH TEXT COUNT",
    (function
      | [path; text; times] ->
          let times = count times in
          fun () -> Box_files.append path text times
      | _ -> raise Usage);
    "mkdir", "PATH...", several Box_files.mkdir;
    "copy", "FROM TO", two Box_files.copy;
    "overlay", "FROM TO", two Box_files.overlay;
    "rename", "FROM TO", two Box_files.rename;
    "remove", "PATH...", several Box_files.remove;
    "link", "TARGET PATH", two Box_files.link;
    "fifo", "PATH", one Box_files.fifo;
    "mode", "MODE PATH",
    (function
      | [mode; path] ->
          let mode = permissions mode in
          fun () -> Box_files.mode mode path
      | _ -> raise Usage);
    "root", "", (function [] -> Box_look.root | _ -> raise Usage);
    "list", "PATH...", several Box_look.list;
    "same-tree", "A B", two Box_look.same_tree ]

let usage line = Printf.eprintf "box: usage: %s\n%!" line; 2

let run verb action =
  let failed path message =
    (* What was printed comes before the diagnostic. *)
    (try flush stdout with Sys_error _ -> ());
    Printf.eprintf "box: %s %s: %s\n%!" verb path message;
    1
  in
  (* The modes of what is created are those that are asked for. *)
  ignore (Unix.umask 0);
  match action (); flush stdout with
  | () -> 0
  | exception Box_call.Failed (path, message) -> failed path message
  | exception Sys_error message -> failed "standard output" message

let main argv =
  match Array.to_list argv with
  | [] -> usage "box VERB ARGUMENT..."
  | program :: arguments when Filename.basename program <> "box" ->
      Box_plan.run program arguments
  | _ :: [] -> usage "box VERB ARGUMENT..."
  | _ :: verb :: arguments ->
      match List.find_opt (fun (name, _, _) -> name = verb) verbs with
      | None -> usage "box VERB ARGUMENT..."
      | Some (_, shape, read) ->
          match read arguments with
          | action -> run verb action
          | exception Usage ->
              usage (String.concat " " (List.filter (( <> ) "") ["box"; verb; shape]))
