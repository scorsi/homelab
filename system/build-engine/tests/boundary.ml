open Common

external ownership : bool -> unit = "dn_test_ownership"
external fail_next_blake3 : unit -> unit = "dn_test_fail_next_blake3"

let checked = function Ok x -> x | Error message -> failwith message
let rust = Rust_rules.backend
let rust_registry, _ = checked (Rule.register [rust])

let interpret registry text =
  let offset = ref 0 in
  let read buf pos len =
    let n = min len (String.length text - !offset) in
    Bytes.blit_string text !offset buf pos n;
    offset := !offset + n;
    n
  in
  Evaluator.evaluate registry ~now:Platform.monotonic_time ~read 4000L 134217728L

let rust_source ?(edition = "2024") ?(optimize = {|"s"|}) ?(crate = "valid_crate")
    ?(flags = {|'("-Cpanic=unwind")|}) ?(features = "#:features null") ?(cfgs = "#:cfgs null")
    rule extra =
  Printf.sprintf {|(build-language 1)
(project "p")
(%s "target" #:visibility 'project #:toolchain 'rust #:platform "x86_64-unknown-linux-gnu"
 #:edition "%s" #:optimize %s #:crate "%s" #:flags %s %s %s #:root "lib.rs"
 #:srcs (list "lib.rs") #:links null %s)|} rule edition optimize crate flags features cfgs extra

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
  let outputs = ["libexample.rlib", true, output] in
  let expected = rust.exports decl in
  expect_hash_error true (fun () ->
      Index.publish index key outputs (fun _ -> failwith "publication reached a checkpoint"));
  assert (Sys.readdir (index_dir / "tmp") = [||]);
  assert (Index.lookup index store key expected = None);
  Index.publish index key outputs ignore;
  expect_hash_error true (fun () -> Index.lookup index store key expected);
  let spec = List.hd expected in
  let artifact = Artifact.bind {spec with executable = true} output in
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
    rust_source ~optimize:{|"2"|} ~crate:"example" ~flags:"null" rule ""
    |> interpret rust_registry |> only_target
  in
  let library = target "rust-library" in
  let store_dir = work / "store" in
  let check_paths () = Build_paths.check_scratch "execution" scratch ["store", store_dir] trace in
  Scratch.with_directory ~check_paths scratch @@ fun scratch ->
  Store.with_store store_dir (fun store ->
      let action_for target source : Action.t =
        let runner = Store.hash_file launcher in
        let inputs = ["lib.rs", false, Store.put_file store source] in
        let environment = ["BUILD_ENGINE_BOUNDARY", "visible"; "LC_ALL", "C"; "PATH", path] in
        let context : Rule.context = {identity = "boundary-test"; runner; environment} in
        let exports = rust.exports target in
        let operation = rust.action context target ~inputs ~consumed:[] ~exports in
        {operation; runner; inputs; consumed = []; environment}
      in
      let run launcher action =
        let key = Action.encode action |> Action.key in
        Execution.run ~store ~scratch ~trace ~launcher ~key action
      in
      let success () = match run launcher (action_for library good) with
        | Ok ["libexample.rlib", _, r] ->
            ownership true;
            assert (Store.contains store r);
            r
        | Error err -> failwith err.message
        | Ok _ -> failwith "missing real output reference"
      in
      let first = success () in
      hash_failure work store library (action_for library good) first;
      (match run launcher (action_for library bad) with
       | Error {code = Execution.Execution; message} ->
           assert (String.starts_with ~prefix:"exited with status " message)
       | _ -> failwith "expected a tool failure");
      ownership true;
      assert (Cas_ref.equal first (success ()));
      (match run (work / "no-runner") (action_for library good) with
       | Error {code = Execution.Runner; _} -> ()
       | _ -> failwith "expected a runner error");
      ownership true;
      let restored = work / "restored.rlib" in
      Store.materialize store first restored false;
      assert (Cas_ref.equal (Store.hash_file restored) first);
      expect_store_error (fun () -> Store.materialize store first restored false);
      (match run launcher (action_for (target "rust-test") test) with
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
  let target = rust_source and interpret = interpret rust_registry in
  List.iter (fun (rule, extra, outputs) ->
      let project = interpret (target rule extra) in
      let decl = only_target project in
      assert (project.name = "p" && Declaration.rule decl = rule);
      assert (List.map (fun (spec : Artifact.spec) -> spec.name) (rust.exports decl) = outputs))
    ["rust-library", "", ["libvalid_crate.rlib"];
     "rust-staticlib", "", ["libvalid_crate.a"];
     "rust-binary", {|#:output "my-bin"|}, ["my-bin"];
     "rust-test", "", ["stderr"; "stdout"]];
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
     target ~flags:{|'("-Cdebuginfo=1" "-Cdebuginfo=1")|} "rust-test" "";
     target ~features:"" "rust-test" "";
     target ~features:{|#:features '("std" "std")|} "rust-test" "";
     target ~features:{|#:features '("space here")|} "rust-test" "";
     target ~cfgs:"" "rust-test" "";
     target ~cfgs:{|#:cfgs '("1name")|} "rust-test" "";
     target ~cfgs:{|#:cfgs '("no-dashes")|} "rust-test" "";
     target ~cfgs:{|#:cfgs '("feature=\"std\"")|} "rust-test" "";
     target ~cfgs:{|#:cfgs '("mode=bare")|} "rust-test" "";
     target ~cfgs:{|#:cfgs '("mode=\"quoted\"value\"")|} "rust-test" "";
     target ~cfgs:{|#:cfgs '("mode=\"line\nbreak\"")|} "rust-test" "";
     target ~cfgs:("#:cfgs '(\"mode=\\\"nul\000byte\\\"\")") "rust-test" "";
     target ~cfgs:{|#:cfgs '("same" "same")|} "rust-test" ""];
  report "PASS all four Rust schemas and their promised output names"

let rust_artifacts reference =
  let decl rule extra = rust_source rule extra |> interpret rust_registry |> only_target in
  let library = decl "rust-library" "" and staticlib = decl "rust-staticlib" "" in
  let binary_with features cfgs =
    rust_source ~features ~cfgs "rust-binary" {|#:output "my-bin"|}
    |> interpret rust_registry |> only_target in
  let binary = binary_with {|#:features '("z-feature" "a_feature")|}
      {|#:cfgs '("zeta" "alpha=\"a\\b\"" "alpha=\"\"")|}
  and test = decl "rust-test" "" in
  let targets = [library; staticlib; binary; test] in
  let check consumer = rust.check consumer ~sources:["lib.rs"] ~inherited:[] in
  List.iter2 (fun consumer row ->
      assert (check consumer [] = Ok ());
      List.iter2 (fun producer allowed ->
          let result = check consumer ["p:producer", rust.exports producer] in
          assert (Result.is_ok result = allowed)) targets row)
    targets [[true; false; false; false]; [true; false; false; false];
             [true; true; false; false]; [true; true; false; false]];
  assert (rust.check library ~sources:["other.rs"] ~inherited:[] [] =
          Error "required source not selected: lib.rs");
  let rlib = List.hd (rust.exports library) and archive = List.hd (rust.exports staticlib) in
  assert (rlib.kind = Specific ("rust", "rlib") && rlib.role = "valid_crate" && not rlib.executable);
  assert (archive.kind = Static_archive && archive.abi = Some "c" && not archive.executable);
  assert (rust.forward library rlib && not (rust.forward staticlib rlib));
  assert (check binary ["p:one", [rlib]; "p:two", [{rlib with name = "other.rlib"}]] =
          Error "duplicate linked crate name valid_crate from p:two");
  assert (Result.is_error (check binary ["p:producer", [{archive with abi = None}]]));
  let rlib = {rlib with name = "opaque.data"; role = "by_role"} in
  let archive = {archive with name = "libx.rlib"} in
  assert (check binary ["p:producer", [archive; rlib]] = Ok ());
  let context : Rule.context = {identity = "argv-test"; runner = reference; environment = []} in
  let consumed = ["_outputs/_transitive/p/shared/libinherited.rlib",
                  Artifact.bind {rlib with role = "inherited"} reference;
                  "_outputs/p/producer/libx.rlib", Artifact.bind archive reference;
                  "_outputs/p/producer/opaque.data", Artifact.bind rlib reference;
                  "_outputs/p/producer/z.data", Artifact.bind {rlib with role = "a_crate"} reference] in
  let operation binary = rust.action context binary ~inputs:["lib.rs", false, reference] ~consumed
      ~exports:(rust.exports binary) in
  let permuted = binary_with {|#:features '("a_feature" "z-feature")|}
      {|#:cfgs '("alpha=\"\"" "zeta" "alpha=\"a\\b\"")|} in
  let operation = let original = operation binary in
    assert (operation permuted = original);
    let without_features = binary_with "#:features null" {|#:cfgs '("zeta" "alpha=\"a\\b\"" "alpha=\"\"")|} in
    let without_cfgs = binary_with {|#:features '("z-feature" "a_feature")|} "#:cfgs null" in
    assert ((operation without_features).canonical <> original.canonical);
    assert ((operation without_cfgs).canonical <> original.canonical);
    original in
  assert ((List.hd operation.steps : Action.step).argv =
          ["--edition=2024"; "--crate-name=valid_crate"; "--crate-type=bin";
           "--target=x86_64-unknown-linux-gnu"; "-Copt-level=s"; "-Cpanic=unwind";
           "--cfg"; "alpha=\"\""; "--cfg"; "alpha=\"a\\\\b\"";
           "--cfg"; "feature=\"a_feature\""; "--cfg"; "feature=\"z-feature\""; "--cfg"; "zeta";
           "--extern"; "a_crate=_outputs/p/producer/z.data";
           "--extern"; "by_role=_outputs/p/producer/opaque.data";
           "-L"; "dependency=_outputs/_transitive/p/shared"; "-L"; "dependency=_outputs/p/producer";
           "-Clink-arg=_outputs/p/producer/libx.rlib";
           "lib.rs"; "-o"; "../out/my-bin"]);
  report "PASS Rust link matrix, crate root, duplicate crate names, ABI and argv by artifact kind"

let test_catalog workspace work launcher tool =
  let host = Platform.linux_host () in
  let manifest = Printf.sprintf {|(toolchain-catalog 1)
(toolchain %s (host "%s") (target "test-platform") (location relocatable)
  (launcher "%s") (uses) (members (file "%s")) (pins))
|} tool host (Filename.basename launcher) (Filename.basename launcher) in
  new_file (workspace / Toolchain_catalog.filename) manifest;
  let cfg_file = work / (tool ^ "-config") in
  new_file cfg_file ("build-engine-config 2\neval-time-limit-ms 4000\n" ^
                     "eval-memory-limit-bytes 134217728\ntoolchain-root " ^ tool ^ " " ^ work ^ "\n");
  Config.read cfg_file

let synthetic_plan work =
  let open Declaration in
  let files = field "files" Sources and after = field "after" (Dependencies Set) in
  let program = field "program" (Symbol Token) in
  let schemas = [schema ~rule:"copy-file" [Field files; Field after; Field program]] in
  let payload = Artifact.Specific ("test", "data") in
  let exports _ : Artifact.spec list =
    [{name = "payload"; kind = payload; role = "copy-input"; abi = None; executable = false}]
  in
  let select decl : Rule.selection =
    {toolchain = Option.get (get decl program); platform = "test-platform"; sources = Option.get (get decl files);
     dependencies = Option.get (get decl after)}
  in
  let forward _ _ = false in
  let check _ ~sources ~inherited dependencies =
    match sources, inherited, dependencies with
    | ["source.txt"], [], [] -> Ok ()
    | [], [], ["copy:make", [{Artifact.kind; role = "copy-input"; _}]] when kind = payload -> Ok ()
    | _ -> Error "copy-file needs one file or one copy-input artifact"
  in
  let action (ctx : Rule.context) _ ~inputs ~consumed ~exports : Action.operation =
    let path, executable, data = match inputs, consumed with
      | [file], [] -> file
      | [], [path, artifact] ->
          let spec = Artifact.spec artifact in
          assert (spec.kind = payload && spec.role = "copy-input");
          path, spec.executable, Artifact.reference artifact
      | _ -> failwith "unexpected resolved copy inputs"
    in
    let dest = "../out/" ^ (List.hd exports : Artifact.spec).name in
    let canonical = String.concat "\000"
        ["test-copy"; Cas_ref.text ctx.runner; path; string_of_bool executable; Cas_ref.text data; dest] in
    {canonical; trace_name = "copy";
     steps = [{program = Launcher; argv = [path; dest]; cwd = "work";
               stdin = Null; stdout = "stdout"; stderr = "stderr"}];
     outputs = List.map (fun (spec : Artifact.spec) -> spec, "out/" ^ spec.name) exports}
  in
  let backend : Rule.t = {schemas; select; exports; forward; check; action} in
  let registry, backends = checked (Rule.register [backend]) in
  let workspace = work / "copy-workspace" and launcher = work / "copy-launcher" in
  let ran = work / "copy-launcher-ran" in
  Unix.mkdir workspace 0o700;
  new_file launcher (Printf.sprintf "#!/bin/sh\n: > %s\nexit 42\n" (Filename.quote ran));
  Unix.chmod launcher 0o700;
  new_file (workspace / "source.txt") "source data\n";
  new_file (workspace / "build.sexp") {|(build-language 1)
(project "copy")
(copy-file "make" #:files (list "source.txt") #:after null #:program 'fake)
(copy-file "use" #:files null #:after '(":make") #:program 'fake)
|};
  let cfg = test_catalog workspace work launcher "fake" in
  let plan assumptions dir =
    Plan.with_inputs registry backends cfg workspace None ["copy:use"] (fun ~check tools graph nodes ->
        assert (List.map (fun node -> node.Graph.label) nodes = ["copy:make"; "copy:use"]);
        Plan.write ~check cfg tools graph nodes assumptions dir)
  in
  let pending = work / "copy-pending" in
  plan Map.empty pending;
  assert (not (Sys.file_exists (pending / "copy/use.action")));
  let ref_source = Store.hash_file (workspace / "source.txt") in
  let ref_runner = Store.hash_file launcher in
  let expected path executable =
    Printf.sprintf "test-copy\000%s\000%s\000%b\000%s\000../out/payload"
      (Cas_ref.text ref_runner) path executable (Cas_ref.text ref_source)
  in
  assert (read (pending / "copy/make.action") = expected "source.txt" false);
  let assumed = work / "copy-assumed" in
  plan (Map.singleton "copy:make" ["payload", true, ref_source]) assumed;
  assert (read (assumed / "copy/use.action") = expected "_outputs/copy/make/payload" true);
  let invalid = work / "copy-invalid" in
  (match plan (Map.singleton "copy:make" ["wrong", false, ref_source]) invalid with
   | exception Error ("graph", "copy:make: no declared output wrong") -> ()
   | _ -> failwith "an assumed output did not match the backend's promise");
  assert (not (Sys.file_exists invalid));
  assert (not (Sys.file_exists ran));
  report "PASS synthetic backend supplies schemas, validated exports and one action without execution"

let synthetic_execution work =
  let open Declaration in
  let outcome = field "outcome" (Text (Enum ["success"; "failure"])) in
  let schemas = [schema ~rule:"two-step" [Field outcome]] in
  let exports _ : Artifact.spec list =
    List.map (fun name -> {Artifact.name; kind = Log; role = name; abi = None; executable = false})
      ["first"; "second"]
  in
  let select _ : Rule.selection = {toolchain = "script"; platform = "test-platform"; sources = []; dependencies = []} in
  let forward _ _ = false in
  let check _ ~sources ~inherited dependencies =
    if sources = [] && inherited = [] && dependencies = [] then Ok () else Error "two-step takes no inputs"
  in
  let action (ctx : Rule.context) decl ~inputs:_ ~consumed:_ ~exports : Action.operation =
    let outcome = Option.get (get decl outcome) in
    let canonical = String.concat "\000" ["test-two-step"; Cas_ref.text ctx.runner; outcome] in
    let outputs = List.map2 (fun spec path -> spec, path) exports ["out/seed"; "out/result"] in
    {canonical; trace_name = "two-step"; outputs;
     steps = [
       {program = Launcher; argv = ["write"; outcome]; cwd = "work"; stdin = Null;
        stdout = "out/seed"; stderr = "first-errors"};
       {program = Launcher; argv = ["read"; outcome]; cwd = "out"; stdin = From_file "out/seed";
        stdout = "out/result"; stderr = "second-errors"};
     ]}
  in
  let backend : Rule.t = {schemas; select; exports; forward; check; action} in
  let registry, backends = checked (Rule.register [backend]) in
  let workspace = work / "two-step-workspace" and launcher = work / "two-step-launcher" in
  let store_dir = work / "store" and scratch_dir = work / "two-step-scratch" in
  Unix.mkdir workspace 0o700;
  new_file (workspace / "build.sexp") {|(build-language 1)
(project "synthetic")
(two-step "good" #:outcome "success")
(two-step "bad" #:outcome "failure")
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
  let graph = Graph.load registry backends cfg workspace None in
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
             Plan.with_inputs registry backends cfg workspace None [label] (fun ~check tools _ _ ->
                 let node = Map.find label graph in
                 let launcher, action = Plan.prepare cfg tools Graph.hash node Map.empty in
                 let key = Action.key (Action.encode action) in
                 let result = Execution.run ~store ~scratch ~trace ~launcher ~key action in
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
    let offset = ref 0 in
    Toolchain_catalog.parse ~file:"toolchains.sexp" ~read:(fun buffer pos len ->
        let n = min len (String.length source - !offset) in
        Bytes.blit_string source !offset buffer pos n;
        offset := !offset + n;
        n)
  in
  let header = "(toolchain-catalog 1)\n" in
  let driver = {|(component shared (members (file "lib/driver")) (pins))|} in
  let tool extras = Printf.sprintf {|(toolchain rust (host "x86_64-linux") (target "example")
      (location relocatable) (launcher "launch") (uses shared) %s (pins))|} extras in
  let valid = tool {|(members (file "launch"))|} in
  let parsed = parse (header ^ valid ^ "\n" ^ driver) |> Map.find "rust" in
  assert (parsed.launcher = "launch" && parsed.location = Toolchain_catalog.Relocatable);
  assert (List.map fst (Map.bindings parsed.closure.members) = ["launch"; "lib/driver"]);
  List.iter (fun body ->
      match parse (header ^ driver ^ "\n" ^ body) with
      | exception Error ("toolchain", _) -> ()
      | _ -> failwith ("invalid catalog accepted: " ^ body))
    ["(eval (toolchain rust))"; tool ""; tool {|(member "launch")|};
     tool "(members) (members)"; tool {|(members (file "../launch"))|};
     tool {|(members (tree "lib"))|}; valid ^ "\n" ^ valid;
     {|(component bad (members) (pins (pin "arbitrary.sha256" "pin")))|}];
  report "PASS strict, data-only toolchain catalog and component resolution"

let units vectors =
  List.iter (fun (glob, p, expected) ->
      assert (Glob.glob_matches (components glob) (components p) = expected))
    ["**/a*.rs", "abc.rs", true; "**/a*.rs", "one/two/abc.rs", true;
     "a*/**/x", "aa/x", true; "a*/**/x", "b/x", false; "*.rs", "sub/file.rs", false;
     "a*a*b", "aaaaacb", true; "a*a*b", "aaaaac", false];
  let reference = cas_ref () in
  action_key vectors;
  catalog ();
  rust_artifacts reference;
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
  synthetic_plan Sys.argv.(1);
  synthetic_execution Sys.argv.(1);
  boundary Sys.argv.(1) Sys.argv.(2) Sys.argv.(3)
