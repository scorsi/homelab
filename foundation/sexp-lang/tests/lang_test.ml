(* The test host of the tests written in the language (milestone M0004, step 6).

   Run from the project directory: [lang_test [TESTS_ROOT [LIBRARY_ROOT]]],
   the roots being [tests/modules] and [modules] unless given. A namespace starts
   with the name of its product, which the paths do not repeat: [sexp-lang.a.b]
   is the file [a/b.sexp] under a root. Every [*.sexp] file under the tests
   root is a test namespace: it is loaded in an evaluation of its own, then
   each of its definitions marked [^:test] is run. This host hands nothing: it
   calls a test without parameters with no argument, and reports a test with
   parameters as a failure without calling it.

   The host opens only the directories under the tests root and the files its
   resolver returns.

   The walk runs when the program ends, unless a test that links this program
   has set [taken_over], to call [main] itself in the process that it chooses. *)

module B = Sexp_budget
module V = Sexp_value
module E = Sexp_eval

(* The limits of the evaluation of one test namespace. *)
let time_ms = 60_000.
let memory_bytes = 1024. *. 1024. *. 1024.
let max_depth = 10_000

let root_namespace = "lang-test.host"
let extension = ".sexp"
(* The product of the namespaces whose files are under the roots. *)
let product = "sexp-lang"

let namespaces = ref 0
let tests = ref 0
let failures = ref 0

(* ---- reporting *)

let at (location : V.location option) =
  match location with
  | None -> ""
  | Some l -> Printf.sprintf " at %s:%d:%d" l.V.source l.V.line l.V.column

let print_frame indent (frame : V.frame) =
  let verb = match frame.V.kind with V.Call -> "in" | V.Expansion -> "expanding" in
  let site =
    match frame.V.site with
    | None -> ""
    | Some l -> Printf.sprintf " (%s:%d:%d)" l.V.source l.V.line l.V.column in
  Printf.printf "%s%s %s%s\n" indent verb frame.V.label site

(* The errors that caused one another, the outermost first. *)
let rec print_causes (cause : V.error option) =
  match cause with
  | None -> ()
  | Some e ->
    Printf.printf "  caused by: %s%s\n" e.V.message (at e.V.location);
    List.iter (print_frame "    ") e.V.trace;
    print_causes e.V.cause

let failure ?location ?(trace = []) ?cause subject message =
  incr failures;
  Printf.printf "FAIL %s: %s%s\n" subject message (at location);
  List.iter (print_frame "  ") trace;
  print_causes cause;
  flush stdout

let limit_name = function B.Time -> "time" | B.Memory -> "memory" | B.Depth -> "depth" | B.Grace -> "grace"

(* A load or a call that did not end as a value. *)
let report subject (outcome : E.outcome) =
  match outcome with
  | E.Value _ -> ()
  | E.Error e ->
    failure ?location:e.V.location ~trace:e.V.trace ?cause:e.V.cause subject e.V.message
  | E.Cancelled -> failure subject "cancelled"
  | E.Limit kind -> failure subject (limit_name kind ^ " limit")
  | E.Reader_refusal r ->
    failure ~location:r.Sexp_reader.location subject ("reader refusal: " ^ r.Sexp_reader.message)
  | E.Analysis_refusal r ->
    failure ~location:r.E.location ~trace:r.E.expansions subject ("analysis refusal: " ^ r.E.message)
  | E.Load_refusal r -> failure ?location:r.E.location subject ("load refusal: " ^ r.E.message)

(* ---- files *)

let is_directory path = try Sys.is_directory path with Sys_error _ -> false

(* The namespaces of the test files under [root], sorted by name. A file whose
   path cannot name a namespace is a failure, not a file to leave out. *)
let test_namespaces root =
  let rec walk prefix directory found =
    match Sys.readdir directory with
    | exception Sys_error reason ->
      failure directory ("cannot be listed: " ^ reason);
      found
    | entries ->
      Array.sort String.compare entries;
      Array.fold_left
        (fun found entry ->
          let path = Filename.concat directory entry in
          let directory = is_directory path in
          if not (directory || Filename.check_suffix entry extension) then found
          else
            let part = if directory then entry else Filename.chop_suffix entry extension in
            if part = "" || String.contains part '.' then (
              failure path "does not name a namespace";
              found)
            else if directory then walk (prefix ^ part ^ ".") path found
            else (prefix ^ part) :: found)
        found entries in
  if is_directory root then List.sort String.compare (walk (product ^ ".") root []) else []

let resolver ~tests_root ~library_root : E.resolver =
  let prefix = product ^ "." in
  let find_file relative =
    let first = Filename.concat tests_root relative in
    let second = Filename.concat library_root relative in
    let present path = Sys.file_exists path && not (is_directory path) in
    match List.find_opt present [ first; second ] with
    | None -> Error (Printf.sprintf "no file %s nor %s" first second)
    | Some path ->
      (match In_channel.with_open_bin path In_channel.input_all with
       | bytes -> Ok { E.source = path; bytes; exports = V.Map.empty }
       | exception Sys_error reason -> Error reason) in
  let find name =
    if not (String.starts_with ~prefix name) then
      Error (Printf.sprintf "namespace %s is not of the product %s" name product)
    else
      let skip = String.length prefix in
      let rest = String.sub name skip (String.length name - skip) in
      find_file (String.map (function '.' -> '/' | c -> c) rest ^ extension) in
  { E.find; visible = (fun ~requirer:_ ~required:_ -> Ok ()) }

(* ---- one test namespace *)

let is_test budget (definition : E.definition) =
  match definition.E.metadata with
  | None -> false
  | Some metadata ->
    let key = V.Keyword { V.namespace = None; name = "test" } in
    (match V.Map.find budget key metadata with Some (V.Bool true) -> true | _ -> false)

(* The parameters of a test, read from the [:arglists] of its definition; [None]
   when it has none. *)
let parameters budget (definition : E.definition) =
  match definition.E.metadata with
  | None -> None
  | Some metadata ->
    let key = V.Keyword { V.namespace = None; name = "arglists" } in
    (match V.Map.find budget key metadata with
     | Some (V.List ((V.Vector (items, _) as vector) :: _, _)) when V.Vector.length items > 0 ->
       Some vector
     | _ -> None)

(* Run the tests in order. A limit or a cancellation ends the evaluation, so
   no later test of the namespace can run. *)
let rec run_tests budget evaluation namespace = function
  | [] -> ()
  | (definition : E.definition) :: more ->
    let subject = namespace ^ "/" ^ definition.E.name in
    incr tests;
    let continue =
      match definition.E.value with
      | Some (V.Function _ as f) ->
        (match
           match parameters budget definition with
           | None -> ignore (E.apply evaluation f [])
           | Some vector ->
             failure ~location:definition.E.defined_at subject
               ("the test has parameters, which this host does not hand: "
                ^ Sexp_printer.to_string budget vector)
         with
         | () -> true
         | exception E.Raised e -> report subject (E.Error e); true
         | exception B.Exhausted kind -> report subject (E.Limit kind); false
         | exception B.Cancelled -> report subject E.Cancelled; false
         (* A defect of a native. *)
         | exception x -> failure subject ("defect: " ^ Printexc.to_string x); false)
      | Some _ | None ->
        failure ~location:definition.E.defined_at subject "the test is not a function";
        true in
    if continue then run_tests budget evaluation namespace more

(* Load a namespace, look for its tests and run them. The search too is under the budget: what
   it or anything else here raises is a failure of the namespace, and the next one runs. *)
let run_namespace host namespace =
  incr namespaces;
  match
    let budget = B.start ~now:Sys.time ~time_ms ~memory_bytes ~max_depth in
    let evaluation = E.create budget ~namespace:root_namespace host in
    match E.load evaluation namespace with
    | E.Value _ ->
      let found = List.filter (is_test budget) (E.definitions evaluation ~namespace) in
      if found = [] then failure namespace "no test"
      else begin
        let before = !failures in
        run_tests budget evaluation namespace found;
        if !failures = before then Printf.printf "PASS %s (%d tests)\n%!" namespace (List.length found)
      end
    | outcome -> report namespace outcome
  with
  | () -> ()
  | exception B.Exhausted kind -> report namespace (E.Limit kind)
  | exception B.Cancelled -> report namespace E.Cancelled
  (* A defect of a native. *)
  | exception x -> failure namespace ("defect: " ^ Printexc.to_string x)

let main () =
  let tests_root, library_root =
    match Sys.argv with
    | [| _ |] -> "tests/modules", "modules"
    | [| _; tests_root |] -> tests_root, "modules"
    | [| _; tests_root; library_root |] -> tests_root, library_root
    | _ ->
      prerr_endline "usage: lang_test [TESTS_ROOT [LIBRARY_ROOT]]";
      exit 2 in
  let host =
    { E.resolver = resolver ~tests_root ~library_root; interfaces = [ Sexp_kernel.interface ] } in
  (match test_namespaces tests_root with
   | [] -> failure tests_root "no test file"
   | found -> List.iter (run_namespace host) found);
  Printf.printf "%d namespaces, %d tests, %d failures\n" !namespaces !tests !failures;
  exit (if !failures = 0 then 0 else 1)

let taken_over = ref false

let () = at_exit (fun () -> if not !taken_over then main ())
