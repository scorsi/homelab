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
  let index = Index.open_index (work / "hash-failure-index") in
  let outputs = ["libexample.rlib", false, output] in
  let expected = ["libexample.rlib"] in
  expect_hash_error true (fun () ->
      Index.publish index key outputs (fun _ -> failwith "publication reached a checkpoint"));
  assert (Sys.readdir (index / "tmp") = [||]);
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
  let target : Formats.target = {
    rule = Rule.Library; name = "example"; visibility = 2; toolchain = "rust";
    platform = "x86_64-unknown-linux-gnu"; edition = "2024"; optimize = "2"; crate = "example";
    flags = []; root = "example.rs"; srcs = []; links = []; outputs = ["libexample.rlib"];
  } in
  let store_dir = work / "store" in
  let check_paths () = Build_paths.check_scratch "execution" scratch ["store", store_dir] trace in
  Scratch.with_reservation ~check_paths scratch @@ fun scratch ->
  Store.with_store store_dir (fun store ->
      let action_for target source : Action.t = {
        target; identity = "boundary-test"; runner = Store.hash_file launcher;
        inputs = [target.root, false, Store.put_file store source];
        consumed = []; environment = ["BUILD_ENGINE_BOUNDARY", "visible"; "LC_ALL", "C"; "PATH", path];
      } in
      let run launcher action =
        let key = Action.encode action |> Action.key |> hex in
        Execution.run ~store ~scratch ~trace ~launcher ~key action
      in
      let success () = match run launcher (action_for target good) with
        | Ok ["libexample.rlib", _, r] ->
            ownership true;
            assert (Store.contains store r);
            assert (r = Formats.blob_ref r);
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
      assert (first = success ());
      (match run (work / "no-runner") (action_for target good) with
       | Error {code = Execution.Runner; _} -> ()
       | _ -> failwith "expected a runner error");
      ownership true;
      let restored = work / "restored.rlib" in
      Store.materialize store first restored false;
      assert (Store.hash_file restored = first);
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

let units () =
  List.iter (fun (glob, p, expected) ->
      assert (Glob.glob_matches (components glob) (components p) = expected))
    ["**/a*.rs", "abc.rs", true; "**/a*.rs", "one/two/abc.rs", true;
     "a*/**/x", "aa/x", true; "a*/**/x", "b/x", false; "*.rs", "sub/file.rs", false;
     "a*a*b", "aaaaacb", true; "a*a*b", "aaaaac", false];
  let reference = Formats.parse_ref ("blob,18446744073709551615,b3:" ^ String.make 64 '0') in
  assert (Formats.ref_text reference = "blob,18446744073709551615,b3:" ^ String.make 64 '0');
  let digest = Store.blake3 in
  let key = digest "test" and outputs = ["file", false, reference] in
  let bytes = Formats.entry ~digest key outputs in
  assert (Formats.entry_outputs ~digest key ["file"] bytes = outputs);
  let bad key names bytes =
    match Formats.entry_outputs ~digest key names bytes with
    | exception Formats.Invalid _ -> ()
    | _ -> failwith "malformed index entry accepted"
  in
  bad key ["other"] bytes;
  bad (digest "different") ["file"] bytes;
  bad key ["file"] (bytes ^ "trailing");
  bad key ["file"] (String.sub bytes 0 (String.length bytes - 1) ^ "\xff");
  report "PASS glob and strict index encoding unit tests"

let () =
  units ();
  boundary Sys.argv.(1) Sys.argv.(2) Sys.argv.(3)
