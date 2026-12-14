open Common

type watch = { add_file : string -> unit; check : unit -> unit }

let with_coverage ~discover_manifests root fn =
  let io f =
    try f () with
    | Unix.Unix_error (code, _, p) -> fail "watch-coverage-lost" "%s: %s" p (Unix.error_message code)
    | Sys_error msg -> fail "watch-coverage-lost" "%s" msg
  in
  let fd = io Platform.watch_open in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
      let rec cover p =
        Platform.watch_add fd true p;
        List.iter (fun child ->
            (* The parent watch covers the manifest entry. Do not descend into
               a directory that discovery will reject as a non-regular manifest. *)
            if not discover_manifests || child <> Discovery.manifest_name then
              let p = p / child in
              if (Unix.lstat p).st_kind = Unix.S_DIR then cover p) (children p)
      in
      io (fun () -> cover root);
      let check () = match Platform.watch_status fd with
        | 0 -> ()
        | 1 -> fail "inputs-changed" "%s changed during the build" root
        | _ -> fail "watch-coverage-lost" "%s lost workspace watch coverage" root
      in
      check ();
      let watched_files = Hashtbl.create 32 in
      let add_file p =
        if not (Hashtbl.mem watched_files p) then begin
          io (fun () -> Platform.watch_add fd false p);
          Hashtbl.add watched_files p ()
        end
      in
      fn {add_file; check})

(* Match one component with greedy backtracking to the most recent star.
   The caller handles ** as a whole-component wildcard. *)
