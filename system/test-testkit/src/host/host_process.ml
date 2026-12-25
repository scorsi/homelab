external entries : string -> string list = "hlab_testkit_entries"
external pidfd_open : int -> Unix.file_descr = "hlab_host_pidfd_open"
external pidfd_send_signal : Unix.file_descr -> int -> unit = "hlab_host_pidfd_send_signal"

type identity = { pid : int; start : int }

type t = {
  identity : identity;
  parent : int;
  group : int;
  session : int;
  name : string;
  state : char;
  ended : bool;
}

let path pid name = Printf.sprintf "/proc/%d/%s" pid name

(* The bytes of a file of /proc/PID, or nothing when the process is gone. *)
let contents pid name =
  match
    let fd = Unix.openfile (path pid name) [O_RDONLY; O_CLOEXEC] 0 in
    Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
      let bytes = Bytes.create 4096 and buffer = Buffer.create 4096 in
      let rec next () =
        match Unix.read fd bytes 0 (Bytes.length bytes) with
        | 0 -> Buffer.contents buffer
        | count -> Buffer.add_subbytes buffer bytes 0 count; next ()
        | exception Unix.Unix_error (EINTR, _, _) -> next ()
      in
      next ())
  with
  | text -> Some text
  | exception Unix.Unix_error ((ENOENT | ESRCH), _, _) -> None

(* PID (NAME) STATE PPID ...: the name may hold any byte, a parenthesis or a space included. *)
let parse pid text =
  let malformed () = failwith (Printf.sprintf "%s: malformed: %S" (path pid "stat") text) in
  match String.index_opt text '(', String.rindex_opt text ')' with
  | Some opening, Some closing when closing > opening ->
      let rest = String.sub text (closing + 1) (String.length text - closing - 1) in
      let fields = Array.of_list (String.split_on_char ' ' (String.trim rest)) in
      (* [fields] begins at field 3 of proc_pid_stat(5). *)
      let number field =
        if Array.length fields <= field - 3 then malformed ()
        else match int_of_string_opt fields.(field - 3) with Some n -> n | None -> malformed ()
      in
      if String.length fields.(0) <> 1 then malformed ();
      let state = fields.(0).[0] in
      { identity = { pid; start = number 22 }; parent = number 4; group = number 5;
        session = number 6; name = String.sub text (opening + 1) (closing - opening - 1); state;
        (* The first thread of a process may have ended while others run: it is then a zombie
           with threads, and the process lives. *)
        ended = (state = 'Z' || state = 'X') && number 20 <= 1 }
  | _ -> malformed ()

let read pid = Option.map (parse pid) (contents pid "stat")

let find identity =
  match read identity.pid with
  | Some found when found.identity = identity -> Some found
  | _ -> None

let lives identity = match find identity with Some found -> not found.ended | None -> false

let wait_end identity ~until =
  Host_clock.look ~every_ms:20 ~until (fun () -> if lives identity then None else Some ())

let is_number name = name <> "" && String.for_all (fun c -> c >= '0' && c <= '9') name

let all () =
  entries "/proc" |> List.filter is_number |> List.map int_of_string |> List.sort compare
  |> List.filter_map read

(* One listing. A parent that ended between two reads leaves a process whose parent is not in the
   table: it is read again, and has the parent that the kernel gave it. *)
let listing root =
  let table = Hashtbl.create 1024 in
  List.iter (fun found -> Hashtbl.replace table found.identity.pid found) (all ());
  let rec settle found =
    if found.parent <> 0 && not (Hashtbl.mem table found.parent) then begin
      match read found.identity.pid with
      | None -> Hashtbl.remove table found.identity.pid
      | Some again ->
          Hashtbl.replace table again.identity.pid again;
          if again.parent <> 0 && not (Hashtbl.mem table again.parent) then
            match read again.parent with
            | None -> settle again
            | Some parent -> Hashtbl.replace table parent.identity.pid parent; settle parent
    end
  in
  List.iter settle (List.of_seq (Hashtbl.to_seq_values table));
  (match Hashtbl.find_opt table root.pid with
   | Some found when found.identity = root -> ()
   | _ -> failwith (Printf.sprintf "process %d started %d does not exist" root.pid root.start));
  let by_parent = Hashtbl.create 1024 in
  Hashtbl.iter (fun _ found -> Hashtbl.add by_parent found.parent found) table;
  let rec below pid =
    List.concat_map (fun found -> found :: below found.identity.pid)
      (Hashtbl.find_all by_parent pid)
  in
  below root.pid |> List.filter (fun found -> not found.ended)
  |> List.sort (fun a b -> compare a.identity b.identity)

let descendants root =
  let identities = List.map (fun found -> (found.identity, found.parent)) in
  let rec agree previous remaining =
    let current = listing root in
    if identities current = identities previous then current
    else if remaining <= 0 && current <> [] then current
    else agree current (remaining - 1)
  in
  agree (listing root) 8

let children root = List.filter (fun found -> found.parent = root.pid) (descendants root)

let command_line identity =
  match contents identity.pid "cmdline" with
  | None | Some "" -> []
  | Some text ->
      (* The number may have been given again before the read. *)
      if find identity = None then []
      else
        let text =
          if String.ends_with ~suffix:"\000" text then String.sub text 0 (String.length text - 1)
          else text
        in
        String.split_on_char '\000' text

let describe found =
  let arguments =
    match command_line found.identity with
    | [] -> Printf.sprintf "[%s]" found.name
    | arguments -> String.concat " " (List.map (Printf.sprintf "%S") arguments)
  in
  Printf.sprintf "process %d started %d parent %d session %d state %c: %s" found.identity.pid
    found.identity.start found.parent found.session found.state arguments

type signalled = Sent | Ended | Another of identity

let signal identity signal =
  match pidfd_open identity.pid with
  | exception Unix.Unix_error (ESRCH, _, _) -> Ended
  | fd ->
      (* The descriptor is of the process that had the number when it was opened. The process of
         [identity] is older: if the number is still its own now, it was then. *)
      Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
        match read identity.pid with
        | None -> Ended
        | Some found when found.identity <> identity -> Another found.identity
        | Some { ended = true; _ } -> Ended
        | Some _ ->
            match pidfd_send_signal fd signal with
            | () -> Sent
            | exception Unix.Unix_error (ESRCH, _, _) -> Ended)
