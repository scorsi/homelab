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

type script = {
  open_ : context -> (unit, string) result;
  start : call -> (unit -> (unit, failure) result) -> (unit, failure) result;
  run : call -> (ending, failure) result;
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
exception Collision of string

let rec copy ~entry source destination =
  let info = Unix.lstat source in
  match info.Unix.st_kind with
  | Unix.S_DIR ->
    Unix.mkdir destination 0o700;
    List.iter (fun name ->
      copy ~entry:(if entry = "." then name else entry / name)
        (source / name) (destination / name)) (names source)
  | Unix.S_REG ->
    write destination (read source);
    Unix.chmod destination (0o600 lor (info.Unix.st_perm land 0o111))
  | Unix.S_LNK -> Unix.symlink (Unix.readlink source) destination
  | _ -> raise (Unsupported_entry entry)

(* Inspect every component, without following a symbolic link. *)
type entry = Missing | Blocked | Found of Unix.stats

let rec lookup root = function
  | [] -> (match stat root with None -> Missing | Some info -> Found info)
  | name :: rest ->
    match stat root with
    | Some { Unix.st_kind = Unix.S_DIR; _ } -> lookup (root / name) rest
    | Some _ -> Blocked
    | None -> Missing

let components path = if path = "." then [] else String.split_on_char '/' path
let read_file root path max =
  match lookup root (components path) with
  | Missing -> Error (Refused No_file)
  | Found { Unix.st_kind = Unix.S_REG; st_size; _ } ->
    if st_size > max then Error (Refused (Too_large st_size)) else Ok (read (root / path))
  | Blocked | Found _ -> Error (Refused Not_a_file)

let export_directory root path into =
  match lookup root (components path) with
  | Found { Unix.st_kind = Unix.S_DIR; _ } ->
    (match copy ~entry:"." (root / path) into with
     | () -> Ok ()
     | exception Unsupported_entry entry -> Error (Refused (Not_copied entry)))
  | _ -> Error (Refused No_directory)

let install context name root directories =
  let place (path, staged) =
    match lookup root (components path) with
    | Blocked | Found _ -> raise (Collision path)
    | Missing ->
      mkdir (Filename.dirname (root / path));
      Unix.rename staged (root / path)
  in
  match
    (match context.contents name with
     | None -> Unix.mkdir root 0o700
     | Some source -> copy ~entry:"." source root);
    List.iter place directories
  with
  | () -> Ok ()
  | exception Collision path -> Error (Refused (Exists path))

let guarded until perform =
  if now () >= until then Error Expired
  else
    match perform () with
    | result -> result
    | exception Unix.Unix_error (error, operation, _) ->
      Error (Lost (operation ^ ": " ^ Unix.error_message error))
    | exception Sys_error message -> Error (Lost message)
    | exception Unsupported_entry entry -> Error (Lost ("unsupported contents entry " ^ entry))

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
        let result = guarded until (fun () ->
          script.start call (fun () -> install context name root directories)) in
        List.iter (fun (_, staged) -> remove staged) directories;
        match result with
        | Error _ as result -> remove root; result
        | Ok () ->
          let run command ~stdout ~stderr ~until =
            let call = Run { root; command; stdout; stderr; until } in
            record call;
            guarded until (fun () -> script.run call)
          in
          let read path ~max ~until =
            let call = Read { root; path; max; until } in
            record call;
            guarded until (fun () -> script.read call (fun () -> read_file root path max))
          in
          let export path ~into ~until =
            let call = Export { root; path; into; until } in
            record call;
            guarded until (fun () -> script.export call (fun () -> export_directory root path into))
          in
          let stop ~until =
            let call = Stop { root; until } in
            record call;
            guarded until (fun () -> script.stop call (fun () -> remove root; Ok ()))
          in
          Ok { run; read; export; stop }
      in
      ({ start } : opened)) (script.open_ context)
  in
  ({ name; capability = "fake"; open_ } : t), fun () -> List.rev !calls
