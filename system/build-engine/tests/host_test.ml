(* Expectations come from docs/build-files.md and the common language reference. *)

let ( / ) = Filename.concat
let fail = failwith
let require message condition = if not condition then fail message

let equal expected actual =
  if expected <> actual then
    fail (Printf.sprintf "expected %S, got %S" expected actual)

let count = ref 0
let failures = ref 0
let check group name run =
  incr count;
  match run () with
  | () -> Printf.printf "PASS %s: %s\n%!" group name
  | exception exn ->
      incr failures;
      Printf.printf "FAIL %s: %s: %s\n%!" group name (Printexc.to_string exn)

let rec mkdir directory =
  if not (Sys.file_exists directory) then begin
    mkdir (Filename.dirname directory);
    Unix.mkdir directory 0o700
  end

let read path = In_channel.with_open_bin path In_channel.input_all
let write path text =
  mkdir (Filename.dirname path);
  Out_channel.with_open_bin path (fun output -> Out_channel.output_string output text)

let rec remove path =
  if (Unix.lstat path).st_kind = Unix.S_DIR then begin
    Sys.readdir path |> Array.iter (fun child -> remove (path / child));
    Unix.rmdir path
  end else Unix.unlink path

let with_temp run =
  let path = Filename.temp_file ~temp_dir:(Sys.getcwd ()) "host-test-" ".tmp" in
  Unix.unlink path;
  Unix.mkdir path 0o700;
  Fun.protect ~finally:(fun () -> remove path) (fun () -> run path)

let workspace group name run = check group name (fun () -> with_temp run)
let build_file root package = root / package / "build.sexp"
let language_package = "foundation/sexp-lang"

let manifest ?(requires = "") ?(attributes = "") name product =
  let head = Printf.sprintf "(ns build {:project %S :product %S%s}" name product attributes in
  if requires = "" then head ^ ")\n" else head ^ "\n  (:require " ^ requires ^ "))\n"

let project ?requires ?attributes ?(body = "") root layer name product =
  let path = root / layer / name in
  write (path / "build.sexp") (manifest ?requires ?attributes name product ^ body);
  path

let member ?requires ?attributes ?body root layer name product =
  ignore (project ?requires ?attributes ?body root layer name product)

let library ?(attributes = ":export :public") ?(requires = "") ?(body = "") directory file ns =
  let head = Printf.sprintf "(ns %s {%s}" ns attributes in
  let tail = if requires = "" then ")\n" else "\n  (:require " ^ requires ^ "))\n" in
  write (directory / "modules" / file) (head ^ tail ^ body)

let limits = { Build_index.time_ms = 10_000.; memory_bytes = 64. *. 1024. *. 1024.; max_depth = 256 }
let registry, backends =
  match Rule.register [Files_rules.backend; Rust_rules.backend; Ocaml_rules.backend; C_rules.backend] with
  | Ok registered -> registered
  | Error message -> fail message

let module_projects = [
  language_package, ["core"; "set"; "string"; "test"; "walk"];
  "system/build-engine", ["core"; "engine"; "files"];
  "system/build-rules-c", ["c"];
  "system/build-rules-ocaml", ["ocaml"];
  "system/build-rules-rust", ["rust"];
]

let engine = "system/build-engine"
let engine_prefix = engine ^ "/"
let local path = String.starts_with ~prefix:engine_prefix path
let local_path path = String.sub path (String.length engine_prefix) (String.length path - String.length engine_prefix)

(* Runtime source selection stops at the package boundary. The action reads the modules of its
   package and, under tests/repository-inputs, copies of the modules of the other projects. The
   restored executable can instead take --repository ROOT: it then reads every live original and
   checks the copies against ROOT as well, so drift in another project cannot pass that
   invocation. *)
let data, repository =
  match Array.to_list Sys.argv with
  | [_] -> Sys.getcwd (), None
  | [_; "--repository"; root] ->
      let root = Unix.realpath root in
      root / engine, Some root
  | _ -> fail "usage: host_test [--repository ROOT]"

let snapshot path = data / "tests/repository-inputs" / path
let original path =
  match repository with
  | Some root -> read (root / path)
  | None when local path -> read (data / local_path path)
  | None -> read (snapshot path)

let module_paths package names = List.map (fun name -> package / "modules" / (name ^ ".sexp")) names
let copy_modules root package names =
  List.iter (fun path -> write (root / path) (original path)) (module_paths package names)

let external_projects root =
  let external_root = root / "external" in
  List.map (fun (package, names) ->
      let name = Filename.basename package in
      let product = if package = language_package then "sexp-lang" else "build" in
      (* The invalid bodies prove that external build files are indexed but not evaluated. *)
      write (build_file external_root package) (manifest name product ^ ")\n");
      copy_modules external_root package names;
      external_root / package) module_projects
  |> function language :: vocabulary -> language, vocabulary | [] -> fail "missing language library"

let evaluate ?(budget = limits) ?(before_read = ignore) ?(before_look = ignore)
    root packages language_library namespace_projects =
  Build_host.evaluate ~before_read ~before_look registry ~limits:budget ~root ~packages
    ~language_library ~namespace_projects

let result = function
  | Ok success -> success
  | Error (diagnostic, _) -> fail ("unexpected diagnostic:\n" ^ Build_host.render diagnostic)

let failure expected = function
  | Ok _ -> fail ("unexpected declarations; expected:\n" ^ expected)
  | Error (diagnostic, provenance) ->
      equal expected (Build_host.render diagnostic);
      provenance

let where path line column = Printf.sprintf "%s:%d:%d" path line column
let evaluation path = "evaluating " ^ path
let required_by ns site = Printf.sprintf "required by %s (%s)" ns site
let call name site = Printf.sprintf "in %s (%s)" name site
let expansion name site = Printf.sprintf "expanding %s (%s)" name site
let diagnostic code message chain =
  "error " ^ code ^ " " ^ message ^ "\n"
  ^ String.concat "" (List.map (fun line -> "  " ^ line ^ "\n") chain)

let located code site message chain = diagnostic code (site ^ ": " ^ message) chain
let in_build code file line column message =
  located code (where file line column) message [evaluation file]

let require_sources expected (provenance : Build_host.provenance) =
  let show entries =
    entries |> List.map (fun (package, paths) -> package ^ ": " ^ String.concat ", " paths)
    |> String.concat "\n"
  in
  equal (show expected) (show provenance.sources)

let index_cases () =
  let start = {|a build file starts with (ns build {:project "NAME" :product "NAME"} ...)|} in
  let package = "system/check" in
  List.iter (fun (name, text, code, line, col, message) ->
      workspace "index" name (fun root ->
          let file = build_file root package in
          write file text;
          let provenance =
            evaluate root [package] language_package []
            |> failure (in_build code file line col message)
          in
          require_sources [] provenance)) [
    "no form", "; comment\n", "evaluation-invalid", 1, 1, start;
    "wrong namespace", "\n (ns check {})\n", "evaluation-invalid", 2, 2, start;
    "not a list", "\n [ns build]\n", "evaluation-invalid", 2, 2, start;
    "reader refusal of first form", "(ns build {\n", "evaluation-syntax", 1, 11,
      "unexpected end of input: unclosed { opened here";
    "invalid UTF-8 after first form", manifest "check" "check" ^ " \xff\n",
      "evaluation-syntax", 2, 2, "the source is not valid UTF-8";
    "unknown key precedes missing keys, in canonical order",
      "(ns build \"documentation\"\n  {:z 0 :aaa 0})\n",
      "evaluation-invalid", 2, 3, "unknown attribute :aaa of a build file";
    "build namespace must not export", "(ns build\n {:export :public})\n",
      "evaluation-invalid", 2, 2, "unknown attribute :export of a build file";
    "missing project with no map", " (ns build \"documentation\")\n",
      "evaluation-invalid", 1, 2, "missing attribute :project";
    "missing project before invalid product", "(ns build {:product 0})\n",
      "evaluation-invalid", 1, 11, "missing attribute :project";
    "invalid project before missing product", "(ns build {:project \"Invalid\"})\n",
      "evaluation-invalid", 1, 11, "attribute :project must be a name";
    "project value is not evaluated", "(ns build {:project (str \"check\")})\n",
      "evaluation-invalid", 1, 11, "attribute :project must be a name";
    "missing product", "(ns build {:project \"check\"})\n",
      "evaluation-invalid", 1, 11, "missing attribute :product";
    "invalid product", "(ns build {:project \"check\" :product false})\n",
      "evaluation-invalid", 1, 11, "attribute :product must be a name";
  ];
  workspace "index" "workspace first forms in path order, before graph checks" (fun root ->
      let first = "system/a" and last = "system/z" in
      write (build_file root first) (manifest "misplaced" "p");
      write (build_file root last) "   ]\n";
      let expected = in_build "evaluation-syntax" (build_file root last) 1 4 "unexpected ]" in
      evaluate root [last; first] language_package [] |> failure expected |> ignore);
  workspace "index" "external language precedes namespace projects in configuration order" (fun dir ->
      let root = dir / "work" in
      mkdir root;
      let lang = dir / language_package in
      let z = dir / "system/z" and a = dir / "system/a" in
      write (lang / "build.sexp") "]\n";
      write (z / "build.sexp") ")\n";
      write (a / "build.sexp") "}\n";
      evaluate root [] lang [z; a]
      |> failure (in_build "evaluation-syntax" (lang / "build.sexp") 1 1 "unexpected ]")
      |> ignore;
      write (lang / "build.sexp") (manifest "sexp-lang" "sexp-lang");
      evaluate root [] lang [z; a]
      |> failure (in_build "evaluation-syntax" (z / "build.sexp") 1 1 "unexpected )") |> ignore);
  let graph name setup =
    workspace "index" name (fun dir ->
        let root = dir / "work" in
        mkdir root;
        let packages, lang, external_paths, message = setup dir root in
        evaluate root packages lang external_paths
        |> failure (diagnostic "graph" message []) |> ignore)
  in
  graph "layout beats duplicate, layer and language-library checks" (fun dir root ->
      member root "system" "p" "kit";
      member root "foundation" "q" "kit";
      write (build_file root "system/z") (manifest "p" "kit");
      let ext = project dir "infrastructure" "p" "kit" in
      ["system/z"; "system/p"; "foundation/q"], language_package, [ext],
      "system/z/build.sexp: project p must be at <layer>/p");
  graph "external layout uses the external directory" (fun dir _ ->
      let ext = dir / "system/wrong" in
      write (ext / "build.sexp") (manifest "p" "kit");
      [], language_package, [ext], ext ^ "/build.sexp: project p must be at <layer>/p");
  graph "duplicate name beats product layers, workspace before external" (fun dir root ->
      member root "system" "p" "kit";
      member root "foundation" "q" "kit";
      let ext = project dir "infrastructure" "p" "kit" in
      ["system/p"; "foundation/q"], language_package, [ext],
      "duplicate project p at system/p and " ^ ext);
  graph "product spans layers, first project and first different layer" (fun _ root ->
      member root "system" "s" "kit";
      member root "foundation" "b" "kit";
      member root "foundation" "a" "kit";
      ["system/s"; "foundation/b"; "foundation/a"], language_package, [],
      "product kit spans layers: foundation/a and system/s");
  graph "relative language library must be a workspace package" (fun _ root ->
      member root "foundation" "sexp-lang" "sexp-lang";
      [], language_package, [], "language-library foundation/sexp-lang: not a project of the workspace");
  graph "language library product before missing core" (fun _ root ->
      member root "foundation" "sexp-lang" "other";
      [language_package], language_package, [],
      "language-library foundation/sexp-lang: project sexp-lang is of product other, not sexp-lang");
  graph "language library needs a regular core file" (fun _ root ->
      member root "foundation" "sexp-lang" "sexp-lang";
      mkdir (root / language_package / "modules/core.sexp");
      [language_package], language_package, [],
      "language-library foundation/sexp-lang: no regular file modules/core.sexp");
  graph "external build file must be regular" (fun dir _ ->
      let ext = dir / "system/external" in
      mkdir (ext / "build.sexp");
      [], language_package, [ext], ext ^ "/build.sexp: build file is not a regular file");
  graph "external build file cannot be read" (fun dir _ ->
      let ext = project dir "system" "external" "kit" in
      Unix.chmod (ext / "build.sexp") 0;
      [], language_package, [ext], ext ^ "/build.sexp: " ^ Unix.error_message Unix.EACCES);
  workspace "index" "relative language library and workspace project are both evaluated" (fun root ->
      let package = "system/check" in
      member root "foundation" "sexp-lang" "sexp-lang";
      copy_modules root language_package ["core"];
      member root "system" "check" "check";
      let declarations, provenance =
        evaluate root [package; language_package] language_package [] |> result
      in
      require "expected the workspace packages in path order"
        (List.map fst declarations = [language_package; package]);
      let core = root / language_package / "modules/core.sexp" in
      require_sources [language_package, [build_file root language_package; core];
                       package, [build_file root package; core]] provenance);
  workspace "index" "absolute library and namespace projects provide only modules" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:"[sexp-lang.string :as strings] [build.files :as files]"
        root "system" "check" "check";
      let declarations, _ = evaluate root [package] lang vocabulary |> result in
      require "external projects entered the declarations" (List.map fst declarations = [package]));
  workspace "index" "a graph label cannot name an external project" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let external_project = List.hd vocabulary in
      write (external_project / "build.sexp")
        (manifest ~requires:"[build.core :refer [deftarget]] [build.files :refer [files]]"
           "build-engine" "build" ^ {|(deftarget ^{:export :public} header
  (files {:kind :c-header :role "header" :srcs ["header.h"]}))
|});
      member ~requires:"[build.core :refer [deftarget]] [build.c :refer [c-test]]"
        ~body:{|(deftarget check
  (c-test {:srcs ["check.c"] :flags [] :links ["build-engine:header"] :c-link-flags []}))
|} root "system" "check" "check";
      write (root / package / "check.c") "";
      let declarations, _ = evaluate root [package] lang vocabulary |> result in
      let tree = Discovery.scan ~discover_manifests:true root in
      match Graph.resolve backends root tree declarations with
      | _ -> fail "an external project resolved as an artifact dependency"
      | exception Common.Error (code, _) -> equal "graph" code)

let resolver_cases () =
  let not_found name ns setup reason =
    workspace "resolver" name (fun dir ->
        let lang, vocabulary = external_projects dir in
        let root = dir / "work" and package = "system/check" in
        member ~requires:("[" ^ ns ^ "]") root "system" "check" "check";
        let packages = setup root in
        let expected = in_build "evaluation-load" (build_file root package) 2 13
            ("namespace " ^ ns ^ " cannot be found: " ^ reason root) in
        evaluate root (package :: packages) lang vocabulary |> failure expected |> ignore)
  in
  let no_projects _ = [] and fixed message _ = message in
  let peer root name = project root "system" name "peer" in
  not_found "no dot" "peer" no_projects (fixed "a namespace is PRODUCT.NAME");
  not_found "unknown product" "absent.nested.lib" no_projects (fixed "no project of product absent");
  not_found "known product without module" "peer.nested.lib"
    (fun root ->
       ignore (peer root "peer-a");
       write (root / "system/peer-a/nested/lib.sexp") "(ns peer.nested.lib)\n";
       ["system/peer-a"])
    (fixed "no project of product peer has modules/nested/lib.sexp");
  not_found "module directory is a file, first bad project by name" "peer.nested.lib"
    (fun root ->
       let a = peer root "peer-a" and z = peer root "peer-z" in
       write (a / "modules/nested") "";
       mkdir (z / "modules/nested/lib.sexp");
       ["system/peer-z"; "system/peer-a"])
    (fun root -> root / "system/peer-a/modules/nested" ^ " is not a directory");
  not_found "module is a directory" "peer.lib"
    (fun root -> mkdir (peer root "peer-a" / "modules/lib.sexp"); ["system/peer-a"])
    (fun root -> root / "system/peer-a/modules/lib.sexp" ^ " is not a regular file");
  not_found "symbolic link to a directory" "peer.lib"
    (fun root ->
       let p = peer root "peer-a" in
       write (p / "elsewhere/lib.sexp") "(ns peer.lib)\n";
       Unix.symlink "elsewhere" (p / "modules");
       ["system/peer-a"])
    (fun root -> root / "system/peer-a/modules" ^ " is not a directory");
  not_found "symbolic link to a file" "peer.lib"
    (fun root ->
       let p = peer root "peer-a" in
       write (p / "elsewhere.sexp") "(ns peer.lib)\n";
       mkdir (p / "modules");
       Unix.symlink "../elsewhere.sexp" (p / "modules/lib.sexp");
       ["system/peer-a"])
    (fun root -> root / "system/peer-a/modules/lib.sexp" ^ " is not a regular file");
  not_found "ambiguous module uses first two names, not package input order" "peer.nested.lib"
    (fun root ->
       List.iter (fun name -> library (peer root name) "nested/lib.sexp" "peer.nested.lib")
         ["peer-z"; "peer-b"; "peer-a"];
       ["system/peer-z"; "system/peer-b"; "system/peer-a"])
    (fixed "modules/nested/lib.sexp is in projects peer-a and peer-b of product peer");
  not_found "invalid candidate beats ambiguity" "peer.lib"
    (fun root ->
       List.iter (fun name -> library (peer root name) "lib.sexp" "peer.lib") ["peer-a"; "peer-b"];
       mkdir (peer root "peer-z" / "modules/lib.sexp");
       ["system/peer-a"; "system/peer-b"; "system/peer-z"])
    (fun root -> root / "system/peer-z/modules/lib.sexp" ^ " is not a regular file");
  not_found "existing file cannot be read" "peer.lib"
    (fun root ->
       let p = peer root "peer-a" in
       library p "lib.sexp" "peer.lib";
       Unix.chmod (p / "modules/lib.sexp") 0;
       ["system/peer-a"])
    (fun root -> root / "system/peer-a/modules/lib.sexp" ^ ": " ^ Unix.error_message Unix.EACCES);
  let long_component = String.make 256 'x' in
  not_found "cannot look at a component, rather than a missing file"
    ("peer." ^ long_component ^ ".lib")
    (fun root ->
       mkdir (peer root "peer-a" / "modules");
       ["system/peer-a"])
    (fun root ->
       root / "system/peer-a/modules" / long_component ^ ": " ^ Unix.error_message Unix.ENAMETOOLONG);
  workspace "resolver" "exactly one provider, remembering every candidate" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:"[peer.nested.lib :refer [answer]]" ~body:"(if (= answer 42) nil (throw nil))\n"
        root "system" "check" "check";
      let a = peer root "peer-a" and z = peer root "peer-z" in
      library z "nested/lib.sexp" "peer.nested.lib" ~body:"(def answer 42)\n";
      let _, provenance = evaluate root ["system/peer-z"; package; "system/peer-a"] lang vocabulary |> result in
      let candidates =
        provenance.candidates
        |> List.filter (fun (item : Build_resolver.candidate) -> item.namespace = "peer.nested.lib")
        |> List.map (fun (item : Build_resolver.candidate) -> item.project.name, item.directories, item.file)
      in
      let candidate name dir = name, [dir / "modules"; dir / "modules/nested"], dir / "modules/nested/lib.sexp" in
      require "expected both candidates, with directories, in project-name order"
        (candidates = [candidate "peer-a" a; candidate "peer-z" z]));
  workspace "resolver" "native namespace wins without reading a source" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:"[build.native :as n]" root "system" "check" "check";
      write (List.hd vocabulary / "modules/native.sexp") ")\n";
      let _, provenance = evaluate root [package] lang vocabulary |> result in
      require_sources [package, [build_file root package; lang / "modules/core.sexp"]] provenance;
      require "native namespace was looked up as a module"
        (not (List.exists (fun (item : Build_resolver.candidate) ->
             item.namespace = "build.native") provenance.candidates)));
  workspace "resolver" "source must declare the requested namespace" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:"[peer.lib]" root "system" "check" "check";
      library (peer root "peer-a") "lib.sexp" "peer.other";
      evaluate root [package; "system/peer-a"] lang vocabulary
      |> failure (in_build "evaluation-load" (build_file root package) 2 13
                    "the source resolved for peer.lib declares namespace peer.other") |> ignore)

let visibility_cases () =
  let refused name layer product attributes reason =
    workspace "visibility" name (fun dir ->
        let lang, vocabulary = external_projects dir in
        let root = dir / "work" and package = "system/check" in
        member ~requires:"[peer.lib]" root "system" "check" "own";
        library ~attributes (project root layer "peer" product) "lib.sexp" "peer.lib";
        evaluate root [package; layer / "peer"] lang vocabulary
        |> failure (in_build "evaluation-load" (build_file root package) 2 13
                      ("namespace peer.lib cannot be required from build: " ^ reason))
        |> ignore)
  in
  refused "invalid export before the layer check" "infrastructure" "peer" ":export :hidden"
    "peer.lib states an :export that is neither :product nor :public";
  refused "higher layer before a private namespace check" "infrastructure" "peer" ""
    "peer.lib is in layer infrastructure, above what project check in system may require";
  refused "higher layer before product visibility" "infrastructure" "peer" ":export :product"
    "peer.lib is in layer infrastructure, above what project check in system may require";
  refused "system cannot require a public infrastructure namespace" "infrastructure" "peer" ":export :public"
    "peer.lib is in layer infrastructure, above what project check in system may require";
  refused "hidden namespace in another project" "system" "peer" ""
    "peer.lib is private to project peer";
  refused "product visibility excludes another product" "system" "peer" ":export :product"
    "peer.lib has product visibility (peer, not own)";
  List.iter (fun (name, requires, body, line, col, spelling) ->
      workspace "visibility" name (fun dir ->
          let lang, vocabulary = external_projects dir in
          let root = dir / "work" and package = "system/check" in
          member ~requires ~body root "system" "check" "check";
          library ~body:"(def ^:private hidden 1)\n" (project root "system" "peer" "peer")
            "lib.sexp" "peer.lib";
          evaluate root [package; "system/peer"] lang vocabulary
          |> failure (in_build "evaluation-analysis" (build_file root package) line col
                        (spelling ^ " is private to peer.lib")) |> ignore)) [
    "private name cannot be referred", "[peer.lib :refer [hidden]]", "", 2, 31, "hidden";
    "private name cannot be used", "[peer.lib :as p]", "p/hidden\n", 3, 1, "hidden";
  ];
  workspace "visibility" "foundation can require the real system build.rust" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "foundation/check" in
      member ~requires:"[build.rust :refer [rust-library]] [build.core :refer [deftarget]]"
        ~body:{|(deftarget artifact
  (rust-library {:edition "2024" :optimize "0" :crate "x" :flags [] :features [] :cfgs []
                 :root "lib.rs" :srcs ["lib.rs"] :links []}))
|} root "foundation" "check" "check";
      let declarations, _ = evaluate root [package] lang vocabulary |> result in
      let project = List.assoc package declarations in
      require "expected target from the real build.rust vocabulary"
        (List.map Declaration.rule project.targets = ["rust-library"]));
  workspace "visibility" "same project may require private module, same product may require product module" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let own = project ~requires:"[kit.own] [kit.shared]" root "system" "check" "kit" in
      library ~attributes:"" own "own.sexp" "kit.own";
      library ~attributes:":export :product" (project root "system" "peer" "kit") "shared.sexp" "kit.shared";
      evaluate root [package; "system/peer"] lang vocabulary |> result |> ignore);
  workspace "visibility" "layer is checked at each require, between its own projects" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "infrastructure/check" in
      member ~requires:"[bridge.policy]" root "infrastructure" "check" "check";
      library ~requires:"[peer.lib]" (project root "system" "bridge" "bridge") "policy.sexp" "bridge.policy";
      library (project root "infrastructure" "peer" "peer") "lib.sexp" "peer.lib";
      let file = build_file root package in
      let site = where (root / "system/bridge/modules/policy.sexp") 2 13 in
      let message = "namespace peer.lib cannot be required from bridge.policy: "
        ^ "peer.lib is in layer infrastructure, above what project bridge in system may require" in
      evaluate root [package; "system/bridge"; "infrastructure/peer"] lang vocabulary
      |> failure (located "evaluation-load" site message
                    [required_by "build" (where file 2 13); evaluation file]) |> ignore)

let build_namespace_cases () =
  let direct name required message =
    workspace "build namespace" name (fun dir ->
        let lang, vocabulary = external_projects dir in
        let root = dir / "work" and package = "system/check" in
        member ~requires:("[" ^ required ^ "]") root "system" "check" "check";
        evaluate root [package] lang vocabulary
        |> failure (in_build "evaluation-load" (build_file root package) 2 13 message) |> ignore)
  in
  direct "direct require of build" "build" "cyclic require: build -> build";
  direct "host root namespace" "hlab-build" "hlab-build is the root namespace";
  List.iter (fun (name, last, cycle) ->
      workspace "build namespace" name (fun dir ->
          let lang, vocabulary = external_projects dir in
          let root = dir / "work" and package = "system/check" in
          let p = project ~requires:"[check.a]" root "system" "check" "check" in
          library ~requires:"[check.b]" p "a.sexp" "check.a";
          library ~requires:("[" ^ last ^ "]") p "b.sexp" "check.b";
          let file = build_file root package in
          let site = where (p / "modules/b.sexp") 2 13 in
          evaluate root [package] lang vocabulary
          |> failure (located "evaluation-load" site ("cyclic require: " ^ cycle)
                        [required_by "check.a" (where (p / "modules/a.sexp") 2 13);
                         required_by "build" (where file 2 13); evaluation file]) |> ignore)) [
    "library cannot require build", "build", "build -> check.a -> check.b -> build";
    "import-only cycle", "check.a", "check.a -> check.b -> check.a";
  ];
  workspace "build namespace" "artifact-only cycle reaches the graph checker" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:"[build.rust :refer [rust-library]] [build.core :refer [deftarget]]"
        ~body:{|(defn archive [links]
  (rust-library {:edition "2024" :optimize "0" :crate "x" :flags [] :features [] :cfgs []
                 :root "lib.rs" :srcs ["lib.rs"] :links links}))
(deftarget a (archive ["check:b"]))
(deftarget b (archive ["check:a"]))
|} root "system" "check" "check";
      write (root / package / "lib.rs") "";
      let declarations, _ = evaluate root [package] lang vocabulary |> result in
      let tree = Discovery.scan ~discover_manifests:true root in
      let graph = Graph.resolve backends root tree declarations in
      match Graph.order graph with
      | _ -> fail "expected an artifact cycle"
      | exception Common.Error (code, message) ->
          equal "graph" code;
          equal "cycle in target graph" message)

let target_requires = "[build.core :refer [deftarget]] [build.native :as n]"
let library_value links =
  {| (n/ocaml-library {:archive "x" :srcs [] :c-stubs [] :c-flags [] :flags []
                    :stdlib-libraries [] :links |} ^ links ^ "})\n"

let collection_cases () =
  let refused name body line message =
    workspace "collection" name (fun dir ->
        let lang, vocabulary = external_projects dir in
        let root = dir / "work" and package = "system/check" in
        member ~requires:target_requires ~body root "system" "check" "check";
        evaluate root [package] lang vocabulary
        |> failure (in_build "evaluation-invalid" (build_file root package) line 3 message)
        |> ignore)
  in
  let not_named name = name ^ " is marked as a target but its value is not a target value named " ^ name in
  let missing_binding name other =
    name ^ " references the target value " ^ other ^ ", which no deftarget of this build file binds"
  in
  refused "mark other than true wins over value and visibility"
    "(def ^{:build/target false :export :hidden}\n  item 1)\n" 4 "item: :build/target must be true";
  refused "marked declaration has no value" "(def ^:build/target\n  item)\n" 4 (not_named "item");
  refused "marked value is not a target, before invalid export"
    "(def ^{:build/target true :export :hidden}\n  item 1)\n" 4 (not_named "item");
  refused "marked target value is unnamed"
    ("(def ^:build/target\n  item" ^ library_value "[]" ^ ")\n") 4 (not_named "item");
  refused "marked target value named otherwise"
    ("(def ^:build/target\n  item (n/target \"other\"" ^ library_value "[]" ^ "))\n") 4
    (not_named "item");
  refused "deftarget has invalid evaluated visibility"
    ("(deftarget ^{:export (if true :hidden :public)}\n  item" ^ library_value "[]" ^ ")\n") 4
    "item: :export must be :product or :public";
  refused "definition order before fault kind or target name"
    ("(deftarget ^{:export :hidden}\n  zulu" ^ library_value "[]" ^ ")\n"
     ^ "(def ^{:build/target false}\n  alpha nil)\n") 4 "zulu: :export must be :product or :public";
  let ghost =
    "(def ghost (n/target \"ghost\"" ^ library_value "[]" ^ "))\n"
    ^ "(deftarget\n  zulu" ^ library_value "[ghost]" ^ ")\n"
  in
  refused "named value has no marked binding" ghost 7 (missing_binding "zulu" "ghost");
  refused "all definition checks precede reference checks"
    (ghost ^ "(def ^{:build/target false}\n  later nil)\n") 11 "later: :build/target must be true";
  refused "references checked in definition order"
    (ghost ^ "(deftarget\n  alpha" ^ library_value "[ghost]" ^ ")\n") 7 (missing_binding "zulu" "ghost");
  refused "references in one field checked in written order"
    ("(def alpha (n/target \"alpha\"" ^ library_value "[]" ^ "))\n"
     ^ "(def zulu (n/target \"zulu\"" ^ library_value "[]" ^ "))\n"
     ^ "(deftarget\n  item" ^ library_value "[zulu alpha]" ^ ")\n")
    10 (missing_binding "item" "zulu");
  refused "same name does not authorize a different value"
    ("(deftarget actual" ^ library_value "[]" ^ ")\n"
     ^ "(def impostor (n/target \"actual\"" ^ library_value "[\"elsewhere:lib\"]" ^ "))\n"
     ^ "(deftarget\n  item" ^ library_value "[impostor]" ^ ")\n")
    10 (missing_binding "item" "actual");
  workspace "collection" "an unnamed target value cannot be referenced" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:target_requires ~body:{|(def unnamed
  (n/ocaml-library {:archive "x" :srcs [] :c-stubs [] :c-flags [] :flags [] :stdlib-libraries [] :links []}))
(deftarget item
  (n/ocaml-library {:archive "x" :srcs [] :c-stubs [] :c-flags [] :flags [] :stdlib-libraries [] :links [unnamed]}))
|} root "system" "check" "check";
      let file = build_file root package in
      let site = where file 6 3 in
      let message = "ocaml-library: field :links: a target value that deftarget has not named cannot be referenced" in
      evaluate root [package] lang vocabulary
      |> failure (located "evaluation-invalid" site message
                    [call "ocaml-library" site; expansion "deftarget" (where file 5 1); evaluation file])
      |> ignore);
  workspace "collection" "equal fields keep distinct labels; aliases and libraries declare nothing" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let p = project ~requires:(target_requires ^ " [check.lib]") root "system" "check" "check"
          ~body:("(deftarget ^{:export :public :build/target false} zulu" ^ library_value "[]" ^ ")\n"
                 ^ "(deftarget ^{:export :product} alpha" ^ library_value "[]" ^ ")\n"
                 ^ "(def alias-zulu zulu)\n"
                 ^ "(def unnamed" ^ library_value "[]" ^ ")\n"
                 ^ "(def nontarget (n/target \"nontarget\" unnamed))\n"
                 ^ "(deftarget item" ^ library_value "[alias-zulu alpha]" ^ ")\n") in
      library ~requires:target_requires
        ~body:("(deftarget library-only" ^ library_value "[]" ^ ")\n")
        p "lib.sexp" "check.lib";
      let declarations, _ = evaluate root [package] lang vocabulary |> result in
      let project = List.assoc package declarations in
      require "expected only three marked definitions, sorted by name"
        (List.map Declaration.name project.targets = ["alpha"; "item"; "zulu"]);
      require "wrong export order or visibility"
        (project.exports = ["alpha", Declaration.Product; "zulu", Declaration.Public]);
      match project.targets with
      | [alpha; item; zulu] ->
          require "the two source targets must have equal fields"
            (Declaration.declared_fields alpha = Declaration.declared_fields zulu);
          require "references must keep the original two names and sequence order"
            (List.assoc "links" (Declaration.declared_fields item) =
             Declaration.Items [Declaration.Str ":zulu"; Declaration.Str ":alpha"])
      | _ -> fail "expected alpha, item and zulu")

let diagnostics_cases () =
  let simple name requires body line col code message =
    workspace "diagnostics" name (fun dir ->
        let lang, vocabulary = external_projects dir in
        let root = dir / "work" and package = "system/check" in
        member ~requires ~body root "system" "check" "check";
        evaluate root [package] lang vocabulary
        |> failure (in_build code (build_file root package) line col message) |> ignore)
  in
  simple "reader refusal after a valid first form" "" "\n  )\n" 3 3 "evaluation-syntax" "unexpected )";
  simple "name outside the language" "" " (slurp \"never-read\")\n" 2 3 "evaluation-analysis"
    "slurp is not supported: evaluation has no input or output";
  simple "unregistered rule" "[build.native :as n]" "(n/missing-rule {})\n" 3 2 "evaluation-analysis"
    "unresolved symbol: n/missing-rule";
  simple "unregistered native namespace" "[build.unregistered]" "" 2 13 "evaluation-load"
    "namespace build.unregistered cannot be found: no project of product build has modules/unregistered.sexp";
  simple "same target name cannot be defined again" target_requires
    ("(deftarget item" ^ library_value "[]" ^ ")\n(def item nil)\n") 6 6 "evaluation-analysis"
    "item is already defined in this namespace";
  workspace "diagnostics" "analysis refusal through a macro expansion" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~body:"(def ^:macro broken (fn* broken [] '(missing)))\n  (broken)\n"
        root "system" "check" "check";
      let file = build_file root package in
      evaluate root [package] lang vocabulary
      |> failure (located "evaluation-analysis" (where file 2 38) "unresolved symbol: missing"
                    [expansion "broken" (where file 3 3); evaluation file]) |> ignore);
  workspace "diagnostics" "a double require preserves calls, expansions, and the first path" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let p = project ~requires:"[check.bridge] [check.broken]" root "system" "check" "check" in
      library ~requires:"[check.broken]" p "bridge.sexp" "check.bridge";
      library p "broken.sexp" "check.broken"
        ~body:{|(def ^:macro broken (fn* broken []
  '(first "not a sequence")))
(def helper
  (fn* helper []
    (broken)))
(def outer
  (fn* outer []
    (identity (helper))))
(outer)
|};
      let file = build_file root package and broken = p / "modules/broken.sexp" in
      let at = where broken in
      let site = at 3 4 in
      let expected = located "evaluation-runtime" site "first: argument 1: expected a sequence, got string"
          [call "first" site; expansion "broken" (at 6 5); call "helper" (at 9 15);
           call "outer" (at 10 1); required_by "check.bridge" (where (p / "modules/bridge.sexp") 2 13);
           required_by "build" (where file 2 13); evaluation file] in
      evaluate root [package] lang vocabulary |> failure expected |> ignore);
  workspace "diagnostics" "causes are outermost first and messages escape line feeds" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~body:{|(def saved
  (try (throw (ex-info "located\ncause" nil))
       (catch :user err err)))
(throw (ex-info "outer\nline" nil (ex-info "middle\nline" nil saved)))
|} root "system" "check" "check";
      let file = build_file root package in
      evaluate root [package] lang vocabulary
      |> failure (located "evaluation-runtime" (where file 5 1) "outer\\nline"
                    ["caused by middle\\nline"; "caused by " ^ where file 3 8 ^ ": located\\ncause";
                     evaluation file]) |> ignore);
  workspace "diagnostics" "failure in one build file returns no declarations for the workspace" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" in
      let declared = "(deftarget item" ^ library_value "[]" ^ ")\n" in
      member ~requires:target_requires ~body:declared root "system" "a" "a";
      member ~requires:target_requires ~body:(declared ^ "(throw (ex-info \"failed after a target\" nil))\n")
        root "system" "m" "m";
      member ~body:"(throw (ex-info \"evaluated after a failure\" nil))\n" root "system" "z" "z";
      let expected = in_build "evaluation-runtime" (build_file root "system/m") 6 1 "failed after a target" in
      let provenance =
        evaluate root ["system/z"; "system/m"; "system/a"] lang vocabulary |> failure expected
      in
      require "evaluation should stop at the failing package"
        (List.map fst provenance.sources = ["system/a"; "system/m"]));
  check "diagnostics" "configuration missing a limit" (fun () ->
      equal "error evaluation-limit-missing configuration requires every evaluation limit\n"
        (Build_host.render Build_host.limit_missing))

let limit_cases () =
  let integration name kind budget body =
    workspace "limits" name (fun dir ->
        let lang, vocabulary = external_projects dir in
        let root = dir / "work" and package = "system/check" in
        member ~attributes:" :sexp-lang/core false" ~body root "system" "check" "check";
        let message = build_file root package ^ ": evaluation exceeded its " ^ kind ^ " limit" in
        evaluate ~budget root [package] lang vocabulary
        |> failure (diagnostic ("evaluation-" ^ kind ^ "-limit") message []) |> ignore)
  in
  integration "unbounded tail recursion hits time" "time" {limits with time_ms = 25.}
    "(loop* [] (recur))\n";
  integration "retained vector hits evaluation memory" "memory" {limits with memory_bytes = 512. *. 1024.}
    "(loop* [xs []] (recur (conj xs 0)))\n";
  integration "non-tail recursion hits depth" "depth" {limits with max_depth = 24}
    "(def run (fn* run [] (+ 1 (run))))\n(run)\n";
  integration "reading the file is bounded even when its first form is small" "memory"
    {limits with memory_bytes = 64. *. 1024.} (";" ^ String.make (64 * 1024) 'x' ^ "\n");
  workspace "limits" "a module one byte longer than the memory limit" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let p = project ~attributes:" :sexp-lang/core false" ~requires:"[check.large]"
          root "system" "check" "check" in
      let header = "(ns check.large {:sexp-lang/core false})\n;" in
      let size = 1024 * 1024 in
      write (p / "modules/large.sexp") (header ^ String.make (size + 1 - String.length header) 'x');
      let message = build_file root package ^ ": evaluation exceeded its memory limit" in
      evaluate ~budget:{limits with memory_bytes = float_of_int size} root [package] lang vocabulary
      |> failure (diagnostic "evaluation-memory-limit" message []) |> ignore);
  workspace "limits" "target name is charged before its catchable validation" (fun dir ->
      let lang, _ = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let budget = {limits with memory_bytes = 2. *. 1024. *. 1024.} in
      (* The name itself fits, but target must ask for 40 times 128 KiB, or 5 MiB. *)
      let body = Printf.sprintf {|(def huge-name "%s")
(def value (n/files {:kind :c-header :role "header" :srcs ["ok.h"]}))
(def ^{:build/target true} good (n/target "good" value))
|} (String.make (128 * 1024) 'a') in
      let run budget tail =
        member ~attributes:" :sexp-lang/core false" ~requires:"[build.native :as n]"
          ~body:(body ^ tail) root "system" "check" "check";
        evaluate ~budget root [package] lang []
      in
      let require_good (declarations, _) =
        let project : Declaration.project = List.assoc package declarations in
        let targets = List.map Declaration.name project.targets in
        require "only the small target name should declare" (targets = ["good"])
      in
      run budget "huge-name\n" |> result |> require_good;
      let caught = {|(if (= :caught (try (n/target huge-name value) (catch :build/invalid e :caught)))
  nil
  (throw (ex-info "expected the invalid name to be caught" nil)))
|} in
      run limits caught |> result |> require_good;
      let message = build_file root package ^ ": evaluation exceeded its memory limit" in
      run budget caught |> failure (diagnostic "evaluation-memory-limit" message []) |> ignore)

let conversion_cases () =
  (* Expected values come from version 3 semantics as described in the conversion notes:
     let initializers see the outer bindings, and pair? and null? are total boolean predicates. *)
  let expect name body =
    workspace "conversion" name (fun dir ->
        let lang, _ = external_projects dir in
        let root = dir / "work" in
        member ~body root "system" "check" "check";
        evaluate root ["system/check"] lang [] |> result |> ignore)
  in
  let assert_value expression expected =
    Printf.sprintf "(if (= %s %s) nil (throw (ex-info %S nil)))\n"
      expression expected ("unexpected value of " ^ expression)
  in
  List.iter (fun (name, expression, expected) ->
      expect name ("(def a \"outer-a\")\n(def b \"outer-b\")\n" ^ assert_value expression expected)) [
    "parallel let: reorder a shadowing binding", {|(let [b a a "inner"] b)|}, {|"outer-a"|};
    "parallel let: rename a shadowing binding", {|(let [a2 "inner" b a] [a2 b])|},
      {|["inner" "outer-a"]|};
    "parallel let: bind both initializers before shadowing", "(let [a2 b b2 a a a2 b b2] [a b])",
      {|["outer-b" "outer-a"]|};
  ];
  List.iter (fun (kind, expression, pair, null) ->
      expect ("pair? and null?: " ^ kind)
        ("(def x " ^ expression ^ ")\n"
         ^ assert_value "(and (sequential? x) (not (empty? x)))" pair
         ^ assert_value "(and (sequential? x) (empty? x))" null)) [
    "nonempty list", "'(1)", "true", "false";
    "empty list", "'()", "false", "true";
    "string", {|"abc"|}, "false", "false";
    "integer", "42", "false", "false";
    "keyword", ":tag", "false", "false";
  ];
  List.iter (fun (kind, expression) ->
      let message = Printf.sprintf "%S" ("seq: argument 1: expected a sequence, got " ^ kind) in
      let raises name = assert_value
          ("(try (" ^ name ^ " " ^ expression ^ ") (catch :type e (ex-message e)))") message in
      expect ("unguarded seq and empty? refuse " ^ kind ^ " input") (raises "seq" ^ raises "empty?")) [
    "string", {|"abc"|}; "integer", "42"; "keyword", ":tag";
  ]

let provenance_cases () =
  workspace "provenance" "only read sources, depth first, once per evaluation" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let p = project ~requires:"[check.first] [check.second]" root "system" "check" "check" in
      library ~requires:"[check.shared]" p "first.sexp" "check.first";
      library ~requires:"[check.shared]" p "second.sexp" "check.second";
      library p "shared.sexp" "check.shared";
      write (p / "modules/unread.sexp") ")\n";
      write (root / "toolchains.sexp") "]\n";
      let _, provenance = evaluate root [package] lang vocabulary |> result in
      require_sources [package, [build_file root package; lang / "modules/core.sexp"; p / "modules/first.sexp";
                                  p / "modules/shared.sexp"; p / "modules/second.sexp"]] provenance);
  workspace "provenance" "reader refusal in a required module reports the source and its chain" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let p = project ~requires:"[check.broken] [check.unread]" root "system" "check" "check" in
      let file = build_file root package and broken = p / "modules/broken.sexp" in
      write broken "\n ]\n";
      write (p / "modules/unread.sexp") ")\n";
      let expected = located "evaluation-syntax" (where broken 2 2) "unexpected ]"
          [required_by "build" (where file 2 13); evaluation file] in
      let provenance = evaluate root [package] lang vocabulary |> failure expected in
      require_sources [package, [file; lang / "modules/core.sexp"; broken]] provenance);
  workspace "provenance" "load refusal in an implicit module uses the requiring ns site" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member root "system" "check" "check";
      let core = lang / "modules/core.sexp" and file = build_file root package in
      (* A non-ns list gives the load refusal a location in the implicit module. *)
      write core " (def nope 0)\n";
      let expected = located "evaluation-load" (where core 1 2)
          "module sexp-lang.core does not start with an ns form"
          ["required implicitly by build (" ^ where file 1 1 ^ ")"; evaluation file] in
      let provenance = evaluate root [package] lang vocabulary |> failure expected in
      require_sources [package, [file; core]] provenance);
  workspace "provenance" "visibility refusal includes the module it read" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:"[peer.hidden]" root "system" "check" "check";
      let p = project root "system" "peer" "peer" in
      library ~attributes:"" p "hidden.sexp" "peer.hidden";
      let file = build_file root package in
      let expected = in_build "evaluation-load" file 2 13
          "namespace peer.hidden cannot be required from build: peer.hidden is private to project peer" in
      let provenance = evaluate root [package; "system/peer"] lang vocabulary |> failure expected in
      require_sources [package, [file; lang / "modules/core.sexp"; p / "modules/hidden.sexp"]] provenance)

let determinism_cases () =
  workspace "determinism" "unrelated files and packages leave declarations byte-identical" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let p = project ~requires:target_requires ~body:("(deftarget item" ^ library_value "[]" ^ ")\n")
          root "system" "check" "check" in
      let encode packages =
        let declarations, _ = evaluate root packages lang vocabulary |> result in
        Declaration.encode_declaration (List.assoc package declarations)
      in
      let alone = encode [package] in
      write (p / "unrelated.txt") "does not affect declarations";
      write (p / "modules/unread.sexp") ")\n";
      write (root / "random.sexp") "]\n";
      member ~requires:"[build.rust]" ~body:"(defn answer [] 42)\n" root "foundation" "first" "first";
      member ~requires:"[sexp-lang.string]" root "system" "last" "last";
      member root "system" "build-unused" "build";
      equal alone (encode ["system/last"; package; "system/build-unused"; "foundation/first"]))

let schema_cases () =
  let invalid = {|(n/files {:kind :c-header :role "bad/path" :srcs []})|} in
  let message = "files: field :role: invalid value" in
  workspace "schema" "invalid field through the build file" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:"[build.native :as n]" ~body:(invalid ^ "\n") root "system" "check" "check";
      let file = build_file root package in
      let site = where file 3 1 in
      evaluate root [package] lang vocabulary
      |> failure (located "evaluation-invalid" site message [call "files" site; evaluation file]) |> ignore);
  workspace "schema" "same invalid field through a library function" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let p = project ~requires:"[check.lib :refer [make]]" ~body:"(make)\n" root "system" "check" "check" in
      library ~requires:"[build.native :as n]" ~body:("(def make (fn* make []\n  " ^ invalid ^ "))\n")
        p "lib.sexp" "check.lib";
      let file = build_file root package and site = where (p / "modules/lib.sexp") 4 3 in
      evaluate root [package] lang vocabulary
      |> failure (located "evaluation-invalid" site message
                    [call "files" site; call "make" (where file 3 1); evaluation file]) |> ignore);
  check "schema" "same invalid field through a hand-encoded bundle" (fun () ->
      (* formats.md: v4 declaration set and v4 bundle, bypassing the declaration writer. *)
      let u32 n = String.init 4 (fun index -> Char.chr ((n lsr (8 * index)) land 255)) in
      let string s = u32 (String.length s) ^ s in
      let bundle role =
        let fields = u32 3
          ^ string "kind" ^ "\x02" ^ string "c-header"
          ^ string "role" ^ "\x01" ^ string role
          ^ string "srcs" ^ "\x04" ^ u32 0 in
        let set = "HBLD\x01\x04" ^ string "check" ^ string "check" ^ u32 1
          ^ string "files" ^ string "item" ^ fields ^ u32 0 in
        "HBLD\x02\x04" ^ u32 1 ^ string "system/check" ^ string set
      in
      (match Declaration.decode_bundle registry (bundle "valid") with
       | Ok _ -> ()
       | Error error -> fail ("the control bundle should decode: " ^ error.message));
      match Declaration.decode_bundle registry (bundle "bad/path") with
      | Error {category = Declaration.Invalid_value; field = Some "role"; _} -> ()
      | Error error -> fail ("expected an invalid value for field role: " ^ error.message)
      | Ok _ -> fail "the invalid role decoded successfully")

let compare_bytes label left right =
  if left <> right then begin
    let common = min (String.length left) (String.length right) in
    let rec mismatch i = if i = common || left.[i] <> right.[i] then i else mismatch (i + 1) in
    fail (Printf.sprintf "%s differs at byte %d (%d bytes against %d bytes)"
            label (mismatch 0) (String.length left) (String.length right))
  end

(* Regressions for the source, budget, registration and collection contracts. *)
let review_regressions () =
  let group = "regressions" in
  workspace group "source names survive relocating the workspace and external project" (fun dir ->
      let package = "foundation/check" in
      let requires = target_requires ^ " [helper.errors :as h]" in
      let run layout =
        let lang, vocabulary = external_projects layout in
        let root = layout / "work" in
        let ext = project (layout / "providers") "system" "helper" "helper" in
        library ext "errors.sexp" "helper.errors" ~body:{|(def raise-here (fn* raise-here []
  (throw (ex-info "from library" nil))))
|};
        member ~requires ~body:{|(deftarget from-build
  (n/files {:kind :c-header :role "header"
            :srcs [(try (throw (ex-info "from build" nil))
                        (catch :user e (get (ex-location e) :source)))]}))
(deftarget from-library
  (n/files {:kind :c-header :role "header"
            :srcs [(try (h/raise-here)
                        (catch :user e (get (ex-location e) :source)))]}))
|} root "foundation" "check" "check";
        let evaluate () = evaluate root [package] lang (ext :: vocabulary) in
        let declarations, _ = evaluate () |> result in
        let project = List.assoc package declarations in
        let sources = List.map (fun target ->
            Declaration.name target, List.assoc "srcs" (Declaration.declared_fields target)) project.targets in
        let source path = Declaration.Items [Declaration.Str path] in
        require "expected the specified language source names in the fields"
          (sources = ["from-build", source "foundation/check/build.sexp";
                      "from-library", source "system/helper/modules/errors.sexp"]);
        let file = build_file root package in
        write file (manifest ~requires "check" "check" ^ {|
(throw (ex-info "from build" nil (try (h/raise-here) (catch :user e e))))
|});
        let cause = where (ext / "modules/errors.sexp") 3 3 in
        evaluate () |> failure (located "evaluation-runtime" (where file 4 1) "from build"
                                   ["caused by " ^ cause ^ ": from library"; evaluation file]) |> ignore;
        match Declaration.encode_bundle declarations with
        | Ok bytes -> bytes
        | Error error -> fail error.message
      in
      let first = run (dir / "first") in
      compare_bytes "relocated bundles" first (run (dir / "second checkout")));
  workspace group "oversized separator paths and labels are uncatchable memory limits" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      (* 17 doublings give 131,072 bytes. Each native must ask for 5 MiB (40 times
         the text size), more than the entire 2 MiB limit. The earlier control uses
         the same limit and constructs the same string, but never passes it to a rule. *)
      let budget = {limits with time_ms = 2_000.; memory_bytes = 2. *. 1024. *. 1024.} in
      let body = {|(deftarget good (n/files {:kind :c-header :role "header" :srcs ["ok.h"]}))
(def separators
  (loop* [remaining 17 text "/"]
    (if (= remaining 0) text (recur (- remaining 1) (str text text)))))
|} in
      let evaluate_tail budget tail =
        member ~requires:target_requires ~body:(body ^ tail) root "system" "check" "check";
        evaluate ~budget root [package] lang vocabulary
      in
      let require_good ((declarations : Build_host.declarations), _) =
        let project = List.assoc package declarations in
        require "expected the target declared before constructing the string"
          (List.map Declaration.name project.targets = ["good"])
      in
      evaluate_tail budget "separators\n" |> result |> require_good;
      List.iter (fun expression ->
          let tail = "(if (= :caught (try " ^ expression
            ^ " (catch :build/invalid e :caught))) nil (throw (ex-info \"not caught\" nil)))\n" in
          evaluate_tail limits tail |> result |> require_good;
          let expected = diagnostic "evaluation-memory-limit"
              (build_file root package ^ ": evaluation exceeded its memory limit") [] in
          evaluate_tail budget tail |> failure expected |> ignore) [
        {|(n/files {:kind :c-header :role "header" :srcs [separators]})|};
        library_value "[separators]";
      ]);
  workspace group "resolved external project must be outside the workspace" (fun dir ->
      let root = dir / "work" in
      let hidden = project (root / ".git") "system" "q" "q" in
      let alias = dir / "outside" / "system/q" in
      mkdir (Filename.dirname alias);
      Unix.symlink hidden alias;
      let packages = Discovery.discover_paths root in
      require "discovery must ignore the external directory inside .git" (packages = []);
      List.iter (fun path ->
          evaluate root packages language_package [path]
          |> failure (diagnostic "graph" (path ^ ": external project inside the workspace") [])
          |> ignore) [hidden; alias]);
  workspace group "oversized resolver candidate paths consume the evaluation budget" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member root "system" "peer" "peer";
      (* The name is about 8 KiB. Its 4,096 cumulative paths need at least
         2 * (1 + ... + 4,096 - 1) bytes even before project prefixes. *)
      let ns = "peer" ^ String.concat "" (List.init 4_096 (fun _ -> ".a")) in
      member ~attributes:" :sexp-lang/core false" ~requires:("[" ^ ns ^ "]")
        root "system" "check" "check";
      let provenance =
        evaluate ~budget:{limits with memory_bytes = 2. *. 1024. *. 1024.}
          root [package; "system/peer"] lang vocabulary
        |> failure (diagnostic "evaluation-memory-limit"
                      (build_file root package ^ ": evaluation exceeded its memory limit") [])
      in
      require "the refused namespace's candidate paths must not be kept" (provenance.candidates = []));
  workspace group "workspace build file read once even when named by an external path" (fun root ->
      let package = "system/check" in
      let p = project root "system" "check" "check" in
      let file = p / "build.sexp" and reads = ref 0 in
      let before_read path =
        if path = file then begin
          incr reads;
          if !reads > 1 then write file "]\n"
        end
      in
      evaluate ~before_read root [package] language_package [p]
      |> failure (diagnostic "graph" ("duplicate project check at system/check and " ^ p) [])
      |> ignore;
      require "the hook must run once for the duplicated build file" (!reads = 1);
      equal (manifest "check" "check") (read file));
  workspace group "long cause chain keeps every line in order" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let shared = String.make 1_024 'x' in
      member ~body:(Printf.sprintf {|(def message "%s")
(def inner
  (loop* [remaining 512 cause (ex-info "innermost" nil)]
    (if (= remaining 0) cause (recur (- remaining 1) (ex-info message nil cause)))))
(throw (ex-info "outermost" nil (ex-info "nearest" nil inner)))
|} shared) root "system" "check" "check";
      let file = build_file root package in
      match evaluate root [package] lang vocabulary with
      | Ok _ -> fail "expected an uncaught error with 514 causes"
      | Error (d, _) ->
          let expected_causes = "nearest" :: List.init 512 (fun _ -> shared) @ ["innermost"] in
          require "wrong cause order, count, or final chain link"
            (d.chain = List.map (fun message -> Build_host.Cause (None, message)) expected_causes
                       @ [Build_host.Evaluating file]);
          let first_line = "error evaluation-runtime " ^ where file 6 1 ^ ": outermost" in
          let lines = String.split_on_char '\n' (Build_host.render d) in
          require "expected the diagnostic, 514 causes, evaluating line and final LF"
            (List.length lines = 517);
          equal first_line (List.hd lines);
          require "expected the last cause followed by the evaluating line and final LF"
            (List.filteri (fun i _ -> i >= 514) lines =
             ["  caused by innermost"; "  " ^ evaluation file; ""]));
  check group "rule registration accepts only natives that the evaluator can create" (fun () ->
      let schema name = Declaration.schema ~rule:name [] in
      let backend name = {Files_rules.backend with schemas = [schema name]} in
      let register name = Rule.register [backend name] in
      let create accepted =
        let budget = Sexp_budget.start ~now:Sys.time ~time_ms:limits.time_ms
            ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth in
        let resolver = { Sexp_eval.find = (fun _ -> Error "no source"); visible = (fun ~requirer:_ ~required:_ -> Ok ()) } in
        ignore (Sexp_eval.create budget ~namespace:"hlab-build"
                  {resolver; interfaces = [Sexp_kernel.interface; Build_native.interface accepted]})
      in
      List.iter (fun name ->
          match register name with
          | Ok (accepted, _) -> create accepted; fail ("registered a reserved name: " ^ name)
          | Error message ->
              equal ("reserved rule name " ^ name ^ ": the language accepts no native of that name") message)
        ["if"; "ns"; "def"; "nil"; "true"; "false"];
      List.iter (fun name ->
          (* These two names retain the declaration registry's existing refusal. *)
          match Declaration.registry [schema name], register name with
          | Error original, Error registered -> equal original registered
          | _ -> fail ("expected both registries to refuse " ^ name)) ["glob"; "target"];
      List.iter (fun name ->
          match register name with
          | Ok (accepted, _) -> create accepted
          | Error message -> fail message) ["files"; "if-rule"; "a-1"];
      create registry);
  workspace group "implicit core require obeys its own project's layer" (fun dir ->
      let root = dir / "work" and package = "foundation/check" in
      let lang = project (dir / "external") "infrastructure" "sexp-lang" "sexp-lang" in
      let helper = project (dir / "external") "system" "helper" "helper" in
      write (lang / "modules/core.sexp") (original (language_package / "modules/core.sexp"));
      let reason name layer = "sexp-lang.core is in layer infrastructure, above what project "
        ^ name ^ " in " ^ layer ^ " may require" in
      member root "foundation" "check" "check";
      evaluate root [package] lang [helper]
      |> failure (in_build "evaluation-load" (build_file root package) 1 1
                    ("namespace sexp-lang.core cannot be found: " ^ reason "check" "foundation"))
      |> ignore;
      (* To isolate the helper's layer check, build itself must be allowed to imply
         the core. The language refuses a no-core module requiring a core-using one. *)
      let higher = "infrastructure/higher" in
      member ~requires:"[helper.init]" root "infrastructure" "higher" "higher";
      library ~body:"(def answer 42)\n" helper "init.sexp" "helper.init";
      evaluate root [higher] lang [helper]
      |> failure (in_build "evaluation-load" (build_file root higher) 2 13
                    ("namespace helper.init cannot be required from build: " ^ reason "helper" "system"))
      |> ignore;
      member ~attributes:" :sexp-lang/core false" ~requires:"[helper.init :as h]"
        ~body:"(if (= h/answer 42) nil (throw (ex-info \"wrong module\" nil)))\n"
        root "foundation" "check" "check";
      library ~attributes:":export :public :sexp-lang/core false" ~body:"(def answer 42)\n"
        helper "init.sexp" "helper.init";
      let _, provenance = evaluate root [package] lang [helper] |> result in
      require_sources [package, [build_file root package; helper / "modules/init.sexp"]] provenance);
  workspace group "hand-written marked definitions declare and link without build.core" (fun dir ->
      let lang, _ = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let requires = "[build.native :as n] [check.lib]" in
      let body = {|(def ^{:build/target true} x
  (build.native/target "x" (n/ocaml-library {:archive "x" :srcs [] :c-stubs [] :c-flags []
                                            :flags [] :stdlib-libraries [] :links []})))
(def ^{:build/target true} y
  (build.native/target "y" (n/ocaml-library {:archive "y" :srcs [] :c-stubs [] :c-flags []
                                            :flags [] :stdlib-libraries [] :links [x]})))
|} in
      let p = project ~attributes:" :sexp-lang/core false" ~requires ~body root "system" "check" "check" in
      library ~attributes:":sexp-lang/core false" ~requires:"[build.native :as n]"
        ~body:{|(def ^{:build/target true} library-only
  (build.native/target "library-only" (n/files {:kind :c-header :role "header" :srcs []})))
|} p "lib.sexp" "check.lib";
      let declarations, provenance = evaluate root [package] lang [] |> result in
      let file = build_file root package in
      require_sources [package, [file; p / "modules/lib.sexp"]] provenance;
      let project = List.assoc package declarations in
      require "only x and y should declare" (List.map Declaration.name project.targets = ["x"; "y"]);
      require "y should refer to x by its local label"
        (List.assoc "links" (Declaration.declared_fields (List.nth project.targets 1)) =
         Declaration.Items [Declaration.Str ":x"]);
      write file (manifest ~attributes:" :sexp-lang/core false" ~requires "check" "check"
                  ^ {|(def ^{:build/target true} x
  (build.native/target "other" (n/files {:kind :c-header :role "header" :srcs []})))
|});
      evaluate root [package] lang []
      |> failure (in_build "evaluation-invalid" file 3 28
                    "x is marked as a target but its value is not a target value named x")
      |> ignore)

(* The action reads copies of the modules of the other projects: with --repository, each copy is
   compared with its original. *)
let describe_cases () =
  let module V = Sexp_value in
  let budget () =
    Sexp_budget.start ~now:Sys.time ~time_ms:limits.time_ms
      ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth
  in
  let parse budget line =
    match Sexp_reader.all budget Sexp_reader.Data ~source:"describe" line with
    | [_, (V.Map (map, _) as value)] ->
        equal line (Sexp_printer.to_string budget value);
        map
    | _ -> fail "expected exactly one canonical data map"
  in
  let lookup budget key map =
    match V.Map.find budget (V.Keyword {namespace = None; name = key}) map with
    | Some value -> value
    | None -> fail ("missing :" ^ key)
  in
  let string = function V.String value -> value | _ -> fail "expected string" in
  let vector budget = function
    | V.Vector (values, _) -> V.Vector.to_list budget values
    | _ -> fail "expected vector"
  in
  let field budget value =
    match value with V.Map (map, _) -> lookup budget "name" map |> string | _ -> fail "expected field map"
  in
  check "describe" "canonical native and rule maps carry every registered schema field" (fun () ->
      let budget = budget () in
      let lines = Build_describe.lines registry backends in
      let interface = parse budget (List.hd lines) in
      equal "build.native" (lookup budget "namespace" interface |> string);
      let expected_rules = Declaration.rules registry in
      let actual = List.map (parse budget) (List.tl lines) in
      require "unexpected order or set of registered rules"
        (List.map (fun entry -> lookup budget "rule" entry |> string) actual = expected_rules);
      let schemas = Common.Map.bindings backends |> List.concat_map (fun (_, backend) -> backend.Rule.schemas) in
      List.iter (fun entry ->
          let rule = lookup budget "rule" entry |> string in
          let schema = List.find (fun schema -> Declaration.schema_rule schema = rule) schemas in
          let actual_fields = lookup budget "fields" entry |> vector budget |> List.map (field budget) in
          require ("unexpected fields of " ^ rule) (actual_fields = Declaration.schema_fields schema))
        actual);
  workspace "describe" "the vocabulary round trips as canonical data maps" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" in
      mkdir root;
      let lines = match Build_host.vocabulary registry ~limits ~root ~packages:[]
          ~language_library:lang ~namespace_projects:vocabulary with
        | Ok lines -> lines
        | Error diagnostic -> fail (Build_host.render diagnostic)
      in
      let budget = budget () in
      let names = List.map (fun line -> parse budget line |> lookup budget "namespace" |> string) lines in
      require "unexpected vocabulary namespace order"
         (names = ["build.c"; "build.core"; "build.engine"; "build.files"; "build.ocaml"; "build.rust"]))

let vocabulary_imports () =
  let open Sexp_value in
  let read_namespace path =
    let budget = Sexp_budget.start ~now:Sys.time ~time_ms:limits.time_ms
        ~memory_bytes:limits.memory_bytes ~max_depth:limits.max_depth in
    let reader = Sexp_reader.start budget Sexp_reader.Code ~source:path (original path) in
    let required = function
      | Vector (spec, _) ->
          (match Sexp_value.Vector.to_list budget spec with
           | Symbol ({namespace = None; name}, _) :: _ -> name
           | _ -> fail (path ^ ": expected a namespace in the require spec"))
      | _ -> fail (path ^ ": expected a require vector")
    in
    match Sexp_reader.next reader with
    | Some (_, List (Symbol ({namespace = None; name = "ns"}, _)
                    :: Symbol ({namespace = None; name}, _) :: rest, _)) ->
        let rest = match rest with String _ :: rest -> rest | _ -> rest in
        let clauses = match rest with Map _ :: rest -> rest | _ -> rest in
        let imports = List.concat_map (function
            | List (Keyword {namespace = None; name = "require"} :: specs, _) ->
                List.map required specs
            | _ -> fail (path ^ ": expected a :require clause")) clauses in
        name, imports
    | _ -> fail (path ^ ": expected a leading ns form")
  in
  let modules = module_projects
    |> List.filter (fun (project, _) -> project <> language_package)
    |> List.concat_map (fun (project, names) ->
        module_paths project names |> List.map (fun path ->
            let name, imports = read_namespace path in
            project, name, imports))
  in
  let engine_names = List.filter_map (fun (project, name, _) ->
      if project = engine then Some name else None) modules in
  List.iter (fun (project, name, imports) ->
      List.iter (fun dependency ->
          require (Printf.sprintf "%s (%s) must not require %s" name project dependency)
            (dependency = "build.native" || (project <> engine && List.mem dependency engine_names)))
        imports) modules

let vocabulary_cases () =
  workspace "vocabulary" "build.engine loads without requiring other vocabulary" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:"[build.engine]" root "system" "check" "build";
      let _, provenance = evaluate root [package] lang vocabulary |> result in
      require_sources [package, [build_file root package; lang / "modules/core.sexp";
                                   dir / "external/system/build-engine/modules/engine.sexp"]] provenance);
  workspace "vocabulary" "build.engine exports the engine library link for rule backends" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      let requires = "[build.engine]" in
      let body = {|(if (= build.engine/backend-links ["build-engine:library"])
  nil
  (throw (ex-info "expected the engine library link" nil)))
|} in
      member ~requires ~body root "system" "check" "build";
      evaluate root [package] lang vocabulary |> result |> ignore);
  check "vocabulary" "namespace requires follow the engine and rule project boundaries"
    vocabulary_imports;
  workspace "vocabulary" "build.engine cannot be required outside product build" (fun dir ->
      let lang, vocabulary = external_projects dir in
      let root = dir / "work" and package = "system/check" in
      member ~requires:"[build.engine]" root "system" "check" "other";
      evaluate root [package] lang vocabulary
      |> failure (in_build "evaluation-load" (build_file root package) 2 13
          "namespace build.engine cannot be required from build: build.engine has product visibility (build, not other)")
      |> ignore)

let input_cases () =
  Option.iter (fun _ ->
      check "inputs" "external run-source snapshots match the live repository" (fun () ->
          let modules = List.concat_map (fun (package, names) -> module_paths package names) module_projects in
          List.iter (fun path ->
              if not (local path) then compare_bytes path (original path) (read (snapshot path))) modules))
    repository

let () =
  index_cases ();
  resolver_cases ();
  visibility_cases ();
  build_namespace_cases ();
  collection_cases ();
  diagnostics_cases ();
  limit_cases ();
  conversion_cases ();
  provenance_cases ();
  determinism_cases ();
  schema_cases ();
  review_regressions ();
  describe_cases ();
  vocabulary_cases ();
  input_cases ();
  Printf.printf "%d checks, %d failures\n%!" !count !failures;
  if !failures <> 0 then exit 1
