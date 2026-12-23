open Test_support

external fail_work_removal : bool -> unit = "installation_test_fail_work_removal"
external create_late_root : bool -> unit = "installation_test_create_late_root"
external cleanup_fault : int -> unit = "installation_test_cleanup_fault"

let platform = "x86_64-unknown-linux-gnu"
let package_0 = "kit:app"
let file ?(flag = 0) ?(requirements = []) path =
  str path ^ u8 flag ^ list Fun.id requirements
let package ?(version = 1) ?(name = package_0) ?(platform = platform)
    ?(requires = []) ?(commands = []) files =
  "HPKG\001" ^ u8 version ^ str name ^ "\001" ^ str platform ^ list str requires
  ^ list Fun.id files ^ list str commands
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
        [file "bin/hlab-app" ~flag:1 ~requirements:["\001" ^ str "runtime"];
         file "bin/runtime"]) in
      let candidate = Store.put_node handle ~refs:[node_ref app] ~payload:(candidate [package_0]) in
      write_case {store; root; data; bin; tree; app; candidate} handle))

let install f = Installation.install ~store:f.store ~candidate:f.candidate ~root:f.root
let still_empty f = check "root and staging must be absent" (Sys.readdir (Filename.dirname f.root) = [||])
let failure f code message =
  (match install f with
   | Error [{Installation.code=actual; message=received}] -> text code actual; text message received
   | Error _ -> failwith "expected exactly one failure"
   | Ok _ -> failwith "installed an invalid candidate");
  still_empty f

let store_failure f code suffix =
  (match install f with
   | Error [{Installation.code=actual; message}] ->
     text code actual;
     check ("expected suffix: " ^ suffix ^ "; received " ^ message) (String.ends_with ~suffix message)
   | Error _ -> failwith "expected exactly one store failure"
   | Ok _ -> failwith "installed an incomplete candidate");
  still_empty f

let node_failure store f message =
  let expect code received = text "node" code; text message received in
  (* This preflight has no destination; a node failure must already be known here. *)
  (match Installation.read store f.candidate with
   | Error {code; message} -> expect code message
   | Ok _ -> failwith "preflight accepted the nodes");
  failure f "node" message

let with_packages f handle packages =
  let candidate = Store.put_node handle ~refs:(List.map (fun (_, n) -> node_ref n) packages)
    ~payload:(candidate (List.map fst packages)) in
  {f with candidate}

let with_app f handle tree bytes =
  let app = Store.put_node handle ~refs:[tree_ref tree] ~payload:bytes in
  let f = with_packages f handle [package_0, app] in
  {f with app; tree}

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
    with_app f store tree (package [file deep; file "2"]), deep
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
      let deep = String.concat "/" ("!" :: names @ ["data"]) in
      let f = with_app f store tree (package [file deep; file ".moved.1/data"; file "1/data"]) in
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
      let node = Store.put_node store ~refs:[tree_ref tree] ~payload:(package ~name:other [file "bin/companion"]) in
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
  test "installation includes a package reachable only through a transitive requirement" (fun () ->
    sample (fun f store ->
      let leaf = "kit:leaf" and middle = "kit:middle" in
      let leaf_tree = Store.put_tree store ["transitive-data", Store.File f.data] in
      let leaf_node = Store.put_node store ~refs:[tree_ref leaf_tree]
        ~payload:(package ~name:leaf [file "transitive-data"]) in
      let empty = Store.put_tree store [] in
      let middle_node = Store.put_node store ~refs:[tree_ref empty; node_ref leaf_node]
        ~payload:(package ~name:middle ~requires:[leaf] []) in
      let app = Store.put_node store ~refs:[tree_ref f.tree; node_ref middle_node]
        ~payload:(package ~requires:[middle] [file "bin/hlab-app" ~flag:1; file "bin/runtime"]) in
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
  List.iter (fun (name, select, context) -> test name (fun () ->
    sample (fun f _ ->
      let reference = select f in
      Unix.unlink (object_path f.store reference);
      store_failure f "store" ("missing " ^ Cas_ref.any_text reference ^ context)))) [
    "missing blob and its path", (fun f -> Cas_ref.Blob f.data), {| at "bin/runtime" of package kit:app|};
    "missing root tree and its package", (fun f -> tree_ref f.tree), {| at "." of package kit:app|};
    "missing nested tree and its path", (fun f -> tree_ref f.bin), {| at "bin" of package kit:app|};
    "missing package node", (fun f -> node_ref f.app), " as package kit:app of the candidate";
    "missing candidate node", (fun f -> node_ref f.candidate), " as the candidate";
  ];
  test "corrupt package node fails verification and leaves no root" (fun () ->
    sample (fun f _ ->
      let path = object_path f.store (node_ref f.app) in
      let stored = Bytes.of_string (read path) in
      let last = Bytes.length stored - 1 in
      Bytes.set stored last (Char.chr (Char.code (Bytes.get stored last) lxor 1));
      Unix.chmod path 0o600;
      write path (Bytes.unsafe_to_string stored);
      store_failure f "store-corrupt" ("corrupt " ^ node_text f.app ^ " as package kit:app of the candidate")));
  List.iter (fun (name, payload, message) -> test name (fun () ->
    sample (fun f store ->
      let f = with_app f store f.tree payload in
      node_failure store f (node_text f.app ^ ": " ^ message)))) [
    "unknown package version", package ~version:9 [], "unknown package format version 9";
    "unprefixed built command", package ~commands:["app"] [file "app" ~flag:1],
      "command app of a built package does not start with hlab-";
    "unsatisfied beside before staging", package [file "bin/hlab-app" ~flag:1 ~requirements:["\001" ^ str "runtime"]],
      {|bin/hlab-app requires beside "runtime", and bin/runtime is not a file of the package|};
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
      let app = Store.put_node store ~refs:[tree_ref f.tree] ~payload:(package ~name:other
        [file "bin/hlab-app" ~flag:1; file "bin/runtime"]) in
      node_failure store (with_packages f store [package_0, f.app; other, app])
        "packages kit:app and kit:other both provide bin/hlab-app"));
  List.iter (fun (name, make, message) -> test name (fun () ->
    sample (fun f store ->
      let tree, payload = make f store in
      let f = with_app f store tree payload in
      failure f "node" (node_text f.app ^ ": " ^ message)))) [
    "tree symlink is refused and staging cleaned",
      (fun _ s -> Store.put_tree s ["link", Store.Symlink "target"], package []),
      "the tree holds link, which is neither a file nor a directory";
    "tree extra file is refused and staging cleaned",
      (fun f _ -> f.tree, package []),
      "the tree holds bin/hlab-app, which the node does not list";
    "tree wrong executable bit is refused and staging cleaned",
      (fun f _ -> f.tree, package [file "bin/hlab-app"; file "bin/runtime"]),
      "the tree and the node disagree on the executable flag of bin/hlab-app";
    "tree empty directory is refused and staging cleaned",
      (fun _ s -> let empty = Store.put_tree s [] in Store.put_tree s ["empty", Store.Directory empty], package []),
      "the tree holds the empty directory empty";
    "payload file absent from tree is refused and staging cleaned",
      (fun _ s -> Store.put_tree s [], package [file "absent"]),
      "the tree does not hold absent";
  ];
  finish ()
