(* The suite [labels] (docs/checks.md, "labels"), by its command line, on workspaces that the
   test makes under the current directory: which files it reads as test files, and which case
   each fault fails. Nothing here is a scenario of the repository. *)

let ( // ) = Filename.concat

let failures = ref 0
let count = ref 0

let case name check =
  incr count;
  match check () with
  | () -> Printf.printf "PASS %s\n%!" name
  | exception error ->
      incr failures;
      Printf.printf "FAIL %s\n%!" name;
      Printf.eprintf "%s: %s\n%!" name (Printexc.to_string error)

let rec make_directory path =
  if not (Sys.file_exists path) then begin
    make_directory (Filename.dirname path);
    Unix.mkdir path 0o700
  end

let write path text =
  make_directory (Filename.dirname path);
  Out_channel.with_open_bin path (fun channel -> output_string channel text)

let read path = In_channel.with_open_bin path In_channel.input_all

(* What a workspace holds, each at a path from its root. *)
type entry =
  | Test of string * string list  (* a test file of a directory, with its scenarios *)
  | File of string * string
  | Directory of string
  | Link of string * string  (* the path of the link, and its text *)

let make root = function
  | Test (directory, names) ->
      let scenario name = "(defscenario " ^ name ^ "\n  {:asked :with-workspace})\n" in
      write (root // directory // "test.sexp")
        ("(ns test)\n" ^ String.concat "" (List.map scenario names))
  | File (path, text) -> write (root // path) text
  | Directory path -> make_directory (root // path)
  | Link (path, text) ->
      make_directory (Filename.dirname (root // path));
      Unix.symlink text (root // path)

(* A project with one scenario, which every workspace below holds and lists unless it says
   otherwise: what fails is then not a workspace without any scenario. *)
let base =
  [ File ("system/base/build.sexp", "(ns build {:project \"base\" :product \"base\"})\n");
    Test ("system/base", [ "kept" ]) ]

let base_label = "base:kept"

(* [run] with the two standard streams in the files [out] and [err]. *)
let captured ~out ~err run =
  let redirect path stream =
    let saved = Unix.dup stream in
    let file = Unix.openfile path [ O_WRONLY; O_CREAT; O_TRUNC ] 0o600 in
    Unix.dup2 file stream;
    Unix.close file;
    saved
  in
  let restore saved stream =
    Unix.dup2 saved stream;
    Unix.close saved
  in
  flush stdout;
  flush stderr;
  let saved_out = redirect out Unix.stdout in
  let saved_err = redirect err Unix.stderr in
  Fun.protect run ~finally:(fun () ->
    flush stdout;
    flush stderr;
    restore saved_out Unix.stdout;
    restore saved_err Unix.stderr)

let names =
  [| "the lists are in order and without repetition";
     "every scenario of the workspace is in one list";
     "every label of a list is a scenario of the workspace" |]

let contains text part =
  let length = String.length part in
  let rec from i =
    i + length <= String.length text && (String.sub text i length = part || from (i + 1))
  in
  from 0

let runs = ref 0

(* Make the workspace of [entries], list [listed] in the gate's list and nothing on demand, and
   run the suite. The cases numbered [failing] fail and the others pass; a reason holds each
   text of [says]. *)
let expect ?(failing = []) ?(says = []) entries listed =
  incr runs;
  let here = Sys.getcwd () // "labels" // string_of_int !runs in
  let root = here // "workspace" and gate = here // "gate" and on_demand = here // "on-demand" in
  make_directory root;
  List.iter (make root) entries;
  write gate (String.concat "" (List.map (fun l -> l ^ "\n") (List.sort String.compare listed)));
  write on_demand "";
  let out = here // "out" and err = here // "err" in
  let status =
    captured ~out ~err (fun () ->
      Suite.main [ Labels.suite, 3 ] [ "labels"; root; gate; on_demand; here // "work" ])
  in
  let failed = List.length failing in
  let expected =
    String.concat ""
      (List.mapi
         (fun i name ->
           (if List.mem (i + 1) failing then "FAIL " else "PASS ") ^ name ^ "\n")
         (Array.to_list names))
    ^ Printf.sprintf "%d passed, %d failed\n" (3 - failed) failed
  in
  let seen = read out and reasons = read err in
  if seen <> expected || status <> (if failing = [] then 0 else 1) then
    failwith
      (Printf.sprintf "%s: status %d, standard output:\n%sstandard error:\n%s" here status seen
         reasons);
  List.iter
    (fun part ->
      if not (contains reasons part) then
        failwith (Printf.sprintf "%s: no %S in:\n%s" here part reasons))
    says

let layers = [ "foundation"; "system"; "infrastructure"; "applications" ]

let () =
  case "a scenario of a directory of the root that is no list's fails the second case" (fun () ->
    expect ~failing:[ 2 ] ~says:[ "bootstrap:one" ]
      (base @ [ Test ("bootstrap", [ "one" ]) ]) [ base_label ]);
  case "a scenario of a directory of the root that is listed passes" (fun () ->
    expect (base @ [ Test ("bootstrap", [ "one" ]) ]) [ base_label; "bootstrap:one" ]);
  case "a test file alone under each layer is read" (fun () ->
    List.iter
      (fun layer ->
        let entries = base @ [ Test (layer // "alone", [ "one" ]) ] in
        expect ~failing:[ 2 ] ~says:[ "alone:one" ] entries [ base_label ];
        expect entries [ base_label; "alone:one" ])
      layers);
  case "a workspace whose one scenario needs no build file passes" (fun () ->
    expect [ Test ("bootstrap", [ "one" ]) ] [ "bootstrap:one" ]);
  case "what lies at build.sexp beside a test file is not looked at" (fun () ->
    List.iter
      (fun (directory, label) ->
        let entries =
          base @ [ Directory (directory // "build.sexp"); Test (directory, [ "one" ]) ]
        in
        expect entries [ base_label; label ];
        expect ~failing:[ 2 ] ~says:[ label ] entries [ base_label ])
      [ "system/odd", "odd:one"; "bootstrap", "bootstrap:one" ]);
  case "one name under two layers fails the second case" (fun () ->
    expect ~failing:[ 2 ] ~says:[ "twice" ]
      (base @ [ Test ("system/twice", [ "one" ]); Test ("applications/twice", [ "two" ]) ])
      [ base_label; "twice:one"; "twice:two" ]);
  case "one name at the root and under a layer fails the second case" (fun () ->
    (* The one under the layer is a project, the one at the root is not. *)
    expect ~failing:[ 2 ] ~says:[ "base" ]
      (base @ [ Test ("base", [ "other" ]) ])
      [ base_label; "base:other" ]);
  case "one name fails when one of the two test files declares nothing" (fun () ->
    expect ~failing:[ 2 ] ~says:[ "base" ] (base @ [ Test ("base", []) ]) [ base_label ]);
  case "a directory of the root that is a layer is no name" (fun () ->
    List.iter
      (fun layer ->
        let entries = base @ [ Test (layer, [ "one" ]) ] in
        expect entries [ base_label ];
        expect ~failing:[ 3 ] ~says:[ layer ^ ":one" ] entries [ base_label; layer ^ ":one" ])
      layers);
  case "no test file is looked for elsewhere" (fun () ->
    let entries =
      base
      @ [ Test (".", [ "root" ]); Test ("system/base/below", [ "one" ]);
          Test ("bootstrap/below", [ "two" ]) ]
    in
    expect entries [ base_label ];
    expect ~failing:[ 3 ] ~says:[ "below:one"; "below:two" ] entries
      [ base_label; "below:one"; "below:two" ]);
  case "a link to a directory is not followed" (fun () ->
    let target = [ Test ("system/base/target", [ "one" ]) ] in
    expect (base @ target @ [ Link ("linked", "system/base/target") ]) [ base_label ];
    expect (base @ target @ [ Link ("system/linked", "base/target") ]) [ base_label ]);
  case "a test file that is no regular file fails the second case" (fun () ->
    List.iter
      (fun directory ->
        expect ~failing:[ 2 ]
          (base @ [ Directory (directory // "test.sexp") ])
          [ base_label ];
        expect ~failing:[ 2 ]
          (base
           @ [ File ("text", "(defscenario one\n"); Link (directory // "test.sexp", "../text") ])
          [ base_label ])
      [ "bootstrap"; "system/alone" ]);
  case "a line without a name in a test file alone fails the second case" (fun () ->
    expect ~failing:[ 2 ] ~says:[ "(defscenario Bad" ]
      (base @ [ File ("bootstrap/test.sexp", "(defscenario Bad\n") ])
      [ base_label ]);
  case "a workspace with a test file and no scenario fails the second case" (fun () ->
    expect ~failing:[ 2 ] [ Test ("bootstrap", []) ] []);
  Printf.printf "%d passed, %d failed\n%!" (!count - !failures) !failures;
  if !failures > 0 then exit 1
