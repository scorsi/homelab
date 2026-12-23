open Common

external ownership : bool -> unit = "dn_test_ownership"
external ownership_delta_raw : bool -> int -> int -> int -> unit = "dn_test_ownership_delta"
external fail_next_blake3 : unit -> unit = "dn_test_fail_next_blake3"
external incompatible_abi : bool -> unit = "dn_test_incompatible_abi"
external reject_cas_reference : unit -> unit = "dn_test_reject_cas_reference"
external malform_cas_result : unit -> unit = "dn_test_malform_cas_result"
external fail_buffer_copy : int -> unit = "dn_test_fail_buffer_copy"

let ownership_delta ?(trees = 0) store_open errors buffers =
  ownership_delta_raw store_open errors buffers trees

let checked = function Ok x -> x | Error message -> failwith message
let rust = Rust_rules.backend
let rust_registry, _ = checked (Rule.register [rust])
let static_recipe = function
  | Rule.Emit (actions, Rule.Finish exports) -> actions, exports
  | _ -> failwith "expected a static recipe"

(* Where the build files of this suite find the language library and the build vocabulary: the
   lines of the configuration that the suite runs under. *)
type library = { work : string; language_library : string; namespace_projects : string list }
let library = ref None
let interpreted = ref 0

let library_lines () =
  let library = Option.get !library in
  String.concat "" (List.map (fun line -> line ^ "\n")
      (("language-library " ^ library.language_library)
       :: List.map (fun project -> "namespace-project " ^ project) library.namespace_projects))

(* The project that the build file [text] declares at [package], evaluated by the build host in
   a workspace of its own. *)
let interpret ?(package = "foundation/p") registry text =
  let library = Option.get !library in
  incr interpreted;
  let root = library.work / Printf.sprintf "interpret-%d" !interpreted in
  let directory = List.fold_left (fun directory name ->
      ignore (mkdir directory); directory / name) root (components package) in
  ignore (mkdir directory);
  new_file (directory / "build.sexp") text;
  let limits = {Build_index.time_ms = 4000.; memory_bytes = 134217728.; max_depth = 256} in
  match Build_host.evaluate ~before_read:ignore ~before_look:ignore registry ~limits ~root
          ~packages:[package] ~language_library:library.language_library
          ~namespace_projects:library.namespace_projects with
  | Ok (declarations, _) -> List.assoc package declarations
  | Error (failure, _) -> raise (Build_host.Failed failure)

let rust_header name =
  Printf.sprintf {|(ns build {:project %S :product %S}
  (:require [build.core :refer [deftarget]]
            [build.rust :refer [rust-library rust-staticlib rust-binary rust-test]]))
|} name name

let rust_source ?(edition = "2024") ?(optimize = {|"s"|}) ?(crate = "valid_crate")
    ?(flags = {|["-Cpanic=unwind"]|}) ?(features = ":features []") ?(cfgs = ":cfgs []")
    ?(run_srcs = ":run-srcs []") ?(links = "[]")
    rule extra =
  let extra = (if rule = "rust-test" then run_srcs ^ " " else "") ^ extra in
  rust_header "p" ^ Printf.sprintf {|(deftarget target
  (%s {:edition "%s" :optimize %s :crate "%s" :flags %s %s %s :root "lib.rs"
       :srcs ["lib.rs"] :links %s %s}))|} rule edition optimize crate flags features cfgs links extra

let only_target (project : Declaration.project) =
  match project.targets with
  | [decl] -> decl
  | _ -> failwith "expected one target"

let expect_store_error fn =
  match fn () with
  | exception Store.Error (_, msg) -> assert (msg <> "")
  | _ -> failwith "expected a store error"

let expect_hash_error store_open fn =
  fail_next_blake3 ();
  (match fn () with
   | exception Store.Error (1, "hash file: invalid argument") -> ()
   | _ -> failwith "expected the injected hash error");
  ownership store_open

let hash_failure work store decl action output =
  let bytes = Action.encode action in
  expect_hash_error true (fun () -> Action.key bytes);
  let key = Action.key bytes in
  let index_dir = work / "hash-failure-index" in
  let index = Index.open_index index_dir in
  let outputs = ["libexample.rlib", false, output] in
  let expected = rust.exports decl ~sources:[] in
  expect_hash_error true (fun () ->
      Index.publish index key outputs ~validate:(fun () -> failwith "validation attempted")
        (fun _ -> failwith "publication reached a checkpoint"));
  assert (Sys.readdir (index_dir / "tmp") = [||]);
  assert (Index.lookup index store key expected = None);
  Index.publish index key outputs ~validate:(fun () -> ()) ignore;
  expect_hash_error true (fun () -> Index.lookup index store key expected);
  let spec = List.hd expected in
  let artifact = Artifact.bind spec output in
  assert (Index.lookup index store key expected = Some [artifact]);
  match Index.lookup index store key [{spec with name = "wrong"}] with
  | exception Error ("index-corrupt", _) -> ()
  | _ -> failwith "an index result bound an unpromised output name"

let boundary work launcher path =
  let scratch = work / "scratch" and traces = work / "traces" in
  let trace = traces / "boundary.trace" in
  let good = work / "good.rs" and bad = work / "bad.rs" and test = work / "test.rs" in
  new_file good "pub fn answer() -> u32 { 42 }\n";
  new_file bad "not Rust source\n";
  new_file test {|
    #[test]
    fn declared_environment() {
        assert_eq!(std::env::var("BUILD_ENGINE_BOUNDARY").unwrap(), "visible");
    }
  |};
  Unix.mkdir traces 0o700;
  expect_store_error (fun () -> Store.with_store (work / "missing") (fun _ -> ()));
  ownership false;
  let created = work / "created-store" in
  let create layout_version = Store.create created ~layout_version ~algorithm:"b3" ~encoding:"none" in
  let expect_abi_mismatch operation =
    match Action.store_call operation with
    | exception Error ("execution", "store ABI version mismatch: expected 5, got 0") -> ()
    | _ -> failwith "expected the incompatible store ABI to be refused"
  in
  incompatible_abi true;
  expect_abi_mismatch (fun () -> Store.blake3 "test");
  expect_abi_mismatch (fun () -> Store.hash_file good);
  expect_abi_mismatch (fun () -> create 1l);
  expect_abi_mismatch (fun () -> Store.with_store created (fun _ -> ()));
  incompatible_abi false;
  assert (not (Sys.file_exists created));
  report "PASS incompatible store ABI refuses operations";
  expect_store_error (fun () -> create 2l);
  ownership false;
  create 1l;
  ownership false;
  expect_store_error (fun () -> create 1l);
  ownership false;
  Store.with_store created (fun _ -> ownership true);
  ownership false;
  report "PASS explicit store creation and create error ownership";
  expect_hash_error false (fun () -> Store.blake3 "test");
  let target rule =
    rust_source ~optimize:{|"2"|} ~crate:"example" ~flags:"[]" rule ""
    |> interpret rust_registry |> only_target
  in
  let library = target "rust-library" in
  let store_dir = work / "store" in
  let check_paths () = Build_paths.check_scratch "execution" scratch ["store", store_dir] trace in
  Scratch.with_directory ~check_paths scratch @@ fun scratch ->
  Store.with_store store_dir (fun store ->
      let action_for (stage : Rule.action) inputs consumed =
        let runner = Store.hash_file launcher in
        let environment = ["BUILD_ENGINE_BOUNDARY", "visible"; "LC_ALL", "C"; "PATH", path] in
        Action.make ~toolchain:"rust" ~platform:"x86_64-unknown-linux-gnu"
          ~identity:(Store.blake3 "boundary-test") ~scratch_root:scratch.Scratch.path
          ~runner ~environment ~inputs ~consumed stage.operation
      in
      let stages target = rust.recipe target ~platform:(Some "x86_64-unknown-linux-gnu") ~libraries:Map.empty ~sources:["compile", ["lib.rs"]; "run", []]
          ~dependencies:[] ~exports:(rust.exports target ~sources:[]) |> static_recipe |> fst in
      let compile_artifact target source =
        action_for (List.hd (stages target)) ["work/lib.rs", false, Store.put_file store source] [] in
      let run launcher trace_name action =
        let key = Action.encode action |> Action.key in
        Execution.run ~store ~scratch ~trace ~trace_name ~launcher ~key action
      in
      let success () = match run launcher "rlib" (compile_artifact library good) with
        | Ok ["libexample.rlib", _, r] ->
            ownership true;
            assert (Store.contains store r);
            r
        | Error err -> failwith err.message
        | Ok _ -> failwith "missing real output reference"
      in
      let first = success () in
      hash_failure work store library (compile_artifact library good) first;
      (match run launcher "rlib" (compile_artifact library bad) with
       | Error {code = Execution.Execution; message} ->
           assert (String.starts_with ~prefix:"exited with status " message)
       | _ -> failwith "expected a tool failure");
      ownership true;
      assert (Cas_ref.equal first (success ()));
      (match run (work / "no-runner") "rlib" (compile_artifact library good) with
       | Error {code = Execution.Runner; _} -> ()
       | _ -> failwith "expected a runner error");
      ownership true;
      let restored = work / "restored.rlib" in
      Store.materialize store first restored false;
      assert (Cas_ref.equal (Store.hash_file restored) first);
      expect_store_error (fun () -> Store.materialize store first restored false);
      let test_decl = target "rust-test" in
      let executable = match run launcher "test-compile" (compile_artifact test_decl test) with
        | Ok ["test", true, executable] -> executable
        | Error err -> failwith err.message
        | Ok _ -> failwith "missing Rust test executable" in
      (match run launcher "test-run" (action_for (List.nth (stages test_decl) 1) [] ["test", true, executable]) with
       | Ok ["stderr", false, _; "stdout", false, stdout] ->
           let log = work / "test-stdout" in
           Store.materialize store stdout log false;
           assert (read log |> String.split_on_char '\n' |> List.exists (String.starts_with ~prefix:"test result: ok"))
       | Error err -> failwith err.message
       | _ -> failwith "missing Rust test streams");
      ownership true);
  ownership false;
  report "PASS buffer hash errors: no digest or action key, no index publication or miss, errors released once";
  report "PASS execution success, tool failure, success and store error ownership in one process"

let cas_ref () =
  let digest = "0123456789abcdef" in
  let digest = digest ^ digest ^ digest ^ digest in
  let text = "blob,18446744073709551615,b3:" ^ digest in
  let wire = "\001" ^ String.make 8 '\xff' ^ "\001" ^ unhex digest in
  let reference = Option.get (Cas_ref.of_text text) in
  let decoded = Option.get (Cas_ref.blob_of_wire wire) in
  assert (Cas_ref.equal reference decoded && Cas_ref.compare reference decoded = 0);
  assert (Cas_ref.wire reference = wire && Cas_ref.text decoded = text);
  let zero = Option.get (Cas_ref.of_text ("blob,000,b3:" ^ digest)) in
  assert (Cas_ref.text zero = "blob,0,b3:" ^ digest);
  assert (Cas_ref.compare zero reference < 0 && not (Cas_ref.equal zero reference));
  List.iter (fun s -> assert (Cas_ref.of_text s = None))
    ["tree,0,b3:" ^ digest; "blob,0,sha256:" ^ digest;
     "blob,0,b3:" ^ String.sub digest 1 63; "blob,0,b3:" ^ digest ^ "0";
     "blob,0,b3:g" ^ String.sub digest 1 63;
     "blob,0,b3:" ^ String.uppercase_ascii digest;
     "blob,0x1,b3:" ^ digest; "blob,-1,b3:" ^ digest;
     "blob,18446744073709551616,b3:" ^ digest];
  List.iter (fun s -> assert (Cas_ref.blob_of_wire s = None))
    [String.sub wire 0 41; wire ^ "\000"; "\002" ^ String.sub wire 1 41;
     String.sub wire 0 9 ^ "\002" ^ String.sub wire 10 32];
  report "PASS blob reference wire/text round trip and validation";
  reference

let any_references vectors =
  let open Cas_ref in
  List.iter (fun (reference, tag, kind, size, digest) ->
      let raw = String.make 1 tag ^ "\000\000\000\000\000\000\000\000\001" ^ unhex digest in
      let wire = Bytes.of_string raw in
      Bytes.set_int64_le wire 1 size;
      let wire = Bytes.to_string wire in
      let text = Printf.sprintf "%s,%Lu,b3:%s" kind size digest in
      assert (any_wire reference = wire);
      assert (any_text reference = text);
      let of_wire = Option.get (any_of_wire wire) in
      let of_text = Option.get (any_of_text text) in
      assert (any_equal reference of_wire);
      assert (any_equal of_wire of_text);
      assert (any_compare reference of_text = 0);
      assert (any_of_wire (String.sub wire 0 41) = None);
      assert (any_of_wire (wire ^ "\000") = None);
      assert (any_of_wire ("\000" ^ String.sub wire 1 41) = None);
      assert (any_of_wire (String.sub wire 0 9 ^ "\002" ^ unhex digest) = None);
      let with_size s = kind ^ "," ^ s ^ ",b3:" ^ digest in
      assert (any_text (Option.get (any_of_text (with_size ("00" ^ Int64.to_string size)))) = text);
      List.iter (fun s -> assert (any_of_text s = None))
        [with_size ""; with_size "-1"; with_size "0x1"; with_size "18446744073709551616";
         "unknown,0,b3:" ^ digest; kind ^ ",0,sha256:" ^ digest;
         kind ^ ",0,b3:" ^ String.uppercase_ascii digest;
         kind ^ ",0,b3:" ^ String.sub digest 0 63; kind ^ ",0,b3:g" ^ String.sub digest 1 63];
      (match reference with
       | Blob blob ->
           assert (any_wire reference = Cas_ref.wire blob);
           assert (any_text reference = Cas_ref.text blob);
           let larger = Option.get (Cas_ref.of_text (with_size "18446744073709551615")) in
           assert (any_compare reference (Blob larger) = Cas_ref.compare blob larger)
       | Tree _ | Node _ ->
           assert (blob_of_wire wire = None);
           assert (Cas_ref.of_text text = None)))
    vectors;
  List.iter (fun (left, _, _, _, _) ->
      List.iter (fun (right, _, _, _, _) ->
          assert (any_compare left right = String.compare (any_wire left) (any_wire right));
          assert (any_equal left right = (any_wire left = any_wire right)))
        vectors)
    vectors

let tree_boundary work =
  let open Cas_ref in
  let directory = work / "abi4-store" in
  Store.create directory ~layout_version:1l ~algorithm:"b3" ~encoding:"none";
  ownership_delta false 0 0;
  let zero_digest = "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213" in
  let link_digest = "190099952ece0b6bad1253b39d413ec950901b2386ce9bf7ee04b74e62736862" in
  let node_digest = "c8f30573b34c4852fc7c7aa1f137eadf0c2863f2670036ced51098d85ef6ec8d" in
  let zero = "blob,1,b3:" ^ zero_digest in
  let link = "tree,19,b3:" ^ link_digest in
  let one = "node,58,b3:" ^ node_digest in
  let blob = Option.get (of_text zero) in
  let tree = match any_of_text link with Some (Tree tree) -> tree | _ -> assert false in
  let node = match any_of_text one with Some (Node node) -> node | _ -> assert false in
  any_references
    [Blob blob, '\001', "blob", 1L, zero_digest; Tree tree, '\002', "tree", 19L, link_digest;
     Node node, '\003', "node", 58L, node_digest];
  assert ([Store.err_invalid; Store.err_io; Store.err_corrupt; Store.err_exists;
           Store.err_memory; Store.err_missing] = [1; 2; 3; 4; 5; 6]);
  let object_path kind digest =
    directory / "objects" / kind / String.sub digest 0 2 / ("b3:" ^ digest) in
  let corrupt path =
    let bytes = Bytes.of_string (read path) in
    Bytes.set bytes 5 '!';
    Out_channel.with_open_bin path (fun channel -> Out_channel.output_bytes channel bytes) in
  let ok ?(trees = 0) buffers action =
    let result = action () in
    ownership_delta ~trees true 0 buffers;
    result in
  let error ?(errors = 1) ?(buffers = 0) ?suffix label code action =
    match action () with
    | exception Store.Error (actual, message) ->
        if actual <> code || message = "" ||
           not (Option.fold ~none:true ~some:(fun suffix -> String.ends_with ~suffix message) suffix) then
          failwith (Printf.sprintf "%s: unexpected Store.Error (%d, %S); expected code %d%s"
                      label actual message code
                      (Option.fold ~none:"" ~some:(Printf.sprintf " with suffix %S") suffix));
        ownership_delta true errors buffers
    | _ -> failwith (label ^ ": expected Store.Error") in
  let missing label reference action = error ~suffix:("missing " ^ reference) label Store.err_missing action in
  let corrupt_error label reference action = error ~suffix:("corrupt " ^ reference) label Store.err_corrupt action in
  let invalid label action = error label Store.err_invalid action in
  Store.with_store directory (fun store ->
      let put_tree entries () = Store.put_tree store entries in
      let put_node refs payload () = Store.put_node store ~refs ~payload in
      let read_node node () = Store.read_node store node in
      let read_tree tree () = Store.read_tree store tree in
      let closure reference () = Store.closure store reference in
      let materialize tree dest () = Store.materialize_tree store tree dest ~writable:true in
      let target path = work / ("abi4-" ^ path) in
      let absent path = assert (stat_opt path = None) in
      let dest = target "missing-root" in
      missing "materialize absent root" (link ^ {| at "."|}) (materialize tree dest);
      absent dest;
      missing "put_tree with absent blob" zero (put_tree ["missing", Store.File blob]);
      missing "put_node with absent blob" zero (put_node [Blob blob] "");
      missing "read absent node" one (read_node node);
      missing "closure of absent node" one (closure (Node node));
      missing "closure of absent tree" link (closure (Tree tree));
      missing "read absent tree" link (read_tree tree);
      let dest = target "missing-blob" in
      missing "materialize absent blob" zero (fun () -> Store.materialize store blob dest false);
      absent dest;
      assert (List.equal any_equal (ok 1 (closure (Blob blob))) [Blob blob]);

      let source = target "zero" in
      new_file source "\000";
      assert (Cas_ref.equal (Store.put_file store source) blob);
      invalid "put_tree with invalid name" (put_tree ["bad/name", Store.File blob]);
      invalid "put_node with oversized payload" (put_node [] (String.make 65537 '\000'));
      invalid "materialize_tree with relative destination" (materialize tree "relative");
      reject_cas_reference ();
      invalid "read_node with rejected ABI reference" (read_node node);
      reject_cas_reference ();
      invalid "closure with rejected ABI reference" (closure (Tree tree));
      reject_cas_reference ();
      invalid "read_tree with rejected ABI reference" (read_tree tree);

      let link_tree = ok 0 (put_tree ["\xffx", Store.Symlink "../"]) in
      assert (any_equal (Tree link_tree) (Tree tree));
      assert (ok ~trees:1 0 (read_tree link_tree) = ["\xffx", Store.Symlink "../"]);
      let single_node = ok 0 (put_node [Blob blob] "\xff\000") in
      assert (any_equal (Node single_node) (Node node));
      let refs, payload = ok 2 (read_node single_node) in
      assert (List.equal any_equal refs [Blob blob]);
      assert (payload = "\xff\000");
      let empty = ok 0 (put_node [] "") in
      assert (ok 2 (read_node empty) = ([], ""));
      let name = "a\"b\\\n\xff" in
      let sub = ok 0 (put_tree [name, Store.Executable blob]) in
      let mixed = ok 0 (put_tree ["\xffx", Store.Symlink "../"; "\x80", Store.Executable blob;
                                   "child", Store.Directory sub; "a", Store.File blob]) in
      let entries = ok ~trees:1 0 (read_tree mixed) in
      (match entries with
       | ["a", Store.File file; "child", Store.Directory child;
          "\x80", Store.Executable executable; "\xffx", Store.Symlink "../"] ->
           assert (equal file blob && equal executable blob && any_equal (Tree child) (Tree sub))
       | _ -> failwith "read_tree did not return the four entries in canonical order");
      assert (any_equal (Tree (ok 0 (put_tree entries))) (Tree mixed));
      let root = ok 0 (put_tree ["link", Store.Symlink "no-target"; "lib", Store.Directory sub;
                                 "regular", Store.File blob]) in
      let refs = [Tree root; Blob blob; Node node; Blob blob] in
      let parent = ok 0 (put_node refs "\xff\000opaque") in
      let read_refs, payload = ok 2 (read_node parent) in
      assert (List.equal any_equal read_refs refs);
      assert (payload = "\xff\000opaque");
      assert (List.equal any_equal (ok 1 (closure (Node parent))) [Node parent; Tree root; Blob blob; Node node; Tree sub]);

      List.iter (fun (writable, mode, execute) ->
          let dest = target (if writable then "writable" else "read-only") in
          let directory = dest / "lib" in
          let regular = dest / "regular" and executable = directory / name in
          (* Restore write permission for the runner's cleanup, even if a mode
             assertion below detects a mismatch. *)
          let restore path =
            match stat_opt path with
            | Some stat when stat.Unix.st_kind = Unix.S_REG || stat.st_kind = Unix.S_DIR ->
                Unix.chmod path (stat.st_perm lor 0o200)
            | _ -> () in
          let root_stat, dir_stat, regular_stat, exec_stat =
            Fun.protect ~finally:(fun () -> List.iter restore [dest; directory; regular; executable])
              (fun () ->
                 Store.materialize_tree store root dest ~writable;
                 Unix.lstat dest, Unix.lstat directory, Unix.lstat regular, Unix.lstat executable) in
          ownership_delta true 0 0;
          assert (root_stat.st_kind = Unix.S_DIR && root_stat.st_perm = execute);
          assert (dir_stat.st_kind = Unix.S_DIR && dir_stat.st_perm = execute);
          assert (regular_stat.st_kind = Unix.S_REG && regular_stat.st_perm = mode);
          assert (exec_stat.st_kind = Unix.S_REG && exec_stat.st_perm = execute);
          assert (read regular = "\000");
          assert (read executable = "\000");
          let link = dest / "link" in
          assert ((Unix.lstat link).st_kind = Unix.S_LNK);
          assert (Unix.readlink link = "no-target");
          error "materialize_tree at existing destination" Store.err_exists (materialize root dest))
        [false, 0o444, 0o555; true, 0o644, 0o755];

      (* Safe OCaml callers cannot build malformed references. After a successful
         ABI call the wrapper can still substitute a malformed wire value while
         tracking the real allocations, so result decoding must release them. *)
      malform_cas_result ();
      error ~errors:0 ~buffers:2 "read_node decoding malformed result" Store.err_invalid (read_node single_node);
      malform_cas_result ();
      error ~errors:0 ~buffers:1 "closure decoding malformed result" Store.err_invalid (closure (Node parent));
      malform_cas_result ();
      (match read_tree link_tree () with
       | exception Store.Error (code, "invalid tree entry returned by store") ->
           assert (code = Store.err_invalid);
           ownership_delta ~trees:1 true 0 0
       | _ -> failwith "read_tree did not report the malformed entry as invalid");

      let copy_failure ?(trees = 0) label ordinal buffers call =
        fail_buffer_copy ordinal;
        match call () with
        | exception Out_of_memory -> ownership_delta ~trees true 0 buffers
        | _ -> failwith (label ^ ": expected Out_of_memory while copying a store result") in
      copy_failure "read_node copy 1" 1 2 (read_node single_node);
      copy_failure "read_node copy 2" 2 2 (read_node single_node);
      copy_failure "closure copy" 1 1 (closure (Node parent));
      copy_failure ~trees:1 "read_tree copy 1" 1 0 (read_tree link_tree);
      copy_failure ~trees:1 "read_tree copy 2" 2 0 (read_tree link_tree);

      let blob_path = object_path "blob" zero_digest in
      let nested = zero ^ {| at "lib/a\"b\\\x0a\xff"|} in
      Unix.unlink blob_path;
      let dest = target "missing-child" in
      missing "materialize missing child" nested (materialize root dest);
      Unix.chmod dest 0o700;
      Unix.chmod (dest / "lib") 0o700;
      absent (dest / "lib" / name);
      let refs, payload = ok 2 (read_node single_node) in
      assert (List.equal any_equal refs [Blob blob] && payload = "\xff\000");
      assert (Cas_ref.equal (Store.put_file store source) blob);
      corrupt blob_path;
      corrupt_error "put_tree with corrupt blob" zero (put_tree ["corrupt", Store.File blob]);
      corrupt_error "put_node with corrupt blob" zero (put_node [Blob blob] "");
      let dest = target "corrupt-child" in
      corrupt_error "materialize corrupt child" nested (materialize root dest);
      Unix.chmod dest 0o700;
      Unix.chmod (dest / "lib") 0o700;
      absent (dest / "lib" / name);

      corrupt (object_path "node" node_digest);
      corrupt_error "read corrupt node" one (read_node single_node);
      corrupt_error "closure reaches corrupt node" one (closure (Node parent));
      corrupt (object_path "tree" link_digest);
      corrupt_error "read corrupt tree" link (read_tree tree);
      let dest = target "corrupt-root" in
      corrupt_error "materialize corrupt root" (link ^ {| at "."|}) (materialize tree dest);
      absent dest;

      let leaf_digest = "4032d48a41254d3a84fcb75bf4d7496dca7bf7fbd605814d1e3fc44cb351184f" in
      let leaf_ref = "tree,10,b3:" ^ leaf_digest in
      let leaf = ok 0 (put_tree []) in
      assert (any_text (Tree leaf) = leaf_ref);
      assert (ok ~trees:1 0 (read_tree leaf) = []);
      let name = String.make 255 '\xff' in
      let root = List.fold_left (fun child name ->
          ok 0 (put_tree [name, Store.Directory child])) leaf (List.init 8 (fun _ -> name)) in
      Unix.unlink (object_path "tree" leaf_digest);
      let segment = String.concat "" (List.init 255 (fun _ -> "\\xff")) in
      let path = String.concat "/" (List.init 8 (fun _ -> segment)) in
      let suffix = "missing " ^ leaf_ref ^ " at \"" ^ path ^ "\"" in
      assert (String.length suffix > 8192);
      (match materialize root (target "long-missing-tree") () with
       | exception Store.Error (code, message) ->
           ownership_delta true 1 0;
           assert (code = Store.err_missing);
           if not (String.ends_with ~suffix message) then
             failwith (Printf.sprintf "long missing-tree diagnostic (%d bytes) lacks the complete escaped path"
                         (String.length message))
       | () -> failwith "expected missing tree at the end of the long path"));
  ownership false;
  report "PASS store ABI 5 round trips, diagnostics and ownership on success and error paths"

let action_key vectors =
  In_channel.with_open_text vectors (fun channel ->
      let rec rows () = match input_line channel with
        | exception End_of_file -> ()
        | line ->
            (match String.split_on_char '\t' line with
             | [_; _; _; canonical; expected] ->
                 let key = Action_key.of_canonical ~blake3:Store.blake3 (unhex canonical) in
                 assert (Action_key.hex key = expected);
                 assert (Action_key.wire key = unhex expected)
             | _ -> failwith "invalid v2 known-answer row");
            rows () in
      rows ());
  report "PASS v2 action key known answers"

let capability_syntax () =
  let check what predicate expected text =
    if predicate text <> expected then
      failwith (Printf.sprintf "%s %S: expected acceptance = %b" what text expected) in
  let name = check "capability name" Artifact.capability_name in
  List.iter (name true) ["a"; "z"; "posix-shell"; "z0-9-"; String.make 64 'a'];
  List.iter (name false)
    [""; String.make 65 'a'; "0a"; "-a"; "A"; "aA"; "a_b"; "a.b"; "a/b"; "a b"; "aé"; "a\000"];
  let path = check "capability path" Artifact.capability_path in
  List.iter (path true)
    ["/a"; "/bin/sh"; "/répertoire/時計"; "/.hidden/..name"; "/with spaces"; "/\u{10000}"; "/\u{10ffff}"];
  List.iter (path false)
    [""; "bin/sh"; "/"; "//bin/sh"; "/bin//sh"; "/bin/sh/"; "/."; "/.."; "/bin/./sh";
     "/bin/../sh"; "/bin/sh/."; "/bin/sh/.."; "/bin/\000sh"; "/bin/\xff"; "/bin/\xc0\xaf"];
  assert (Artifact.posix_shell = "posix-shell");
  report "PASS runtime capability names, paths and POSIX shell token"

let requirement_order () =
  let open Artifact in
  let ascending =
    [Beside "Z"; Beside "a"; Beside "a-"; Beside "é";
     Capability {name = "a"; path = "/Z"}; Capability {name = "a"; path = "/a"};
     Capability {name = "a"; path = "/é"}; Capability {name = "a-"; path = "/a"};
     Capability {name = "z"; path = "/a"}] in
  List.iteri (fun i left ->
      List.iteri (fun j right ->
          let compared = compare_requirement left right in
          assert (Int.compare compared 0 = Int.compare i j))
        ascending)
    ascending;
  assert (compare_requirement (Beside "same") (Beside (String.concat "" ["sa"; "me"])) = 0);
  assert (compare_requirement
            (Capability {name = "same"; path = "/same"})
            (Capability {name = "same"; path = String.concat "" ["/sa"; "me"]}) = 0);
  report "PASS requirement comparison orders forms, bytewise names and paths and identifies equality"

let artifact_report_preserves_specification blob =
  let open Artifact in
  let launcher = {
    name = "launcher"; kind = Executable; role = "entry"; abi = Some "fixture-abi";
    executable = true;
    requirements = [Beside "runtime"; Capability {name="posix-shell"; path="/bin/sh"}]
  } in
  let runtime = {
    name = "runtime"; kind = Specific ("fixture", "runtime"); role = "support"; abi = None;
    executable = false; requirements = []
  } in
  let actual = Formats.artifact_report ~consumer:"reader"
      ["writer:app", Some ("ocaml", "x86_64-unknown-linux-gnu"),
       [bind launcher blob; bind runtime blob]] in
  (* Test the report format with chosen promises; the OCaml distribution docs
     do not assign kind, role or ABI tokens to its five particular outputs. *)
  let bytes = Buffer.create 256 in
  let raw = Buffer.add_string bytes in
  let str text = Buffer.add_int32_le bytes (Int32.of_int (String.length text)); raw text in
  raw "HBLD\007\001"; str "reader"; raw "\001\000\000\000";
  str "writer:app"; raw "\001"; str "ocaml"; str "x86_64-unknown-linux-gnu"; raw "\002\000\000\000";
  str "launcher"; raw "\001"; str "entry"; raw "\001"; str "fixture-abi"; raw "\001";
  raw (Cas_ref.wire blob); raw "\002\000\000\000";
  raw "\001"; str "runtime"; raw "\002"; str "posix-shell"; str "/bin/sh";
  str "runtime"; raw "\004"; str "fixture"; str "runtime"; str "support"; raw "\000\000";
  raw (Cas_ref.wire blob); raw "\000\000\000\000";
  if actual <> Buffer.contents bytes then
    failwith "artifact report changed a promised kind, role, ABI, flag, reference or requirement";
  report "PASS artifact report preserves kind, role and ABI on an artifact with requirements"

let requirement_checks () =
  let open Artifact in
  let a = Beside "a" and z = Beside "z" in
  let quoted = Beside "a\"\\\n" in
  let shell = Capability {name = "posix-shell"; path = "/bin/sh"} in
  let other_shell = Capability {name = "posix-shell"; path = "/usr/bin/sh"} in
  let unknown = Capability {name = "future-1"; path = "/somewhere"} in
  let bad_name = Capability {name = "bad\"\\\n"; path = "relative"} in
  let bad_path = Capability {name = "posix-shell"; path = "/bad\"\\\000"} in
  let check requirements =
    check_requirements ~outputs:["a"; "a\"\\\n"; "self"; "z"]
      {name = "self"; kind = Log; role = "self"; abi = None; executable = false; requirements} in
  List.iter (fun requirements -> assert (check requirements = Ok ()))
    [[]; [a]; [shell]; [a; quoted; z; unknown; shell; other_shell]];
  List.iter (fun (case, requirements, expected) ->
      match check requirements with
      | Error actual when actual = expected -> ()
      | Error actual -> failwith (Printf.sprintf "%s: expected %S, got %S" case expected actual)
      | Ok () -> failwith (case ^ ": invalid requirements accepted"))
    ["artifact itself", [Beside "self"], {|beside "self" is the artifact itself|};
     "missing export", [Beside "missing\"\n"], {|beside "missing\"\n" is not an export of the target|};
     "invalid name before path", [bad_name], {|invalid capability name "bad\"\\\n"|};
     "invalid path", [bad_path], {|invalid path "/bad\"\\\000" of capability posix-shell|};
     "repeated sibling", [quoted; quoted], {|beside "a\"\\\n" is repeated|};
     "non-adjacent repetition before descent", [a; z; a], {|beside "a" is repeated|};
     "repeated capability", [shell; shell], {|capability posix-shell at "/bin/sh" is repeated|};
     "descending sibling", [z; quoted], {|beside "a\"\\\n" is out of order|};
     "descending capability path", [other_shell; shell], {|capability posix-shell at "/bin/sh" is out of order|};
     "first invalid requirement", [bad_path; Beside "self"], {|invalid path "/bad\"\\\000" of capability posix-shell|};
     "invalid element before repeat or order", [z; a; z; bad_name], {|invalid capability name "bad\"\\\n"|};
     "first repeated occurrence before descents", [z; a; a; z], {|beside "a" is repeated|};
     "first descent", [shell; unknown; z; a], {|capability future-1 at "/somewhere" is out of order|}];
  report "PASS requirement lists accept canonical values and refuse the first fault with its exact reason"

let run_vector work vectors =
  let workspace = work / "workspace" in
  let _, backends = checked (Rule.register [rust]) in
  let cfg = Config.read (work / "config") and scratch_root = "/homelab-action-vector-scratch" in
  let label = "vectors:check" in
  let expected = read vectors |> String.split_on_char '\n' |> List.find_map (fun row ->
      match String.split_on_char '\t' row with
      | ["base"; target; "run"; hex; key] when target = label -> Some (unhex hex, key)
      | _ -> None) |> Option.get in
  Plan.with_inputs rust_registry backends cfg workspace None [label] (fun ~check ~remeasure:_ ~labels:_ tools _ nodes ->
      let node = List.find (fun (n : Graph.node) -> n.label = label) nodes in
      let recipe, inputs, mounts = Plan.prepare_with_tools tools node in
      let compile, run = match fst (static_recipe recipe) with [compile; run] -> compile, run | _ -> assert false in
      let spec = fst (List.hd compile.operation.outputs) in
      let resolve earlier = Plan.resolve cfg ~scratch_root tools Graph.hash node inputs mounts Map.empty earlier run in
      assert (resolve Map.empty = None);
      let executable = work / "vector-test-executable" in
      new_file executable "vector test executable";
      Store.with_store (work / "store") (fun store ->
          let reference = Store.put_file store executable in
          let index = Index.open_index (work / "vector-index") in
          let producer_key = Action.key "fixture producer" in
          Index.publish index producer_key [spec.name, true, reference] ~validate:(fun () -> ()) ignore;
          let compiled = Option.get (Index.lookup index store producer_key [spec]) in
          let _, action, _ = Option.get (resolve (Map.singleton compile.id compiled)) in
          let bytes = Action.encode action in
          assert ((bytes, Action_key.hex (Action.key bytes)) = expected));
      check ());
  report "PASS v2 run-action bytes and key after resolving an indexed internal executable reference"

let closed_action reference =
  let open Action in
  let artifact name : Artifact.spec =
    {name; kind = Log; role = name; abi = None; executable = false; requirements = []} in
  let output name = artifact name, File ("out/" ^ name) in
  let step = {program = Launcher; cwd = "work"; stdin = Null; stdout = "stdout"; stderr = "stderr";
              argv = [[Input_path "work/a"]; [Input_path "work/b"]]} in
  let make ?(root = "/vector") ?(env = ["B", "b"; "A", "a"]) ?(steps = [step])
      ?(inputs = ["work/b", false, reference; "work/a", false, reference])
      ?(consumed = []) ?(outputs = [output "b"; output "a"]) () =
    Action.make ~toolchain:"test" ~identity:(Store.blake3 "test") ~runner:reference ~platform:"test"
      ~scratch_root:root ~environment:env ~inputs ~consumed {steps; outputs}
    |> Action.encode in
  let original = make () in
  assert (make ~env:["A", "a"; "B", "b"] ~inputs:["work/a", false, reference; "work/b", false, reference]
      ~outputs:[output "a"; output "b"] () = original);
  assert (make ~steps:[{step with argv = List.rev step.argv}] () <> original);
  assert (make ~root:"/other-root" () <> original);
  let invalid f = match f () with exception Formats.Invalid _ -> () | _ -> assert false in
  invalid (fun () -> make ~env:["A", "a"; "A", "b"] ());
  invalid (fun () -> make ~consumed:["work/a", false, reference] ());
  invalid (fun () -> make ~consumed:["work/a/b", false, reference] ());
  invalid (fun () -> make ~outputs:[output "a"; output "a"] ());
  invalid (fun () -> make ~outputs:[artifact "a", File "stdout"] ());
  invalid (fun () -> make ~outputs:[artifact "a", Stdout 1] ());
  invalid (fun () -> make ~steps:[{step with program = Mounted "work/a"}] ());
  invalid (fun () -> make ~steps:[{step with argv = [[Input_path "work/unknown"]]}] ());
  report "PASS v2 sets, ordered argv, scratch root, path collisions and unresolved placeholders"

let requirements_outside_action_key reference =
  let spec : Artifact.spec =
    {name = "tool"; kind = Executable; role = "tool"; abi = None; executable = true; requirements = []} in
  let helper : Artifact.spec =
    {name = "helper"; kind = Log; role = "helper"; abi = None; executable = false; requirements = []} in
  let step : Action.step =
    {program = Launcher; cwd = "work"; stdin = Null; stdout = "stdout"; stderr = "stderr"; argv = []} in
  let encode requirements =
    let operation : Action.operation =
      {steps = [step]; outputs = [helper, Stdout 0; {spec with requirements}, File "out/tool"]} in
    Action.make ~toolchain:"test" ~identity:(Store.blake3 "test") ~runner:reference ~platform:"test"
      ~scratch_root:"/vector" ~environment:[] ~inputs:[] ~consumed:[] operation |> Action.encode in
  let plain = encode [] in
  List.iter (fun requirements ->
      let with_requirements = encode requirements in
      assert (with_requirements = plain);
      assert (Action_key.hex (Action.key with_requirements) = Action_key.hex (Action.key plain)))
    [[Beside "helper"]; [Capability {name = "posix-shell"; path = "/bin/sh"}]];
  report "PASS output requirements leave canonical action bytes and keys unchanged"

let rust_declarations () =
  let target = rust_source and interpret = interpret rust_registry in
  List.iter (fun (rule, extra, outputs) ->
       let project = interpret (target rule extra) in
       let decl = only_target project in
       assert (project.name = "p" && Declaration.rule decl = rule);
       let exports = rust.exports decl ~sources:[] in
       assert (List.map (fun (spec : Artifact.spec) -> spec.name) exports = outputs);
       assert (List.for_all (fun (spec : Artifact.spec) -> spec.requirements = []) exports);
       if rule = "rust-test" then begin
         let sources = ["compile", ["lib.rs"]; "run", []] in
         let actions, _ = rust.recipe decl ~platform:(Some "x86_64-unknown-linux-gnu")
             ~libraries:Map.empty ~sources ~dependencies:[] ~exports |> static_recipe in
         let compile = List.hd actions in
         assert (List.map (fun ((spec : Artifact.spec), _) -> spec.name, spec.requirements)
                   compile.operation.outputs = ["test", []])
       end)
    ["rust-library", "", ["libvalid_crate.rlib"];
     "rust-staticlib", "", ["libvalid_crate.a"];
     "rust-binary", {|:output "my-bin"|}, ["my-bin"];
     "rust-test", "", ["stderr"; "stdout"]];
  let refused code text =
    match interpret text with
    | exception Build_host.Failed failure when failure.code = code -> ()
    | _ -> failwith ("expected " ^ code ^ ": " ^ text) in
  (* A field written twice is refused by the reader, before any rule sees it. *)
  refused "evaluation-syntax" (target "rust-binary" {|:output "a" :output "b"|});
  List.iter (refused "evaluation-invalid")
    [target "rust-binary" "";
     target "rust-library" {|:output "a"|};
     target "rust-staticlib" {|:unknown []|};
     target "rust-test" {|:modules []|};
     target ~run_srcs:"" "rust-test" "";
     target ~edition:"2027" "rust-test" "";
     target ~optimize:"2" "rust-test" "";
     target ~optimize:{|"4"|} "rust-test" "";
     target ~crate:"crate-name" "rust-test" "";
     target ~flags:{|["-Clinker=cc"]|} "rust-test" "";
     target ~flags:{|["-Cdebuginfo=1" "-Cdebuginfo=1"]|} "rust-test" "";
     target ~links:{|["p:dep" "p:dep"]|} "rust-library" "";
     target ~features:"" "rust-test" "";
     target ~features:{|:features ["std" "std"]|} "rust-test" "";
     target ~features:{|:features ["space here"]|} "rust-test" "";
     target ~cfgs:"" "rust-test" "";
     target ~cfgs:{|:cfgs ["1name"]|} "rust-test" "";
     target ~cfgs:{|:cfgs ["no-dashes"]|} "rust-test" "";
     target ~cfgs:{|:cfgs ["feature=\"std\""]|} "rust-test" "";
     target ~cfgs:{|:cfgs ["mode=bare"]|} "rust-test" "";
     target ~cfgs:{|:cfgs ["mode=\"quoted\"value\""]|} "rust-test" "";
     target ~cfgs:{|:cfgs ["mode=\"line\nbreak\""]|} "rust-test" "";
     target ~cfgs:{|:cfgs ["mode=\"nul\u0000byte\""]|} "rust-test" "";
     target ~cfgs:{|:cfgs ["same" "same"]|} "rust-test" ""];
  report "PASS all four Rust schemas and their promised output names";
  report "PASS Rust exports and the internal test executable have no runtime requirements"

let dependency ~directory relation producer spec : Rule.dependency =
  {slot = Rule.slot ~directory {Artifact.producer; output = spec}; spec; relation; producer}

let rust_artifacts reference =
  let decl rule extra = rust_source rule extra |> interpret rust_registry |> only_target in
  let library = decl "rust-library" "" and staticlib = decl "rust-staticlib" "" in
  let binary_with features cfgs =
    rust_source ~features ~cfgs "rust-binary" {|:output "my-bin"|}
    |> interpret rust_registry |> only_target in
  let binary = binary_with {|:features ["z-feature" "a_feature"]|}
      {|:cfgs ["zeta" "alpha=\"a\\b\"" "alpha=\"\""]|}
  and test = decl "rust-test" "" in
  let targets = [library; staticlib; binary; test] in
  let check consumer dependencies = rust.check consumer ~sources:["compile", ["lib.rs"]] ~dependencies in
  let direct = dependency ~directory:"work/unused" Rule.Direct in
  List.iter2 (fun consumer row ->
      assert (check consumer [] = Ok ());
      List.iter2 (fun producer allowed ->
          let result = check consumer (List.map (direct "p:producer") (rust.exports producer ~sources:[])) in
          assert (Result.is_ok result = allowed)) targets row)
    targets [[true; false; false; false]; [true; false; false; false];
             [true; true; false; false]; [true; true; false; false]];
  assert (rust.check library ~sources:["compile", ["other.rs"]; "run", ["lib.rs"]] ~dependencies:[] =
          Error "required source not selected: lib.rs");
  let rlib = List.hd (rust.exports library ~sources:[]) and archive = List.hd (rust.exports staticlib ~sources:[]) in
  assert (rlib.kind = Specific ("rust", "rlib") && rlib.role = "valid_crate" && not rlib.executable);
  assert (archive.kind = Static_archive && archive.abi = Some "c" && not archive.executable);
  assert (rust.forward library rlib && not (rust.forward staticlib rlib));
  assert (check binary [direct "p:one" rlib; direct "p:two" {rlib with name = "other.rlib"}] =
          Error "duplicate linked crate name valid_crate from p:two");
  assert (Result.is_error (check binary [direct "p:producer" {archive with abi = None}]));
  let rlib = {rlib with name = "opaque.data"; role = "by_role"} in
  let archive = {archive with name = "libx.rlib"} in
  assert (check binary [direct "p:producer" archive; direct "p:producer" rlib] = Ok ());
  (* Deliberately swap the path conventions for two rlibs: only the typed
     relation, not the directory or the suffix, says whether to emit --extern. *)
  let dependencies = [
    dependency ~directory:"work/_outputs/valid_crate" Direct "p:producer" archive;
    dependency ~directory:"work/_outputs/_transitive/by_role" Direct "p:producer" rlib;
    dependency ~directory:"work/_outputs/a_crate" Direct "p:producer" {rlib with name = "z.data"; role = "a_crate"};
    dependency ~directory:"work/_outputs/inherited" Inherited "p:shared"
      {rlib with name = "libinherited.rlib"; role = "inherited"}] in
  let operation binary =
    let recipe = rust.recipe binary ~platform:(Some "x86_64-unknown-linux-gnu") ~libraries:Map.empty ~sources:["compile", ["lib.rs"]] ~dependencies
        ~exports:(rust.exports binary ~sources:[]) in
    (List.hd (fst (static_recipe recipe))).operation in
  let permuted = binary_with {|:features ["a_feature" "z-feature"]|}
      {|:cfgs ["alpha=\"\"" "zeta" "alpha=\"a\\b\""]|} in
  let operation = let original = operation binary in
    assert (operation permuted = original);
    let without_features = binary_with ":features []" {|:cfgs ["zeta" "alpha=\"a\\b\"" "alpha=\"\""]|} in
    let without_cfgs = binary_with {|:features ["z-feature" "a_feature"]|} ":cfgs []" in
    assert (operation without_features <> original);
    assert (operation without_cfgs <> original);
    original in
  let closed = Action.make ~toolchain:"rust" ~platform:"x86_64-unknown-linux-gnu"
      ~identity:(Store.blake3 "argv-test") ~scratch_root:"/argv-test" ~runner:reference ~environment:[]
      ~inputs:["work/lib.rs", false, reference]
      ~consumed:(List.map (fun (dep : Rule.dependency) -> Rule.mount_path dep.slot, false, reference) dependencies)
      operation in
  assert (Action.argv closed (List.hd operation.steps) =
          ["--edition=2024"; "--crate-name=valid_crate"; "--crate-type=bin";
           "--target=x86_64-unknown-linux-gnu"; "-Copt-level=s"; "-Cpanic=unwind";
           "--cfg"; "alpha=\"\""; "--cfg"; "alpha=\"a\\\\b\"";
           "--cfg"; "feature=\"a_feature\""; "--cfg"; "feature=\"z-feature\""; "--cfg"; "zeta";
           "--extern"; "a_crate=_outputs/a_crate/z.data";
           "--extern"; "by_role=_outputs/_transitive/by_role/opaque.data";
           "-L"; "dependency=_outputs/_transitive/by_role"; "-L"; "dependency=_outputs/a_crate";
           "-L"; "dependency=_outputs/inherited"; "-Clink-arg=_outputs/valid_crate/libx.rlib";
           "lib.rs"; "-o"; "../out/my-bin"]);
  report "PASS Rust link matrix, crate root, duplicate crate names, ABI and argv by artifact kind and relation"

let rust_link_order reference =
  let _, backends = checked (Rule.register [rust]) in
  let package name declarations =
    let package = "foundation/" ^ name in
    package, interpret ~package rust_registry (rust_header name ^ declarations) in
  (* [name] is the symbol of the target, with its metadata. *)
  let target rule name crate links extra =
    Printf.sprintf {|
(deftarget %s
  (%s {:edition "2024" :optimize "0" :crate %S :flags [] :features [] :cfgs []
       :root "lib.rs" :srcs ["lib.rs"] :links [%s] %s}))|} name rule crate links extra in
  let archive project crate =
    package project (target "rust-staticlib" "^{:export :public} archive" crate "" "") in
  let library name crate links = target "rust-library" name crate links "" in
  let build ~native ~reverse =
    let archives = ["peer:archive"; native ^ ":archive"] in
    let archives = if reverse then List.rev archives else archives in
    (* A target of the build file is referenced by value, and defined before. *)
    let links = String.concat " " (List.map (Printf.sprintf "%S") archives
                                   @ ["gateway"; "gateway-two"; "shared"; {|"p:gateway"|}]) in
    let p = package "p" (String.concat "\n" [
        library "deeper" "deeper" ""; library "shared" "shared" ""; library "alpha" "alpha" "";
        library "zeta" "zeta" "deeper";
        library "gateway" "gateway" "shared zeta";
        library "gateway-two" "gateway_two" "alpha zeta";
        target "rust-binary" "app" "app" links {|:output "app"|}]) in
    let bundle_result = function Ok x -> x | Error (e : Declaration.error) -> failwith e.message in
    let declarations = [p; archive "peer" "z_peer"; archive native "a_native"]
      |> Declaration.encode_bundle |> bundle_result
      |> Declaration.decode_bundle rust_registry |> bundle_result in
    let dir entries = Discovery.Dir (Map.of_list entries) in
    let file = dir ["lib.rs", File false] in
    let tree = dir ["foundation", dir ["p", file; "peer", file; native, file]] in
    let graph = Graph.resolve backends "/unused" tree declarations in
    let node = List.find (fun (n : Graph.node) -> n.label = "p:app") (Graph.covered graph ["p:app"]) in
    let expected_archive_roles = if reverse then ["a_native"; "z_peer"] else ["z_peer"; "a_native"] in
    assert (List.map (fun (d : Rule.dependency) -> d.relation, d.spec.role) node.dependencies =
            (List.map (fun role -> Rule.Direct, role) (expected_archive_roles @ ["gateway"; "gateway_two"; "shared"]) @
             List.map (fun role -> Rule.Inherited, role) ["zeta"; "deeper"; "alpha"]));
    let platform = "x86_64-unknown-linux-gnu" in
    let recipe, _, _ = Plan.prepare ~platform:(Some platform) ~libraries:Map.empty node in
    let operation = (List.hd (fst (static_recipe recipe))).operation in
    let consumed = List.map (fun (d : Rule.dependency) -> Rule.mount_path d.slot, false, reference) node.dependencies in
    let toolchain = Option.get node.backend.toolchain in
    let action = Action.make ~toolchain ~platform ~scratch_root:"/argv-test"
        ~identity:(Store.blake3 "argv-test") ~runner:reference ~environment:[]
        ~inputs:["work/lib.rs", false, reference] ~consumed operation in
    let argv = Action.argv action (List.hd operation.steps) in
    let archive_args = List.filter (String.starts_with ~prefix:"-Clink-arg=") argv in
    assert (archive_args = List.map (fun role -> Printf.sprintf "-Clink-arg=_outputs/%s/lib%s.a" role role)
              expected_archive_roles);
    argv, action.consumed, Action.encode action in
  let original = build ~native:"native" ~reverse:false in
  assert (build ~native:"z-native" ~reverse:false = original);
  let _, mounts, bytes = original in
  let _, reversed_mounts, reversed_bytes = build ~native:"native" ~reverse:true in
  assert (mounts = reversed_mounts && Action.key bytes <> Action.key reversed_bytes);
  report "PASS declared archive order, inherited first appearances, and rename-stable argv and action bytes"

let test_catalog workspace work launcher tool =
  let host = Platform.linux_host () in
  let manifest = Printf.sprintf {|(toolchain-catalog 2)
(toolchain %s (host "%s") (target "test-platform") (location relocatable)
  (launcher "%s") (uses) (members (file "%s")) (pins) (libraries))
|} tool host (Filename.basename launcher) (Filename.basename launcher) in
  new_file (workspace / Toolchain_catalog.filename) manifest;
  let cfg_file = work / (tool ^ "-config") in
  new_file cfg_file ("build-engine-config 3\neval-time-limit-ms 4000\n" ^
                     "eval-memory-limit-bytes 134217728\neval-depth-limit 256\n" ^ library_lines () ^
                     "toolchain-root " ^ tool ^ " " ^ work ^ "\n");
  Config.read cfg_file

(* Nested reports contain real scratch-dependent keys. Keep them in the
   test's work directory, not in its exported stdout. *)
let capture_reports work run =
  with_fd (work / "nested-reports") [Unix.O_WRONLY; Unix.O_CREAT; Unix.O_APPEND] 0o600 @@ fun capture ->
  flush stdout;
  let saved = Unix.dup ~cloexec:true Unix.stdout in
  Fun.protect ~finally:(fun () -> Unix.close saved) @@ fun () ->
  Unix.dup2 capture Unix.stdout;
  Fun.protect ~finally:(fun () -> Unix.dup2 saved Unix.stdout) @@ fun () ->
  Fun.protect ~finally:(fun () -> flush stdout) run

let requirement_artifact name requirements : Artifact.spec =
  {name; kind = Specific ("test", "data"); role = name; abi = None; executable = false; requirements}

let consumed_requirements blob =
  let open Artifact in
  let requirements = [Beside "sibling"; Capability {name = "posix-shell"; path = "/bin/sh"}] in
  let path = "work/payload" in
  let step : Action.step =
    {program = Launcher; cwd = "work"; stdin = From_file path; stdout = "stdout"; stderr = "stderr";
     argv = []} in
  let operation : Action.operation = {steps = [step]; outputs = []} in
  let consumer file =
    Action.make ~toolchain:"test" ~identity:(Store.blake3 "test") ~runner:blob ~platform:"test"
      ~scratch_root:"/vector" ~environment:[] ~inputs:[] ~consumed:[file] operation |> Action.encode in
  List.iter (fun executable ->
      let spec = { (requirement_artifact "payload" []) with executable } in
      let original = Action.artifact_file (path, Artifact.bind spec blob) in
      let required = Action.artifact_file (path, Artifact.bind {spec with requirements} blob) in
      let original_bytes = consumer original and required_bytes = consumer required in
      if original_bytes <> required_bytes then failwith "consumer action bytes changed with requirements";
      assert (Action_key.hex (Action.key original_bytes) = Action_key.hex (Action.key required_bytes));
      List.iter (fun (actual_path, actual_mode, actual_reference) ->
          assert (actual_path = path && actual_mode = executable && Cas_ref.equal actual_reference blob))
        [original; required])
    [false; true];
  report "PASS consumed requirements leave the mounted file and consumer action bytes and key unchanged"

let recorded_requirements reference =
  let spec =
    requirement_artifact "payload" [Beside "sibling"; Capability {name = "posix-shell"; path = "/bin/sh"}] in
  List.iter (fun promised_mode ->
      let spec = {spec with executable = promised_mode} in
      let recorded_mode = not promised_mode in
      let artifact = Artifact.bind_recorded spec ~executable:recorded_mode reference in
      if Artifact.spec artifact <> {spec with executable = recorded_mode} then
        failwith "bind_recorded must keep the promised specification except for the executable flag";
      assert (Cas_ref.equal (Artifact.reference artifact) reference))
    [false; true];
  report "PASS binding a recorded executable flag keeps the runtime requirements"

let expect_graph message run =
  match run () with
  | exception Error ("graph", actual) when actual = message -> ()
  | exception Error (code, actual) ->
      failwith (Printf.sprintf "expected graph %S, got %s %S" message code actual)
  | _ -> failwith ("expected graph error: " ^ message)

let source_requirements work =
  let open Declaration in
  let after = field "after" (Dependencies Set) and files = field "files" Sources in
  let schemas = [schema ~rule:"runtime-source" [Field after; Field files]] in
  let select decl : Rule.selection =
    {sources = ["files", Option.get (get decl files)]; dependencies = Option.get (get decl after)} in
  let requirement = [Artifact.Beside "sibling"; Capability {name = "posix-shell"; path = "/bin/sh"}] in
  let exports _ ~sources =
    List.assoc "files" sources |> List.map (fun name ->
        requirement_artifact name (if name = "payload" then requirement else [])) in
  let checked_dependencies = ref Map.empty and recipe_dependencies = ref Map.empty in
  let assert_dependencies phase observed =
    let assert_for target expected =
      let actual = Map.find target observed |> List.map (fun (dep : Rule.dependency) ->
          dep.relation, dep.producer, dep.spec.name, dep.spec.requirements) in
      if actual <> expected then failwith (phase ^ ": wrong dependency specifications for " ^ target) in
    assert_for "bridge"
      [Direct, "runtime:producer", "payload",
         [Beside "sibling"; Capability {name = "posix-shell"; path = "/bin/sh"}];
       Direct, "runtime:producer", "sibling", []];
    assert_for "reader"
      [Direct, "runtime:bridge", "bridge", [];
       Inherited, "runtime:producer", "payload",
         [Beside "sibling"; Capability {name = "posix-shell"; path = "/bin/sh"}]] in
  let observe_recipe decl dependencies =
    recipe_dependencies := Map.add (name decl) dependencies !recipe_dependencies in
  let backend : Rule.t =
    {implementation = "source-test 1"; schemas; toolchain = None; select; exports;
     forward = (fun _ _ -> false);
     check = (fun decl ~sources:_ ~dependencies ->
       checked_dependencies := Map.add (name decl) dependencies !checked_dependencies;
       Ok ());
     recipe = (fun decl ~platform:_ ~libraries:_ ~sources:_ ~dependencies ~exports ->
       observe_recipe decl dependencies;
       Rule.Finish (List.map (fun (spec : Artifact.spec) -> Rule.Source spec.name) exports))} in
  let bridge = {backend with
    implementation = "bridge-test 1";
    schemas = [schema ~rule:"runtime-bridge" [Field after]];
    toolchain = Some "runtime-source";
    select = (fun decl -> {sources = []; dependencies = Option.get (get decl after)});
    exports = (fun _ ~sources:_ -> [requirement_artifact "bridge" []]);
    forward = (fun _ (spec : Artifact.spec) -> spec.name = "payload");
    recipe = (fun decl ~platform:_ ~libraries:_ ~sources:_ ~dependencies ~exports ->
      observe_recipe decl dependencies;
      let payload = List.find (fun (dep : Rule.dependency) -> dep.spec.name = "payload") dependencies in
      let step : Action.step =
        {program = Launcher; cwd = "work"; stdin = From_file (Rule.mount_path payload.slot);
         stdout = "stdout"; stderr = "stderr"; argv = []} in
      Rule.static [{id = "bridge"; trace_name = "bridge"; source_paths = [];
                    consumed = [Rule.Dependency payload.slot];
                    operation = {steps = [step]; outputs = [List.hd exports, Stdout 0]}}]
        [Rule.Output ("bridge", "bridge")])} in
  let root = work / "runtime-sources" and layer = "foundation" and package = "runtime" in
  let dir = root / layer / package in
  List.iter (fun path -> Unix.mkdir path 0o700) [root; root / layer; dir];
  new_file (dir / "payload") "payload\n";
  new_file (dir / "sibling") "sibling\n";
  let manifest = {|(ns build {:project "runtime" :product "runtime"}
  (:require [build.core :refer [deftarget]] [build.native :as native]))
(deftarget producer (native/runtime-source {:after [] :files ["payload" "sibling"]}))
(deftarget bridge (native/runtime-bridge {:after [producer]}))
(deftarget reader (native/runtime-source {:after [bridge] :files []}))
(deftarget unused (native/runtime-source {:after [] :files []}))
|} in
  new_file (dir / "build.sexp") manifest;
  let launcher = work / "runtime-source-launcher" in
  new_file launcher "#!/bin/sh\nset -eu\nIFS= read -r payload\n[ \"$payload\" = payload ]\nprintf 'bridge\\n'\n";
  Unix.chmod launcher 0o700;
  let cfg = test_catalog root work launcher "runtime-source" in
  let store_dir = work / "store" and scratch_dir = work / "runtime-source-scratch" in
  let traces = work / "runtime-source-traces" and index_dir = work / "runtime-source-index" in
  Unix.mkdir traces 0o700;
  let trace = traces / "trace" in
  let register_invalid invalid_exports =
    let invalid = {backend with exports = (fun decl ~sources ->
        if name decl = "unused" then invalid_exports else exports decl ~sources)} in
    checked (Rule.register [invalid; bridge]) in
  let resolve registry backends =
    let path = layer / package in
    let project = interpret ~package:path registry manifest in
    Graph.resolve backends root (Discovery.scan ~discover_manifests:true root) [path, project] in
  let registry, backends = register_invalid
      [requirement_artifact "alpha" [Beside "sibling"]; requirement_artifact "zeta" [Beside "zeta"]] in
  let diagnostic =
    {|runtime:unused: invalid requirements of alpha from rule runtime-source: beside "sibling" is not an export of the target|} in
  expect_graph diagnostic (fun () -> resolve registry backends);
  expect_graph diagnostic (fun () ->
      Build_command.run ~declarations:None ~labels:["runtime:reader"] ~faults:[]
        ~store:store_dir ~index:index_dir ~scratch:scratch_dir ~trace ~out:(work / "runtime-invalid-out")
        registry backends cfg root);
  let registry, backends = register_invalid
      [requirement_artifact "alpha" []; requirement_artifact "zeta" [Beside "zeta"]] in
  expect_graph
    {|runtime:unused: invalid requirements of zeta from rule runtime-source: beside "zeta" is the artifact itself|}
    (fun () -> resolve registry backends);
  report "PASS graph checks a later export after a valid first export";
  let registry, backends = register_invalid [requirement_artifact "bad/name" [Beside "bad/name"]] in
  expect_graph "runtime:unused: invalid output names from rule runtime-source"
    (fun () -> resolve registry backends);
  report "PASS graph refuses invalid output names before checking requirements";
  assert (Map.is_empty !checked_dependencies && Map.is_empty !recipe_dependencies);
  assert (not (Sys.file_exists index_dir || Sys.file_exists trace));
  report "PASS graph checks even unrequested exports in name order before hooks, index opening or execution";
  let registry, backends = checked (Rule.register [backend; bridge]) in
  let check_paths () =
    Build_paths.check_scratch "execution" scratch_dir ["store", store_dir; "workspace", root] trace in
  Scratch.with_directory ~check_paths scratch_dir (fun scratch ->
      Store.with_store store_dir (fun store ->
          let index = Index.open_index index_dir in
          Plan.with_inputs registry backends cfg root None ["runtime:reader"]
            (fun ~check ~remeasure ~labels:_ tools _ nodes ->
              assert_dependencies "check" !checked_dependencies;
              report "PASS direct and forwarded dependencies keep requirements and the original producer";
              let bindings =
                capture_reports work (fun () ->
                    Build_command.run_actions ~cfg ~tools ~store ~index ~trace ~scratch ~check ~remeasure
                      ~faults:[] nodes) |> Option.get |> Map.find "runtime:producer" in
              assert_dependencies "recipe" !recipe_dependencies;
              report "PASS recipes see requirements of direct and inherited dependencies";
              match bindings with
              | [{Plan.artifact; source = Some source}; {source = Some _; _}] ->
                  assert (source.full = dir / "payload");
                  assert (Cas_ref.equal (Artifact.reference artifact) (Store.hash_file (dir / "payload")));
                  assert ((Artifact.spec artifact).name = "payload");
                  assert ((Artifact.spec artifact).requirements =
                          [Beside "sibling"; Capability {name = "posix-shell"; path = "/bin/sh"}])
              | _ -> failwith "expected the two bound source exports")));
  report "PASS built selected source carries its promised runtime requirements";
  let no_requirements = {backend with exports = (fun decl ~sources ->
      List.map (fun (spec : Artifact.spec) -> {spec with requirements = []}) (exports decl ~sources))} in
  let snapshot backend suffix =
    let registry, backends = checked (Rule.register [backend; bridge]) in
    let plan = work / ("runtime-source-plan-" ^ suffix) in
    Plan.with_inputs registry backends cfg root None ["runtime:reader"]
      (fun ~check ~remeasure:_ ~labels:_ tools graph nodes ->
        capture_reports work (fun () ->
            Plan.write ~check ~scratch_root:scratch_dir cfg tools graph nodes Map.empty plan);
        let summary = Summary.of_graph graph |> Summary.encode in
        let bytes = read (plan / "runtime/bridge/bridge.action") in
        summary, bytes, Action_key.hex (Action.key bytes)) in
  let summary, bytes, key = snapshot backend "required" in
  let bare_summary, bare_bytes, bare_key = snapshot no_requirements "bare" in
  if summary <> bare_summary then failwith "graph summary changed with requirements at the same backend identity";
  report "PASS graph summary bytes ignore requirements at the same backend identity";
  assert (bytes = bare_bytes && key = bare_key);
  report "PASS planned consumer bytes and key ignore its producer's requirements"

let action_requirements work =
  let workspace = work / "runtime-actions" and launcher = work / "runtime-launcher" in
  let layer = workspace / "foundation" and traces = work / "runtime-action-traces" in
  let package = layer / "runtime" and trace = traces / "trace" in
  List.iter (fun dir -> Unix.mkdir dir 0o700) [workspace; layer; package; traces];
  new_file (package / "build.sexp") {|(ns build {:project "runtime" :product "runtime"}
  (:require [build.core :refer [deftarget]] [build.native :as native]))
(deftarget emit (native/runtime-action {}))
|};
  new_file launcher "#!/bin/sh\nprintf 'artifact bytes\\n'\n";
  Unix.chmod launcher 0o700;
  let cfg = test_catalog workspace work launcher "runtime" in
  let store_dir = work / "store" and scratch_dir = work / "runtime-action-scratch" in
  let check_paths () =
    Build_paths.check_scratch "execution" scratch_dir ["store", store_dir; "workspace", workspace] trace in
  let shell = [Artifact.Beside "sibling"; Capability {name = "posix-shell"; path = "/bin/sh"}] in
  let new_shell = [Artifact.Beside "sibling"; Capability {name = "posix-shell"; path = "/usr/bin/sh"}] in
  let sibling = requirement_artifact "sibling" [] in
  let write id spec : Rule.action =
    let step : Action.step =
      {program = Launcher; cwd = "work"; stdin = Null; stdout = "stdout"; stderr = "stderr"; argv = []} in
    {id; trace_name = id; source_paths = []; consumed = [];
     operation = {steps = [step]; outputs = [spec, Stdout 0]}} in
  let emit ?(id = "write") ?(sibling = sibling) spec =
    let result = write id spec in
    {result with operation = {result.operation with outputs = [spec, Stdout 0; sibling, Stderr 0]}} in
  let finish actions = Rule.static actions [Rule.Output ("write", "result"); Rule.Output ("write", "sibling")] in
  let backend ?(sibling = sibling) implementation requirements make_stage : Rule.t =
    {implementation; schemas = [Declaration.schema ~rule:"runtime-action" []]; toolchain = Some "runtime";
     select = (fun _ -> {sources = []; dependencies = []});
     exports = (fun _ ~sources:_ -> [requirement_artifact "result" requirements; sibling]);
     forward = (fun _ _ -> false);
     check = (fun _ ~sources:_ ~dependencies:_ -> Ok ());
     recipe = (fun _ ~platform:_ ~libraries:_ ~sources:_ ~dependencies:_ ~exports ->
       make_stage (List.hd exports))} in
  let label = "runtime:emit" in
  let with_inputs backend =
    let registry, backends = checked (Rule.register [backend]) in
    Plan.with_inputs registry backends cfg workspace None [label] in
  let finish_refusals refuses =
    let duplicate = backend "action-test 1" shell (fun promise ->
        let original = emit promise in
        let invalid = {promise with role = "different"} in
        let outputs = original.operation.outputs @ [invalid, Stdout 0] in
        finish [{original with operation = {original.operation with outputs}}]) in
    refuses "action validation reports a duplicate before its unpromised specification" duplicate
      "runtime:emit: write: duplicate output result";
    refuses "Finish rejects an unlisted slot even when its specification equals a promise"
      (backend "action-test 1" shell (fun promise ->
           finish [emit promise; write "private" promise]))
      "runtime:emit: private: internal output result states requirements";
    let required_sibling =
      {sibling with requirements = [Capability {name = "posix-shell"; path = "/bin/sh"}]} in
    refuses "Finish reports internal requirements by action ID then output name"
      (backend ~sibling:required_sibling "action-test 1" shell (fun promise ->
           let first = emit ~id:"a-private" ~sibling:required_sibling promise in
           let first = {first with operation = {first.operation with outputs = List.rev first.operation.outputs}} in
           finish [write "z-private" promise; first; emit ~sibling:required_sibling promise]))
      "runtime:emit: a-private: internal output result states requirements";
    refuses "Finish reports an unknown exported slot before internal requirements"
      (backend "action-test 1" shell (fun promise ->
           Rule.static [emit promise; write "private" promise]
             [Rule.Output ("missing", "result"); Rule.Output ("write", "sibling")]))
      "runtime:emit: unknown exported slot missing/result";
    refuses "Finish reports a mismatch of an earlier export before an unknown later slot or internal requirements"
      (backend "action-test 1" shell (fun promise ->
           Rule.static [emit {promise with requirements = []}; write "private" promise]
             [Rule.Output ("write", "result"); Rule.Output ("missing", "sibling")]))
      "runtime:emit: action outputs differ from promised exports" in
  Scratch.with_directory ~check_paths scratch_dir (fun scratch ->
      Store.with_store store_dir (fun store ->
          let index_dir = work / "runtime-action-index" in
          let build backend =
            let index = Index.open_index index_dir in
            with_inputs backend (fun ~check ~remeasure ~labels:_ tools _ nodes ->
                capture_reports work (fun () ->
                    Build_command.run_actions ~cfg ~tools ~store ~index ~trace ~scratch ~check ~remeasure
                      ~faults:[] nodes)) in
          let refuses case backend message =
            let dest = work / "runtime-refused-plan" in
            expect_graph message (fun () ->
                with_inputs backend (fun ~check ~remeasure:_ ~labels:_ tools graph nodes ->
                    Plan.write ~check ~scratch_root:scratch_dir cfg tools graph nodes Map.empty dest));
            assert (not (Sys.file_exists dest));
            expect_graph message (fun () -> build backend);
            assert (not (Sys.file_exists trace));
            report "PASS %s" case in
          refuses "Finish rejects an exported output that drops its promised requirements"
            (backend "action-test 1" shell (fun promise ->
                 finish [emit {promise with requirements = []}]))
            "runtime:emit: action outputs differ from promised exports";
          refuses "action validation rejects a different nonempty requirement on a promised name"
            (backend "action-test 1" shell (fun promise ->
                 finish [emit {promise with requirements = new_shell}]))
            "runtime:emit: write: output result states requirements that the target does not promise";
          List.iter (fun (field, change) ->
              refuses ("action validation rejects a different " ^ field ^ " on a promised name")
                (backend "action-test 1" shell (fun promise -> finish [emit (change promise)]))
                "runtime:emit: write: output result states requirements that the target does not promise")
            ["role", (fun (spec : Artifact.spec) -> {spec with role = "different"});
             "kind", (fun spec -> {spec with kind = Log});
             "ABI", (fun spec -> {spec with abi = Some "c"});
             "executable flag", (fun spec -> {spec with executable = true})];
          refuses "action validation rejects requirements on an internal output before the stage runs"
            (backend "action-test 1" shell (fun promise ->
                 finish [emit promise; write "private" (requirement_artifact "hidden" shell)]))
            "runtime:emit: private: output hidden states requirements that the target does not promise";
           refuses "action validation rejects requirements on an internal discovery report"
            (backend "action-test 1" shell (fun promise ->
                 Rule.Discover (write "scan" (requirement_artifact "report" shell), "report",
                   fun _ -> Ok (finish [emit promise]))))
             "runtime:emit: scan: output report states requirements that the target does not promise";
           finish_refusals refuses;
          let bound implementation requirements =
            let result = build (backend implementation requirements (fun promise ->
                let rebuilt = {promise with role = String.concat "" [""; promise.role]} in
                assert (rebuilt = promise && rebuilt != promise);
                finish [emit rebuilt])) in
            match Map.find label (Option.get result) with
            | [{Plan.artifact; source = None}; {source = None; _}] -> artifact
            | _ -> failwith "expected the two bound action outputs" in
          let first = bound "action-test 1" shell in
          let requests = read trace in
          (match String.split_on_char '\n' requests with
           | [request; result; ""] ->
               (match String.split_on_char ' ' request with
                | ["request"; key; "write"] -> assert (result = "result " ^ key ^ " ok")
                | _ -> failwith "expected a write request")
           | _ -> failwith "expected exactly one successful write request");
          assert ((Artifact.spec first).requirements =
                  [Beside "sibling"; Capability {name = "posix-shell"; path = "/bin/sh"}]);
          report "PASS a structurally equal rebuilt specification satisfies the promise";
          report "PASS executed output carries its promised runtime requirements";
          let restored = bound "action-test 2" new_shell in
          assert (read trace = requests);
          assert (Cas_ref.equal (Artifact.reference restored) (Artifact.reference first));
          if (Artifact.spec restored).requirements <>
             [Beside "sibling"; Capability {name = "posix-shell"; path = "/usr/bin/sh"}] then
            failwith "index hit must keep both stated requirement forms from the current promise";
           report "PASS index hit binds the current requirements rather than those of the executed action"));
  let discovery = backend "action-test 1" shell (fun promise ->
      let report = requirement_artifact "report" [] in
      Rule.Emit ([write "private" promise],
        Rule.Discover (write "scan" report, "report", fun bytes ->
            if bytes <> "artifact bytes\n" then Error "unexpected discovery report"
            else Ok (finish [emit promise])))) in
  let plan = work / "runtime-pending-plan" and reports = work / "runtime-pending-reports" in
  Unix.mkdir reports 0o700;
  with_inputs discovery (fun ~check ~remeasure:_ ~labels:_ tools graph nodes ->
      capture_reports reports (fun () ->
          Plan.write ~check ~scratch_root:scratch_dir cfg tools graph nodes Map.empty plan));
  let planned_key action = read (plan / "runtime/emit" / (action ^ ".action")) |> Action.key |> Action_key.hex in
  let private_key = planned_key "private" and scan_key = planned_key "scan" in
  assert (read (reports / "nested-reports") =
          "action runtime:emit private " ^ private_key ^
          "\naction runtime:emit scan " ^ scan_key ^ "\npending runtime:emit scan\n");
  assert (not (Sys.file_exists (plan / "runtime/emit/write.action")));
  let registry, backends = checked (Rule.register [discovery]) in
  let trace = traces / "discovery" and index = work / "runtime-discovery-index" in
  let out = work / "runtime-discovery-out" in
  let diagnostic = "runtime:emit: private: internal output result states requirements" in
  let attempt attempt_reports =
    Unix.mkdir attempt_reports 0o700;
    expect_graph diagnostic (fun () ->
        capture_reports attempt_reports (fun () ->
            Build_command.run ~declarations:None ~labels:[label] ~faults:[]
              ~store:store_dir ~index ~scratch:scratch_dir ~trace ~out registry backends cfg workspace));
    assert (not (Sys.file_exists out));
    read (attempt_reports / "nested-reports") in
  let cold = attempt (work / "runtime-cold-reports") in
  let expected_trace = Printf.sprintf "request %s private\nresult %s ok\nrequest %s scan\nresult %s ok\n"
      private_key private_key scan_key scan_key in
  assert (read trace = expected_trace);
  let expected_report verb =
    Printf.sprintf "%s runtime:emit private %s\n%s runtime:emit scan %s\n"
      verb private_key verb scan_key in
  assert (cold = expected_report "executed");
  let warm = attempt (work / "runtime-warm-reports") in
  assert (warm = expected_report "hit");
  assert (read trace = expected_trace);
  report "PASS Finish refuses an earlier internal discovery output after execution and after an index hit";
  let assumed = work / "runtime-assumed-report" in
  let bytes = "artifact bytes\n" in
  new_file assumed bytes;
  let reference = Store.hash_file assumed in
  let reports = Map.singleton label (Map.singleton "scan" reference) in
  let read_report actual size =
    assert (Cas_ref.equal actual reference && size = String.length bytes);
    bytes in
  let dest = work / "runtime-assumed-plan" in
  expect_graph diagnostic (fun () ->
      with_inputs discovery (fun ~check ~remeasure:_ ~labels:_ tools graph nodes ->
          Plan.write ~reports ~read_report ~check ~scratch_root:scratch_dir cfg tools graph nodes Map.empty dest));
  assert (not (Sys.file_exists dest));
  report "PASS planning with an assumed discovery report applies the same Finish check"

let synthetic_plan work =
  let open Declaration in
  let files = field "files" Sources and after = field "after" (Dependencies Set) in
  let schemas = [schema ~rule:"copy-file" [Field files; Field after]] in
  let payload = Artifact.Specific ("test", "data") in
  let exports _ ~sources:_ : Artifact.spec list =
    [{name = "payload"; kind = payload; role = "copy-input"; abi = None; executable = false; requirements = []}]
  in
  let select decl : Rule.selection =
    {sources = ["files", Option.get (get decl files)];
     dependencies = Option.get (get decl after)}
  in
  let forward _ _ = false in
  let check _ ~sources ~dependencies =
    match List.assoc "files" sources, dependencies with
    | ["source.txt"], [] -> Ok ()
    | [], [{Rule.producer = "copy:make"; relation = Direct; spec = {kind; role = "copy-input"; _}; _}]
      when kind = payload -> Ok ()
    | [], [{Rule.producer = "provider:header"; relation = Direct;
            spec = {kind; role = "api"; abi = Some "c"; _}; _}] when kind = Artifact.c_header -> Ok ()
    | _ -> Error "copy-file needs one file or one copy-input artifact"
  in
  let recipe _ ~platform:_ ~libraries:_ ~sources ~dependencies ~exports =
    let paths = List.assoc "files" sources in
    let path, consumed = match paths, dependencies with
      | [file], [] -> "work/" ^ file, []
      | [], [{Rule.slot; relation = Direct; _}] ->
          Rule.mount_path slot, [Rule.Dependency slot]
      | _ -> failwith "unexpected resolved copy inputs"
    in
    let spec : Artifact.spec = List.hd exports in
    let step : Action.step =
      {program = Launcher; argv = [[Input_path path]; [Output_name spec.name]]; cwd = "work";
       stdin = Null; stdout = "stdout"; stderr = "stderr"} in
    Rule.static [{id = "copy"; trace_name = "copy"; source_paths = paths; consumed;
                  operation = {steps = [step]; outputs = [spec, File ("out/" ^ spec.name)]}}]
      [Rule.Output ("copy", spec.name)]
  in
  let backend : Rule.t = {implementation = "fake 1"; schemas; toolchain = Some "fake"; select; exports; forward; check; recipe} in
  let registry, backends = checked (Rule.register [backend; Files_rules.backend]) in
  let workspace = work / "copy-workspace" and launcher = work / "copy-launcher" in
  let layer = workspace / "foundation" in
  let package = layer / "copy" and provider = layer / "provider" in
  let ran = work / "copy-launcher-ran" in
  List.iter (fun dir -> Unix.mkdir dir 0o700) [workspace; layer; package; provider];
  new_file launcher (Printf.sprintf "#!/bin/sh\n: > %s\nexit 42\n" (Filename.quote ran));
  Unix.chmod launcher 0o700;
  new_file (package / "source.txt") "source data\n";
  new_file (package / "build.sexp") {|(ns build {:project "copy" :product "copy"}
  (:require [build.core :refer [deftarget]] [build.native :as native]))
(deftarget make (native/copy-file {:files ["source.txt"] :after []}))
(deftarget use (native/copy-file {:files [] :after [make]}))
(deftarget use-header (native/copy-file {:files [] :after ["provider:header"]}))
|};
  new_file (provider / "build.sexp") {|(ns build {:project "provider" :product "provider"}
  (:require [build.core :refer [deftarget]] [build.files :refer [files]]))
(deftarget ^{:export :public} header (files {:kind :c-header :role "api" :srcs ["public.h"]}))
|};
  let header = provider / "public.h" in
  new_file header "#define API 1\n";
  let cfg = test_catalog workspace work launcher "fake" in
  let plan assumptions dir =
    Plan.with_inputs registry backends cfg workspace None ["copy:use"] (fun ~check ~remeasure:_ ~labels:_ tools graph nodes ->
        assert (List.map (fun node -> node.Graph.label) nodes = ["copy:make"; "copy:use"]);
        Plan.write ~check ~scratch_root:(work / "copy-scratch") cfg tools graph nodes assumptions dir)
  in
  let pending = work / "copy-pending" in
  plan Map.empty pending;
  assert (not (Sys.file_exists (pending / "copy/use/copy.action")));
  let ref_source = Store.hash_file (package / "source.txt") in
  let producer = read (pending / "copy/make/copy.action") in
  assert (String.starts_with ~prefix:"HBLD\003\002" producer);
  let assumed = work / "copy-assumed" in
  plan (Map.singleton "copy:make" ["payload", true, ref_source]) assumed;
  assert (read (assumed / "copy/make/copy.action") = producer);
  let consumer = read (assumed / "copy/use/copy.action") in
  assert (String.starts_with ~prefix:"HBLD\003\002" consumer && consumer <> producer);
  let nonexec = work / "copy-nonexec" in
  plan (Map.singleton "copy:make" ["payload", false, ref_source]) nonexec;
  assert (read (nonexec / "copy/use/copy.action") <> consumer);
  let invalid = work / "copy-invalid" in
  (match plan (Map.singleton "copy:make" ["wrong", false, ref_source]) invalid with
   | exception Error ("graph", "copy:make: no declared output wrong") -> ()
   | _ -> failwith "an assumed output did not match the backend's promise");
  assert (not (Sys.file_exists invalid));
  let plan_header assumptions dir =
    Plan.with_inputs registry backends cfg workspace None ["copy:use-header"] (fun ~check ~remeasure:_ ~labels:_ tools graph nodes ->
        let producer, consumer = match nodes with [p; c] -> p, c | _ -> assert false in
        let recipe, inputs, _ = Plan.prepare_with_tools tools producer in
        let actions, exports = static_recipe recipe in
        assert (actions = [] && producer.label = "provider:header");
        let bindings = Plan.bind_exports Graph.hash producer exports inputs (fun _ _ -> assert false) in
        let recipe, inputs, mounts = Plan.prepare_with_tools tools consumer in
        let known = Map.singleton producer.label bindings in
        let stage = List.hd (fst (static_recipe recipe)) in
        let _, action, sources = Option.get (Plan.resolve cfg ~scratch_root:(work / "copy-scratch")
            tools Graph.hash consumer inputs mounts known Map.empty stage) in
        let reference = Store.hash_file header in
        assert (action.inputs = []);
        (match action.consumed with
         | ["work/_outputs/api/public.h", false, consumed] -> assert (Cas_ref.equal consumed reference)
         | _ -> assert false);
        (match sources with
         | [input, measured] -> assert (input.Inputs.full = header && Cas_ref.equal measured reference)
         | _ -> assert false);
        Plan.write ~check ~scratch_root:(work / "copy-scratch") cfg tools graph nodes assumptions dir)
  in
  let first = work / "copy-header-first" and second = work / "copy-header-second" in
  plan_header Map.empty first;
  assert (not (Sys.file_exists (first / "provider")));
  let emitted dir = read (dir / "copy/use-header/copy.action") in
  Sys.remove header;
  new_file header "#define API 2\n";
  plan_header Map.empty second;
  assert (Action.key (emitted first) <> Action.key (emitted second));
  let invalid = work / "copy-header-invalid" in
  (match plan_header (Map.singleton "provider:header" ["public.h", false, ref_source]) invalid with
   | exception Error ("graph", "provider:header: cannot assume source export public.h") -> ()
   | _ -> failwith "an assumption overrode a source export");
  assert (not (Sys.file_exists invalid));
  assert (not (Sys.file_exists ran))

let synthetic_execution work =
  let open Declaration in
  let outcome = field "outcome" (Text (Enum ["success"; "failure"])) in
  let schemas = [schema ~rule:"two-step" [Field outcome]] in
  let exports _ ~sources:_ : Artifact.spec list =
    List.map (fun name ->
        {Artifact.name; kind = Log; role = name; abi = None; executable = false; requirements = []})
      ["first"; "second"]
  in
  let select _ : Rule.selection = {sources = []; dependencies = []} in
  let forward _ _ = false in
  let check _ ~sources ~dependencies =
    if sources = [] && dependencies = [] then Ok () else Error "two-step takes no inputs"
  in
  let recipe decl ~platform:_ ~libraries:_ ~sources:_ ~dependencies:_ ~exports =
    let outcome = Option.get (get decl outcome) in
    let outputs = List.mapi (fun i spec -> spec, Action.Stdout i) exports in
    let operation : Action.operation = {outputs; steps = [
       {program = Launcher; argv = [[Literal "write"]; [Literal outcome]]; cwd = "work"; stdin = Null;
        stdout = "out/seed"; stderr = "first-errors"};
       {program = Launcher; argv = [[Literal "read"]; [Literal outcome]]; cwd = "out"; stdin = From_file "out/seed";
        stdout = "out/result"; stderr = "second-errors"};
     ]} in
    Rule.static [{id = "two-step"; trace_name = "two-step"; source_paths = []; consumed = []; operation}]
      (List.map (fun (spec : Artifact.spec) -> Rule.Output ("two-step", spec.name)) exports)
  in
  let backend : Rule.t = {implementation = "script 1"; schemas; toolchain = Some "script"; select; exports; forward; check; recipe} in
  let registry, backends = checked (Rule.register [backend]) in
  let workspace = work / "two-step-workspace" and launcher = work / "two-step-launcher" in
  let layer = workspace / "foundation" in
  let package = layer / "synthetic" in
  let store_dir = work / "store" and scratch_dir = work / "two-step-scratch" in
  List.iter (fun dir -> Unix.mkdir dir 0o700) [workspace; layer; package];
  new_file (package / "build.sexp") {|(ns build {:project "synthetic" :product "synthetic"}
  (:require [build.core :refer [deftarget]] [build.native :as native]))
(deftarget good (native/two-step {:outcome "success"}))
(deftarget bad (native/two-step {:outcome "failure"}))
|};
  new_file launcher {|#!/bin/sh
set -eu
case "$1" in
    write)
        case "$(pwd -P)" in */action/work) ;; *) exit 91;; esac
        if IFS= read -r unexpected; then exit 92; fi
        printf 'first diagnostic\n' >&2
        printf 'written by the first step: %s\n' "$2"
        ;;
    read)
        case "$(pwd -P)" in */action/out) ;; *) exit 93;; esac
        IFS= read -r line
        printf 'read by the second step: %s\n' "$line"
        if [ "$2" = failure ]; then
            printf 'second diagnostic prefix\n%65536ssecond diagnostic\n' '' >&2
            exit 37
        fi
        ;;
    *) exit 94;;
esac
|};
  Unix.chmod launcher 0o700;
  let cfg = test_catalog workspace work launcher "script" in
  (* Keep the trace out of the scratch directory and its ancestors. *)
  let trace_dir = work / "two-step-traces" in
  Unix.mkdir trace_dir 0o700;
  let trace = trace_dir / "trace" in
  let check_paths () =
    Build_paths.check_scratch "execution" scratch_dir ["store", store_dir; "workspace", workspace] trace
  in
  Scratch.with_directory ~check_paths scratch_dir (fun scratch ->
      Store.with_store store_dir (fun store ->
          let run label =
             Plan.with_inputs registry backends cfg workspace None [label] (fun ~check ~remeasure:_ ~labels:_ tools _ nodes ->
                 let node = List.hd nodes in
                 let recipe, inputs, mounts = Plan.prepare_with_tools tools node in
                 let stage = List.hd (fst (static_recipe recipe)) in
                 let launcher, action, _ = Option.get (Plan.resolve cfg ~scratch_root:scratch_dir tools Graph.hash
                     node inputs mounts Map.empty Map.empty stage) in
                 let key = Action.key (Action.encode action) in
                 let result = Execution.run ~store ~scratch ~trace ~trace_name:stage.trace_name ~launcher ~key action in
                 check ();
                 Action_key.hex key, result)
          in
          let first outcome = "written by the first step: " ^ outcome ^ "\n" in
          let second outcome = "read by the second step: " ^ first outcome in
          let failed_key, failure = run "synthetic:bad" in
          (match failure with
           | Error {code = Execution.Execution; message} ->
               let last = "second diagnostic\n" in
               assert (message = "exited with status 37\n" ^ String.make (65536 - String.length last) ' ' ^ last)
           | _ -> failwith "expected the second step to fail");
          List.iter (fun (path, expected) ->
              let file = scratch_dir / "action/out" / path in
              assert (read file = expected);
              assert (not (Store.contains store (Store.hash_file file))))
            ["seed", first "failure"; "result", second "failure"];
          let success_key, success = run "synthetic:good" in
          (match success with
           | Ok ["first", false, first_ref; "second", false, second_ref] ->
               List.iter (fun (name, reference, expected) ->
                   let restored = work / name in
                   Store.materialize store reference restored false;
                   assert (read restored = expected))
                 ["two-step-first", first_ref, first "success"; "two-step-second", second_ref, second "success"]
           | Error err -> failwith err.message
           | Ok _ -> failwith "expected both declared outputs");
          assert (read trace =
                  Printf.sprintf "request %s two-step\nresult %s error execution\nrequest %s two-step\nresult %s ok\n"
                    failed_key failed_key success_key success_key)));
  report "PASS synthetic backend executes two ordered steps, reports the failing step's stderr and publishes nothing on failure"

let catalog () =
  let parse source =
    let budget = Sexp_budget.start ~now:Platform.monotonic_time ~time_ms:4000.
        ~memory_bytes:134217728. ~max_depth:256 in
    Toolchain_catalog.parse budget ~file:"toolchains.sexp" source
  in
  let header = "(toolchain-catalog 2)\n" in
  let driver = {|(component shared (members (file "lib/driver")) (pins))|} in
  let tool ?(libraries = {|(libraries (library stdlib "List" "Array") (library unix "Unix"))|}) extras =
    Printf.sprintf {|(toolchain rust (host "x86_64-linux") (target "example")
      (location relocatable) (launcher "launch") (uses shared) %s (pins) %s)|} extras libraries in
  let valid = tool {|(members (file "launch"))|} in
  let parsed = parse (header ^ valid ^ "\n" ^ driver) |> Map.find "rust" in
  assert (parsed.launcher = "launch" && parsed.location = Toolchain_catalog.Relocatable);
  assert (Set.elements parsed.closure.members = ["launch"; "lib/driver"]);
  assert (Map.bindings parsed.libraries |> List.map (fun (n, modules) -> n, Set.elements modules) =
          ["stdlib", ["Array"; "List"]; "unix", ["Unix"]]);
  List.iter (fun body ->
      match parse (header ^ driver ^ "\n" ^ body) with
      | exception Error ("toolchain", _) -> ()
      | _ -> failwith ("invalid catalog accepted: " ^ body))
    ["(eval (toolchain rust))"; tool ""; tool {|(member "launch")|};
     tool "(members) (members)"; tool {|(members (file "../launch"))|};
     tool {|(members (tree "lib"))|}; valid ^ "\n" ^ valid;
     {|(component bad (members) (pins (pin "arbitrary.sha256" "pin")))|}];
  List.iter (fun libraries ->
      match parse (header ^ driver ^ "\n" ^ tool ~libraries {|(members (file "launch"))|}) with
      | exception Error ("toolchain", _) -> ()
      | _ -> failwith ("invalid library inventory accepted: " ^ libraries))
    [""; "(libraries (library stdlib))"; {|(libraries (library stdlib "list"))|};
     {|(libraries (library stdlib "List" "List"))|};
     {|(libraries (library stdlib "List") (library stdlib "Array"))|};
     {|(libraries (library stdlib "List") (library other "List"))|}];
  report "PASS strict, data-only toolchain catalog and component resolution"

let synthetic_discovery work =
  let schemas = [Declaration.schema ~rule:"discover-file" []] in
  let spec name : Artifact.spec =
    {name; kind = Specific ("test", name); role = name; abi = None; executable = false; requirements = []} in
  let report_spec = spec "report" and answer = spec "answer" in
  let exports _ ~sources:_ = [answer] in
  let select _ : Rule.selection =
    {sources = []; dependencies = []} in
  let check _ ~sources:_ ~dependencies:_ = Ok () in
  let action id argv consumed spec : Rule.action =
    let step : Action.step = {program = Launcher; argv; cwd = "work"; stdin = Null; stdout = "stdout"; stderr = "stderr"} in
    {id; trace_name = id; source_paths = []; consumed; operation = {steps = [step]; outputs = [spec, Stdout 0]}}
  in
  let recipe _ ~platform:_ ~libraries:_ ~sources:_ ~dependencies:_ ~exports:_ =
    let first = action "scan" [[Literal "scan"]] [] report_spec in
    let next = action "use" [[Literal "use"]; [Input_path "work/report"]]
        [Rule.Produced ("work/report", ("scan", report_spec.name))] answer in
    Rule.Discover (first, report_spec.name, function
      | "known\n" -> Ok (Rule.static [next] [Rule.Output ("use", answer.name)])
      | _ -> Error "unexpected synthetic report")
  in
  let backend : Rule.t =
    {implementation = "discovery-script 1"; schemas; toolchain = Some "discovery-script"; select; exports; check; recipe; forward = (fun _ _ -> false)} in
  let registry, backends = checked (Rule.register [backend]) in
  let workspace = work / "discover-workspace" and launcher = work / "discover-launcher" in
  let layer = workspace / "foundation" in
  let package = layer / "discover" in
  let store_dir = work / "store" and scratch_dir = work / "discover-scratch" in
  let traces = work / "discover-traces" and label = "discover:test" in
  List.iter (fun dir -> Unix.mkdir dir 0o700) [workspace; layer; package; traces];
  new_file (package / "build.sexp") {|(ns build {:project "discover" :product "discover"}
  (:require [build.core :refer [deftarget]] [build.native :as native]))
(deftarget test (native/discover-file {}))
|};
  new_file launcher {|#!/bin/sh
set -eu
case "$1" in
    scan) printf 'known\n' ;;
    use)
        IFS= read -r line < "$2"
        [ "$line" = known ]
        printf 'answer\n'
        ;;
    *) exit 99 ;;
esac
|};
  Unix.chmod launcher 0o700;
  let cfg = test_catalog workspace work launcher "discovery-script" in
  let trace = traces / "trace" in
  let check_paths () =
    Build_paths.check_scratch "execution" scratch_dir ["store", store_dir; "workspace", workspace] trace in
  Scratch.with_directory ~check_paths scratch_dir (fun scratch ->
      Store.with_store store_dir (fun store ->
          Plan.with_inputs registry backends cfg workspace None [label] (fun ~check ~remeasure ~labels:_ tools graph nodes ->
              let plan ?reports ?read_report dest =
                Plan.write ?reports ?read_report ~check ~scratch_root:scratch_dir cfg tools graph nodes Map.empty dest in
              let pending = work / "discover-pending" in
              plan pending;
              assert (Sys.file_exists (pending / "discover/test/scan.action"));
              assert (not (Sys.file_exists (pending / "discover/test/use.action")));
              let known_file = work / "known" in
              new_file known_file "known\n";
              let reference = Store.put_file store known_file in
              let assumed = work / "discover-assumed" in
              plan ~reports:(Map.singleton label (Map.singleton "scan" reference))
                ~read_report:(Plan.read_report ~directory:work store) assumed;
              let key id = Action.key (read (assumed / "discover/test" / (id ^ ".action"))) |> Action_key.hex in
              let index = Index.open_index (work / "discover-index") in
              let build () =
                Build_command.run_actions ~cfg ~tools ~store ~index ~trace ~scratch ~check ~remeasure ~faults:[] nodes
                |> Option.get |> Map.find label in
              let read_answer (binding : Plan.binding) =
                let path = work / "answer" in
                Store.materialize store (Artifact.reference binding.artifact) path false;
                let bytes = read path in
                Unix.unlink path;
                bytes in
              assert (read_answer (List.hd (build ())) = "answer\n");
              let scan, use = key "scan", key "use" in
              let expected = Printf.sprintf "request %s scan\nresult %s ok\nrequest %s use\nresult %s ok\n" scan scan use use in
              assert (read trace = expected);
              assert (read_answer (List.hd (build ())) = "answer\n");
              assert (read trace = expected))))

let package_boundary () =
  let open Discovery in
  let files entries = Dir (Map.of_list entries) in
  let package = "foundation/parent" in
  let tree = files ["foundation", files ["parent", files [
      "top.rs", File false; "child", files ["nested.rs", File false]]]] in
  let select is_package = Inputs.resolver ~root:"/unused" ~tree ~package ~is_package in
  let glob resolve =
    resolve [Declaration.Glob "**/*.rs"] |> Map.bindings |> List.map fst in
  assert (glob (select (fun _ -> false)) = ["child/nested.rs"; "top.rs"]);
  let bounded = select ((=) (package / "child")) in
  assert (glob bounded = ["top.rs"]);
  (match bounded [Declaration.Path "child/nested.rs"] with
   | exception Error ("graph", _) -> ()
   | _ -> failwith "literal input crossed package boundary");
  report "PASS input resolver excludes nested package files from globs and rejects literal paths into them"

let ocaml_graph manifest first edited =
  let ocaml = Ocaml_rules.backend in
  let registry, _ = checked (Rule.register [ocaml]) in
  let project : Declaration.project = interpret ~package:"system/ocaml-witness" registry (read manifest) in
  let target name = List.find (fun decl -> Declaration.name decl = name) project.targets in
  let library = target "library" in
  let libraries = Map.of_list ["stdlib", Set.singleton "List"; "unix", Set.of_list ["Unix"; "UnixLabels"]] in
  let sources = ["compile", ["a.ml"; "a.mli"; "b.ml"; "c.ml"; "internal/types.ml"]; "stubs", []] in
  let producer = "ocaml-witness:peer" in
  let dependencies = List.map (fun spec ->
      {Rule.slot = Rule.slot ~directory:("work/_outputs" / spec.Artifact.role) {producer; output = spec};
       spec; producer; relation = Direct}) (ocaml.exports (target "peer") ~sources:["compile", ["peer.ml"]]) in
  let graph = Ocaml_rules.dependency_graph library ~libraries ~sources ~dependencies in
  let expected = ["internal/types.ml", []; "a.mli", ["internal/types.ml"];
                  "a.ml", ["a.mli"; "internal/types.ml"]; "b.ml", ["a.mli"]; "c.ml", ["b.ml"]] in
  let raw = first in
  assert (graph raw = Ok expected);
  Option.iter (fun edited -> assert (graph edited = Ok expected)) edited;
  assert (Ocaml_rules.dependency_graph library ~libraries ~sources ~dependencies:[] raw = Error "b.ml: unknown OCaml module Peer");
  assert (graph (raw ^ "work/b.ml: A\n") = Error "malformed OCaml report: duplicate record for b.ml");
  assert (graph (raw ^ "work/not-selected.ml:\n") =
          Error "malformed OCaml report: unexpected source \"work/not-selected.ml\"");
  report "PASS hand-written OCaml source graph agrees with the discovery reports";
  let recipe = ocaml.recipe library ~platform:(Some "x86_64-unknown-linux-gnu") ~libraries ~sources ~dependencies ~exports:(ocaml.exports library ~sources) in
  let actions, _ = match recipe with
    | Rule.Discover (_, _, expand) -> checked (expand raw) |> static_recipe
    | _ -> failwith "expected OCaml discovery before compilation" in
  let mounts (action : Rule.action) =
    List.map (function
        | Rule.Produced (path, _) -> path
        | Rule.Dependency slot -> Rule.mount_path slot) action.consumed |> List.sort String.compare in
  let local role file = "work/_outputs/" ^ role ^ "/" ^ file in
  let expected = [
    "ml-types", ["internal/types.ml"], [];
    "mli-a", ["a.mli"], [local "Types" "types.cmi"];
    "ml-a", ["a.ml"], ["work/a.cmi"; local "Types" "types.cmi"; local "Types" "types.cmx"];
    "ml-b", ["b.ml"], [local "A" "a.cmi"; local "A" "a.cmx"; local "Peer" "peer.cmi";
                      local "Peer" "peer.cmx"; local "Types" "types.cmi"];
    "ml-c", ["c.ml"], [local "A" "a.cmi"; local "B" "b.cmi"; local "B" "b.cmx";
                      local "Peer" "peer.cmi"; local "Types" "types.cmi"];
    "archive", [], ["work/_units/A/a.cmx"; "work/_units/A/a.o"; "work/_units/B/b.cmx"; "work/_units/B/b.o";
                    "work/_units/C/c.cmx"; "work/_units/C/c.o"; "work/_units/Types/types.cmx"; "work/_units/Types/types.o"];
  ] in
  assert (List.map (fun (action : Rule.action) -> action.id, action.source_paths, mounts action) actions =
          List.map (fun (id, src, files) -> id, src, List.sort String.compare files) expected);
  report "PASS OCaml compile stages select one source, interface closure and only directly referenced native CMXs"

let c_abi_rule () =
  let c = C_rules.backend in
  let registry, _ = checked (Rule.register [c]) in
  let target = interpret registry {|(ns build {:project "p" :product "p"}
  (:require [build.core :refer [deftarget]] [build.c :refer [c-test]]))
(deftarget caller
  (c-test {:srcs ["caller.c"] :flags [] :links ["p:header" "p:archive"] :c-link-flags []}))
|} |> only_target in
  let sources = ["compile", ["caller.c"]] in
  assert (c.toolchain = Some "c");
  let dependency producer name kind : Rule.dependency =
    let spec : Artifact.spec = {name; kind; role = "abi"; abi = Some "c"; executable = false; requirements = []} in
    {producer; spec; relation = Direct;
     slot = Rule.slot ~directory:"work/_outputs/abi" {producer; output = spec}} in
  let dependencies = [
    dependency "p:header" "api.h" Artifact.c_header;
    dependency "p:archive" "libapi.a" Artifact.Static_archive;
  ] in
  assert (c.check target ~sources ~dependencies = Ok ());
  assert (Result.is_error (c.check target ~sources
      ~dependencies:[dependency "p:wrong" "libapi.cmxa" (Specific ("ocaml", "cmxa"))]));
  let exports = c.exports target ~sources in
  assert (List.map (fun (spec : Artifact.spec) -> spec.name, spec.requirements) exports =
          ["stderr", []; "stdout", []; "test", []]);
  let actions, bindings = c.recipe target ~platform:(Some "x86_64-unknown-linux-gnu") ~libraries:Map.empty ~sources ~dependencies ~exports |> static_recipe in
  assert (List.map (fun (action : Rule.action) -> action.id, action.trace_name, action.source_paths) actions =
          ["compile", "c-test-compile", ["caller.c"]; "run", "test-run", []]);
  assert (bindings = [Rule.Output ("run", "stderr"); Rule.Output ("run", "stdout"); Rule.Output ("compile", "test")]);
  report "PASS C backend selects the C toolchain and separates compile/link from test execution";
  report "PASS C test exports have no runtime requirements"

let resolve_backend_target backends project names =
  let directory entries = Discovery.Dir (Map.of_list entries) in
  let package = directory (List.map (fun path -> path, Discovery.File false) names) in
  let tree = directory ["foundation", directory ["p", package]] in
  let graph = Graph.resolve backends "/unused" tree ["foundation/p", project] in
  List.hd (Graph.covered graph ["p:" ^ Declaration.name (only_target project)])

let files_requirements () =
  let files = Files_rules.backend in
  let registry, backends = checked (Rule.register [files]) in
  let project = interpret registry {|(ns build {:project "p" :product "p"}
  (:require [build.core :refer [deftarget]] [build.files :refer [files]]))
(deftarget headers (files {:kind :c-header :role "api" :srcs ["api.h" "types.h"]}))
|} in
  let node = resolve_backend_target backends project ["api.h"; "types.h"] in
  assert (List.map (fun (spec : Artifact.spec) -> spec.name, spec.requirements) node.exports =
          ["api.h", []; "types.h", []]);
  report "PASS selected files have no runtime requirements"

let ocaml_requirements () =
  let open Artifact in
  let ocaml = Ocaml_rules.backend in
  let registry, backends = checked (Rule.register [ocaml]) in
  let header = {|(ns build {:project "p" :product "p"}
  (:require [build.core :refer [deftarget]]
            [build.ocaml :refer [ocaml-binary ocaml-library ocaml-test]]))
|} in
  let declaration rule fields =
    Printf.sprintf {|(deftarget target
  (%s {:srcs ["main.ml"] :links [] :flags [] :stdlib-libraries [] %s}))|} rule fields
    |> (^) header |> interpret registry in
  let binary name distribution =
    declaration "ocaml-binary"
      (Printf.sprintf ":output %S :distribution :%s :c-link-flags []" name distribution) in
  let libraries = Map.singleton "stdlib" (Set.singleton "List") in
  let lists = List.map (fun (spec : Artifact.spec) -> spec.name, spec.requirements) in
  let check project expected =
    let node = resolve_backend_target backends project ["main.ml"] in
    assert (lists node.exports = expected);
    let recipe, _, _ = Plan.prepare ~platform:(Some "x86_64-unknown-linux-gnu") ~libraries node in
    match recipe with
    | Rule.Discover (scan, _, expand) ->
        let actions, _ = checked (expand "work/main.ml:\n") |> static_recipe in
        List.iter (fun (action : Rule.action) ->
            List.iter (fun (name, requirements) ->
                assert (requirements = Option.value ~default:[] (List.assoc_opt name expected)))
              (lists (List.map fst action.operation.outputs)))
          (scan :: actions)
    | _ -> failwith "expected OCaml discovery before compilation" in
  check (binary "alpha" "relocatable")
    ["alpha", [Beside "alpha-real"; Beside "ld-linux-x86-64.so.2"; Beside "libc.so.6";
               Beside "libm.so.6"; Capability {name = "posix-shell"; path = "/bin/sh"}];
     "alpha-real", []; "ld-linux-x86-64.so.2", []; "libc.so.6", []; "libm.so.6", []];
  check (binary "libd" "relocatable")
    ["ld-linux-x86-64.so.2", []; "libc.so.6", [];
     "libd", [Beside "ld-linux-x86-64.so.2"; Beside "libc.so.6"; Beside "libd-real";
              Beside "libm.so.6"; Capability {name = "posix-shell"; path = "/bin/sh"}];
     "libd-real", []; "libm.so.6", []];
  check (binary "zulu" "relocatable")
    ["ld-linux-x86-64.so.2", []; "libc.so.6", []; "libm.so.6", [];
     "zulu", [Beside "ld-linux-x86-64.so.2"; Beside "libc.so.6"; Beside "libm.so.6";
              Beside "zulu-real"; Capability {name = "posix-shell"; path = "/bin/sh"}];
     "zulu-real", []];
  report "PASS the relocatable OCaml launcher alone requires its four ordered siblings and /bin/sh";
  check (binary "plain" "none") ["plain", []];
  check (declaration "ocaml-library" {|:archive "lib" :c-stubs [] :c-flags []|})
    ["lib.a", []; "lib.cmxa", []; "main.cmi", []; "main.cmx", []; "main.o", []];
  let test mode =
    declaration "ocaml-test"
      (":executable :" ^ mode ^ " :c-stubs [] :c-flags [] :run-srcs [] :c-link-flags [] :wrap-symbols []") in
  check (test "internal") ["stderr", []; "stdout", []];
  check (test "restorable") ["stderr", []; "stdout", []; "test", []];
  report "PASS other OCaml executables, library artifacts and test outputs have no runtime requirements"

let units vectors =
  List.iter (fun (glob, p, expected) ->
      assert (Glob.glob_matches (components glob) (components p) = expected))
    ["**/a*.rs", "abc.rs", true; "**/a*.rs", "one/two/abc.rs", true;
     "a*/**/x", "aa/x", true; "a*/**/x", "b/x", false; "*.rs", "sub/file.rs", false;
     "a*a*b", "aaaaacb", true; "a*a*b", "aaaaac", false];
  let reference = cas_ref () in
  package_boundary ();
  capability_syntax ();
  requirement_order ();
  artifact_report_preserves_specification reference;
  requirement_checks ();
  action_key vectors;
  closed_action reference;
  requirements_outside_action_key reference;
  consumed_requirements reference;
  recorded_requirements reference;
  catalog ();
  c_abi_rule ();
  files_requirements ();
  ocaml_requirements ();
  rust_artifacts reference;
  rust_link_order reference;
  let digest = Store.blake3 in
  let key = Action.key "test" and outputs = ["file", false, reference] in
  let bytes = Formats.entry ~digest key outputs in
  assert (Formats.entry_outputs ~digest key ["file"] bytes = outputs);
  let bad key names bytes =
    match Formats.entry_outputs ~digest key names bytes with
    | exception Formats.Invalid _ -> ()
    | _ -> failwith "malformed index entry accepted"
  in
  bad key ["other"] bytes;
  bad (Action.key "different") ["file"] bytes;
  bad key ["file"] (bytes ^ "trailing");
  bad key ["file"] (String.sub bytes 0 (String.length bytes - 1) ^ "\xff");
  report "PASS glob and strict index encoding unit tests"

let suite work launcher path vectors manifest first edited =
  let cfg = Config.read (work / "config") in
  library := Some {work; language_library = cfg.language_library; namespace_projects = cfg.namespace_projects};
  tree_boundary work;
  rust_declarations ();
  units vectors;
  ocaml_graph manifest first edited;
  run_vector work vectors;
  capture_reports work (fun () -> synthetic_plan work);
  report "PASS synthetic backend supplies schemas, validated exports and one action without execution";
  synthetic_execution work;
  capture_reports work (fun () -> synthetic_discovery work);
  report "PASS a non-OCaml discovery emits a follow-up action consuming the verified report, in plan and build";
  source_requirements work;
  action_requirements work;
  boundary work launcher path

(* The native target tests the same executor/ownership paths without borrowing
   an undeclared Rust toolchain from its caller. The black-box check reuses
   this executable with the pinned compiler and fresh OCaml discovery reports. *)
let compiler_fixture args =
  match List.rev args with
  | output :: "-o" :: source :: flags when List.mem "--test" flags ->
      assert (String.starts_with ~prefix:"\n    #[test]" (read source));
      new_file output (read Sys.executable_name);
      Unix.chmod output 0o700
  | output :: "-o" :: source :: flags when List.mem "--crate-type=rlib" flags ->
      if read source = "not Rust source\n" then exit 1;
      assert (read source = "pub fn answer() -> u32 { 42 }\n");
      new_file output "library fixture\n"
  | _ -> failwith "unexpected compiler fixture invocation"

let declared_suite () =
  let vectors = Sys.getcwd () / "tests/vectors" in
  let work = Sys.getcwd () / "boundary-work" in
  Unix.mkdir work 0o700;
  let rec copy_tree src dst =
    let st = Unix.stat src in
    if st.st_kind = Unix.S_DIR then begin
      Unix.mkdir dst 0o700;
      List.iter (fun name -> copy_tree (src / name) (dst / name)) (children src)
    end else begin
      new_file dst (read src);
      Unix.chmod dst (st.st_perm land 0o700)
    end
  in
  let workspace = work / "workspace" and toolchain = work / "toolchain" in
  copy_tree (vectors / "workspace") workspace;
  let manifest = workspace / "foundation/vectors/build.sexp" in
  Unix.rename (manifest ^ ".in") manifest;
  Unix.mkdir toolchain 0o700;
  List.iter (fun file ->
      let dst = toolchain / file in
      copy_tree (vectors / file) dst;
      Unix.chmod dst 0o755) ["launcher.sh"; "driver.sh"];
  copy_tree (workspace / "bootstrap/pins/vector/payload.sha256") (toolchain / "snapshot.sha256");
  (* The action reads its package only: the language library and the build vocabulary are
     external projects made of the modules of this package and of the copies that the package
     keeps of those of the other projects. Their build files are indexed, never evaluated. *)
  let project layer name product modules =
    let directory = List.fold_left (fun directory name ->
        ignore (mkdir directory); directory / name) work ["libraries"; layer; name] in
    ignore (mkdir directory);
    new_file (directory / "build.sexp") (Printf.sprintf "(ns build {:project %S :product %S})\n" name product);
    copy_tree modules (directory / "modules");
    directory
  in
  let inputs = Sys.getcwd () / "tests/repository-inputs" in
  let copied layer name product = project layer name product (inputs / layer / name / "modules") in
  let language = copied "foundation" "sexp-lang" "sexp-lang" in
  let vocabulary = project "system" "build-engine" "build" (Sys.getcwd () / "modules")
                   :: List.map (fun name -> copied "system" name "build")
                     ["build-rules-c"; "build-rules-ocaml"; "build-rules-rust"] in
  new_file (work / "config")
    (read (vectors / "config.in") ^ "language-library " ^ language ^ "\n"
     ^ String.concat "" (List.map (fun project -> "namespace-project " ^ project ^ "\n") vocabulary)
     ^ "toolchain-root rust " ^ toolchain ^ "\n");
  Store.create (work / "store") ~layout_version:1l ~algorithm:"b3" ~encoding:"none";
  let launcher = work / "compiler-fixture" in
  Unix.link (Unix.realpath Sys.executable_name) launcher;
  let report = {|work/a.ml: Types
work/a.mli: Types
work/b.ml: A Peer
work/c.ml: B List Unix
work/internal/types.ml:
|} in
  suite work launcher "/nonexistent/bin" (vectors / "expected.tsv")
    "tests/fixtures/ocaml-discovery.sexp.in" report None

let () =
  match Array.to_list Sys.argv with
  | executable :: args when Filename.basename executable = "compiler-fixture" -> compiler_fixture args
  | [_; "--test-threads=1"] ->
      assert (Sys.getenv "BUILD_ENGINE_BOUNDARY" = "visible");
      print_endline "test result: ok (executor fixture)"
  | [_] -> declared_suite ()
  | [_; work; launcher; path; vectors; manifest; first; edited] ->
      suite work launcher path vectors manifest (read first) (Some (read edited))
  | _ -> failwith "invalid boundary test invocation"
