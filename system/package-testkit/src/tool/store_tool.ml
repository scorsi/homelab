(* The store's test tool, started for what needs the store's own code: an object read and
   verified, and a hash. *)

exception Failed of string

let failed format = Printf.ksprintf (fun reason -> raise (Failed reason)) format

(* A program without a slash would be looked for in PATH: it is a path here. *)
let program path = if String.contains path '/' then path else "./" ^ path

(* The standard output of the test tool, given [input]. It answers only after its input has
   ended, so that writing all of it first cannot block on the answer. *)
let answer tool arguments input =
  let source, feed = Unix.pipe ~cloexec:true () in
  let result, sink = Unix.pipe ~cloexec:true () in
  let tool = program tool in
  let pid =
    Unix.create_process_env tool (Array.of_list (tool :: arguments)) [||] source sink Unix.stderr
  in
  Unix.close source;
  Unix.close sink;
  let fed =
    match Unix.write_substring feed input 0 (String.length input) with
    | _ -> true
    | exception Unix.Unix_error (EPIPE, _, _) -> false
  in
  Unix.close feed;
  let channel = Unix.in_channel_of_descr result in
  let output = In_channel.input_all channel in
  close_in channel;
  match snd (Unix.waitpid [] pid) with
  | WEXITED 0 when fed -> output
  | WEXITED 0 -> failed "%s %s did not read its input" tool (List.hd arguments)
  | WEXITED status -> failed "%s %s exited with status %d" tool (List.hd arguments) status
  | WSIGNALED _ | WSTOPPED _ -> failed "%s %s was killed" tool (List.hd arguments)

(* The canonical bytes of an object, which the test tool has verified. *)
let read tool store reference =
  answer tool [ "read"; store; Layout.reference_text reference ] ""

(* The reference of the object of [kind] with these canonical bytes. *)
let reference_of tool kind bytes : Layout.reference =
  let printed = answer tool [ "hash-blob" ] bytes in
  let digest =
    if String.length printed = 68 && String.starts_with ~prefix:"b3:" printed && printed.[67] = '\n'
    then String.sub printed 3 64
    else ""
  in
  if not (Layout.is_digest digest) then failed "%s hash-blob printed no id" tool;
  { kind; size = Int64.of_int (String.length bytes); digest }

(* A new file with these bytes and this mode, whatever the umask is. *)
let create_file path mode bytes =
  let file = Unix.openfile path [ O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC ] 0o600 in
  try
    ignore (Unix.write_substring file bytes 0 (String.length bytes));
    Unix.fchmod file mode;
    Unix.close file
  with error ->
    Unix.unlink path;
    raise error
