open Common

(* From a workspace to its resolved graph: the build files are evaluated by the build host
   (docs/build-files.md), or the declarations come from a bundle. *)

(* A limit of the configuration is an unsigned 64-bit number. *)
let unsigned n =
  if Int64.compare n 0L >= 0 then Int64.to_float n
  else 2. *. Int64.to_float (Int64.shift_right_logical n 1)

(* The three limits are explicit: without one of them nothing is read. *)
let limits (cfg : Config.config) =
  match cfg.time, cfg.memory, cfg.depth with
  | Some time, Some memory, Some max_depth ->
      {Build_index.time_ms = unsigned time; memory_bytes = unsigned memory; max_depth}
  | _ -> raise (Build_host.Failed Build_host.limit_missing)

(* The declarations of the build files of [packages], or the first diagnostic. The hooks are
   called with each build file before it is read and with each path that the resolver looks at. *)
let evaluate ?(before_read = ignore) ?(before_look = ignore) registry (cfg : Config.config) root packages =
  match Build_host.evaluate ~before_read ~before_look registry ~limits:(limits cfg) ~root ~packages
          ~language_library:cfg.language_library ~namespace_projects:cfg.namespace_projects with
  | Ok (declarations, _) -> declarations
  | Error (failure, _) -> raise (Build_host.Failed failure)

let read_bundle registry file = Discovery.graph_io (fun () ->
    match Declaration.decode_bundle registry (read file) with
    | Ok declarations -> declarations
    | Error error -> fail "graph" "%s: %s" file error.message)

let load registry backends cfg root declarations =
  if Option.is_none declarations then ignore (limits cfg);
  let tree = Discovery.scan ~discover_manifests:(Option.is_none declarations) root in
  let declarations = match declarations with
    | None -> evaluate registry cfg root (Discovery.discover tree)
    | Some file -> read_bundle registry file
  in
  Graph.resolve backends root tree declarations

(* The external projects are named by the configuration: the entries of each directory, so that
   its build file and its modules directory are seen to appear or to be replaced, and every
   directory of its modules tree. A directory that cannot be resolved is left to the index,
   which refuses it. The workspace watch already covers the directories of the workspace. *)
let cover_external (watch : Watch.watch) (cfg : Config.config) =
  let directory path = (Unix.lstat path).st_kind = Unix.S_DIR in
  let rec tree path =
    watch.add_directory path;
    List.iter (fun child -> let path = path / child in if directory path then tree path) (children path)
  in
  let project path =
    match Unix.realpath path with
    | exception Unix.Unix_error _ -> ()
    | path ->
        Watch.io (fun () ->
            if (Unix.stat path).st_kind = Unix.S_DIR then begin
              watch.add_directory path;
              let modules = path / "modules" in
              match Unix.lstat modules with
              | {st_kind = Unix.S_DIR; _} -> tree modules
              | _ | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> ()
            end)
  in
  List.iter project
    ((if absolute cfg.language_library then [cfg.language_library] else []) @ cfg.namespace_projects)

let load_watched ~(watch : Watch.watch) registry backends cfg root declarations =
  (* Holding the full input tree across evaluation makes each per-file
     memory baseline scan that same tree. Coverage already guards both
     passes, so interpret just the package paths before snapshotting inputs. *)
  match declarations with
  | Some _ -> load registry backends cfg root declarations
  | None ->
      ignore (limits cfg);
      cover_external watch cfg;
      (* A build file or a module is covered before it is read. A candidate that is absent is
         covered by its directory, or by the nearest one that exists. *)
      let before_look path =
        match Unix.lstat path with
        | {st_kind = Unix.S_REG; _} -> watch.add_file path
        | _ | exception Unix.Unix_error _ -> ()
      in
      let declarations =
        evaluate ~before_read:watch.add_file ~before_look registry cfg root (Discovery.discover_paths root) in
      Graph.resolve backends root (Discovery.scan ~discover_manifests:false root) declarations
