type t = { user : string; pid : string; ipc : string; mnt : string }
type reading = Namespaces of t | Ended | Refused

let read_at directory =
  let link name = Unix.readlink (Printf.sprintf "/proc/%s/ns/%s" directory name) in
  let user = link "user" in
  let pid = link "pid" in
  let ipc = link "ipc" in
  let mnt = link "mnt" in
  { user; pid; ipc; mnt }

let read (identity : Host_process.identity) =
  match read_at (string_of_int identity.pid) with
  | found -> if Host_process.find identity = None then Ended else Namespaces found
  | exception Unix.Unix_error ((ENOENT | ESRCH), _, _) -> Ended
  | exception Unix.Unix_error ((EACCES | EPERM), _, _) ->
      if Host_process.lives identity then Refused else Ended

let own () = read_at "self"
let names { user; pid; ipc; mnt } = [user; pid; ipc; mnt]

let foreign found =
  let own = names (own ()) in
  List.filter (fun name -> not (List.mem name own)) (names found)

let members wanted =
  List.filter_map (fun (found : Host_process.t) ->
    if found.ended then None
    else
      match read found.identity with
      | Ended | Refused -> None
      | Namespaces its ->
          match List.filter (fun name -> List.mem name wanted) (names its) with
          | [] -> None
          | shared -> Some (found, shared))
    (Host_process.all ())
