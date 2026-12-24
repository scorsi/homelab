open Runner_test_support
open Test_backend

type call =
  | Open of context
  | Start of { name : string; directories : (string * string) list; root : string; until : float }
  | Run of { root : string; command : command; stdout : Unix.file_descr;
             stderr : Unix.file_descr; until : float }
  | Read of { root : string; path : string; max : int; until : float }
  | Export of { root : string; path : string; into : string; until : float }
  | Stop of { root : string; until : float }

type command_reply = {
  stdout_bytes : string;
  stderr_bytes : string;
  finish : unit -> (ending, failure) result;
}

let reply ?(stdout = "") ?(stderr = "") result =
  { stdout_bytes = stdout; stderr_bytes = stderr; finish = (fun () -> result) }

type script = {
  open_ : context -> (unit, string) result;
  start : call -> (unit -> (unit, failure) result) -> (unit, failure) result;
  run : call -> command_reply;
  read : call -> (unit -> (string, failure) result) -> (string, failure) result;
  export : call -> (unit -> (unit, failure) result) -> (unit, failure) result;
  stop : call -> (unit -> (unit, failure) result) -> (unit, failure) result;
}

let script =
  { open_ = (fun _ -> Ok ());
    start = (fun _ proceed -> proceed ());
    run = (fun _ -> failwith "unscripted fake command");
    read = (fun _ proceed -> proceed ());
    export = (fun _ proceed -> proceed ());
    stop = (fun _ proceed -> proceed ()) }

exception Unsupported_entry of string
exception Access_closed of string
exception Collision of string
exception Deadline

let check_time until = if now () >= until then raise Deadline
let permits bits { Unix.st_perm; _ } = st_perm land bits = bits

let rec copy ~until ~entry source destination =
  check_time until;
  let info = Unix.lstat source in
  match info.Unix.st_kind with
  | Unix.S_DIR ->
    if not (permits 0o500 info) then raise (Access_closed entry);
    Unix.mkdir destination 0o700;
    List.iter (fun name ->
      copy ~until ~entry:(if entry = "." then name else entry / name)
        (source / name) (destination / name)) (names source)
  | Unix.S_REG ->
    if not (permits 0o400 info) then raise (Access_closed entry);
    write destination (read source);
    Unix.chmod destination (0o600 lor (info.Unix.st_perm land 0o111))
  | Unix.S_LNK -> Unix.symlink (Unix.readlink source) destination
  | _ -> raise (Unsupported_entry entry)

(* Inspect every component, without following a symbolic link. *)
type entry = Missing | Link | Closed | Found of Unix.stats

let rec lookup root = function
  | [] -> (match stat root with None -> Missing | Some info -> Found info)
  | name :: rest ->
    match stat root with
    | Some ({ Unix.st_kind = Unix.S_DIR; _ } as info) ->
      if permits 0o100 info then lookup (root / name) rest else Closed
    | Some { Unix.st_kind = Unix.S_LNK; _ } -> Link
    | Some _ -> Missing
    | None -> Missing

let components path = if path = "." then [] else String.split_on_char '/' path
let read_file root path max =
  match lookup root (components path) with
  | Missing -> Error (Refused No_file)
  | Closed -> Error (Refused (No_access path))
  | Found ({ Unix.st_kind = Unix.S_REG; st_size; _ } as info) ->
    if not (permits 0o400 info) then Error (Refused (No_access path))
    else if st_size > max then Error (Refused (Too_large st_size))
    else Ok (read (root / path))
  | Link | Found _ -> Error (Refused Not_a_file)

let export_directory root path into until =
  match lookup root (components path) with
  | Closed -> Error (Refused (No_access "."))
  | Found { Unix.st_kind = Unix.S_DIR; _ } ->
    (* Looking up [root/.] would require search permission in [root] even
       before [copy] can inspect the mode of the root itself. *)
    let source = if path = "." then root else root / path in
    (match copy ~until ~entry:"." source into; check_time until with
     | () -> Ok ()
     | exception Access_closed entry -> Error (Refused (No_access entry))
     | exception Unsupported_entry entry -> Error (Refused (Not_copied entry)))
  | _ -> Error (Refused No_directory)

let install context name root directories until =
  let place (path, staged) =
    check_time until;
    let rec parent prefix = function
      | [] -> ()
      | part :: rest ->
        let next = prefix / part in
        (match stat next with
         | Some { Unix.st_kind = Unix.S_DIR; _ } -> parent next rest
         | Some _ -> raise (Collision path)
         | None -> Unix.mkdir next 0o700; parent next rest)
    in
    let destination = root / path in
    let parents = List.rev (List.tl (List.rev (components path))) in
    parent root parents;
    if stat destination <> None then raise (Collision path);
    Unix.rename staged destination
  in
  match
    (match context.contents name with
     | None -> Unix.mkdir root 0o700
     | Some source -> copy ~until ~entry:"." source root);
    List.iter place directories;
    check_time until
  with
  | () -> Ok ()
  | exception Collision path -> Error (Refused (Exists path))

let guarded until perform =
  if now () >= until then Error Expired
  else
    match perform () with
    | result -> result
    | exception Deadline -> Error Expired
    | exception Unix.Unix_error (error, operation, _) ->
      Error (Lost (operation ^ ": " ^ Unix.error_message error))
    | exception Sys_error message -> Error (Lost message)
    | exception Unsupported_entry entry -> Error (Lost ("unsupported contents entry " ^ entry))
    | exception Access_closed entry -> Error (Lost ("closed contents entry " ^ entry))

let append descriptor bytes =
  let rec write offset =
    if offset < String.length bytes then
      match Unix.write_substring descriptor bytes offset (String.length bytes - offset) with
      | 0 -> failwith "zero-byte stream write"
      | count -> write (offset + count)
      | exception Unix.Unix_error (Unix.EINTR, _, _) -> write offset
  in
  write 0

let create ?(name = "fake") (script : script) =
  let calls = ref [] in
  let record call = calls := call :: !calls in
  let open_ context =
    record (Open context);
    Result.map (fun () ->
      let next = ref 0 in
      let start ~name ~directories ~until =
        incr next;
        let root = context.directory / Printf.sprintf "environment-%d" !next in
        let call = Start { name; directories; root; until } in
        record call;
        if now () >= until then Error Expired else
        let result = guarded until (fun () ->
          script.start call (fun () -> install context name root directories until)) in
        List.iter (fun (_, staged) -> remove staged) directories;
        match result with
        | Error _ as result -> remove root; result
        | Ok () ->
          let run command ~stdout ~stderr ~until =
            let call = Run { root; command; stdout; stderr; until } in
            record call;
            guarded until (fun () ->
              let reply = script.run call in
              append stdout reply.stdout_bytes;
              append stderr reply.stderr_bytes;
              reply.finish ())
          in
          let read path ~max ~until =
            let call = Read { root; path; max; until } in
            record call;
            guarded until (fun () -> script.read call (fun () ->
              let result = read_file root path max in
              check_time until;
              result))
          in
          let export path ~into ~until =
            let call = Export { root; path; into; until } in
            record call;
            guarded until (fun () -> script.export call (fun () -> export_directory root path into until))
          in
          let stop ~until =
            let call = Stop { root; until } in
            record call;
            guarded until (fun () -> script.stop call (fun () -> Ok ()))
          in
          Ok { run; read; export; stop }
      in
      ({ start } : opened)) (script.open_ context)
  in
  ({ name; capability = "fake"; open_ } : t), fun () -> List.rev !calls
