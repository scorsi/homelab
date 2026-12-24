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
    let first = Printf.sprintf "error index %s:%d:%d: %s"
      location.source location.line location.column expected in
    text first (List.hd (String.split_on_char '\n' (P.render d)))
  | Ok _ -> failwith ("accepted: expected " ^ expected)

let denied probe path =
  match probe path with
  | exception Unix.Unix_error (Unix.EACCES, _, _) -> ()
  | _ -> failwith ("fixture permission check did not give EACCES: " ^ path)

let discovery () =
  test "index exact build and test names, and only the first build form" (fun () ->
    fixture (fun _ root kit ->
      put (kit / "build.sexp") {|(ns build "index only" {:project "kit" :product "kit" :unknown 4} (:unrecognized anything))
)
|};
      put (kit / "test.sexp") "not read by the index: )";
      put (root / "system/ignored/build-other.sexp") ")";
      put (root / "system/ignored/test.sexp") ")";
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
      check "not indexed" (P.project idx "ignored" = None);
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
      denied Test_linux.open_directory directory;
      index_refusal (directory ^ ": Permission denied") (index root)));
  test "an inaccessible build file is not absence" (fun () ->
    fixture (fun _ root kit ->
      let file = kit / "build.sexp" in
      Unix.chmod file 0o000;
      denied open_in_bin file;
      index_refusal (file ^ ": Permission denied") (index root)));
  test "absent workspace root and regular file roots are refused" (fun () ->
    fixture (fun work _ kit ->
      List.iter (fun path -> index_refusal (path ^ " is not a directory") (index path))
        [work / "missing"; kit / "build.sexp"]));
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
  test "missing external directory and inaccessible external build file" (fun () ->
    fixture (fun work root _ ->
      let missing = work / "system/missing" in
      index_refusal (missing ^ ": No such file or directory") (index ~namespace_projects:[missing] root);
      let helper = project work "system" "helper" "helper" in
      let path = helper / "build.sexp" in
      Unix.chmod path 0o000;
      denied open_in_bin path;
      index_refusal (path ^ ": Permission denied") (index ~namespace_projects:[helper] root)));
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

let load b evaluation name =
  let host = {E.resolver = P.resolver evaluation; interfaces = [Sexp_kernel.interface]} in
  E.load (E.create b ~namespace:"resolver-test" host) name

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

let from_test result kit namespace reason =
  refusal ("namespace " ^ namespace ^ " cannot be found: " ^ reason) (site (test_file kit) 1 20) result

let test_require root kit namespace =
  put (test_file kit) "(ns test)\n";
  as_test (ok_index (index root)) "kit" (requires namespace)

let finding () =
  List.iter (fun (name, namespace, reason) ->
    test name (fun () ->
      fixture (fun _ root kit ->
        put (kit / "toolchains.sexp") "(ns kit.toolchains)\n";
        let result = test_require root kit namespace in
        from_test result kit namespace reason)))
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
        (site (test_file kit) 1 20) (test_require root kit path)));
  List.iter (fun (name, path, create, reason) ->
    test name (fun () ->
      fixture (fun _ root kit ->
        module_file kit "other/tool.sexp" "(ns kit.ops.tool)\n";
        let path = kit / "modules" / path in
        mkdir (Filename.dirname path);
        create path;
        let result = test_require root kit "kit.ops.tool" in
        from_test result kit "kit.ops.tool" (path ^ reason))))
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
      from_test result kit "kit.probe" (alpha / "modules/probe.sexp" ^ " is not a regular file")));
  test "read error through an inaccessible module directory is not absence" (fun () ->
    fixture (fun _ root kit ->
      module_file kit "ops/tool.sexp" "(ns kit.ops.tool)\n";
      put (test_file kit) "(ns test)\n";
      let idx = ok_index (index root) in
      let path = kit / "modules/ops/tool.sexp" in
      Unix.chmod (Filename.dirname path) 0o000;
      denied Unix.lstat path;
      let result = as_test idx "kit" (requires "kit.ops.tool") in
      from_test result kit "kit.ops.tool" (path ^ ": Permission denied")));
  test "unreadable module file is not absence" (fun () ->
    fixture (fun _ root kit ->
      module_file kit "probe.sexp" "(ns kit.probe)\n";
      let path = kit / "modules/probe.sexp" in
      Unix.chmod path 0o000;
      denied open_in_bin path;
      from_test (test_require root kit "kit.probe") kit "kit.probe" (path ^ ": Permission denied")));
  test "first two providers are reported in bytewise project order" (fun () ->
    fixture (fun _ root kit ->
      let zebra = project root "system" "zebra" "kit" in
      let alpha = project root "system" "alpha" "kit" in
      List.iter (fun p -> module_file p "ops/tool.sexp" "(ns kit.ops.tool)\n") [zebra; kit; alpha];
      let result = test_require root kit "kit.ops.tool" in
      from_test result kit "kit.ops.tool" "modules/ops/tool.sexp is in projects alpha and kit of product kit"));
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
      text (first / "modules/probe.sexp") found.source;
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
          (site file 2 13) result)))
    [ "invalid export is refused before layers", "infrastructure", "{:export :unknown}",
      "other.probe states an :export that is neither :product nor :public";
      "higher layer in a scenario closure precedes visibility", "infrastructure", "",
      "other.probe is in layer infrastructure, above what project kit in system may require";
      "hidden namespace in a scenario closure", "foundation", "",
      "other.probe is private to project other";
      "product export cannot serve a different product", "system", "{:export :product}",
      "other.probe has product visibility (other, not kit)" ];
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
        (site (peer / "tests/modules/probe.sexp") 2 13) (as_scenario idx "peer" "kit.probe");
      from_test (as_test idx "kit" (requires "kit.local.tool")) kit "kit.local.tool"
        "no project of product kit has modules/local/tool.sexp";
      module_file peer "api.sexp" "(ns kit.api {:export :product}\n  (:require [kit.local.tool]))\n";
      local_file kit "probe.sexp" (module_requires "kit.probe" "kit.api");
      refusal "namespace kit.local.tool cannot be required from kit.api: kit.local.tool is private to project kit"
        (site (peer / "modules/api.sexp") 2 13) (as_scenario (ok_index (index root)) "kit" "kit.probe")));
  test "local namespace cannot state any export" (fun () ->
    fixture (fun _ root kit ->
      local_file kit "probe.sexp" (module_requires "kit.probe" "kit.local");
      List.iter (fun export ->
        local_file kit "local.sexp" ("(ns kit.local {:export " ^ export ^ "})\n");
        refusal "namespace kit.local cannot be required from kit.probe: kit.local is under tests/modules and states an :export"
          (site (kit / "tests/modules/probe.sexp") 2 13)
          (as_scenario (ok_index (index root)) "kit" "kit.probe"))
        [":public"; ":product"; ":wrong"]));
  test "a namespace cannot be both scenario-local and product-wide" (fun () ->
    fixture (fun _ root kit ->
      let alpha = project root "system" "alpha" "kit" in
      local_file kit "probe.sexp" (module_requires "kit.probe" "kit.local.tool");
      local_file kit "local/tool.sexp" "(ns kit.local.tool)\n";
      module_file alpha "local/tool.sexp" "(ns kit.local.tool {:export :product})\n";
      let idx = ok_index (index root) in
      refusal "namespace kit.local.tool cannot be found: modules/local/tool.sexp is in projects alpha and kit of product kit"
        (site (kit / "tests/modules/probe.sexp") 2 13) (as_scenario idx "kit" "kit.probe");
      (* The product-wide provider may also be the project of the scenario. *)
      Unix.unlink (alpha / "modules/local/tool.sexp");
      module_file kit "local/tool.sexp" "(ns kit.local.tool)\n";
      refusal "namespace kit.local.tool cannot be found: modules/local/tool.sexp is in projects kit and kit of product kit"
        (site (kit / "tests/modules/probe.sexp") 2 13)
        (as_scenario (ok_index (index root)) "kit" "kit.probe")));
  test "a scenario has no test namespace" (fun () ->
    fixture (fun _ root kit ->
      put (test_file kit) "(ns test)\n";
      local_file kit "probe.sexp" (module_requires "kit.probe" "test");
      let idx = ok_index (index root) in
      refusal "namespace test cannot be found: a namespace is PRODUCT.NAME"
        (site (kit / "tests/modules/probe.sexp") 2 13) (as_scenario idx "kit" "kit.probe")));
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
      text (peer / "modules/api.sexp") (List.assoc "peer.api" (P.found context)).source))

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
        (site (test_file kit) 1 1) (as_test idx "kit" "(ns test)\n");
      (* A high-layer namespace may load; the low-layer namespace it explicitly requires
         cannot use that same core, even though its requiring namespace already loaded it. *)
      let app = project root "infrastructure" "app" "app" in
      local_file app "probe.sexp" (module_requires "app.probe" "kit.leaf");
      module_file kit "leaf.sexp" "(ns kit.leaf {:export :public})\n";
      let idx = ok_index (index ~language_library:lexicon root) in
      refusal ("namespace kit.leaf cannot be required from app.probe: " ^ reason)
        (site (app / "tests/modules/probe.sexp") 2 13) (as_scenario idx "app" "app.probe");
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
        "kit.probe", kit / "tests/modules/probe.sexp", probe;
        "sexp-lang.core", root / library / "modules/core.sexp", core;
        "kit.shared", kit / "modules/shared.sexp", original;
      ]);
      refusal "the source resolved for kit.shared declares namespace kit.wrong"
        (site (kit / "tests/modules/probe.sexp") 2 13)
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
  test "a source longer than the resolver's budget is refused" (fun () ->
    fixture (fun _ root kit ->
      module_file kit "oversize.sexp" ("(ns kit.oversize)\n;" ^ String.make 65_536 ' ');
      let idx = ok_index (index root) in
      let modules = P.modules idx in
      let p = lookup idx "kit" in
      let small = P.of_scenario modules (budget ~memory:16_384. ()) p in
      (match (P.resolver small).find "kit.oversize" with
       | exception Sexp_budget.Exhausted Sexp_budget.Memory ->
         check "no module found on budget exhaustion" (P.found small = [])
       | _ -> failwith "expected module source memory exhaustion");
      let large = P.of_scenario modules (budget ()) p in
      match (P.resolver large).find "kit.oversize" with
      | Ok found -> text (read (kit / "modules/oversize.sexp")) found.bytes
      | Error reason -> failwith reason))

let () =
  discovery (); external_projects (); finding (); scenarios (); implicit_core (); module_cache ();
  finish ()
