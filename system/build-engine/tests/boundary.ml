open Common

external ownership : bool -> unit = "dn_test_ownership"
external fail_next_blake3 : unit -> unit = "dn_test_fail_next_blake3"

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

let hash_failure work store action output =
  let bytes = Action.encode action in
  expect_hash_error true (fun () -> Action.key bytes);
  let key = Action.key bytes in
  let index_dir = work / "hash-failure-index" in
  let index = Index.open_index index_dir in
  let outputs = ["libexample.rlib", false, output] in
  let expected = ["libexample.rlib"] in
  expect_hash_error true (fun () ->
      Index.publish index key outputs (fun _ -> failwith "publication reached a checkpoint"));
  assert (Sys.readdir (index_dir / "tmp") = [||]);
  assert (Index.lookup index store key expected = None);
  Index.publish index key outputs ignore;
  expect_hash_error true (fun () -> Index.lookup index store key expected);
  assert (Index.lookup index store key expected = Some outputs)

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
  expect_hash_error false (fun () -> Store.blake3 "test");
  let target : Rust_schema.transitional_target = {
    rule = Rule.Library; toolchain = "rust";
    platform = "x86_64-unknown-linux-gnu"; edition = "2024"; optimize = "2"; crate = "example";
    flags = []; root = "example.rs"; srcs = []; links = []; outputs = ["libexample.rlib"];
  } in
  let store_dir = work / "store" in
  let check_paths () = Build_paths.check_scratch "execution" scratch ["store", store_dir] trace in
  Scratch.with_directory ~check_paths scratch @@ fun scratch ->
  Store.with_store store_dir (fun store ->
      let action_for target source : Action.t = {
        target; identity = "boundary-test"; runner = Store.hash_file launcher;
        inputs = [target.root, false, Store.put_file store source];
        consumed = []; environment = ["BUILD_ENGINE_BOUNDARY", "visible"; "LC_ALL", "C"; "PATH", path];
      } in
      let run launcher action =
        let key = Action.encode action |> Action.key in
        Execution.run ~store ~scratch ~trace ~launcher ~key action
      in
      let success () = match run launcher (action_for target good) with
        | Ok ["libexample.rlib", _, r] ->
            ownership true;
            assert (Store.contains store r);
            r
        | Error err -> failwith err.message
        | Ok _ -> failwith "missing real output reference"
      in
      let first = success () in
      hash_failure work store (action_for target good) first;
      (match run launcher (action_for target bad) with
       | Error {code = Execution.Execution; message} ->
           assert (String.starts_with ~prefix:"exited with status " message)
       | _ -> failwith "expected a tool failure");
      ownership true;
      assert (Cas_ref.equal first (success ()));
      (match run (work / "no-runner") (action_for target good) with
       | Error {code = Execution.Runner; _} -> ()
       | _ -> failwith "expected a runner error");
      ownership true;
      let restored = work / "restored.rlib" in
      Store.materialize store first restored false;
      assert (Cas_ref.equal (Store.hash_file restored) first);
      expect_store_error (fun () -> Store.materialize store first restored false);
      let test_target = {target with rule = Rule.Test; outputs = ["stderr"; "stdout"]} in
      (match run launcher (action_for test_target test) with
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

let action_key vectors =
  In_channel.with_open_text vectors (fun channel ->
      match String.split_on_char '\t' (input_line channel) with
      | ["vectors:lib"; canonical; expected] ->
          let key = Action_key.of_canonical ~blake3:Store.blake3 (unhex canonical) in
          assert (Action_key.hex key = expected);
          assert (Action_key.wire key = unhex expected)
      | _ -> failwith "expected the vectors:lib known-answer row");
  report "PASS v1 action key known answer"

let rust_declarations () =
  let target ?(edition = "2024") ?(optimize = {|"s"|}) ?(crate = "valid_crate")
      ?(flags = {|'("-Cpanic=unwind")|}) rule extra =
    Printf.sprintf {|(build-language 1)
(project "p")
(%s "target" #:visibility 'project #:toolchain 'rust #:platform "x86_64-unknown-linux-gnu"
 #:edition "%s" #:optimize %s #:crate "%s" #:flags %s #:root "lib.rs"
 #:srcs (list "lib.rs") #:links null %s)|} rule edition optimize crate flags extra
  in
  let interpret text =
    let offset = ref 0 in
    let read buf pos len =
      let n = min len (String.length text - !offset) in
      Bytes.blit_string text !offset buf pos n;
      offset := !offset + n;
      n
    in
    Evaluator.evaluate Rust_schema.registry ~now:Platform.monotonic_time ~read 4000L 134217728L
  in
  List.iter (fun (rule, extra, expected_rule, outputs) ->
      let project = interpret (target rule extra) in
      match project.targets with
      | [decl] ->
          let t = Rust_schema.lower_transitional decl in
          assert (project.name = "p" && t.rule = expected_rule && t.outputs = outputs &&
                  t.edition = "2024" && t.optimize = "s" && t.crate = "valid_crate")
      | _ -> failwith "expected a Rust target")
    ["rust-library", "", Rule.Library, ["libvalid_crate.rlib"];
     "rust-staticlib", "", Rule.Staticlib, ["libvalid_crate.a"];
     "rust-binary", {|#:output "my-bin"|}, Rule.Binary, ["my-bin"];
     "rust-test", "", Rule.Test, ["stderr"; "stdout"]];
  List.iter (fun text ->
      match interpret text with
      | exception Budget.Error ("invalid", _, _) -> ()
      | _ -> failwith ("expected invalid declaration: " ^ text))
    [target "rust-binary" "";
     target "rust-binary" {|#:output "a" #:output "b"|};
     target "rust-library" {|#:output "a"|};
     target "rust-staticlib" {|#:unknown null|};
     target "rust-test" {|#:modules null|};
     target ~edition:"2027" "rust-test" "";
     target ~optimize:"2" "rust-test" "";
     target ~optimize:{|"4"|} "rust-test" "";
     target ~crate:"crate-name" "rust-test" "";
     target ~flags:{|'("-Clinker=cc")|} "rust-test" "";
     target ~flags:{|'("-Cdebuginfo=1" "-Cdebuginfo=1")|} "rust-test" ""];
  report "PASS all four Rust schemas and their action v1 lowering"

let units vectors =
  List.iter (fun (glob, p, expected) ->
      assert (Glob.glob_matches (components glob) (components p) = expected))
    ["**/a*.rs", "abc.rs", true; "**/a*.rs", "one/two/abc.rs", true;
     "a*/**/x", "aa/x", true; "a*/**/x", "b/x", false; "*.rs", "sub/file.rs", false;
     "a*a*b", "aaaaacb", true; "a*a*b", "aaaaac", false];
  let reference = cas_ref () in
  action_key vectors;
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

let () =
  rust_declarations ();
  units Sys.argv.(4);
  boundary Sys.argv.(1) Sys.argv.(2) Sys.argv.(3)
