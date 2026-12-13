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
let components = String.split_on_char '/'
let component x = x <> "" && x <> "." && x <> ".." && not (String.contains x '\000')
let relative x = String.is_valid_utf_8 x && List.for_all component (components x)
let token s =
  s <> "" && String.is_valid_utf_8 s &&
  not (String.exists (function ' ' | '\t' | '\r' | '\n' | '\000' -> true | _ -> false) s)
let name s =
  let lower = function 'a' .. 'z' -> true | _ -> false in
  String.length s <= 64 && s <> "" && lower s.[0] &&
  String.for_all (function '0' .. '9' | '-' -> true | c -> lower c) s
let label s = match String.split_on_char ':' s with
  | [p; t] when name p && name t -> Some (p, t)
  | _ -> None
let split_label s = Option.get (label s)
let pattern s =
  relative s && not (String.exists (function '?' | '[' | '{' -> true | _ -> false) s) &&
  List.for_all (fun c ->
      c = "**" ||
      let rec valid i =
        i + 1 >= String.length c || ((c.[i] <> '*' || c.[i+1] <> '*') && valid (i+1))
      in valid 0) (components s)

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
let new_file name bytes =
  with_fd name [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL] 0o600 (fun fd -> write fd bytes)
let mkdir name =
  try Unix.mkdir name 0o700; true
  with Unix.Unix_error (Unix.EEXIST, _, _) when (Unix.lstat name).st_kind = Unix.S_DIR -> false
let fsync_dir name = with_fd name [Unix.O_RDONLY] 0 Unix.fsync
let children dir =
  Sys.readdir dir |> Array.to_list |> List.filter ((<>) ".git") |> List.sort String.compare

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
