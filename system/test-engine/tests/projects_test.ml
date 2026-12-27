open Test_support
module P = Test_projects
module E = Sexp_eval
module V = Sexp_value

let limits : P.limits = {time_ms = 60_000.; memory_bytes = 128_000_000.; max_depth = 10_000}
let library = "foundation/lexicon"
let core = "(ns sexp-lang.core {:sexp-lang/core false})\n"

let rec mkdir path =
  if absent path then (mkdir (Filename.dirname path); Unix.mkdir path 0o700)

let put path bytes =
  mkdir (Filename.dirname path);
  write path bytes

let project parent layer name product =
  let directory = parent / layer / name in
  put (directory / "build.sexp")
    (Printf.sprintf "(ns build {:project %S :product %S})\n" name product);
  directory

let fixture run =
  temporary "test-projects" (fun work ->
    let root = work / "workspace" in
    let lexicon = project root "foundation" "lexicon" "sexp-lang" in
    put (lexicon / "modules/core.sexp") core;
    let kit = project root "system" "kit" "kit" in
    run work root kit)

let index ?(limits = limits) ?(language_library = library) ?(namespace_projects = []) root =
  P.create ~limits ~root ~language_library ~namespace_projects

let ok_index = function Ok idx -> idx | Error d -> failwith (P.render d)
let lookup idx name = Option.get (P.project idx name)

let code_refusal code message = function
  | Error (d : P.diagnostic) ->
    check "unlocated diagnostic" (d.location = None && d.chain = []);
    text ("error " ^ code ^ " " ^ message ^ "\n") (P.render d)
  | Ok _ -> failwith ("accepted: expected " ^ message)

let index_refusal = code_refusal "index"

let site source line column : V.location = {source; line; column}

let reader_refusal expected location = function
  | Error (d : P.diagnostic) ->
    text "index" d.code;
    text expected d.message;
    check "indexed build file" (d.file = Some location.V.source);
    check "reader location" (d.location = Some location);
    check "reader chain" (d.chain = [P.Evaluating location.source]);
    text (Printf.sprintf "error index %s:%d:%d: %s\n  evaluating %s\n"
            location.source location.line location.column expected location.source) (P.render d)
  | Ok _ -> failwith ("accepted: expected " ^ expected)

let denied probe path =
  match probe path with
  | exception Unix.Unix_error (Unix.EACCES, _, _) -> ()
  | exception failure ->
    failwith ("could not set up an inaccessible fixture at " ^ path ^ ": " ^ Printexc.to_string failure)
  | () -> failwith ("could not set up an inaccessible fixture: access succeeded for " ^ path)

let probe_directory path = Unix.close (Test_linux.open_directory path)
let probe_file path = Unix.close (Unix.openfile path [Unix.O_RDONLY; Unix.O_CLOEXEC] 0)
let probe_entry path = ignore (Unix.lstat path)

let discovery () =
  test "index exact build and test names, and only the first build form" (fun () ->
    fixture (fun _ root kit ->
      put (kit / "build.sexp") {|(ns build "index only" {:project "kit" :product "kit" :unknown 4} (:unrecognized anything))
)
|};
      put (kit / "test.sexp") "not read by the index: )";
      put (root / "system/ignored/build-other.sexp") ")";
      put (root / "system/ignored/test.sexp") ")";
      put (root / "system/bare/build-other.sexp") ")";
      put (root / ".git/foundation/ignored/build.sexp") ")";
      put (root / "system/kit/.git/build.sexp") ")";
      let linked = root / "system/linked" in
      Unix.symlink kit linked;
      let hollow = project root "applications" "hollow" "hollow" in
      put (hollow / "tests/test.sexp") ")";
      put (hollow / "test-other.sexp") ")";
      let idx = ok_index (index root) in
      let expected where name product layer directory test_file : P.project =
        {name; product; layer; kind = P.Workspace; where; directory; test_file}
      in
      let projects = [
        expected "applications/hollow" "hollow" "hollow" "applications" hollow None;
        expected library "lexicon" "sexp-lang" "foundation" (root / library) None;
        expected "system/kit" "kit" "kit" "system" kit (Some (kit / "test.sexp"));
      ] in
      check "complete index in bytewise path order" (P.projects idx = projects);
      List.iter (fun (p : P.project) -> check p.name (P.project idx p.name = Some p)) projects;
      check "a directory with a test file and no build file is held by its name"
        (match P.project idx "ignored" with Some p -> p.name = "ignored" | None -> false);
      check "another file name is no build file and no test file" (P.project idx "bare" = None);
      check "limits are retained" (P.limits idx = limits)));
  test "index leaves cross-layer product rejection to the build engine" (fun () ->
    fixture (fun _ root _ ->
      ignore (project root "foundation" "kit-base" "kit");
      let idx = ok_index (index root) in
      check "both projects indexed" ((lookup idx "kit-base").product = "kit" && (lookup idx "kit").product = "kit")));
  List.iter (fun (kind, create) ->
    test ("index refuses " ^ kind ^ " as test.sexp") (fun () ->
      fixture (fun _ root kit ->
        put (kit / "real.sexp") "(ns test)\n";
        create (kit / "test.sexp");
        index_refusal "system/kit/test.sexp: test file is not a regular file" (index root)));
    test ("index refuses " ^ kind ^ " as build.sexp") (fun () ->
      fixture (fun _ root kit ->
        put (kit / "real.sexp") "(ns build {:project \"kit\" :product \"kit\"})";
        Unix.unlink (kit / "build.sexp");
        create (kit / "build.sexp");
        index_refusal (kit / "build.sexp" ^ ": build file is not a regular file") (index root))))
    ["directory", (fun path -> Unix.mkdir path 0o700);
     "symbolic link", (Unix.symlink "real.sexp")];
  test "an inaccessible workspace directory is not absence" (fun () ->
    fixture (fun _ root _ ->
      let directory = root / "system/blocked" in
      mkdir directory;
      Unix.chmod directory 0o000;
      denied probe_directory directory;
      index_refusal (directory ^ ": Permission denied") (index root)));
  test "an inaccessible build file is not absence" (fun () ->
    fixture (fun _ root kit ->
      let file = kit / "build.sexp" in
      Unix.chmod file 0o000;
      denied probe_file file;
      index_refusal (file ^ ": Permission denied") (index root)));
  test "absent workspace root and regular file roots are refused" (fun () ->
    fixture (fun work _ kit ->
      List.iter (fun path -> index_refusal (path ^ " is not a directory") (index path))
        [work / "missing"; kit / "build.sexp"]));
  test "index requires an absolute workspace root" (fun () ->
    invalid_argument (fun () -> index "relative-workspace"));
  List.iter (fun (name, source, message) ->
    test name (fun () ->
      fixture (fun _ root kit ->
        let file = kit / "build.sexp" in
        write file source;
        index_refusal (file ^ ": " ^ message) (index root))))
    [ "empty build file", "", {|a build file starts with (ns build {:project "NAME" :product "NAME"} ...)|};
      "wrong build first form", "(ns wrong)", {|a build file starts with (ns build {:project "NAME" :product "NAME"} ...)|};
      "missing project attribute", {|(ns build {:product "kit"})|}, "attribute :project must be a name";
      "invalid project attribute", {|(ns build {:project :kit :product "kit"})|}, "attribute :project must be a name";
      "missing product attribute", {|(ns build {:project "kit"})|}, "attribute :product must be a name";
      "invalid product attribute", {|(ns build {:project "kit" :product "Kit"})|}, "attribute :product must be a name" ];
  test "bad first form and invalid UTF-8 beyond the first form" (fun () ->
    fixture (fun _ root kit ->
      let file = kit / "build.sexp" in
      write file "(";
      reader_refusal "unexpected end of input: unclosed ( opened here" (site file 1 1) (index root);
      write file "(ns build {:project \"kit\" :product \"kit\"})\n;\255";
      reader_refusal "the source is not valid UTF-8" (site file 2 2) (index root)));
  test "index budget limits reading a first form" (fun () ->
    fixture (fun _ root kit ->
      let file = kit / "build.sexp" in
      write file (String.make 30 '(');
      code_refusal "evaluation-depth-limit" (file ^ ": evaluation exceeded its depth limit")
        (index ~limits:{limits with max_depth = 20} root);
      write file (String.make 100_001 ' ');
      code_refusal "evaluation-memory-limit" (file ^ ": evaluation exceeded its memory limit")
        (index ~limits:{limits with memory_bytes = 100_000.} root)));
  test "workspace layout is two components with a known layer and matching name" (fun () ->
    fixture (fun work root kit ->
      write (kit / "build.sexp") {|(ns build {:project "different" :product "kit"})|};
      index_refusal "system/kit/build.sexp: project different must be at <layer>/different" (index root);
      Unix.rename kit (work / "saved");
      let deep = project (root / "nested") "system" "deep" "deep" in
      index_refusal "nested/system/deep/build.sexp: project deep must be at <layer>/deep" (index root);
      Unix.rename deep (work / "deep");
      ignore (project root "wrong-layer" "wrong" "wrong");
      index_refusal "wrong-layer/wrong/build.sexp: project wrong must be at <layer>/wrong" (index root)));
  test "duplicate project precedes language-library checks" (fun () ->
    fixture (fun _ root _ ->
      ignore (project root "foundation" "kit" "different");
      index_refusal "duplicate project kit at foundation/kit and system/kit"
        (index ~language_library:"foundation/missing" root)));
  test "first-form refusal precedes post-discovery layout and library checks" (fun () ->
    fixture (fun _ root kit ->
      ignore (project root "application" "wrong" "wrong");
      let file = kit / "build.sexp" in
      write file "(ns build {:project \"kit\"})";
      index_refusal (file ^ ": attribute :product must be a name")
        (index ~language_library:"missing" root)));
  test "a project first form is checked before its test entry" (fun () ->
    fixture (fun _ root kit ->
      let file = kit / "build.sexp" in
      write file "(ns build {:project \"kit\"})";
      mkdir (kit / "test.sexp");
      index_refusal (file ^ ": attribute :product must be a name") (index root)));
  test "language library is an indexed project of sexp-lang with a regular core file" (fun () ->
    fixture (fun _ root _ ->
      index_refusal "language-library foundation/missing: not a project of the workspace"
        (index ~language_library:"foundation/missing" root);
      index_refusal "language-library system/kit: project kit is of product kit, not sexp-lang"
        (index ~language_library:"system/kit" root);
      let path = root / library / "modules/core.sexp" in
      Unix.rename path (root / library / "modules/real.sexp");
      index_refusal "language-library foundation/lexicon: no regular file modules/core.sexp" (index root);
      Unix.symlink "real.sexp" path;
      index_refusal "language-library foundation/lexicon: no regular file modules/core.sexp" (index root)))

let external_projects () =
  test "inaccessible external language core names the library directory as written" (fun () ->
    fixture (fun work root _ ->
      let actual = project (work / "actual") "foundation" "alternate" "sexp-lang" in
      let alias = work / "foundation/alternate" in
      mkdir (Filename.dirname alias);
      Unix.symlink actual alias;
      let modules = actual / "modules" in
      let file = modules / "core.sexp" in
      put file core;
      ignore (ok_index (index ~language_library:alias root));
      (* The directory entry itself remains visible, but looking up core.sexp fails. *)
      Unix.chmod modules 0o600;
      probe_entry modules;
      denied probe_entry file;
      index_refusal (alias / "modules/core.sexp" ^ ": Permission denied")
        (index ~language_library:alias root)));
  test "external library and namespace projects follow workspace projects in configured order" (fun () ->
    fixture (fun work root _ ->
      let external_core = project work "foundation" "alternate" "sexp-lang" in
      put (external_core / "modules/core.sexp") core;
      mkdir (external_core / "test.sexp");
      let zebra = project work "system" "zebra" "zebra" in
      let alpha = project work "system" "alpha" "alpha" in
      Unix.symlink "no-such-file" (zebra / "test.sexp");
      put (alpha / "test.sexp") ")";
      let idx = ok_index (index ~language_library:external_core ~namespace_projects:[zebra; alpha] root) in
      let actual = List.map (fun (p : P.project) -> p.name, p.kind, p.where, p.directory, p.test_file) (P.projects idx) in
      check "index entries" (actual = [
        "lexicon", P.Workspace, library, root / library, None;
        "kit", P.Workspace, "system/kit", root / "system/kit", None;
        "alternate", P.External, external_core, external_core, None;
        "zebra", P.External, zebra, zebra, None;
        "alpha", P.External, alpha, alpha, None;
      ])));
  test "external project identity uses resolved paths, layout uses written paths" (fun () ->
    fixture (fun work root kit ->
      let path = work / "system/helper" in
      mkdir (Filename.dirname path);
      Unix.symlink kit path;
      index_refusal ("duplicate project kit at system/kit and " ^ path)
        (index ~namespace_projects:[path] root);
      Unix.unlink path;
      let nested = kit / "nested" in
      mkdir nested;
      Unix.symlink nested path;
      index_refusal (path ^ ": external project inside the workspace")
        (index ~namespace_projects:[path] root);
      Unix.unlink path;
      let provider = project (work / "actual") "foundation" "helper" "helper" in
      Unix.symlink provider path;
      let idx = ok_index (index ~namespace_projects:[path] root) in
      let expected : P.project =
        {name = "helper"; product = "helper"; layer = "system"; kind = P.External; where = path;
         directory = provider; test_file = None} in
      check "written layer and resolved directory" (lookup idx "helper" = expected);
      index_refusal ("duplicate project helper at " ^ path ^ " and " ^ provider)
        (index ~namespace_projects:[path; provider] root);
      let wrong = work / "system/different" in
      Unix.symlink provider wrong;
      index_refusal (wrong / "build.sexp" ^ ": project helper must be at <layer>/helper")
        (index ~namespace_projects:[wrong] root)));
  test "distinct workspace and external projects cannot share a project name" (fun () ->
    fixture (fun work root _ ->
      let external_kit = project work "system" "kit" "other" in
      index_refusal ("duplicate project kit at system/kit and " ^ external_kit)
        (index ~namespace_projects:[external_kit] root)));
  test "a repeated external directory is refused before checking the second path's layout" (fun () ->
    fixture (fun work root _ ->
      let first = project (work / "actual") "system" "helper" "helper" in
      let second = work / "system/wrong-name" in
      mkdir (Filename.dirname second);
      Unix.symlink first second;
      index_refusal ("duplicate project helper at " ^ first ^ " and " ^ second)
        (index ~namespace_projects:[first; second] root)));
  test "external build file cannot be a directory or link" (fun () ->
    fixture (fun work root _ ->
      let helper = project work "system" "helper" "helper" in
      let path = helper / "build.sexp" in
      Unix.rename path (helper / "actual.sexp");
      List.iter (fun (create, remove) ->
        create path;
        index_refusal (path ^ ": build file is not a regular file") (index ~namespace_projects:[helper] root);
        remove path)
        [(fun p -> Unix.mkdir p 0o700), Unix.rmdir; Unix.symlink "actual.sexp", Unix.unlink]));
  test "an external build directory is refused as non-regular before reading" (fun () ->
    fixture (fun work root _ ->
      let external_dir = project work "system" "external" "external" in
      let file = external_dir / "build.sexp" in
      Unix.unlink file;
      Unix.mkdir file 0o000;
      check "fixture entry is a directory" ((Unix.lstat file).st_kind = Unix.S_DIR);
      denied probe_file file;
      index_refusal (file ^ ": build file is not a regular file")
        (index ~namespace_projects:[external_dir] root)));
  test "missing external directory and inaccessible external build file" (fun () ->
    fixture (fun work root _ ->
      let missing = work / "system/missing" in
      index_refusal (missing ^ ": No such file or directory") (index ~namespace_projects:[missing] root);
      let helper = project work "system" "helper" "helper" in
      let path = helper / "build.sexp" in
      Unix.chmod path 0o000;
      denied probe_file path;
      index_refusal (path ^ ": Permission denied") (index ~namespace_projects:[helper] root)));
  test "an external path to a regular file is not a directory" (fun () ->
    fixture (fun work root _ ->
      let path = work / "system/helper" in
      put path "";
      index_refusal (path ^ ": Not a directory") (index ~namespace_projects:[path] root)));
  test "external reader locations refer to the resolved build file" (fun () ->
    fixture (fun work root _ ->
      let provider = project (work / "actual") "system" "provider" "provider" in
      let path = work / "system/provider" in
      mkdir (Filename.dirname path);
      Unix.symlink provider path;
      let file = provider / "build.sexp" in
      write file "(";
      reader_refusal "unexpected end of input: unclosed ( opened here" (site file 1 1)
        (index ~namespace_projects:[path] root)))

let module_file project path = put (project / "modules" / path)
let local_file project path = put (project / "tests/modules" / path)
let test_file kit = kit / "test.sexp"
let requires name = "(ns test (:require [" ^ name ^ "]))\n"
let module_requires name required = "(ns " ^ name ^ "\n  (:require [" ^ required ^ "]))\n"

let budget ?(memory = limits.memory_bytes) () =
  Sexp_budget.start ~now:Test_linux.monotonic_time ~time_ms:limits.time_ms
    ~memory_bytes:memory ~max_depth:limits.max_depth

let start b evaluation interfaces =
  let host = {E.resolver = P.resolver evaluation; interfaces = Sexp_kernel.interface :: interfaces} in
  E.create b ~namespace:"test-command" host

let load b evaluation name = E.load (start b evaluation []) name

let as_test idx kit bytes =
  let b = budget () in
  load b (P.of_test_file (P.modules idx) b (lookup idx kit) bytes) "test"

let as_scenario idx kit name =
  let b = budget () in
  load b (P.of_scenario (P.modules idx) b (lookup idx kit)) name

let loaded = function
  | E.Value V.Nil -> ()
  | E.Load_refusal refusal -> failwith refusal.message
  | _ -> failwith "expected a successful module load"

let refusal message location = function
  | E.Load_refusal refusal ->
    text message refusal.message;
    check "load refusal location" (refusal.location = Some location)
  | _ -> failwith ("expected a load refusal: " ^ message)

let from_test result namespace reason =
  refusal ("namespace " ^ namespace ^ " cannot be found: " ^ reason)
    (site "system/kit/test.sexp" 1 20) result

let test_require root kit namespace =
  put (test_file kit) "(ns test)\n";
  as_test (ok_index (index root)) "kit" (requires namespace)

let finding () =
  List.iter (fun (name, namespace, reason) ->
    test name (fun () ->
      fixture (fun _ root kit ->
        put (kit / "toolchains.sexp") "(ns kit.toolchains)\n";
        let result = test_require root kit namespace in
        from_test result namespace reason)))
    ["module needs a product prefix", "bare", "a namespace is PRODUCT.NAME";
     "unknown namespace product", "absent.tool", "no project of product absent";
     "build file is not a module", "kit.build", "no project of product kit has modules/build.sexp";
     "test file is not a module", "kit.test", "no project of product kit has modules/test.sexp";
     "toolchain catalog is not a module", "kit.toolchains", "no project of product kit has modules/toolchains.sexp"];
  test "namespace path is relative to the project modules directory" (fun () ->
    fixture (fun _ root kit ->
      let path = "kit.ops.deep.tool" in
      module_file kit "ops/deep/tool.sexp" "(ns kit.ops.deep.tool {:odd true})\n";
      loaded (test_require root kit path);
      module_file kit "ops/deep/tool.sexp" "(ns kit.other)\n";
      refusal "the source resolved for kit.ops.deep.tool declares namespace kit.other"
        (site "system/kit/test.sexp" 1 20) (test_require root kit path)));
  List.iter (fun (name, path, create, reason) ->
    test name (fun () ->
      fixture (fun _ root kit ->
        module_file kit "other/tool.sexp" "(ns kit.ops.tool)\n";
        let path = kit / "modules" / path in
        mkdir (Filename.dirname path);
        create path;
        let result = test_require root kit "kit.ops.tool" in
        from_test result "kit.ops.tool" (path ^ reason))))
    ["module file is a directory", "ops/tool.sexp", mkdir, " is not a regular file";
     "module file is a symbolic link", "ops/tool.sexp", Unix.symlink "../other/tool.sexp", " is not a regular file";
     "module directory is a regular file", "ops", (fun path -> write path ""), " is not a directory";
     "module directory is a symbolic link", "ops", Unix.symlink "other", " is not a directory"];
  test "bad candidate precedes a regular file in another provider" (fun () ->
    fixture (fun _ root kit ->
      let alpha = project root "system" "alpha" "kit" in
      let zebra = project root "system" "zebra" "kit" in
      mkdir (zebra / "modules/probe.sexp");
      mkdir (alpha / "modules/probe.sexp");
      module_file kit "probe.sexp" "(ns kit.probe)\n";
      let result = test_require root kit "kit.probe" in
      from_test result "kit.probe" (alpha / "modules/probe.sexp" ^ " is not a regular file")));
  test "read error through an inaccessible module directory is not absence" (fun () ->
    fixture (fun _ root kit ->
      module_file kit "ops/tool.sexp" "(ns kit.ops.tool)\n";
      put (test_file kit) "(ns test)\n";
      let idx = ok_index (index root) in
      let path = kit / "modules/ops/tool.sexp" in
      Unix.chmod (Filename.dirname path) 0o000;
      denied probe_entry path;
      let result = as_test idx "kit" (requires "kit.ops.tool") in
      from_test result "kit.ops.tool" (path ^ ": Permission denied")));
  test "resolver case 4 precedes case 5 even when case 5's candidate comes first" (fun () ->
    fixture (fun _ root kit ->
      let alpha = project root "system" "alpha" "kit" in
      module_file alpha "ops/tool.sexp" "(ns kit.ops.tool)\n";
      let bad = kit / "modules/ops" in
      put bad "";
      put (test_file kit) "(ns test)\n";
      let idx = ok_index (index root) in
      Unix.chmod (alpha / "modules/ops") 0o000;
      denied probe_entry (alpha / "modules/ops/tool.sexp");
      from_test (as_test idx "kit" (requires "kit.ops.tool")) "kit.ops.tool"
        (bad ^ " is not a directory")));
  test "unreadable module file is not absence" (fun () ->
    fixture (fun _ root kit ->
      module_file kit "probe.sexp" "(ns kit.probe)\n";
      let path = kit / "modules/probe.sexp" in
      Unix.chmod path 0o000;
      denied probe_file path;
      from_test (test_require root kit "kit.probe") "kit.probe" (path ^ ": Permission denied")));
  test "first two providers are reported in bytewise project order" (fun () ->
    fixture (fun _ root kit ->
      let zebra = project root "system" "zebra" "kit" in
      let alpha = project root "system" "alpha" "kit" in
      List.iter (fun p -> module_file p "ops/tool.sexp" "(ns kit.ops.tool)\n") [zebra; kit; alpha];
      let result = test_require root kit "kit.ops.tool" in
      from_test result "kit.ops.tool" "modules/ops/tool.sexp is in projects alpha and kit of product kit"));
  test "external resolution follows the original directory after retargeting its link" (fun () ->
    fixture (fun work root kit ->
      let first = project (work / "first") "system" "provider" "provider" in
      let second = project (work / "second") "system" "provider" "provider" in
      let path = work / "system/provider" in
      mkdir (Filename.dirname path);
      Unix.symlink first path;
      let original = "(ns provider.probe {:export :public})\n" in
      module_file first "probe.sexp" original;
      module_file second "probe.sexp" "(ns provider.wrong)\n";
      put (test_file kit) "(ns test)\n";
      let idx = ok_index (index ~namespace_projects:[path] root) in
      Unix.unlink path;
      Unix.symlink second path;
      let b = budget () in
      let context = P.of_test_file (P.modules idx) b (lookup idx "kit") (requires "provider.probe") in
      loaded (load b context "test");
      let found = List.assoc "provider.probe" (P.found context) in
      text "system/provider/modules/probe.sexp" found.source;
      text original found.bytes))

let scenarios () =
  test "a foundation scenario may load foundation and system namespaces" (fun () ->
    fixture (fun _ root kit ->
      let leaf = project root "foundation" "leaf" "leaf" in
      module_file leaf "plain.sexp" "(ns leaf.plain {:export :public})\n";
      module_file kit "plain.sexp" "(ns kit.plain {:export :public})\n";
      local_file leaf "probe.sexp" "(ns leaf.probe (:require [leaf.plain] [kit.plain]))\n";
      loaded (as_scenario (ok_index (index root)) "leaf" "leaf.probe")));
  List.iter (fun (name, layer, export, reason) ->
    test name (fun () ->
      fixture (fun _ root kit ->
        let leaf = project root "foundation" "leaf" "leaf" in
        let other = project root layer "other" "other" in
        let file = kit / "modules/bridge.sexp" in
        put file ("(ns kit.bridge {:export :public}\n  (:require [other.probe]))\n");
        module_file other "probe.sexp" ("(ns other.probe " ^ export ^ ")\n");
        local_file leaf "probe.sexp" (module_requires "leaf.probe" "kit.bridge");
        let result = as_scenario (ok_index (index root)) "leaf" "leaf.probe" in
        refusal ("namespace other.probe cannot be required from kit.bridge: " ^ reason)
          (site "system/kit/modules/bridge.sexp" 2 13) result)))
    [ "invalid export is refused before layers", "infrastructure", "{:export :unknown}",
      "other.probe states an :export that is neither :product nor :public";
      "higher layer in a scenario closure precedes visibility", "infrastructure", "",
      "other.probe is in layer infrastructure, above what project kit in system may require";
      "hidden namespace in a scenario closure", "foundation", "",
      "other.probe is private to project other";
      "product export cannot serve a different product", "system", "{:export :product}",
      "other.probe has product visibility (other, not kit)" ];
  test "the layer of the requiring module controls a require in a higher scenario" (fun () ->
    fixture (fun _ root kit ->
      let app = project root "infrastructure" "service" "service" in
      module_file app "api.sexp" "(ns service.api {:export :public})\n";
      module_file kit "bridge.sexp" "(ns kit.bridge {:export :public}\n  (:require [service.api]))\n";
      local_file app "probe.sexp" (module_requires "service.probe" "kit.bridge");
      refusal "namespace service.api cannot be required from kit.bridge: service.api is in layer infrastructure, above what project kit in system may require"
        (site "system/kit/modules/bridge.sexp" 2 13)
        (as_scenario (ok_index (index root)) "service" "service.probe")));
  test "product export is visible to sibling projects" (fun () ->
    fixture (fun _ root kit ->
      let peer = project root "system" "peer" "kit" in
      module_file peer "api.sexp" "(ns kit.api {:export :product})\n";
      local_file kit "probe.sexp" (module_requires "kit.probe" "kit.api");
      loaded (as_scenario (ok_index (index root)) "kit" "kit.probe")));
  test "scenario may require its own layer and lower layers outside foundation and system" (fun () ->
    fixture (fun _ root _ ->
      let app = project root "applications" "client" "client" in
      let peer = project root "applications" "peer" "peer" in
      let service = project root "infrastructure" "service" "service" in
      List.iter (fun (p, name) ->
        module_file p "api.sexp" ("(ns " ^ name ^ " {:export :public})\n"))
        [peer, "peer.api"; service, "service.api"];
      local_file app "probe.sexp" "(ns client.probe (:require [peer.api] [service.api]))\n";
      loaded (as_scenario (ok_index (index root)) "client" "client.probe")));
  test "local namespace belongs to its scenario project alone" (fun () ->
    fixture (fun _ root kit ->
      let peer = project root "system" "peer" "kit" in
      local_file kit "local/tool.sexp" "(ns kit.local.tool)\n";
      local_file kit "probe.sexp" (module_requires "kit.probe" "kit.local.tool");
      local_file peer "probe.sexp" (module_requires "kit.probe" "kit.local.tool");
      put (test_file kit) "(ns test)\n";
      let idx = ok_index (index root) in
      loaded (as_scenario idx "kit" "kit.probe");
      refusal "namespace kit.local.tool cannot be found: no project of product kit has modules/local/tool.sexp"
        (site "system/peer/tests/modules/probe.sexp" 2 13) (as_scenario idx "peer" "kit.probe");
      from_test (as_test idx "kit" (requires "kit.local.tool")) "kit.local.tool"
        "no project of product kit has modules/local/tool.sexp";
      module_file peer "api.sexp" "(ns kit.api {:export :product}\n  (:require [kit.local.tool]))\n";
      local_file kit "probe.sexp" (module_requires "kit.probe" "kit.api");
      refusal "namespace kit.local.tool cannot be required from kit.api: kit.local.tool is private to project kit"
        (site "system/peer/modules/api.sexp" 2 13) (as_scenario (ok_index (index root)) "kit" "kit.probe")));
  test "local namespace cannot state any export" (fun () ->
    fixture (fun _ root kit ->
      local_file kit "probe.sexp" (module_requires "kit.probe" "kit.local");
      List.iter (fun export ->
        local_file kit "local.sexp" ("(ns kit.local {:export " ^ export ^ "})\n");
        refusal "namespace kit.local cannot be required from kit.probe: kit.local is under tests/modules and states an :export"
          (site "system/kit/tests/modules/probe.sexp" 2 13)
          (as_scenario (ok_index (index root)) "kit" "kit.probe"))
        [":public"; ":product"; ":wrong"]));
  List.iter (fun (case, provider, expected) ->
    test case (fun () ->
      fixture (fun _ root kit ->
        let regular = if provider = "kit" then kit else project root "system" provider "kit" in
        local_file kit "probe.sexp" (module_requires "kit.probe" "kit.local.tool");
        local_file kit "local/tool.sexp" "(ns kit.local.tool)\n";
        module_file regular "local/tool.sexp" "(ns kit.local.tool {:export :product})\n";
        refusal expected (site "system/kit/tests/modules/probe.sexp" 2 13)
          (as_scenario (ok_index (index root)) "kit" "kit.probe"))))
    ["local and regular namespace in two projects", "alpha",
     "namespace kit.local.tool cannot be found: kit.local.tool is both modules/local/tool.sexp of project alpha and tests/modules/local/tool.sexp of project kit";
     "local and regular namespace in one project", "kit",
     "namespace kit.local.tool cannot be found: kit.local.tool is both modules/local/tool.sexp of project kit and tests/modules/local/tool.sexp of project kit"];
  List.iter (fun (case, providers, expected) ->
    test case (fun () ->
      fixture (fun _ root kit ->
        local_file kit "probe.sexp" (module_requires "kit.probe" "kit.local.tool");
        local_file kit "local/tool.sexp" "(ns kit.local.tool)\n";
        List.iter (fun name ->
          let provider = project root "system" name "kit" in
          module_file provider "local/tool.sexp" "(ns kit.local.tool {:export :product})\n") providers;
        refusal expected (site "system/kit/tests/modules/probe.sexp" 2 13)
          (as_scenario (ok_index (index root)) "kit" "kit.probe"))))
    ["case 7 uses the first two regular candidates despite a later local one", ["beta"; "alpha"],
     "namespace kit.local.tool cannot be found: modules/local/tool.sexp is in projects alpha and beta of product kit";
     "case 8 names the regular provider first even when the local candidate comes first", ["zebra"; "peer"],
     "namespace kit.local.tool cannot be found: kit.local.tool is both modules/local/tool.sexp of project peer and tests/modules/local/tool.sexp of project kit"];
  test "a scenario has no test namespace" (fun () ->
    fixture (fun _ root kit ->
      put (test_file kit) "(ns test)\n";
      local_file kit "probe.sexp" (module_requires "kit.probe" "test");
      let idx = ok_index (index root) in
      refusal "namespace test cannot be found: a namespace is PRODUCT.NAME"
        (site "system/kit/tests/modules/probe.sexp" 2 13) (as_scenario idx "kit" "kit.probe")));
  test "a scenario namespace cannot change product by its path" (fun () ->
    fixture (fun _ root kit ->
      let peer = project root "system" "peer" "peer" in
      module_file peer "api.sexp" "(ns peer.api {:export :public})\n";
      local_file kit "api.sexp" "(ns peer.api {:export :public})\n";
      local_file kit "probe.sexp" (module_requires "kit.probe" "peer.api");
      let idx = ok_index (index root) in
      let b = budget () in
      let context = P.of_scenario (P.modules idx) b (lookup idx "kit") in
      loaded (load b context "kit.probe");
      text "system/peer/modules/api.sexp" (List.assoc "peer.api" (P.found context)).source))

let implicit_core () =
  test "implicit core layer is checked for a test file and for each module" (fun () ->
    fixture (fun work root kit ->
      Unix.unlink (root / library / "build.sexp");
      let lexicon = project work "infrastructure" "lexicon" "sexp-lang" in
      module_file lexicon "core.sexp" core;
      put (test_file kit) "(ns test)\n";
      module_file kit "leaf.sexp" "(ns kit.leaf)\n";
      let idx = ok_index (index ~language_library:lexicon root) in
      let reason = "sexp-lang.core is in layer infrastructure, above what project kit in system may require" in
      refusal ("namespace sexp-lang.core cannot be found: " ^ reason)
        (site "system/kit/test.sexp" 1 1) (as_test idx "kit" "(ns test)\n");
      (* A high-layer namespace may load; the low-layer namespace it explicitly requires
         cannot use that same core, even though its requiring namespace already loaded it. *)
      let app = project root "infrastructure" "app" "app" in
      local_file app "probe.sexp" (module_requires "app.probe" "kit.leaf");
      module_file kit "leaf.sexp" "(ns kit.leaf {:export :public})\n";
      let idx = ok_index (index ~language_library:lexicon root) in
      refusal ("namespace kit.leaf cannot be required from app.probe: " ^ reason)
        (site "infrastructure/app/tests/modules/probe.sexp" 2 13) (as_scenario idx "app" "app.probe");
      module_file kit "leaf.sexp" "(ns kit.leaf {:export :public :sexp-lang/core false})\n";
      let idx = ok_index (index ~language_library:lexicon root) in
      loaded (as_scenario idx "app" "app.probe")))

let module_cache () =
  test "test file and scenario share the first bytes and keep per-evaluation source order" (fun () ->
    fixture (fun _ root kit ->
      let probe = module_requires "kit.probe" "kit.shared" in
      let original = "(ns kit.shared)\n(def witness 1)\n" in
      local_file kit "probe.sexp" probe;
      module_file kit "shared.sexp" original;
      put (test_file kit) "(ns test)\n";
      let idx = ok_index (index root) in
      let modules = P.modules idx in
      let p = lookup idx "kit" in
      let b = budget () in
      let in_test = P.of_test_file modules b p (requires "kit.shared") in
      loaded (load b in_test "test");
      module_file kit "shared.sexp" "(ns kit.wrong)\n";
      let b = budget () in
      let in_scenario = P.of_scenario modules b p in
      loaded (load b in_scenario "kit.probe");
      let found =
        List.map (fun (name, (s : E.found)) -> name, s.source, s.bytes) (P.found in_scenario)
      in
      check "names, sources and original bytes in first request order" (found = [
        "kit.probe", "system/kit/tests/modules/probe.sexp", probe;
        "sexp-lang.core", "foundation/lexicon/modules/core.sexp", core;
        "kit.shared", "system/kit/modules/shared.sexp", original;
      ]);
      refusal "the source resolved for kit.shared declares namespace kit.wrong"
        (site "system/kit/tests/modules/probe.sexp" 2 13)
        (as_scenario (ok_index (index root)) "kit" "kit.probe")));
  test "a resolver request with too many candidate path components exhausts memory" (fun () ->
    fixture (fun _ root _ ->
      let idx = ok_index (index root) in
      let b = budget ~memory:4096. () in
      let context = P.of_scenario (P.modules idx) b (lookup idx "kit") in
      let name = "kit." ^ String.concat "." (List.init 512 (fun _ -> String.make 64 'a')) in
      match (P.resolver context).find name with
      | exception Sexp_budget.Exhausted Sexp_budget.Memory ->
        check "no module found on budget exhaustion" (P.found context = [])
      | _ -> failwith "expected candidate-path memory exhaustion"));
  test "candidate paths exhaust memory after the namespace itself fits" (fun () ->
    fixture (fun _ root _ ->
      let idx = ok_index (index root) in
      let p = lookup idx "kit" in
      let find product =
        let b = budget ~memory:24_576. () in
        let context = P.of_scenario (P.modules idx) b p in
        (P.resolver context).find (product ^ "." ^ String.concat "." (List.init 100 (fun _ -> "a")))
      in
      (* The same namespace length and depth fit when there are no candidate paths. *)
      check "the initial namespace reservation fits" (find "bad" = Error "no project of product bad");
      match find "kit" with
      | exception Sexp_budget.Exhausted Sexp_budget.Memory -> ()
      | _ -> failwith "candidate path reservation did not exhaust memory"));
  test "a module within the file size cap exceeds the remaining evaluation budget" (fun () ->
    fixture (fun _ root kit ->
      let bytes = String.make 131_072 ' ' in
      module_file kit "large.sexp" bytes;
      let memory = 262_144. in
      let idx = ok_index (index ~limits:{limits with memory_bytes = memory} root) in
      let p = lookup idx "kit" in
      let context b = P.of_scenario (P.modules idx) b p in
      let control = context (budget ~memory ()) in
      (match (P.resolver control).find "kit.large" with
       | Ok found -> text bytes found.bytes
       | Error reason -> failwith ("a fresh evaluation could not read the fixture: " ^ reason));
      let b = budget ~memory () in
      let evaluation = context b in
      let retained = Bytes.make 185_000 'x' in
      Sexp_budget.check b;
      let exhausted =
        match (P.resolver evaluation).find "kit.large" with
        | exception Sexp_budget.Exhausted Sexp_budget.Memory -> true
        | _ -> false
      in
      check "the allocation stayed live during the read" (Bytes.get (Sys.opaque_identity retained) 0 = 'x');
      check "the resolver must stop before returning bytes over the remaining memory budget" exhausted;
      check "no source was served" (P.found evaluation = [])));
  test "a source longer than the resolver's budget is refused" (fun () ->
    fixture (fun _ root kit ->
      let prefix = "(ns kit.oversize)\n;" in
      let exact = prefix ^ String.make (65_536 - String.length prefix) ' ' in
      module_file kit "oversize.sexp" (exact ^ " ");
      let idx = ok_index (index ~limits:{limits with memory_bytes = 65_536.} root) in
      (* An ample evaluation budget cannot raise the index's file-size bound. *)
      let small = P.of_scenario (P.modules idx) (budget ()) (lookup idx "kit") in
      (match (P.resolver small).find "kit.oversize" with
       | exception Sexp_budget.Exhausted Sexp_budget.Memory ->
         check "no module found on budget exhaustion" (P.found small = [])
       | _ -> failwith "expected module source memory exhaustion");
      module_file kit "oversize.sexp" exact;
      let idx = ok_index (index ~limits:{limits with memory_bytes = 65_536.} root) in
      let boundary = P.of_scenario (P.modules idx) (budget ()) (lookup idx "kit") in
      match (P.resolver boundary).find "kit.oversize" with
      | Ok found -> text exact found.bytes
      | Error reason -> failwith reason))

let reserved_native () =
  test "a scenario without the runner interface gets case 3 when there is no test product" (fun () ->
    fixture (fun _ root kit ->
      local_file kit "probe.sexp" (module_requires "kit.probe" "test.native");
      let idx = ok_index (index root) in
      check "no project of product test" (List.for_all (fun (p : P.project) -> p.product <> "test") (P.projects idx));
      refusal "namespace test.native cannot be found: no project of product test"
        (site "system/kit/tests/modules/probe.sexp" 2 13) (as_scenario idx "kit" "kit.probe")));
  test "a scenario without the runner interface gets case 6 when the test product exists" (fun () ->
    fixture (fun _ root kit ->
      ignore (project root "system" "vocabulary" "test");
      local_file kit "probe.sexp" (module_requires "kit.probe" "test.native");
      let idx = ok_index (index root) in
      refusal "namespace test.native cannot be found: no project of product test has modules/native.sexp"
        (site "system/kit/tests/modules/probe.sexp" 2 13) (as_scenario idx "kit" "kit.probe")));
  test "test.native is reserved despite a regular module candidate" (fun () ->
    fixture (fun _ root kit ->
      let vocabulary = project root "system" "vocabulary" "test" in
      module_file vocabulary "native.sexp" "(ns test.native {:export :public})\n";
      let result = test_require root kit "test.native" in
      from_test result "test.native" "test.native is native to the runner: a test file has no such namespace"));
  test "the scenario resolver itself never serves a test.native file" (fun () ->
    fixture (fun _ root _ ->
      let vocabulary = project root "system" "vocabulary" "test" in
      module_file vocabulary "native.sexp" "(ns test.native {:export :public})\n";
      let idx = ok_index (index root) in
      let context = P.of_scenario (P.modules idx) (budget ()) (lookup idx "kit") in
      (match (P.resolver context).find "test.native" with
       | Error reason -> text "no project of product test has modules/native.sexp" reason
       | Ok _ -> failwith "resolver served a source for the reserved name test.native");
      check "no source for test.native" (P.found context = [])));
  test "a scenario uses its test.native interface without reading a source" (fun () ->
    fixture (fun _ root kit ->
      let vocabulary = project root "system" "vocabulary" "test" in
      module_file vocabulary "native.sexp" ")";
      local_file kit "probe.sexp" {|(ns kit.probe (:require [test.native :as n]))
(def witness (n/probe))
|};
      let idx = ok_index (index root) in
      let b = budget () in
      let context = P.of_scenario (P.modules idx) b (lookup idx "kit") in
      let native : E.interface = {
        namespace = "test.native";
        natives = [{name = "probe"; arities = [E.Exactly 0]; call = (fun _ _ -> V.String "native")}];
      } in
      let e = start b context [native] in
      loaded (E.load e "kit.probe");
      let witness = Option.get (E.definition e ~namespace:"kit.probe" "witness") in
      check "native operation called" (witness.value = Some (V.String "native"));
      check "native namespace has no source" (not (List.mem_assoc "test.native" (P.found context)))))

let mounted_workspace root =
  test "index and resolver can read across workspace mount points" (fun () ->
    let kit = root / "system/kit" in
    let build = "(ns build {:project \"kit\" :product \"kit\"})\n" in
    let module_bytes = "(ns kit.probe)\n" in
    check "could not set up mounted build.sexp"
      (read (kit / "build.sexp") = build);
    check "could not set up mounted modules directory"
      (read (kit / "modules/probe.sexp") = module_bytes);
    let idx = ok_index (index root) in
    check "read returns the bind-mounted build file" (P.read idx (kit / "build.sexp") = Ok build);
    let b = budget () in
    let context = P.of_test_file (P.modules idx) b (lookup idx "kit") (requires "kit.probe") in
    loaded (load b context "test");
    text module_bytes (List.assoc "kit.probe" (P.found context)).bytes)

let exposed_interfaces () =
  test "read refuses non-regular and inaccessible entries and bounds bytes by the index" (fun () ->
    fixture (fun _ root kit ->
      let limit = 65_536 in
      let idx = ok_index (index ~limits:{limits with memory_bytes = float_of_int limit} root) in
      let path = kit / "data" in
      let exact = String.make (limit - 2) 'x' ^ "\000\n" in
      write path exact;
      check "file of exactly the limit" (P.read idx path = Ok exact);
      write path (exact ^ "x");
      check "one byte over the limit" (P.read idx path = Error P.Too_long);
      check "directory" (P.read idx kit = Error P.Not_regular);
      let missing = kit / "missing" in
      check "missing file" (P.read idx missing = Error (P.System "No such file or directory"));
      write path "this is a readable file";
      let link = kit / "linked" in
      Unix.symlink "data" link;
      check "a link is not a regular file" (P.read idx link = Error P.Not_regular);
      Unix.chmod path 0o000;
      denied probe_file path;
      check "unreadable file" (P.read idx path = Error (P.System "Permission denied"))));
  test "source names are stable, and absolute uses the written root and resolved external directory" (fun () ->
    fixture (fun work root kit ->
      let first = project (work / "first") "foundation" "helper" "helper" in
      let second = project (work / "second") "foundation" "helper" "helper" in
      let written = work / "system/helper" in
      mkdir (Filename.dirname written);
      Unix.symlink first written;
      put (kit / "test.sexp") "(ns test)\n";
      local_file kit "a/b.sexp" "(ns kit.a.b)\n";
      module_file first "a/b.sexp" "(ns helper.a.b)\n";
      let root_as_given = root / "." in
      let idx = ok_index (index ~namespace_projects:[written] root_as_given) in
      Unix.unlink written;
      Unix.symlink second written;
      let check_mapping project path source absolute =
        text source (P.source (lookup idx project) path);
        check "absolute path preserves coordinates" (P.absolute idx (site source 2 7) = site absolute 2 7)
      in
      check_mapping "kit" "test.sexp" "system/kit/test.sexp" (root_as_given / "system/kit/test.sexp");
      check_mapping "kit" "tests/modules/a/b.sexp" "system/kit/tests/modules/a/b.sexp"
        (root_as_given / "system/kit/tests/modules/a/b.sexp");
      check_mapping "helper" "modules/a/b.sexp" "system/helper/modules/a/b.sexp" (first / "modules/a/b.sexp");
      let unknown = site "system/unknown/modules/a/b.sexp" 3 2 in
      check "unknown source passes through" (P.absolute idx unknown = unknown)));
  test "origin and export site distinguish local, regular, unseen and test namespaces" (fun () ->
    fixture (fun _ root kit ->
      let prefix = "; first line\n  " in
      let local = prefix ^ "(ns kit.local {:export :product})\n" in
      local_file kit "local.sexp" local;
      module_file kit "plain.sexp" "(ns kit.plain)\n";
      put (test_file kit) "(ns test)\n";
      let idx = ok_index (index root) in
      let modules = P.modules idx and p = lookup idx "kit" in
      let b = budget () in
      let context = P.of_scenario modules b p in
      check "not yet found" (P.origin context "kit.plain" = None);
      check "no export site for an unseen namespace" (P.states_export context "kit.plain" = None);
      loaded (load b context "kit.local");
      let path = kit / "tests/modules/local.sexp" in
      check "local origin" (P.origin context "kit.local" = Some {P.owner = p; local = true; path});
      (* The source is re-read from the evaluation's bytes, not from disk. *)
      write path "(ns kit.local)\n";
      check "location of a stated :export is the absolute ns site"
        (P.states_export context "kit.local" = Some (site path 2 3));
      let b = budget () in
      let context = P.of_test_file modules b p (requires "kit.plain") in
      loaded (load b context "test");
      let path = kit / "modules/plain.sexp" in
      check "regular origin" (P.origin context "kit.plain" = Some {P.owner = p; local = false; path});
      check "test has no origin" (P.origin context "test" = None);
      check "no export site when :export is absent" (P.states_export context "kit.plain" = None)));
  test "states_export returns none when no ns form can be read" (fun () ->
    fixture (fun _ root kit ->
      let candidates = [
        "kit.not-ns", "not-ns.sexp", "(other kit.not-ns {:export :public})\n";
        "kit.bad-form", "bad-form.sexp", "(";
        "kit.empty", "empty.sexp", "";
      ] in
      List.iter (fun (_, path, bytes) -> module_file kit path bytes) candidates;
      let idx = ok_index (index root) in
      let context = P.of_scenario (P.modules idx) (budget ()) (lookup idx "kit") in
      List.iter (fun (name, _, bytes) ->
        (match (P.resolver context).find name with
         | Ok found -> text bytes found.bytes
         | Error reason -> failwith ("could not find fixture " ^ name ^ ": " ^ reason));
        check ("no export site for " ^ name) (P.states_export context name = None)) candidates));
  test "failure maps a load and its require chain to each workspace's absolute paths" (fun () ->
    let one () =
      fixture (fun _ root kit ->
        let bytes = requires "kit.bridge" in
        put (test_file kit) bytes;
        module_file kit "bridge.sexp" (module_requires "kit.bridge" "missing.probe");
        let idx = ok_index (index root) in
        let b = budget () in
        let context = P.of_test_file (P.modules idx) b (lookup idx "kit") bytes in
        let e = start b context [] in
        let outcome = E.load e "test" in
        let message = "namespace missing.probe cannot be found: no project of product missing" in
        refusal message (site "system/kit/modules/bridge.sexp" 2 13) outcome;
        let file = test_file kit and bridge = kit / "modules/bridge.sexp" in
        let d = P.failure idx context e ~loaded:"test" ~file ~unlocated:None ~last:(P.Evaluating file) outcome in
        check "absolute failure and chain"
          (d.location = Some (site bridge 2 13) &&
           d.chain = [P.Required_by ("test", site file 1 20); P.Evaluating file]);
        text (Printf.sprintf
                "error evaluation-load %s:2:13: %s\n  required by test (%s:1:20)\n  evaluating %s\n"
                bridge message file file) (P.render d))
    in
    one (); one ());
  test "failure uses the defscenario site for an unlocated load or limit" (fun () ->
    fixture (fun _ root kit ->
      module_file kit "large.sexp" ("(ns kit.large)\n;" ^ String.make 65_536 ' ');
      let idx = ok_index (index ~limits:{limits with memory_bytes = 65_536.} root) in
      let check_failure name code message =
        let b = budget () in
        let context = P.of_scenario (P.modules idx) b (lookup idx "kit") in
        let e = start b context [] in
        let file = test_file kit and label = "kit:demo" in
        let last = P.Loading (name, label) in
        let outcome = E.load e name in
        let make unlocated = P.failure idx context e ~loaded:name ~file ~unlocated ~last outcome in
        let d = make None in
        check "file for an unlocated diagnostic" (d.file = Some file && d.location = None && d.chain = []);
        text (Printf.sprintf "error %s %s: %s\n" code file message) (P.render d);
        let location = site file 4 14 in
        let d = make (Some location) in
        check "fallback location and chain" (d.location = Some location && d.chain = [last]);
        text (Printf.sprintf "error %s %s:4:14: %s\n  loading %s for the scenario %s\n"
                code file message name label) (P.render d)
      in
      check_failure "kit.missing" "evaluation-load"
        "namespace kit.missing cannot be found: no project of product kit has modules/missing.sexp";
      check_failure "kit.large" "evaluation-memory-limit" "evaluation exceeded its memory limit"));
  test "failure reports an implicit require chain and an absolute analysis site" (fun () ->
    fixture (fun _ root kit ->
      let core_path = root / library / "modules/core.sexp" in
      write core_path (core ^ "missing\n");
      local_file kit "probe.sexp" "(ns kit.probe)\n";
      let idx = ok_index (index root) in
      let b = budget () in
      let context = P.of_scenario (P.modules idx) b (lookup idx "kit") in
      let e = start b context [] in
      let outcome = E.load e "kit.probe" in
      let path = kit / "tests/modules/probe.sexp" in
      let last = P.Loading ("kit.probe", "kit:demo") in
      let d = P.failure idx context e ~loaded:"kit.probe" ~file:(test_file kit)
          ~unlocated:(Some (site (test_file kit) 4 14)) ~last outcome in
      check "the actual site takes precedence over the fallback" (d.location = Some (site core_path 2 1));
      check "implicit chain" (d.chain = [P.Required_implicitly_by ("kit.probe", site path 1 1); last]);
      text (Printf.sprintf
              "error evaluation-analysis %s:2:1: unresolved symbol: missing\n  required implicitly by kit.probe (%s:1:1)\n  loading kit.probe for the scenario kit:demo\n"
              core_path path) (P.render d)));
  test "failure rejects a value and a cancellation" (fun () ->
    fixture (fun _ root kit ->
      local_file kit "probe.sexp" "(ns kit.probe)\n";
      let idx = ok_index (index root) in
      let b = budget () in
      let context = P.of_scenario (P.modules idx) b (lookup idx "kit") in
      let e = start b context [] in
      let value = E.load e "kit.probe" in
      loaded value;
      let file = test_file kit in
      let failure = P.failure idx context e ~loaded:"kit.probe" ~file ~unlocated:None
          ~last:(P.Loading ("kit.probe", "kit:demo")) in
      invalid_argument (fun () -> failure value);
      invalid_argument (fun () -> failure E.Cancelled)))

(* [docs/test-files.md], "A test file needs no build file": the refusals of the index. *)
let directories_without_build_file () =
  let twice name = name ^ ": two directories with a test file have this name" in
  let declare root directory = put (root / directory / "test.sexp") "(ns test)\n" in
  List.iter (fun (case, first, second) ->
    test case (fun () ->
      fixture (fun _ root _ ->
        declare root first;
        declare root second;
        index_refusal (twice "lone") (index root))))
    ["a name twice under two layers", "system/lone", "applications/lone";
     "a name twice under a layer and at the root", "system/lone", "lone"];
  List.iter (fun (case, directory) ->
    test case (fun () ->
      fixture (fun _ root _ ->
        let twin = project root "foundation" "twin" "other" in
        put (twin / "test.sexp") "(ns test)\n";
        declare root directory;
        index_refusal (twice "twin") (index root))))
    ["a name twice for a project and a directory at the root", "twin";
     "a name twice for a project and a directory under a layer", "system/twin"];
  let product name = name ^ ": a directory with a test file and no build file has the name of a product" in
  List.iter (fun (case, directory) ->
    test case (fun () ->
      fixture (fun _ root _ ->
        ignore (project root "system" "peer" "bootstrap");
        declare root directory;
        index_refusal (product "bootstrap") (index root))))
    ["a directory at the root without a build file has the name of no product", "bootstrap";
     "a directory under a layer without a build file has the name of no product", "system/bootstrap"];
  test "a directory without a build file has not the name of an external product" (fun () ->
    fixture (fun work root _ ->
      let helper = project work "system" "helper" "bootstrap" in
      declare root "bootstrap";
      index_refusal (product "bootstrap") (index ~namespace_projects:[helper] root)));
  List.iter (fun (kind, create) ->
    List.iter (fun directory ->
      test ("index refuses " ^ kind ^ " as test.sexp of " ^ directory ^ " without a build file") (fun () ->
        fixture (fun _ root _ ->
          put (root / directory / "real.sexp") "(ns test)\n";
          create (root / directory / "test.sexp");
          index_refusal (directory ^ "/test.sexp: test file is not a regular file") (index root))))
      ["bootstrap"; "system/lone"])
    ["directory", (fun path -> Unix.mkdir path 0o700);
     "symbolic link", (Unix.symlink "real.sexp")];
  let unnamed where name = where ^ "/test.sexp: directory name " ^ name ^ " is not a name" in
  let long = String.make 65 'a' in
  List.iter (fun (case, where, name) ->
    test case (fun () ->
      fixture (fun _ root _ ->
        declare root where;
        index_refusal (unnamed where name) (index root))))
    ["a directory at the root whose name is no name", "Bad", "Bad";
     "a directory under a layer whose name is no name", "system/a_b", "a_b";
     "a directory name of 65 bytes is no name", long, long];
  test "a test.sexp that is no regular file precedes a directory name that is no name" (fun () ->
    fixture (fun _ root _ ->
      mkdir (root / "Bad/test.sexp");
      index_refusal "Bad/test.sexp: test file is not a regular file" (index root)));
  test "a directory name that is no name precedes the checks of the whole workspace" (fun () ->
    fixture (fun _ root _ ->
      ignore (project root "system" "peer" "bootstrap");
      declare root "bootstrap";
      declare root "system/Bad";
      index_refusal (unnamed "system/Bad" "Bad") (index root)));
  test "two directories of one name precede the name of a product" (fun () ->
    fixture (fun _ root _ ->
      ignore (project root "system" "peer" "bootstrap");
      declare root "bootstrap";
      declare root "system/bootstrap";
      index_refusal (twice "bootstrap") (index root)));
  let of_project name = name ^ ": a directory with a test file and no build file has the name of a project" in
  List.iter (fun (case, directory) ->
    test case (fun () ->
      fixture (fun _ root _ ->
        ignore (project root "system" "peer" "other");
        declare root directory;
        index_refusal (of_project "peer") (index root))))
    ["a directory at the root has the name of no project", "peer";
     "a directory under a layer has the name of no project", "applications/peer"];
  test "a directory has the name of no external project" (fun () ->
    fixture (fun work root _ ->
      let helper = project work "system" "helper" "other" in
      declare root "helper";
      index_refusal (of_project "helper") (index ~namespace_projects:[helper] root)));
  test "the name of a project precedes the name of a product" (fun () ->
    fixture (fun _ root _ ->
      ignore (project root "system" "bootstrap" "bootstrap");
      declare root "bootstrap";
      index_refusal (of_project "bootstrap") (index root)));
  test "two directories of one name precede the name of a project" (fun () ->
    fixture (fun _ root _ ->
      ignore (project root "foundation" "lone" "other");
      declare root "lone";
      declare root "applications/lone";
      index_refusal (twice "lone") (index root)));
  test "two directories of one name are reported before another name of a product" (fun () ->
    fixture (fun _ root _ ->
      ignore (project root "system" "peer" "alpha");
      declare root "alpha";
      declare root "zulu";
      declare root "system/zulu";
      index_refusal (twice "zulu") (index root)));
  List.iter (fun (case, directory) ->
    test case (fun () ->
      fixture (fun _ root _ ->
        let name = Filename.basename directory in
        let namespace = name ^ ".a.b" in
        declare root directory;
        put (root / directory / "tests/modules/a/b.sexp") ("(ns " ^ namespace ^ ")\n");
        let idx = ok_index (index root) in
        let p = lookup idx name in
        text "" p.product;
        text "system" p.layer;
        check "not one of the projects" (not (List.mem p (P.projects idx)));
        let b = budget () in
        let context = P.of_scenario (P.modules idx) b p in
        loaded (load b context namespace);
        List.iter (fun (path, source) ->
          text source (P.source p path);
          check ("absolute path of " ^ source)
            (P.absolute idx (site source 2 7) = site (root / source) 2 7))
          ["test.sexp", directory ^ "/test.sexp";
           "tests/modules/a/b.sexp", directory ^ "/tests/modules/a/b.sexp"];
        text (directory ^ "/tests/modules/a/b.sexp") (List.assoc namespace (P.found context)).source)))
    ["the source names of a directory at the root without a build file", "bootstrap";
     "the source names of a directory under a layer without a build file", "system/lone"];
  test "a test file is looked for in no linked or deeper directory" (fun () ->
    fixture (fun _ root _ ->
      declare root "system/lone";
      declare root "system/other/lone";
      declare root "outer/lone";
      Unix.symlink "system/lone" (root / "lone");
      mkdir (root / "applications");
      Unix.symlink "../system/lone" (root / "applications/lone");
      ignore (ok_index (index root))))

(* Run without the native suite so the syscall fixtures can trace one operation. *)
let trace_workspace root subject =
  let limits = {limits with time_ms = 500.} in
  match index ~limits root with
  | Error d -> print_string (P.render d)
  | Ok idx ->
    if subject = "index" then
      Printf.printf "index accepted: %s\n"
        (String.concat ", " (List.map (fun (p : P.project) -> p.name) (P.projects idx)))
    else match Test_file.evaluate idx (P.modules idx) (lookup idx "kit") with
      | Ok [] -> print_endline "test file accepted"
      | Ok _ -> failwith "expected an empty fixture test file"
      | Error d -> print_string (P.render d)

let () =
  (match Array.to_list Sys.argv with
   | [_] ->
     discovery (); external_projects (); finding (); scenarios (); implicit_core (); module_cache ();
     reserved_native (); exposed_interfaces ();
     directories_without_build_file ()
   | [_; "--mounted-workspace"; root] -> mounted_workspace root
   | [_; "--trace-workspace"; ("index" | "test-file" as subject); root] ->
     trace_workspace root subject;
     exit 0
   | _ -> failwith "usage: projects [--mounted-workspace ABSOLUTE_PATH | --trace-workspace index|test-file ABSOLUTE_PATH]");
  finish ()
