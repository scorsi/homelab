open Test_support

external fail_work_removal : bool -> unit = "installation_test_fail_work_removal"
external create_late_root : bool -> unit = "installation_test_create_late_root"
external cleanup_fault : int -> unit = "installation_test_cleanup_fault"
external alter_root_to_be : int -> unit = "installation_test_alter_root_to_be"

let platform = "x86_64-unknown-linux-gnu"
let package_0 = "kit:app"
let artifact path requirements = str path ^ list Fun.id requirements
let beside name = u8 1 ^ str name
let capability name path = u8 2 ^ str name ^ str path
let package ?(version = 1) ?(name = package_0) ?(platform = platform)
    ?(requires = []) ?(commands = []) artifacts =
  "HPKG\001" ^ u8 version ^ str name ^ "\001" ^ str platform ^ list str requires
  ^ list str commands ^ list Fun.id artifacts
let candidate ?(version = 1) packages =
  "HPKG\002" ^ u8 version ^ str platform ^ str "r1" ^ list str packages

type fixture = {
  store : string;
  root : string;
  data : Cas_ref.blob;
  bin : Cas_ref.tree;
  tree : Cas_ref.tree;
  app : Cas_ref.node;
  candidate : Cas_ref.node;
}

let sample write_case =
  temporary "install" (fun work ->
    let store = work / "store" and root = work / "result" / "root" in
    Unix.mkdir (Filename.dirname root) 0o700;
    create_store store;
    Store.with_store store (fun handle ->
      let blob text =
        write (work / "source") text;
        Store.put_file handle (work / "source")
      in
      let exe = blob "placeholder executable" and data = blob "companion data" in
      let bin = Store.put_tree handle ["hlab-app", Store.Executable exe; "runtime", Store.File data] in
      let tree = Store.put_tree handle ["bin", Store.Directory bin] in
      let app = Store.put_node handle ~refs:[tree_ref tree] ~payload:(package ~commands:["bin/hlab-app"]
        [artifact "bin/hlab-app" [beside "runtime"]]) in
      let candidate = Store.put_node handle ~refs:[node_ref app] ~payload:(candidate [package_0]) in
      write_case {store; root; data; bin; tree; app; candidate} handle))

let install f = Installation.install ~store:f.store ~candidate:f.candidate ~root:f.root
let still_empty f = check "root and staging must be absent" (Sys.readdir (Filename.dirname f.root) = [||])

let rec snapshot path =
  let stat = Unix.lstat path in
  let contents, entries =
    match stat.Unix.st_kind with
    | Unix.S_REG -> read path, []
    | Unix.S_DIR -> "", (Array.to_list (Sys.readdir path) |> List.sort String.compare)
    | _ -> failwith ("unexpected entry in store snapshot: " ^ path)
  in
  (path, stat.st_kind, stat.st_perm, stat.st_ino, stat.st_mtime, stat.st_ctime, contents)
  :: List.concat_map (fun name -> snapshot (path / name)) entries

let without_writes f run =
  let parent = Filename.dirname f.root in
  still_empty f;
  (* Even a staging directory created and removed in the same call changes the parent's mtime. *)
  Unix.utimes parent 1. 1.;
  let before = snapshot f.store in
  run ();
  still_empty f;
  check "the destination parent was never written" ((Unix.stat parent).st_mtime = 1.);
  check "the store is unchanged" (snapshot f.store = before)

let failure f code message =
  (match install f with
   | Error [{Installation.code=actual; message=received}] -> text code actual; text message received
   | Error _ -> failwith "expected exactly one failure"
   | Ok _ -> failwith "installed an invalid candidate");
  still_empty f

let expect_store_failure code suffix (failure : Installation.failure) =
  text code failure.code;
  check ("expected suffix: " ^ suffix ^ "; received " ^ failure.message)
    (String.ends_with ~suffix failure.message)

let store_failure f code suffix =
  (match install f with
   | Error [error] -> expect_store_failure code suffix error
   | Error _ -> failwith "expected exactly one store failure"
   | Ok _ -> failwith "installed an incomplete candidate");
  still_empty f

let node_failure store f message =
  without_writes f (fun () ->
    (match Installation.read store f.candidate with
     | Error error -> text "node" error.code; text message error.message
     | Ok _ -> failwith "preflight accepted the candidate");
    failure f "node" message)

let preflight_store_failure store f code suffix =
  without_writes f (fun () ->
    (match Installation.read store f.candidate with
     | Error error -> expect_store_failure code suffix error
     | Ok _ -> failwith "preflight accepted an incomplete candidate");
    store_failure f code suffix)

let damage f reference =
  let path = object_path f.store reference in
  let stored = Bytes.of_string (read path) in
  let last = Bytes.length stored - 1 in
  Bytes.set stored last (Char.chr (Char.code (Bytes.get stored last) lxor 1));
  Unix.chmod path 0o600;
  write path (Bytes.unsafe_to_string stored)

let with_packages f handle packages =
  let candidate = Store.put_node handle ~refs:(List.map (fun (_, n) -> node_ref n) packages)
    ~payload:(candidate (List.map fst packages)) in
  {f with candidate}

let with_app f handle tree bytes =
  let app = Store.put_node handle ~refs:[tree_ref tree] ~payload:bytes in
  let f = with_packages f handle [package_0, app] in
  {f with app; tree}

let tree_bound = "the tree holds more than 1048576 entries"

let repeated_entries prefix count entry =
  List.init count (fun i -> Printf.sprintf "%s%04d" prefix i, entry)

let full_branches f store prefix count =
  let branch = Store.put_tree store (repeated_entries "f" 1023 (Store.File f.data)) in
  repeated_entries prefix count (Store.Directory branch)

let read_packages f store =
  match Installation.read store f.candidate with
  | Ok (_, packages) -> packages
  | Error error -> failwith (error.code ^ " " ^ error.message)

let read_refuses f store message =
  match Installation.read store f.candidate with
  | Error error -> text "node" error.code; text (node_text f.app ^ ": " ^ message) error.message
  | Ok _ -> failwith ("accepted: expected " ^ message)

let tree_entry_bounds () =
  test "bin/hlab-one is accepted and only the file is returned by the walk" (fun () ->
    sample (fun f store ->
      (* formats.md counts two entries: bin and bin/hlab-one, but no root.
         The read interface returns only files; acceptance at the bound below
         tests the count itself. *)
      let bin = Store.put_tree store ["hlab-one", Store.Executable f.data] in
      let tree = Store.put_tree store ["bin", Store.Directory bin] in
      let f = with_app f store tree (package ~commands:["bin/hlab-one"] []) in
      match read_packages f store with
      | [{Installation.files; _}] ->
          check "the only file is bin/hlab-one"
            (files = [{Installation.path="bin/hlab-one"; executable=true; blob=f.data}])
      | _ -> failwith "expected the one requested package"));
  test "the walk accepts exactly 1048576 entries without counting the root" (fun () ->
    sample (fun f store ->
      (* 1024 directories, with 1023 files at each path to the shared tree. *)
      let tree = Store.put_tree store (full_branches f store "d" 1024) in
      let f = with_app f store tree (package []) in
      without_writes f (fun () ->
        match read_packages f store with
        | [{Installation.files; _}] ->
            check "files under every shared directory were walked" (List.length files = 1_047_552)
        | _ -> failwith "expected the one requested package")));
  test "the walk refuses one extra file, counting the directories as well" (fun () ->
    sample (fun f store ->
      let entries = full_branches f store "d" 1024 in
      let tree = Store.put_tree store (("z-extra", Store.File f.data) :: entries) in
      let f = with_app f store tree (package []) in
      without_writes f (fun () -> read_refuses f store tree_bound)));
  test "two nearly full packages in one candidate each have their own entry count" (fun () ->
    sample (fun f store ->
      let partial = Store.put_tree store (repeated_entries "f" 1022 (Store.File f.data)) in
      let make name prefix =
        (* 1023 full directories and one with one fewer file: 1048575 entries. *)
        let entries = full_branches f store prefix 1023 in
        let tree = Store.put_tree store ((prefix ^ "-partial", Store.Directory partial) :: entries) in
        name, Store.put_node store ~refs:[tree_ref tree] ~payload:(package ~name [])
      in
      let packages = [make package_0 "a"; make "kit:other" "b"] in
      let f = with_packages f store packages in
      without_writes f (fun () ->
        let walked = List.map (fun (p : Installation.package) ->
          p.payload.name, List.length p.files) (read_packages f store) in
        check "both noncolliding packages were walked" (walked = [package_0, 1_047_551; "kit:other", 1_047_551]))));
  test "a symlink before the entry bound is reached is refused first" (fun () ->
    sample (fun f store ->
      let entries = full_branches f store "d" 1024 in
      let tree = Store.put_tree store (("a-link", Store.Symlink "target") :: entries) in
      let f = with_app f store tree (package []) in
      node_failure store f (node_text f.app ^ ": the tree holds the symbolic link a-link")));
  test "install refuses the 1048577th entry before looking at it or writing" (fun () ->
    sample (fun f store ->
      let entries = full_branches f store "d" 1024 in
      (* The last entry would guard against materialization even if the bound
         were accidentally removed. Its own fault must lose to the count. *)
      let tree = Store.put_tree store (("z-link", Store.Symlink "target") :: entries) in
      let f = with_app f store tree (package []) in
      without_writes f (fun () -> failure f "node" (node_text f.app ^ ": " ^ tree_bound))))

let rec import store path =
  let entries = Sys.readdir path |> Array.to_list |> List.map (fun name ->
    let item = path / name in
    let stat = Unix.lstat item in
    let entry = match stat.Unix.st_kind with
      | Unix.S_DIR -> Store.Directory (import store item)
      | Unix.S_REG ->
        let blob = Store.put_file store item in
        if stat.Unix.st_perm land 0o100 = 0 then Store.File blob else Store.Executable blob
      | _ -> failwith ("unexpected entry " ^ item)
    in name, entry)
  in
  Store.put_tree store entries

let large_package () =
  sample (fun f _ ->
    let work = Filename.dirname f.store in
    let workspace = work / "workspace" and private_dir = work / "private" in
    let language_library = "foundation/lang" and label = "kit:many" in
    let lang = workspace / language_library and kit = workspace / "system/kit" in
    List.iter (fun path -> Unix.mkdir path 0o700)
      [private_dir; workspace; workspace / "foundation"; lang; lang / "modules";
       workspace / "system"; kit];
    write (lang / "build.sexp") "(ns build {:project \"lang\" :product \"sexp-lang\"})\n";
    write (lang / "modules/core.sexp") "(ns sexp-lang.core {:sexp-lang/core false})\n";
    write (kit / "build.sexp") "(ns build {:project \"kit\" :product \"kit\"})\n";
    let directories = ["part-a"; "part-b"; "part-c"; "part-d"] in
    let placements = List.map (Printf.sprintf "{:target \"data\" :outputs :all :directory %S}") directories in
    write (kit / "package.sexp")
      (Printf.sprintf {|(ns package (:require [package.native :as n]))
(def ^{:package/package true} many
  (n/package "many" {:build [%s] :commands [] :requires []}))
|} (String.concat " " placements));
    let outputs = List.init 768 (Printf.sprintf "part-%04d.dat") in
    let old_file_bytes = List.fold_left (fun total directory ->
      List.fold_left (fun total name -> total + 9 + String.length (directory ^ "/" ^ name)) total outputs)
      0 directories in
    check "the old file list alone could not fit in the payload" (old_file_bytes > 65_536);
    let requests = ref [] in
    let run ~consumer ~labels ~report =
      requests := (consumer, labels) :: !requests;
      let entry name =
        str name ^ u8 4 ^ str "fixture" ^ str "data" ^ str "fixture"
        ^ u8 0 ^ u8 0 ^ Cas_ref.any_wire (Cas_ref.Blob f.data) ^ u32 0
      in
      let target = str "kit:data" ^ u8 1 ^ str "ocaml" ^ str platform ^ list entry outputs in
      write report ("HBLD\007\001" ^ str consumer ^ list Fun.id [target]);
      Ok ()
    in
    let request : Candidate.request = {
      limits={time_ms=60_000.; memory_bytes=1_073_741_824.; max_depth=10_000};
      language_library; namespace_projects=[]; workspace; revision="r1"; platform;
      hlab_build=work / "unused-engine"; build_config=work / "unused-build-config";
      store=f.store; index=work / "index"; scratch=work / "scratch"; trace=work / "trace";
      work=private_dir; labels=[label];
    } in
    let prepared = match Candidate.prepare ~run request with
      | Ok result -> result
      | Error (Candidate.Diagnostic diagnostic) -> failwith (Package_host.render diagnostic)
      | Error (Candidate.Failed {code; message}) -> failwith (code ^ ": " ^ message)
      | Error (Candidate.Unremoved {message; _}) -> failwith message
    in
    check "all placements share a single report request" (!requests = ["kit", ["kit:data"]]);
    check "candidate work is cleaned" (Sys.readdir private_dir = [||]);
    let pkg = match prepared.packages with
      | [(name, node)] -> text label name; node
      | _ -> failwith "expected the one requested package"
    in
    let published_tree = Store.with_store f.store (fun store ->
      let refs, payload = Store.read_node store pkg in
      text (package ~name:label []) payload;
      match refs with
      | [Cas_ref.Tree tree] -> tree
      | _ -> failwith "the package node should reference only its tree") in
    (match install {f with candidate=prepared.candidate} with
     | Ok result ->
       check "installed the prepared package and candidate"
         (result = {Installation.packages=prepared.packages; candidate=prepared.candidate})
     | Error errors -> failwith (String.concat "; " (List.map (fun e -> e.Installation.message) errors)));
    check "installation leaves only the root" (Sys.readdir (Filename.dirname f.root) = [|"root"|]);
    let fresh = work / "fresh" in
    create_store fresh;
    Store.with_store fresh (fun store ->
      let source = work / "expected-data" in
      write source "companion data";
      let data = Store.put_file store source in
      let branch = Store.put_tree store (List.map (fun name -> name, Store.File data) outputs) in
      let expected = Store.put_tree store (List.map (fun name -> name, Store.Directory branch) directories) in
      let expected_ref = Cas_ref.any_text (tree_ref expected) in
      text expected_ref (Cas_ref.any_text (tree_ref published_tree));
      text expected_ref (Cas_ref.any_text (tree_ref (import store f.root)))))

let () =
  let after_failed_publish fault f =
    cleanup_fault fault;
    let result = Fun.protect ~finally:(fun () -> cleanup_fault 0) (fun () -> install f) in
    match result with
    | Error ({Installation.code="install"; message} :: cleanup) ->
      text (f.root ^ " exists") message;
      check "the foreign destination was not replaced" (Sys.readdir f.root = [||]);
      cleanup
    | _ -> failwith "expected the late publication refusal"
  in
  let staging_at f prefix =
    let parent = Filename.dirname f.root in
    match Sys.readdir parent |> Array.to_list |> List.filter (String.starts_with ~prefix) with
    | [name] -> parent / name
    | _ -> failwith ("expected one staging pathname beginning with " ^ prefix)
  in
  test "a retired work name recreated by another writer is not cleaned again" (fun () ->
    sample (fun f _ ->
      let cleanup = after_failed_publish 1 f in
      check "no error about a retired work name" (cleanup = []);
      let foreign = staging_at f ".root.hlab-package-work." in
      check "foreign directory still holds its sentinel" (Sys.readdir foreign = [|"foreign"|])));
  test "cleanup reports a staging lookup error other than absence" (fun () ->
    sample (fun f _ ->
      let cleanup = after_failed_publish 2 f in
      let path = staging_at f ".root.hlab-package-root." in
      match cleanup with
      | [{Installation.code="install"; message}] ->
        text ("cannot remove " ^ path ^ ": Input/output error") message
      | _ -> failwith "expected one cleanup diagnostic after the publication refusal"));
  test "cleanup does not follow a replacement symlink at an active staging name" (fun () ->
    sample (fun f _ ->
      let parent = Filename.dirname f.root in
      let protected = parent / "protected" in
      Unix.mkdir protected 0o700;
      write (protected / "sentinel") "foreign";
      Unix.chmod protected 0o500;
      let cleanup = after_failed_publish 3 f in
      let path = staging_at f ".root.hlab-package-root." in
      check "the replaced pathname is still the foreign symlink" (Unix.readlink path = "protected");
      text "foreign" (read (protected / "sentinel"));
      check "cleanup did not chmod the symlink's target" ((Unix.stat protected).st_perm = 0o500);
      check "the moved owned directory was emptied" (Sys.readdir (parent / "displaced") = [||]);
      match cleanup with
      | [{Installation.code="install"; message}] ->
        text ("cannot remove " ^ path ^ ": it is no longer the directory that was created") message
      | _ -> failwith "expected one cleanup diagnostic about the replacement"));
  let after_taken_name fault f =
    cleanup_fault fault;
    let result = Fun.protect ~finally:(fun () -> cleanup_fault 0) (fun () -> install f) in
    check "the other writer's destination is untouched" (Sys.readdir f.root = [||]);
    match result with
    | Error [{Installation.code="install"; _}; {Installation.code="install"; message}] -> message
    | _ -> failwith "expected the publication failure and one cleanup diagnostic"
  in
  test "cleanup empties its own directory and leaves the one that took its name" (fun () ->
    sample (fun f _ ->
      let message = after_taken_name 4 f in
      let parent = Filename.dirname f.root in
      let path = staging_at f ".root.hlab-package-root." in
      check "the foreign directory keeps what it holds" (Sys.readdir path = [|"sentinel"|]);
      check "the directory that the command created was emptied"
        (Sys.readdir (parent / "displaced") = [||]);
      text ("cannot remove " ^ path ^ ": it is no longer the directory that was created") message));
  test "a staging directory that is no longer at its path is reported, not forgotten" (fun () ->
    sample (fun f _ ->
      let message = after_taken_name 5 f in
      let parent = Filename.dirname f.root in
      let prefix = "cannot remove " ^ parent / ".root.hlab-package-root." in
      let suffix = ": " ^ Unix.error_message Unix.ENOENT in
      check message (String.starts_with ~prefix message && String.ends_with ~suffix message);
      check "the moved directory was emptied" (Sys.readdir (parent / "displaced") = [||]);
      check "nothing else was created"
        (List.sort compare (Array.to_list (Sys.readdir parent)) = ["displaced"; "root"])));
  (* A tree path may be 4095 bytes long, so that no absolute path reaches its file
     (docs/installation.md, "The destination" and "Failure"). *)
  let beyond_the_path_limit f store =
    let names = List.init 20 (fun index -> Printf.sprintf "%0200d" index) in
    let leaf = Store.put_tree store ["data", Store.File f.data] in
    let branch = List.fold_right (fun name child ->
      Store.put_tree store [name, Store.Directory child]) names leaf in
    (* "2" is a name that the removal must not take for one of the directories it moves. *)
    let tree = Store.put_tree store ["!", Store.Directory branch; "2", Store.File f.data] in
    let deep = String.concat "/" ("!" :: names @ ["data"]) in
    check "the absolute path of the file exceeds the bound of the system"
      (String.length (f.root / deep) > 4095);
    with_app f store tree (package []), deep
  in
  test "an installation holds paths longer than the system's bound" (fun () ->
    sample (fun f store ->
      let f, deep = beyond_the_path_limit f store in
      (match install f with
       | Ok _ -> ()
       | Error errors -> failwith (String.concat "; " (List.map (fun e -> e.Installation.message) errors)));
      check "only the root remains next to its destination" (Sys.readdir (Filename.dirname f.root) = [|"root"|]);
      (* The relative path is within the bound; the suite's own removal is not. *)
      let previous = Sys.getcwd () in
      Sys.chdir f.root;
      Fun.protect ~finally:(fun () ->
          Unix.chmod "." 0o700;
          Array.iter remove (Sys.readdir ".");
          Sys.chdir previous)
        (fun () ->
          text "companion data" (read deep);
          check "mode of the deep file" ((Unix.lstat deep).Unix.st_perm = 0o444);
          check "mode of its directory" ((Unix.lstat (Filename.dirname deep)).Unix.st_perm = 0o555))));
  test "a failed installation removes paths longer than the system's bound" (fun () ->
    sample (fun f store ->
      let f, _ = beyond_the_path_limit f store in
      create_late_root true;
      let result = Fun.protect ~finally:(fun () -> create_late_root false) (fun () -> install f) in
      match result with
      | Error [{Installation.code="install"; message}] ->
        text (f.root ^ " exists") message;
        check "no staging directory remains" (Sys.readdir (Filename.dirname f.root) = [|"root"|])
      | _ -> failwith "expected only the publication refusal"));
  test "deep cleanup avoids names already held by the staged tree" (fun () ->
    sample (fun f store ->
      let leaf = Store.put_tree store ["data", Store.File f.data] in
      let names = List.init 9 (fun index -> Printf.sprintf "%0145d" index) in
      let branch = List.fold_right (fun name child ->
        Store.put_tree store [name, Store.Directory child]) names leaf in
      let tree = Store.put_tree store
        ["!", Store.Directory branch; ".moved.1", Store.Directory leaf; "1", Store.Directory leaf] in
      let f = with_app f store tree (package []) in
      create_late_root true;
      let result = Fun.protect ~finally:(fun () -> create_late_root false) (fun () -> install f) in
      match result with
      | Error [{Installation.code="install"; message}] ->
        text (f.root ^ " exists") message;
        check "no deep staging directory remains" (Sys.readdir (Filename.dirname f.root) = [|"root"|])
      | _ -> failwith "expected only the publication refusal after cleaning the deep tree"));
  test "publication refuses an empty destination created after its initial lookup" (fun () ->
    sample (fun f _ ->
      create_late_root true;
      let actual = Fun.protect ~finally:(fun () -> create_late_root false) (fun () -> install f) in
      (match actual with
       | Error [{Installation.code="install"; message}] -> text (f.root ^ " exists") message
       | Ok _ -> failwith "publication replaced the directory that appeared during installation"
       | Error _ -> failwith "expected the destination-exists error alone");
      check "the directory created by the other writer is still empty" (Sys.readdir f.root = [||]);
      check "staging was removed" (Sys.readdir (Filename.dirname f.root) = [|"root"|])));
  test "installation merges packages that share a directory" (fun () ->
    sample (fun f store ->
      let other = "kit:other" in
      let bin = Store.put_tree store ["companion", Store.File f.data] in
      let tree = Store.put_tree store ["bin", Store.Directory bin] in
      let node = Store.put_node store ~refs:[tree_ref tree] ~payload:(package ~name:other []) in
      let f = with_packages f store [package_0, f.app; other, node] in
      (match install f with
       | Error _ -> failwith "a shared directory is not a collision"
       | Ok installed -> check "both packages installed" (installed.packages = [package_0,f.app; other,node]));
      let files = Array.to_list (Sys.readdir (f.root / "bin")) |> List.sort String.compare in
      check "merged bin contains all files from both packages" (files = ["companion"; "hlab-app"; "runtime"]);
      text "placeholder executable" (read (f.root / "bin/hlab-app"));
      text "companion data" (read (f.root / "bin/runtime"));
      text "companion data" (read (f.root / "bin/companion"));
      check "merged directory has installed mode" ((Unix.stat (f.root / "bin")).st_perm = 0o555)));
  test "installing only empty packages publishes an empty root with mode 0555" (fun () ->
    sample (fun f store ->
      let tree = Store.put_tree store [] in
      let packages = List.map (fun name ->
        name, Store.put_node store ~refs:[tree_ref tree] ~payload:(package ~name []))
        [package_0; "kit:other"] in
      let f = with_packages f store packages in
      (match install f with
       | Ok installed ->
         check "installed result" (installed = {Installation.packages; candidate=f.candidate})
       | Error errors ->
         failwith (String.concat "; " (List.map (fun e -> e.Installation.message) errors)));
      check "only the root remains next to its destination" (Sys.readdir (Filename.dirname f.root) = [|"root"|]);
      let stat = Unix.lstat f.root in
      check "root is a directory" (stat.st_kind = Unix.S_DIR);
      check "root has mode 0555" (stat.st_perm = 0o555);
      check "root has no entries" (Sys.readdir f.root = [||])));
  test "installation includes a package reachable only through a transitive requirement" (fun () ->
    sample (fun f store ->
      let leaf = "kit:leaf" and middle = "kit:middle" in
      let leaf_tree = Store.put_tree store ["transitive-data", Store.File f.data] in
      let leaf_node = Store.put_node store ~refs:[tree_ref leaf_tree]
        ~payload:(package ~name:leaf []) in
      let empty = Store.put_tree store [] in
      let middle_node = Store.put_node store ~refs:[tree_ref empty; node_ref leaf_node]
        ~payload:(package ~name:middle ~requires:[leaf] []) in
      let app = Store.put_node store ~refs:[tree_ref f.tree; node_ref middle_node]
        ~payload:(package ~requires:[middle] []) in
      let f = with_packages f store [package_0, app] in
      (match install f with
       | Error _ -> failwith "transitive installation refused"
       | Ok installed ->
          check "both unnamed dependencies are installed exactly once"
            (installed.packages = [package_0,app; leaf,leaf_node; middle,middle_node]));
      text "companion data" (read (f.root / "transitive-data"))));
  test "complete candidate installs exact tree and permissions under a restrictive umask" (fun () ->
    sample (fun f _ ->
      let previous = Unix.umask 0o777 in
      let result = Fun.protect ~finally:(fun () -> ignore (Unix.umask previous)) (fun () -> install f) in
      (match result with
       | Ok installed ->
         check "installed result" (installed = {Installation.packages=[package_0, f.app]; candidate=f.candidate})
       | Error errors -> failwith (String.concat "; " (List.map (fun e -> e.Installation.message) errors)));
      check "only the root remains next to its destination" (Sys.readdir (Filename.dirname f.root) = [|"root"|]);
      List.iter (fun (path, expected) ->
        check ("mode of " ^ path) ((Unix.lstat path).Unix.st_perm = expected))
        [f.root, 0o555; f.root / "bin", 0o555; f.root / "bin/hlab-app", 0o555; f.root / "bin/runtime", 0o444];
      let fresh = Filename.dirname f.store / "fresh" in
      create_store fresh;
      Store.with_store fresh (fun store ->
        check "import reference" (Cas_ref.any_equal (tree_ref f.tree) (tree_ref (import store f.root))))));
  List.iter (fun (name, create) -> test name (fun () -> sample (fun f _ ->
    create f.root;
    let before = Unix.lstat f.root in
    let f = {f with store="/absent-store"} in
    (match install f with
     | Error [{Installation.code="install"; message}] -> text (f.root ^ " exists") message
     | _ -> failwith "pre-existing destination not refused first");
    check "existing destination was not replaced" ((Unix.lstat f.root).Unix.st_ino = before.Unix.st_ino);
    check "existing destination has no staging siblings" (Sys.readdir (Filename.dirname f.root) = [|"root"|])))) [
    "existing destination file", (fun path -> write path "original");
    "existing destination directory", (fun path -> Unix.mkdir path 0o700);
    "dangling destination symlink", (fun path -> Unix.symlink "absent" path)];
  test "destination lookup failure other than absence precedes opening the store" (fun () ->
    sample (fun f _ ->
      let root = Filename.dirname f.root / String.make 256 'a' in
      let message = root ^ ": " ^ Unix.error_message Unix.ENAMETOOLONG in
      failure {f with store="/absent-store"; root} "install" message));
  test "failed work-directory removal prevents publication and is reported only once" (fun () ->
    sample (fun f _ ->
      fail_work_removal true;
      let result = Fun.protect ~finally:(fun () -> fail_work_removal false) (fun () -> install f) in
      (match result with
       | Error [{Installation.code="install"; message}] ->
         let prefix = "cannot remove " ^ Filename.dirname f.root / ".root.hlab-package-work." in
         let suffix = ": " ^ Unix.error_message Unix.EACCES in
         check message (String.starts_with ~prefix message && String.ends_with ~suffix message);
         check "staging suffix has six characters"
           (String.length message = String.length prefix + 6 + String.length suffix)
       | _ -> failwith "work removal must fail before publication, with one diagnostic");
      still_empty f));
  test "missing blob is found at materialization, with its path" (fun () ->
    sample (fun f store ->
      let reference = Cas_ref.Blob f.data in
      Unix.unlink (object_path f.store reference);
      without_writes f (fun () ->
        match Installation.read store f.candidate with
        | Ok _ -> ()
        | Error error -> failwith error.message);
      store_failure f "store" ("missing " ^ Cas_ref.any_text reference ^ {| at "bin/runtime" of package kit:app|})));
  List.iter (fun (name, select, context) -> test name (fun () ->
    sample (fun f store ->
      let reference = select f in
      Unix.unlink (object_path f.store reference);
      preflight_store_failure store f "store" ("missing " ^ Cas_ref.any_text reference ^ context)))) [
    "missing root tree and its package", (fun f -> tree_ref f.tree), {| at "." of package kit:app|};
    "missing nested tree and its path", (fun f -> tree_ref f.bin), {| at "bin" of package kit:app|};
    "missing package node", (fun f -> node_ref f.app), " as package kit:app of the candidate";
    "missing candidate node", (fun f -> node_ref f.candidate), " as the candidate";
  ];
  List.iter (fun (name, select, context) -> test name (fun () ->
    sample (fun f store ->
      let reference = select f in
      damage f reference;
      preflight_store_failure store f "store-corrupt"
        ("corrupt " ^ Cas_ref.any_text reference ^ context)))) [
    "corrupt package node fails verification", (fun f -> node_ref f.app), " as package kit:app of the candidate";
    "damaged root tree and its package", (fun f -> tree_ref f.tree), {| at "." of package kit:app|};
    "damaged nested tree and its path", (fun f -> tree_ref f.bin), {| at "bin" of package kit:app|};
  ];
  List.iter (fun (name, payload, message) -> test name (fun () ->
    sample (fun f store ->
      let f = with_app f store f.tree payload in
      node_failure store f (node_text f.app ^ ": " ^ message)))) [
    "unknown package version", package ~version:9 [], "unknown package format version 9";
    "unprefixed built command", package ~commands:["app"] [],
      "command app of a built package does not start with hlab-";
    "mislabelled package", package ~name:"kit:other" [], "package kit:other is referenced as kit:app";
    "mismatched platform", package ~platform:"aarch64-unknown-linux-gnu" [],
      "package kit:app is for platform aarch64-unknown-linux-gnu, and the candidate for x86_64-unknown-linux-gnu";
  ];
  test "unknown candidate version" (fun () ->
    sample (fun f store ->
      let candidate = Store.put_node store ~refs:[node_ref f.app] ~payload:(candidate ~version:2 [package_0]) in
      node_failure store {f with candidate} (node_text candidate ^ ": unknown candidate format version 2")));
  test "second reference to the same node is checked under its own label" (fun () ->
    sample (fun f store ->
      let repeated = with_packages f store [package_0, f.app; "kit:other", f.app] in
      node_failure store repeated (node_text f.app ^ ": package kit:app is referenced as kit:other")));
  test "reusing a node under the same label is valid" (fun () ->
    sample (fun f store ->
      let p = "kit:requires-app" in
      let empty = Store.put_tree store [] in
      let holder = Store.put_node store ~refs:[tree_ref empty; node_ref f.app]
        ~payload:(package ~name:p ~requires:[package_0] []) in
      let f = with_packages f store [package_0, f.app; p, holder] in
      let _, packages = match Installation.read store f.candidate with
        | Ok answer -> answer
        | Error error -> failwith error.message
      in
      check "each package returned once"
        (List.map (fun (p : Installation.package) -> p.payload.name) packages = [package_0; p])));
  test "two packages cannot own the same path even for the same tree" (fun () ->
    sample (fun f store ->
      let other = "kit:other" in
      let app = Store.put_node store ~refs:[tree_ref f.tree] ~payload:(package ~name:other []) in
      node_failure store (with_packages f store [package_0, f.app; other, app])
        "packages kit:app and kit:other both provide bin/hlab-app"));
  test "one package's directory cannot be another package's file" (fun () ->
    sample (fun f store ->
      let other = "kit:other" in
      let tree = Store.put_tree store ["bin", Store.File f.data] in
      let node = Store.put_node store ~refs:[tree_ref tree] ~payload:(package ~name:other []) in
      node_failure store (with_packages f store [package_0, f.app; other, node])
        "packages kit:app and kit:other both provide bin"));
  test "two packages collide also when the first package has no part in it" (fun () ->
    sample (fun f store ->
      let tree = Store.put_tree store ["shared", Store.File f.data] in
      let node name = Store.put_node store ~refs:[tree_ref tree] ~payload:(package ~name []) in
      let packages = [package_0, f.app; "kit:other", node "kit:other"; "kit:third", node "kit:third"] in
      node_failure store (with_packages f store packages)
        "packages kit:other and kit:third both provide shared"));
  test "files are returned in tree-walk order, with flags and blobs from the tree" (fun () ->
    sample (fun f store ->
      let nested = Store.put_tree store ["x", Store.Executable f.data] in
      let tree = Store.put_tree store ["a-", Store.File f.data; "a", Store.Directory nested] in
      let f = with_app f store tree (package []) in
      without_writes f (fun () ->
        match Installation.read store f.candidate with
        | Ok (_, [{Installation.files; _}]) ->
          check "depth first in bytewise entry-name order" (files = [
            {Installation.path="a/x"; executable=true; blob=f.data};
            {Installation.path="a-"; executable=false; blob=f.data}])
        | Ok _ -> failwith "expected the one requested package"
        | Error error -> failwith error.message)));
  List.iter (fun (name, make, message) -> test name (fun () ->
    sample (fun f store ->
      let tree, payload = make f store in
      let f = with_app f store tree payload in
      node_failure store f (node_text f.app ^ ": " ^ message)))) [
    "tree symlink is refused before staging",
      (fun _ s ->
        let subtree = Store.put_tree s ["link", Store.Symlink "target"] in
        Store.put_tree s ["bin", Store.Directory subtree], package []),
      "the tree holds the symbolic link bin/link";
    "invalid UTF-8 name is quoted and refused before its symlink type",
      (fun _ s -> Store.put_tree s ["bad\"\\\255", Store.Symlink "target"], package []),
      {|the tree holds "bad\"\\\xff", which is not a tree path|};
    "tree empty directory is refused before staging",
      (fun _ s -> let empty = Store.put_tree s [] in Store.put_tree s ["empty", Store.Directory empty], package []),
      "the tree holds the empty directory empty";
    "absent command is refused before staging",
      (fun f _ -> f.tree, package ~commands:["bin/hlab-absent"] []),
      "command bin/hlab-absent is not a file of the package";
    "command naming a directory is refused before staging",
      (fun f s -> Store.put_tree s ["hlab-dir", Store.Directory f.bin], package ~commands:["hlab-dir"] []),
      "command hlab-dir is not a file of the package";
    "non-executable command is refused before staging",
      (fun f s -> Store.put_tree s ["hlab-data", Store.File f.data], package ~commands:["hlab-data"] []),
      "command hlab-data is not executable";
    "artifact absent from the tree is refused before staging",
      (fun f _ -> f.tree, package [artifact "absent" [capability "x" "/x"]]),
      "artifact absent is not a file of the package";
    "a file elsewhere does not satisfy beside",
      (fun f s ->
        let leaf = Store.put_tree s ["hlab-app", Store.Executable f.data] in
        let tree = Store.put_tree s ["bin", Store.Directory leaf; "runtime", Store.File f.data] in
        tree, package [artifact "bin/hlab-app" [beside "runtime"]]),
      {|bin/hlab-app requires beside "runtime", and bin/runtime is not a file of the package|};
    "a sibling directory does not satisfy beside",
      (fun f s ->
        let tree = Store.put_tree s ["data", Store.File f.data; "runtime", Store.Directory f.bin] in
        tree, package [artifact "data" [beside "runtime"]]),
      {|data requires beside "runtime", and runtime is not a file of the package|};
  ];
  test "a tree entry whose path exceeds 4095 bytes is refused before staging" (fun () ->
    sample (fun f store ->
      let names = List.init 16 (fun _ -> String.make 255 'a') in
      let leaf = Store.put_tree store ["x", Store.File f.data] in
      let tree = List.fold_right (fun name child ->
        Store.put_tree store [name, Store.Directory child]) names leaf in
      let f = with_app f store tree (package []) in
      node_failure store f (Printf.sprintf "%s: the tree holds \"%s\", which is not a tree path"
        (node_text f.app) (String.concat "/" (names @ ["x"])))));
  List.iter (fun (name, fault, message) -> test name (fun () ->
    sample (fun f _ ->
      alter_root_to_be fault;
      Fun.protect ~finally:(fun () -> alter_root_to_be 0) (fun () ->
        failure f "install" ("the root to be differs from its packages: " ^ message))))) [
    "extra file in the root to be", 1, "no package provides bin/extra";
    "wrong executable flag in the root to be", 2, "the executable flag of bin/hlab-app is not that of its package";
    "missing file in the root to be", 3, "bin/runtime is absent";
    "symlink in the root to be", 4, "bin/link is neither a file nor a directory";
    "empty directory in the root to be", 5, "the directory bin/empty is empty";
  ];
  test "a 3072-file package prepares and installs the exact tree" large_package;
  tree_entry_bounds ();
  finish ()
