open Common

(* [add_file] covers the bytes of a file and [add_directory] the entries of one directory, in the
   workspace or outside it; [check] fails once anything covered has changed. *)
type watch = { add_file : string -> unit; add_directory : string -> unit; check : unit -> unit }

let io f =
  try f () with
  | Unix.Unix_error (code, _, p) -> fail "watch-coverage-lost" "%s: %s" p (Unix.error_message code)
  | Sys_error msg -> fail "watch-coverage-lost" "%s" msg

let with_coverage ~discover_manifests root fn =
  let fd = io Platform.watch_open in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
      let rec cover p =
        ignore (Platform.watch_add fd true p);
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
      let watched = Hashtbl.create 32 in
      let add directory p =
        if not (Hashtbl.mem watched p) then begin
          io (fun () -> ignore (Platform.watch_add fd directory p));
          Hashtbl.add watched p ()
        end
      in
      fn {add_file = add false; add_directory = add true; check})

type precise = {
  entry : string -> Unix.stats;
  check : unit -> unit;
}

type interest = {path : string; mutable children : Set.t}

let with_precise fn =
  let fd = io Platform.watch_open in
  Fun.protect ~finally:(fun () -> Unix.close fd) (fun () ->
      let paths = Hashtbl.create 64 and interests = Hashtbl.create 64 in
      let watch directory path =
        match Hashtbl.find_opt paths path with
        | Some interest -> interest
        | None ->
            let id = io (fun () -> Platform.watch_add fd directory path) in
            let interest = match Hashtbl.find_opt interests id with
              | Some interest -> interest
              | None ->
                  let interest = {path; children = Set.empty} in
                  Hashtbl.add interests id interest;
                  interest
            in
            Hashtbl.add paths path interest;
            interest
      in
      let rec directory path =
        match Hashtbl.find_opt paths path with
        | Some interest -> interest
        | None ->
            mark_parent path;
            if (Unix.lstat path).st_kind <> Unix.S_DIR then
              fail "toolchain" "%s: expected a directory, not a symlink or other file" path;
            watch true path
      and mark_parent path =
        let parent = Filename.dirname path in
        if parent <> path then begin
          let interest = directory parent in
          interest.children <- Set.add (Filename.basename path) interest.children
        end
      in
      let entry path =
        mark_parent path;
        let st = Unix.lstat path in
        (match st.st_kind with
         | Unix.S_REG -> ignore (watch false path)
         | _ -> ());
        st
      in
      let rec check () =
        match Platform.watch_events fd with
        | None -> fail "watch-coverage-lost" "lost toolchain watch coverage"
        | Some [] -> ()
        | Some events ->
            List.iter (fun (id, name) ->
                match Hashtbl.find_opt interests id with
                | None -> fail "watch-coverage-lost" "unknown toolchain watch"
                | Some interest ->
                    if name = "" || Set.mem name interest.children then
                      fail "inputs-changed" "%s changed during toolchain use" (path interest.path name))
              events;
            check ()
      in
      let watch = {entry; check} in
      (* Give a concurrent replacement or coverage loss precedence over errors
         encountered while trying to read the old path. *)
      try fn watch with
      | Error (("inputs-changed" | "watch-coverage-lost"), _) as cause -> raise cause
      | cause -> check (); raise cause)

(* Match one component with greedy backtracking to the most recent star.
   The caller handles ** as a whole-component wildcard. *)
