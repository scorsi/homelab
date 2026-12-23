open Test_support
module H = Package_host
module D = Package_declaration
module V = Sexp_value

let limits = {H.time_ms=60_000.; memory_bytes=1_073_741_824.; max_depth=10_000}
let library = "foundation/lexicon"
let make_directory path = if not (Sys.file_exists path) then Unix.mkdir path 0o700
let project root layer name =
  make_directory (root / layer);
  let directory = root / layer / name in
  make_directory directory;
  directory
let build directory name product =
  write (directory / "build.sexp") (Printf.sprintf "(ns build {:project %S :product %S})\n" name product)
let module_file directory name text =
  make_directory (directory / "modules");
  write (directory / "modules" / name) text
let fixture run =
  temporary "package-host" (fun work ->
    let root = work / "workspace" in
    make_directory root;
    let lexicon = project root "foundation" "lexicon" in
    build lexicon "lexicon" "sexp-lang";
    module_file lexicon "core.sexp" "(ns sexp-lang.core {:sexp-lang/core false})\n";
    let kit = project root "system" "kit" in
    build kit "kit" "kit";
    run work root kit)

let index ?(limits = limits) ?(language_library = library) ?(namespace_projects = []) root =
  H.index ~limits ~root ~language_library ~namespace_projects
let ok_host = function Ok x -> x | Error d -> failwith (H.render d)
let first_line d = List.hd (String.split_on_char '\n' (H.render d))
let refuse_line expected = function
  | Error d -> text expected (first_line d)
  | Ok _ -> failwith ("expected " ^ expected)
let evaluate ?(limits = limits) root kit contents =
  write (kit / "package.sexp") contents;
  H.evaluate (H.session (ok_host (index ~limits root))) ~project:"kit"

let with_native = "(ns package (:require [package.native :as n]))\n"
let empty_fields = "{:build [] :commands [] :requires []}"
let good_package = {|(def ^{:package/package true} app (n/package "app" {:build [] :commands [] :requires []}))
|}
let declarations () =
  test "layer rank and built command prefix are explicit" (fun () ->
    text "hlab-" D.command_prefix;
    let ranks = List.map (fun layer -> Option.get (D.layer_rank layer))
      ["foundation"; "system"; "infrastructure"; "applications"] in
    check "layers strictly increase" (List.sort_uniq Int.compare ranks = ranks);
    check "unknown layer has no rank" (D.layer_rank "other" = None));
  test "declaration check reads fields once in order" (fun () ->
    let seen = ref [] in
    let observe name value = seen := name :: !seen; value in
    let placement : D.unread_placement = {
      read_directory=(fun () -> observe "directory" ".");
      read_outputs=(fun () -> observe "outputs" None);
      read_target=(fun () -> observe "target" "app");
    } in
    let fields : D.unread = {
      placements=(fun () -> observe "placement" (Seq.Cons (placement, Seq.empty)));
      command_names=(fun () -> observe "command" (Seq.Cons ("hlab-app", Seq.empty)));
      requirements=(fun () -> observe "requirement" (Seq.Cons (("vendor:runtime",false), Seq.empty)));
    } in
    let actual = ok (D.check ~project:"kit" ~name:"app" fields) in
    let expected = ok (D.make ~project:"kit" ~name:"app"
      ~build:[{D.written_target="app"; written_outputs=None; written_directory="."}]
      ~commands:["hlab-app"] ~requires:["vendor:runtime",false]) in
    check "same declaration as make" (D.equal actual expected);
    check "read order" (List.rev !seen = ["placement"; "directory"; "outputs"; "target"; "command"; "requirement"]));
  test "declaration check stops reading after the first fault and preserves reader exceptions" (fun () ->
    let early = {D.read_directory=(fun () -> "/outside");
      read_outputs=(fun () -> failwith "outputs requested too early");
      read_target=(fun () -> failwith "target requested too early")} in
    let fields = {D.placements=List.to_seq [early];
      command_names=(fun () -> failwith "commands requested too early");
      requirements=(fun () -> failwith "requirements requested too early")} in
    refuses "app: field :build: placement 1: :directory: invalid value"
      (D.check ~project:"kit" ~name:"app" fields);
    let exception Bad_type in
    let fields = {fields with placements=List.to_seq [{early with read_directory=(fun () -> raise Bad_type)}]} in
    match D.check ~project:"kit" ~name:"app" fields with
    | exception Bad_type -> ()
    | _ -> failwith "the original reader exception did not escape");
  test "normalized declaration sorts by label, directory, outputs, commands and requires" (fun () ->
    let w ?outputs target directory =
      {D.written_target=target; written_directory=directory; written_outputs=outputs}
    in
    let value = ok (D.make ~project:"kit" ~name:"app"
      ~build:[w "vendor:x" "."; w "app" "bin"; w "app" "." ~outputs:["z"; "a"]; w "app" "."]
      ~commands:["hlab-z"; "hlab-a"] ~requires:["vendor:z",false; "kit:leaf",true; "other:a",false]) in
    let placement target directory outputs = {D.target; directory; outputs} in
    check "canonical placements"
      (value.build = [placement "kit:app" "." D.All; placement "kit:app" "." (D.Named ["a"; "z"]);
                      placement "kit:app" "bin" D.All; placement "vendor:x" "." D.All]);
    check "canonical commands and requirements"
      (value.commands = ["hlab-a"; "hlab-z"] && value.requires = ["kit:leaf"; "other:a"; "vendor:z"]);
    let same = ok (D.make ~project:"kit" ~name:"app"
      ~build:[w "app" "."; w "app" "." ~outputs:["a"; "z"]; w "app" "bin"; w "vendor:x" "."]
      ~commands:["hlab-a"; "hlab-z"] ~requires:["other:a",false; "kit:leaf",true; "vendor:z",false]) in
    check "normalized equality" (D.equal value same));
  test "names, labels, path entries, platforms and revisions have exact bounds" (fun () ->
    List.iter (fun (what, predicate, yes, no) ->
      check (what ^ " rejected valid text") (List.for_all predicate yes);
      check (what ^ " accepted invalid text") (List.for_all (fun x -> not (predicate x)) no))
      ["name", D.name, ["a"; "a0-z"; String.make 64 'a'], ["A"; "-a"; "9a"; String.make 65 'a'];
       "label", (fun s -> Option.is_some (D.label s)), ["kit:a"], ["a"; "p:a:x"; "p:"];
       "entry", D.entry_name, ["é"; String.make 255 'a'], ["."; ".."; ""; "a/b"; "\000"; "\255"; String.make 256 'a'];
       "tree path", D.tree_path, ["bin/é"; "a"], ["/a"; "a/"; "a//b"; "a/../x"; "."];
       "platform", D.platform, ["Z_9.-"; String.make 64 'x'], [""; "x y"; String.make 65 'x'];
       "revision", D.revision, ["!~"; String.make 255 '!'], [""; "r 1"; "é"; String.make 256 '!'];
       "command", D.built_command_name, ["hlab-x"], ["hlab-"; "hl-x"; "x-hlab-y"]]);
  test "collect marked definitions, check by-value binding, export only declared visibility" (fun () ->
    fixture (fun _ root kit ->
      let contents = with_native ^ {|
(def ^{:package/package true :export :product} second
  (n/package "second" {:build [] :commands [] :requires []}))
(def alias (n/package "second" {:build [] :commands [] :requires []}))
(def ^{:package/package true :export :public} alpha
  (n/package "alpha" {:build [] :commands [] :requires ["vendor:dep" alias]}))
(def value (n/package "ignored" {:build [] :commands [] :requires []}))
(def ^{:package/package true} third
  (n/package "third" {:build [] :commands [] :requires []}))
|} in
      let result = ok_host (evaluate root kit contents) in
      check "packages sorted by name and unmarked value not collected"
        (List.map (fun (t : D.t) -> t.name) result.packages = ["alpha"; "second"; "third"]);
      check "explicit visibility only" (result.exports = ["alpha",D.Public; "second",D.Product]);
      check "by value and by label normalized" ((Option.get (D.find result "alpha")).requires = ["kit:second"; "vendor:dep"])))

let indexes () =
  test "only project-adjacent package.sexp discovered; index reads just first build form" (fun () ->
    fixture (fun _ root kit ->
      write (kit / "build.sexp") "(ns build {:project \"kit\" :product \"kit\" :unknown 4})\n)\n";
      let ignored = project root "system" "ignored" in
      write (ignored / "package.sexp") ")";
      let git = root / ".git" in
      make_directory git; write (git / "build.sexp") ")";
      write (kit / "package-other.sexp") ")";
      let external_dir = kit / "outside" in
      Unix.symlink ignored external_dir;
      let idx = ok_host (index root) in
      check "only the two build files are read" (List.map (fun (p : H.project) -> p.name) (H.projects idx) = ["lexicon"; "kit"]);
      let p = Option.get (H.find_project idx "kit") in
      check "different package filename ignored" (p.package_file = None);
      Unix.mkdir (kit / "package.sexp") 0o700;
      let idx = ok_host (index root) in
      check "non-regular package file indexed but not yet read"
        ((Option.get (H.find_project idx "kit")).package_file = Some (kit / "package.sexp"));
      refuse_line ("error index " ^ kit / "package.sexp" ^ ": package file is not a regular file")
        (H.evaluate (H.session idx) ~project:"kit")));
  List.iter (fun (case, input, suffix) -> test case (fun () ->
    fixture (fun _ root kit ->
      let path = kit / "build.sexp" in
      write path input;
      refuse_line ("error index " ^ path ^ suffix) (index root)))) [
    "build first form absent", "", ": a build file starts with (ns build {:project \"NAME\" :product \"NAME\"} ...)";
    "build first form namespace", "(ns wrong {:project \"kit\" :product \"kit\"})",
      ": a build file starts with (ns build {:project \"NAME\" :product \"NAME\"} ...)";
    "build project attribute", "(ns build {:project :kit :product \"kit\"})", ": attribute :project must be a name";
    "build product attribute", "(ns build {:project \"kit\" :product \"Kit\"})", ": attribute :product must be a name";
    "build reader refusal", "(", ":1:1: unexpected end of input: unclosed ( opened here";
    "build reader validates UTF-8 beyond the first form",
      "(ns build {:project \"kit\" :product \"kit\"})\n;\255",
      ":2:2: the source is not valid UTF-8";
  ];
  test "workspace root must be a directory" (fun () ->
    fixture (fun _ _ kit ->
      let path = kit / "build.sexp" in
      refuse_line ("error index " ^ path ^ " is not a directory") (index path)));
  test "absent workspace root has the same index diagnostic" (fun () ->
    fixture (fun work _ _ ->
      let path = work / "absent" in
      refuse_line ("error index " ^ path ^ " is not a directory") (index path)));
  test "workspace build entry must be regular" (fun () ->
    fixture (fun _ root kit ->
      let path = kit / "build.sexp" in
      Unix.unlink path; Unix.mkdir path 0o700;
      refuse_line ("error index " ^ path ^ ": build file is not a regular file") (index root)));
  test "workspace project name must match directory" (fun () ->
    fixture (fun _ root kit ->
      build kit "other" "kit";
      refuse_line "error index system/kit/build.sexp: project other must be at <layer>/other" (index root)));
  test "duplicate project records index order before external library checks" (fun () ->
    fixture (fun _ root _ ->
      build (project root "foundation" "kit") "kit" "different";
      refuse_line "error index duplicate project kit at foundation/kit and system/kit"
        (index ~language_library:"foundation/missing" root)));
  test "relative library must point to an indexed project" (fun () ->
    fixture (fun _ root _ ->
      refuse_line "error index language-library foundation/missing: not a project of the workspace"
        (index ~language_library:"foundation/missing" root)));
  test "library project must belong to sexp-lang" (fun () ->
    fixture (fun _ root _ ->
      refuse_line "error index language-library system/kit: project kit is of product kit, not sexp-lang"
        (index ~language_library:"system/kit" root)));
  test "library must hold regular core module" (fun () ->
    fixture (fun _ root _ ->
      Unix.unlink (root / library / "modules/core.sexp");
      refuse_line "error index language-library foundation/lexicon: no regular file modules/core.sexp" (index root)));
  test "external project must live outside workspace" (fun () ->
    fixture (fun _ root kit ->
      let path = kit / "nested" in
      Unix.mkdir path 0o700;
      refuse_line ("error index " ^ path ^ ": external project inside the workspace")
        (index ~namespace_projects:[path] root)));
  test "external build file must be regular" (fun () ->
    fixture (fun work root _ ->
      let external_dir = project work "system" "helper" in
      Unix.mkdir (external_dir / "build.sexp") 0o700;
      refuse_line ("error index " ^ external_dir / "build.sexp" ^ ": build file is not a regular file")
        (index ~namespace_projects:[external_dir] root)));
  test "external projects serve namespaces but never have package files" (fun () ->
    fixture (fun work root _ ->
      let external_dir = project work "system" "helper" in
      build external_dir "helper" "helper";
      write (external_dir / "package.sexp") ")";
      let idx = ok_host (index ~namespace_projects:[external_dir] root) in
      let helper = Option.get (H.find_project idx "helper") in
      check "external package ignored" (helper.kind = H.External && helper.package_file = None)));
  test "duplicate external directory names both configured paths in order" (fun () ->
    fixture (fun work root _ ->
      let external_dir = project work "system" "helper" in
      build external_dir "helper" "helper";
      let alias = project work "alias" "system" in
      let alias = alias / "helper" in
      Unix.symlink external_dir alias;
      refuse_line ("error index duplicate project helper at " ^ external_dir ^ " and " ^ alias)
        (index ~namespace_projects:[external_dir; alias] root)))

let evaluations () =
  List.iter (fun (case, contents, code, message, location) -> test case (fun () ->
    fixture (fun _ root kit ->
      let file = kit / "package.sexp" in
      match evaluate root kit contents with
      | Ok _ -> failwith "package file accepted"
      | Error d ->
        text code d.code; text message d.message;
        check "diagnostic file" (d.file = Some file);
        check "diagnostic location" (d.location = Option.map (fun (line,column) -> {V.source=file; line; column}) location);
        check "chain ends in absolute evaluation path"
          (match location with None -> d.chain = [] | Some _ -> List.rev d.chain |> List.hd = H.Evaluating file))))
    [
      "package first form missing", "", "evaluation-invalid", "a package file starts with (ns package (:require ...))", Some (1,1);
      "package first form not ns package", "\n(ns other)\n", "evaluation-invalid",
        "a package file starts with (ns package (:require ...))", Some (2,1);
      "package attr first in canonical order", "(ns package {:z 1 :export :public})", "evaluation-invalid",
        "unknown attribute :export of a package file", Some (1,13);
      "package later reader refusal", "(ns package)\n(", "evaluation-syntax",
        "unexpected end of input: unclosed ( opened here", Some (2,1);
      "package first-form reader refusal", "(\255", "evaluation-syntax",
        "the source is not valid UTF-8", Some (1,2);
      "package analysis refusal", "(ns package)\nmissing\n", "evaluation-analysis", "unresolved symbol: missing", Some (2,1);
      "unmarked non-declaration", with_native ^ "(def other (n/package \"other\" " ^ empty_fields ^ "))",
        "evaluation-invalid", "a package file declares at least one package", None;
      "collection invalid mark", with_native ^ "(def ^{:package/package false} app nil)",
        "evaluation-invalid", "app: :package/package must be true", Some (2,32);
      "collection invalid marked value", with_native ^ "(def ^{:package/package true} app nil)",
        "evaluation-invalid", "app is marked as a package but its value is not a package value named app", Some (2,31);
      "collection invalid export", with_native ^
        "(def ^{:package/package true :export :wrong} app (n/package \"app\" " ^ empty_fields ^ "))",
        "evaluation-invalid", "app: :export must be :product or :public", Some (2,46);
      "required value not bound by a declaration", with_native ^
        "(def dep (n/package \"dep\" " ^ empty_fields ^ "))\n" ^
        {|(def ^{:package/package true} app (n/package "app" {:build [] :commands [] :requires [dep]}))|},
        "evaluation-invalid", "app requires the package value dep, which no defpackage of this package file binds", Some (3,31);
      "native invalid is a located invalid evaluation", with_native ^ "(n/package \"Bad\" {})",
        "evaluation-invalid", "package: invalid package name Bad", Some (2,1);
      "native type failure is runtime", with_native ^ "(n/package 1 {})",
        "evaluation-runtime", "package: argument 1: expected a string, got integer", Some (2,1);
    ];
  test "evaluation render escapes line feeds and preserves chain" (fun () ->
    let loc = {V.source="/fixture/module.sexp"; line=2; column=5} in
    let diagnostic = {H.code="evaluation-runtime"; file=Some "/fixture/package.sexp"; location=Some loc;
      message="one\ntwo"; chain=[H.Call ("f",Some loc); H.Expansion ("m",Some loc); H.Cause (None,"three\nfour");
                                 H.Required_by ("package",loc); H.Required_implicitly_by ("package",loc);
                                 H.Evaluating "/fixture/package.sexp"]} in
    text ("error evaluation-runtime /fixture/module.sexp:2:5: one\\ntwo\n" ^
          "  in f (/fixture/module.sexp:2:5)\n  expanding m (/fixture/module.sexp:2:5)\n" ^
          "  caused by three\\nfour\n  required by package (/fixture/module.sexp:2:5)\n" ^
          "  required implicitly by package (/fixture/module.sexp:2:5)\n  evaluating /fixture/package.sexp\n")
      (H.render diagnostic));
  List.iter (fun (kind, limits, extra) -> test (kind ^ " evaluation limit") (fun () ->
    fixture (fun _ root kit ->
      let file = kit / "package.sexp" in
      write file extra;
      let idx = ok_host (index root ~limits) in
      refuse_line ("error evaluation-" ^ kind ^ "-limit " ^ file ^ ": evaluation exceeded its " ^ kind ^ " limit")
        (H.evaluate (H.session idx) ~project:"kit")))) [
    "memory", {limits with memory_bytes=100_000.}, "(ns package)\n" ^ String.make 100_001 ' ';
    "depth", {limits with max_depth=20}, "(ns package)\n" ^ String.make 22 '(';
    "time", {limits with time_ms=100.}, "(ns package)\n(loop* [] (recur))\n";
  ];
  test "one session retains first evaluation and source order" (fun () ->
    fixture (fun _ root kit ->
      let path = kit / "package.sexp" in
      write path (with_native ^ good_package);
      let session = H.session (ok_host (index root)) in
      check "unevaluated file has no sources" (H.sources session ~project:"kit" = []);
      let first = ok_host (H.evaluate session ~project:"kit") in
      write path "invalid";
      let second = ok_host (H.evaluate session ~project:"kit") in
      check "first result reused" (D.equal_project first second);
      check "source order" (H.sources session ~project:"kit" = [path; root / library / "modules/core.sexp"])))

let resolver () =
  let refusal input setup expected =
    fixture (fun _ root kit ->
      setup root kit;
      match evaluate root kit input with
      | Error d ->
        text "evaluation-load" d.code;
        text (expected root) d.message;
        check "require refusal is located" (Option.is_some d.location)
      | Ok _ -> failwith "invalid import accepted")
  in
  let require name = "(ns package (:require [" ^ name ^ " :as witness]))\n" in
  let none _ _ = () in
  List.iter (fun (name, namespace, setup, expected) ->
    test name (fun () -> refusal (require namespace) setup expected)) [
    "package namespace requires itself", "package", none, (fun _ -> "cyclic require: package -> package");
    "host root namespace cannot be required", "hlab-package", none, (fun _ -> "hlab-package is the root namespace");
    "namespace requires product prefix", "bare", none, (fun _ -> "namespace bare cannot be found: a namespace is PRODUCT.NAME");
    "unknown product in namespace", "absent.thing", none,
      (fun _ -> "namespace absent.thing cannot be found: no project of product absent");
    "namespace does not resolve package files", "kit.package", none,
      (fun _ -> "namespace kit.package cannot be found: no project of product kit has modules/package.sexp");
    "namespace refuses a linked final component", "kit.tool",
      (fun _ kit -> make_directory (kit / "modules"); Unix.symlink "../build.sexp" (kit / "modules/tool.sexp")),
      (fun root -> "namespace kit.tool cannot be found: " ^ root / "system/kit/modules/tool.sexp" ^ " is not a regular file");
    "namespace refuses a non-directory component", "kit.x.tool",
      (fun _ kit -> make_directory (kit / "modules"); write (kit / "modules/x") ""),
      (fun root -> "namespace kit.x.tool cannot be found: " ^ root / "system/kit/modules/x" ^ " is not a directory");
    "duplicate module providers named in byte order", "kit.tool",
      (fun root kit ->
        let earlier = project root "system" "earlier" in
        build earlier "earlier" "kit";
        List.iter (fun provider -> module_file provider "tool.sexp" "(ns kit.tool)") [kit; earlier]),
      (fun _ -> "namespace kit.tool cannot be found: modules/tool.sexp is in projects earlier and kit of product kit");
    "unknown native interface in a load", "build.native", none,
      (fun _ -> "namespace build.native cannot be found: no project of product build");
    "module must declare its resolved name", "kit.tool",
      (fun _ kit -> module_file kit "tool.sexp" "(ns kit.other {:export :public})\n"),
      (fun _ -> "the source resolved for kit.tool declares namespace kit.other");
  ];
  let help layer exports root _ =
    let helper = project root layer "helper" in
    build helper "helper" "helper";
    module_file helper "tool.sexp" ("(ns helper.tool " ^ exports ^ ")\n")
  in
  List.iter (fun (name, layer, export, message) -> test name (fun () ->
    refusal (require "helper.tool") (help layer export) (fun _ ->
      "namespace helper.tool cannot be required from package: " ^ message))) [
    "invalid namespace export precedes layer", "applications", "{:export :unknown}",
      "helper.tool states an :export that is neither :product nor :public";
    "namespace layer precedes private export", "applications", "",
      "helper.tool is in layer applications, above what project kit in system may require";
    "namespace private to its project", "foundation", "", "helper.tool is private to project helper";
    "namespace product-only export", "system", "{:export :product}",
      "helper.tool has product visibility (helper, not kit)";
  ];
  test "native namespace shadows module bytes and library marks do not declare packages" (fun () ->
    fixture (fun _ root kit ->
      let vocabulary = project root "system" "vocabulary" in
      build vocabulary "vocabulary" "package";
      module_file vocabulary "native.sexp" ")";
      module_file vocabulary "values.sexp" {|
(ns package.values {:export :public} (:require [package.native :as n]))
(def ^{:package/package true} lib (n/package "lib" {:build [] :commands [] :requires []}))
|};
      let contents = "(ns package (:require [package.values :as lib] [package.native :as n]))\n" ^ good_package in
      let found = ok_host (evaluate root kit contents) in
      check "only root namespace packages collected" (List.map (fun (p : D.t) -> p.name) found.packages = ["app"])))

let vocabulary () =
  let rec modules dir =
    Sys.readdir dir |> Array.to_list |> List.concat_map (fun name ->
      let path = dir / name in
      if Sys.is_directory path then modules path
      else if Filename.check_suffix name ".sexp" then [path] else [])
  in
  test "every repository package module is public and imports only package.native" (fun () ->
    let paths = modules "modules" in
    check "package vocabulary is present" (List.mem "modules/core.sexp" paths);
    List.iter (fun path ->
      let b = Sexp_budget.start ~now:Sys.time ~time_ms:60_000. ~memory_bytes:1_073_741_824. ~max_depth:10_000 in
      let reader = Sexp_reader.start b Sexp_reader.Code ~source:path (read path) in
      match Sexp_reader.next reader with
      | Some (_, V.List (V.Symbol ({name="ns"; namespace=None}, _) :: V.Symbol (namespace, _) :: rest, _)) ->
        let relative = String.sub path 8 (String.length path - 8 - 5) in
        let expected = "package." ^ String.concat "." (String.split_on_char '/' relative) in
        text expected namespace.name;
        let rest = match rest with V.String _ :: rest -> rest | rest -> rest in
        (match rest with
         | V.Map (attributes, _) :: requires ->
           check ("public export of " ^ path)
             (V.Map.find b (V.Keyword {name="export"; namespace=None}) attributes =
              Some (V.Keyword {name="public"; namespace=None}));
           List.iter (function
             | V.List (V.Keyword {name="require"; namespace=None} :: specs, _) ->
               List.iter (function
                 | V.Vector (spec, _) ->
                   (match V.Vector.get spec 0 with
                    | V.Symbol ({name="package.native"; namespace=None}, _) -> ()
                    | _ -> failwith (path ^ ": require other than package.native"))
                 | _ -> failwith (path ^ ": non-vector require")) specs
             | _ -> failwith (path ^ ": unexpected ns clause")) requires
         | _ -> failwith (path ^ ": missing ns attribute map"))
      | _ -> failwith (path ^ ": expected a literal ns form")) paths)

let () =
  declarations (); indexes (); evaluations (); resolver (); vocabulary (); finish ()
