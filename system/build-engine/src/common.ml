module Map = Map.Make (String)
module Set = Set.Make (String)

exception Error of string * string
let fail code fmt = Printf.ksprintf (fun message -> raise (Error (code, message))) fmt
let report fmt = Printf.ksprintf (fun line -> Printf.printf "%s\n%!" line) fmt
let diagnostic code message =
  Printf.eprintf "error %s %s\n%!" code (String.concat "\\n" (String.split_on_char '\n' message))

let ( / ) = Filename.concat
let path root = function "" -> root | name -> root / name
let absolute p = p <> "" && p.[0] = '/' && not (String.contains p '\000')
let components = Lexical.components
let relative = Lexical.relative
let label s = match String.split_on_char ':' s with
  | [p; t] when Lexical.name p && Lexical.name t -> Some (p, t)
  | _ -> None
let split_label s = Option.get (label s)

let not_found = function Unix.ENOENT -> true | _ -> false
let stat_opt name =
  try Some (Unix.lstat name) with Unix.Unix_error (e, _, _) when not_found e -> None
let read file = In_channel.with_open_bin file In_channel.input_all
let with_fd name flags mode fn =
  let fd = Unix.openfile name (Unix.O_CLOEXEC :: flags) mode in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> fn fd)
let write fd data =
  let rec loop pos =
    if pos < String.length data then begin
      let n = Unix.write_substring fd data pos (String.length data - pos) in
      if n = 0 then fail "execution" "short write";
      loop (pos + n)
    end
  in loop 0
(* A file that could not be written whole or closed is removed: any error leaves no file. The
   failure of the close is reported under the name of the file. *)
let new_file name bytes =
  let fd = Unix.openfile name [Unix.O_CLOEXEC; Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL] 0o600 in
  let remove () = try Unix.unlink name with Unix.Unix_error _ -> () in
  (try write fd bytes with cause ->
     (try Unix.close fd with Unix.Unix_error _ -> ());
     remove ();
     raise cause);
  try Unix.close fd with Unix.Unix_error (code, operation, _) ->
    remove ();
    raise (Unix.Unix_error (code, operation, name))
let mkdir name =
  try Unix.mkdir name 0o700; true
  with Unix.Unix_error (Unix.EEXIST, _, _) when (Unix.lstat name).st_kind = Unix.S_DIR -> false
let fsync_dir name = with_fd name [Unix.O_RDONLY] 0 Unix.fsync
(* Declared here and not in Platform, which comes after this module in the bootstrap's order. *)
external open_directory : string -> Unix.file_descr = "dn_open_directory"
external directory_names : Unix.file_descr -> string list = "dn_directory_names"
(* Every name of a newly opened directory but . and .., or the error of the system under the name
   [dir]: Sys.readdir takes an error for the end and gives the names read so far. *)
let names_of dir fd =
  try directory_names fd with Unix.Unix_error (code, operation, _) ->
    raise (Unix.Unix_error (code, operation, dir))
let children dir =
  let fd = open_directory dir in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () -> names_of dir fd)
  |> List.filter ((<>) ".git") |> List.sort String.compare

let hex bytes =
  let digits = "0123456789abcdef" in
  String.init (String.length bytes * 2) (fun i ->
      let n = Char.code bytes.[i lsr 1] in digits.[if i mod 2 = 0 then n lsr 4 else n land 15])
let unhex text =
  let digit = function
    | '0' .. '9' as c -> Char.code c - 48
    | 'a' .. 'f' as c -> Char.code c - 87
    | _ -> raise Exit
  in
  if String.length text mod 2 <> 0 then raise Exit;
  String.init (String.length text lsr 1) (fun i ->
      Char.chr ((digit text.[2*i] lsl 4) lor digit text.[2*i+1]))
let decimal s = s <> "" && String.for_all (function '0' .. '9' -> true | _ -> false) s
