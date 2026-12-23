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
   called with the directory of each external project before anything of it is looked at, with
   each build file before it is read and with each path that the resolver looks at. *)
let evaluate ?before_external ?after_read ?(before_read = ignore) ?(before_look = ignore) registry
    (cfg : Config.config) root packages =
  match Build_host.evaluate ?before_external ?after_read ~before_read ~before_look registry
          ~limits:(limits cfg) ~root ~packages ~language_library:cfg.language_library
          ~namespace_projects:cfg.namespace_projects with
  | Ok (declarations, _) -> declarations
  | Error (failure, _) -> raise (Build_host.Failed failure)

(* The description of each namespace of the product build, one line each. *)
let vocabulary registry (cfg : Config.config) root packages =
  match Build_host.vocabulary registry ~limits:(limits cfg) ~root ~packages
          ~language_library:cfg.language_library ~namespace_projects:cfg.namespace_projects with
  | Ok lines -> lines
  | Error failure -> raise (Build_host.Failed failure)

(* [after_read] is given the path as it was given and the bytes read through it, which are the
   bytes decoded. *)
let read_bundle ?(after_read = fun _ _ -> ()) registry file =
  let bytes = Discovery.graph_io (fun () -> read file) in
  after_read file bytes;
  match Declaration.decode_bundle registry bytes with
  | Ok declarations -> declarations
  | Error error -> fail "graph" "%s: %s" file error.message

let load registry backends cfg root declarations =
  if Option.is_none declarations then ignore (limits cfg);
  let tree = Discovery.scan ~discover_manifests:(Option.is_none declarations) root in
  let declarations = match declarations with
    | None -> evaluate registry cfg root (Discovery.discover tree)
    | Some file -> read_bundle registry file
  in
  Graph.resolve backends root tree declarations

(* An external project is covered when the index has resolved its directory and before it looks
   at anything of it: the entries of the directory, so that its build file and its modules
   directory are seen to appear or to be replaced, and every directory of its modules tree. The
   index then uses that resolved path only, so that what it reads is what is covered here; a
   directory that cannot be covered is not read. The workspace watch already covers the
   directories of the workspace. *)
let cover_external (watch : Watch.watch) directory =
  let is_directory path = (Unix.lstat path).st_kind = Unix.S_DIR in
  let rec tree path =
    watch.add_directory path;
    List.iter (fun child -> let path = path / child in if is_directory path then tree path) (children path)
  in
  Watch.io (fun () ->
      watch.add_directory directory;
      let modules = directory / "modules" in
      match Unix.lstat modules with
      | {st_kind = Unix.S_DIR; _} -> tree modules
      | _ | exception Unix.Unix_error ((Unix.ENOENT | Unix.ENOTDIR), _, _) -> ())

(* The files whose bytes decided the graph and the toolchains of a command: build files and
   modules, or the declaration bundle, and the catalog. A watch covers them, the bundle
   excepted, but a write through a mapping that exists already need not make an event: [record]
   keeps the reference of the bytes that were read, and [remeasure] fails with [inputs-changed]
   for the first path, in the order of reading, that no longer leads to a file that has them. *)
type texts = { record : string -> string -> unit; remeasure : unit -> unit }

let texts () =
  let read = Hashtbl.create 32 and order = ref [] in
  let record path bytes =
    if not (Hashtbl.mem read path) then order := path :: !order;
    Hashtbl.replace read path (Action.store_call (fun () -> Store.hash_bytes bytes))
  in
  let remeasure () =
    List.iter (fun path ->
        let unchanged = match Store.hash_file path with
          | reference -> Cas_ref.equal reference (Hashtbl.find read path)
          | exception Store.Error _ -> false in
        if not unchanged then fail "inputs-changed" "%s changed after it was read" path)
      (List.rev !order)
  in
  {record; remeasure}

let load_watched ~(watch : Watch.watch) ~(texts : texts) registry backends cfg root declarations =
  (* Holding the full input tree across evaluation makes each per-file
     memory baseline scan that same tree. Coverage already guards both
     passes, so interpret just the package paths before snapshotting inputs. *)
  match declarations with
  | Some file ->
      (* The bundle is read once, and its path is measured again with the bytes that were
         decoded. No watch is set on the file: its replacement, its removal and a write to it are
         all one change of the bundle, which the measurement reports as such, where the loss of
         a watch on a file that is replaced would be reported as a loss of coverage. *)
      let tree = Discovery.scan ~discover_manifests:false root in
      let declarations = read_bundle ~after_read:texts.record registry file in
      Graph.resolve backends root tree declarations
  | None ->
      ignore (limits cfg);
      (* A build file or a module is covered before it is read. A candidate that is absent is
         covered by its directory, or by the nearest one that exists. *)
      let before_look path =
        match Unix.lstat path with
        | {st_kind = Unix.S_REG; _} -> watch.add_file path
        | _ | exception Unix.Unix_error _ -> ()
      in
      let declarations =
        evaluate ~before_external:(cover_external watch) ~after_read:texts.record
          ~before_read:watch.add_file ~before_look registry cfg root (Discovery.discover_paths root) in
      Graph.resolve backends root (Discovery.scan ~discover_manifests:false root) declarations
