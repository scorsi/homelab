(* The command line was wrong: nothing was done. *)
exception Usage

let digits base text =
  text <> "" && String.for_all (fun c -> c >= '0' && c < Char.chr (Char.code '0' + base)) text

let count text =
  match int_of_string_opt text with
  | Some count when digits 10 text && count >= 1 -> count
  | _ -> raise Usage

(* A number of milliseconds, from 1. *)
let milliseconds = count

let number text =
  match int_of_string_opt text with
  | Some number when digits 10 text -> number
  | _ -> raise Usage

let size text =
  match Int64.of_string_opt text with
  | Some size when digits 10 text -> size
  | _ -> raise Usage

let signal = function
  | "SIGTERM" -> Sys.sigterm
  | "SIGKILL" -> Sys.sigkill
  | _ -> raise Usage

(* The bytes that pairs of hexadecimal digits name, of either case. *)
let bytes hex =
  let digit = function
    | '0' .. '9' as c -> Char.code c - Char.code '0'
    | 'a' .. 'f' as c -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' as c -> Char.code c - Char.code 'A' + 10
    | _ -> raise Usage
  in
  if String.length hex mod 2 <> 0 then raise Usage;
  String.init (String.length hex / 2) (fun i ->
    Char.chr ((digit hex.[2 * i] * 16) + digit hex.[(2 * i) + 1]))

let permissions text =
  let length = String.length text in
  if (length = 3 || length = 4) && digits 8 text then int_of_string ("0o" ^ text) else raise Usage

(* A verb: its name, its arguments as its line shows them, and what reads them and gives what is
   to be done, so that a wrong line is refused before anything. *)
let verbs : (string * string * (string list -> Box_programs.t -> unit)) list =
  let one f = function [a] -> fun _ -> f a | _ -> raise Usage in
  let two f = function [a; b] -> fun _ -> f a b | _ -> raise Usage in
  let several f = function [] -> raise Usage | paths -> fun _ -> List.iter f paths in
  let start output = function
    | name :: "--" :: (_ :: _ as command) ->
        fun programs -> Box_programs.start programs ~output name command
    | _ -> raise Usage
  in
  [ "write", "PATH TEXT", two Box_files.write;
    "append", "PATH TEXT COUNT",
    (function
      | [path; text; times] ->
          let times = count times in
          fun _ -> Box_files.append path text times
      | _ -> raise Usage);
    "write-bytes", "PATH HEX",
    (function
      | [path; hex] ->
          let text = bytes hex in
          fun _ -> Box_files.write path text
      | _ -> raise Usage);
    "append-bytes", "PATH HEX COUNT",
    (function
      | [path; hex; times] ->
          let text = bytes hex and times = count times in
          fun _ -> Box_files.append path text times
      | _ -> raise Usage);
    "patch", "PATH OFFSET HEX",
    (function
      | [path; offset; hex] ->
          let offset = size offset and text = bytes hex in
          fun _ -> Box_files.patch path offset text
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
          fun _ -> Box_files.mode mode path
      | _ -> raise Usage);
    "resize", "PATH SIZE",
    (function
      | [path; bytes] ->
          let bytes = size bytes in
          fun _ -> Box_files.resize path bytes
      | _ -> raise Usage);
    "replace", "FROM TO", two Box_files.replace;
    "root", "", (function [] -> (fun _ -> Box_look.root ()) | _ -> raise Usage);
    "list", "PATH...", several Box_look.list;
    "modes", "PATH...", several Box_look.modes;
    "same-tree", "A B", two Box_look.same_tree;
    "alive", "FILE", one Box_look.alive;
    "start", "NAME -- PROGRAM ARGUMENT...", start Box_programs.File;
    "start-blocked", "NAME -- PROGRAM ARGUMENT...", start Box_programs.Blocked;
    "start-full", "NAME -- PROGRAM ARGUMENT...", start Box_programs.Full;
    "start-closed", "NAME -- PROGRAM ARGUMENT...", start Box_programs.Closed;
    "bound", "FROM ONTO",
    (function [source; target] -> fun programs -> Box_programs.bound programs source target
      | _ -> raise Usage);
    "pause", "MICROSECONDS",
    (function
      | [microseconds] ->
          let microseconds = count microseconds in
          if microseconds > 10_000_000 then raise Usage;
          fun _ -> Box_process.pause microseconds
      | _ -> raise Usage);
    "mask", "MODE",
    (function
      | [mode] ->
          let mode = permissions mode in
          fun programs -> Box_programs.set_mask programs mode
      | _ -> raise Usage);
    "drain", "NAME",
    (function [name] -> fun programs -> Box_programs.drain programs name | _ -> raise Usage);
    "wait", "NAME MS",
    (function
      | [name; ms] ->
          let ms = milliseconds ms in
          fun programs -> Box_programs.wait programs name ms
      | _ -> raise Usage);
    "run", "NAME MS -- PROGRAM ARGUMENT...",
    (function
      | name :: ms :: "--" :: (_ :: _ as command) ->
          let ms = milliseconds ms in
          fun programs ->
            Box_programs.start programs ~output:Box_programs.File name command;
            Box_programs.wait programs name ms
      | _ -> raise Usage);
    "signal", "NAME SIGNAL",
    (function
      | [name; word] ->
          let signal = signal word in
          fun programs -> Box_programs.signal programs name signal
      | _ -> raise Usage);
    "await-file", "PATH MS",
    (function
      | [path; ms] ->
          let ms = milliseconds ms in
          fun _ -> Box_programs.await_file path ms
      | _ -> raise Usage);
    "await-blocked", "NAME MS",
    (function
      | [name; ms] ->
          let ms = milliseconds ms in
          fun programs -> Box_programs.await_blocked programs name ms
      | _ -> raise Usage);
    "limit-address-space", "BYTES",
    (function
      | [bytes] ->
          let bytes = number bytes in
          fun programs -> Box_programs.limit_address_space programs bytes
      | _ -> raise Usage);
    "limit-data", "BYTES",
    (function
      | [bytes] ->
          let bytes = number bytes in
          fun programs -> Box_programs.limit_data programs bytes
      | _ -> raise Usage) ]

let usage line = Printf.eprintf "box: usage: %s\n%!" line; 2
let no_verb = "box VERB ARGUMENT..."

(* The arguments of each verb: ";" alone ends one. *)
let split arguments =
  let verb, rest =
    List.fold_right (fun argument (verb, rest) ->
      if argument = ";" then [], verb :: rest else argument :: verb, rest)
      arguments ([], [])
  in
  verb :: rest

(* What the verb does, with its name, or the usage line that refuses it. *)
let read = function
  | [] -> Error no_verb
  | verb :: arguments ->
      match List.find_opt (fun (name, _, _) -> name = verb) verbs with
      | None -> Error no_verb
      | Some (_, shape, reader) ->
          match reader arguments with
          | action -> Ok (verb, action)
          | exception Usage ->
              Error (String.concat " " (List.filter (( <> ) "") ["box"; verb; shape]))

let perform programs (verb, action) =
  let failed verb path message =
    (* What was printed comes before the diagnostic. *)
    (try flush stdout with Sys_error _ -> ());
    Printf.eprintf "box: %s %s: %s\n%!" verb path message;
    false
  in
  match action programs; flush stdout with
  | () -> true
  | exception Box_call.Failed (path, message) -> failed verb path message
  | exception Box_call.Failed_as (verb, path, message) -> failed verb path message
  | exception Unix.Unix_error (error, call, _) -> failed verb call (Unix.error_message error)
  | exception Sys_error message -> failed verb "standard output" message

let run arguments =
  let lines = List.map read (split arguments) in
  match List.find_map (function Error line -> Some line | Ok _ -> None) lines with
  | Some line -> usage line
  | None ->
      (* The modes of what is created are those that are asked for; a program that is started
         has the mask that the box was given. *)
      let programs = Box_programs.create ~mask:(Unix.umask 0) in
      Fun.protect ~finally:(fun () -> Box_programs.finish programs) (fun () ->
        if List.for_all (perform programs) (List.map Result.get_ok lines) then 0 else 1)

let main argv =
  match Array.to_list argv with
  | [] -> usage no_verb
  | program :: arguments when Filename.basename program <> "box" ->
      Box_plan.run program arguments
  | _ :: arguments -> run arguments
