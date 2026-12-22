(* Conformance tests of the kernel namespace [sexp-lang.kernel] (milestone
   M0004, step 5).

   The corpus under [tests/corpus/kernel] states how the evaluation of each
   case must end; its format is described in the README of that directory.
   Every expected result comes from the specification, never from the output
   of an implementation.

   [kernel_test [corpus-dir]] runs every corpus file, then the checks that do
   not fit a text corpus: the declared interface, limits inside long-running
   natives, determinism and host values. It prints one line per group and every
   failure, never stops at the first failure, and exits with 1 on any. *)

module B = Sexp_budget
module V = Sexp_value
module N = Sexp_number
module P = Sexp_printer
module R = Sexp_reader
module E = Sexp_eval

(* The module every case is, the name of its source in locations, the root
   namespace of the evaluations and the namespace of the test fixtures. *)
let case_module = "kernel.case"
let case_source = "kernel-test"
let root_namespace = "test.root"
let fixture_namespace = "test.host"
let mebibyte = 1024. *. 1024.
let gibibyte = 1024. *. mebibyte

(* An ample budget, used by the driver itself. *)
let ample () = B.start ~now:Sys.time ~time_ms:3_600_000. ~memory_bytes:(16. *. gibibyte) ~max_depth:100_000

let show v = P.to_string (ample ()) v

(* ---- reporting *)

type group = { name : string; mutable cases : int; mutable failed : int }

(* A failed assertion: what, expected, received. *)
exception Check of string * string * string

(* Raised by the clock of a case that has used far more processor time than
   any case needs, so that a missing limit fails one case instead of hanging. *)
exception Watchdog

let watchdog_seconds = 600.
let problems = ref 0
let failed_groups = ref 0

let kind_name = function B.Time -> "time" | B.Memory -> "memory" | B.Depth -> "depth" | B.Grace -> "grace"
let show_place (l : V.location) = Printf.sprintf "%d:%d" l.V.line l.V.column

let show_name (n : V.name) =
  match n.V.namespace with None -> n.V.name | Some s -> s ^ "/" ^ n.V.name

let describe_exception = function
  | B.Exhausted k -> "Sexp_budget.Exhausted (" ^ kind_name k ^ ")"
  | B.Cancelled -> "Sexp_budget.Cancelled"
  | E.Refused r -> Printf.sprintf "Sexp_eval.Refused (%s %s)" (show_place r.E.location) r.E.message
  | E.Raised e -> Printf.sprintf "Sexp_eval.Raised (:%s %s)" (show_name e.V.category) e.V.message
  | V.Not_orderable _ -> "Sexp_value.Not_orderable"
  | Watchdog -> Printf.sprintf "no end after %.0f s of processor time" watchdog_seconds
  | e -> Printexc.to_string e

let new_group name = { name; cases = 0; failed = 0 }

(* Run one case: an exception is that case's failure only. *)
let in_case group ~where ~id f =
  group.cases <- group.cases + 1;
  let report what expected received =
    incr problems;
    group.failed <- group.failed + 1;
    Printf.printf "FAIL %s: %s: %s\n  expected: %s\n  received: %s\n%!" where id what expected received
  in
  try f () with
  | Check (what, expected, received) -> report what expected received
  | e -> report "unexpected exception" "no exception" (describe_exception e)

let finish group =
  if group.failed = 0 then Printf.printf "PASS %s (%d cases)\n%!" group.name group.cases
  else begin
    incr failed_groups;
    Printf.printf "FAIL %s (%d of %d cases failed)\n%!" group.name group.failed group.cases
  end

let fail what ~expected ~received = raise (Check (what, expected, received))
let expect_text what ~expected ~received = if expected <> received then fail what ~expected ~received

(* ---- evaluating a case *)

type settings = {
  time_ms : float;
  memory_bytes : float;
  max_depth : int;
  clock_step_ms : float;  (** added to the fake clock by each reading *)
}

let defaults = { time_ms = 60_000.; memory_bytes = gibibyte; max_depth = 10_000; clock_step_ms = 0. }

(* How a case ended: the headline is the expectation line of the corpus. *)
type result = { headline : string; location : V.location option; trace : V.frame list }

let ending headline = { headline; location = None; trace = [] }

let full r =
  let place = match r.location with None -> "" | Some l -> " at " ^ show_place l in
  let frame (f : V.frame) =
    (match f.V.kind with V.Call -> "" | V.Expansion -> "^")
    ^ f.V.label ^ "@" ^ (match f.V.site with None -> "-" | Some l -> show_place l)
  in
  let trace = match r.trace with [] -> "" | t -> " trace " ^ String.concat " " (List.map frame t) in
  r.headline ^ place ^ trace

(* The source of the module of a case. Its [ns] form is line 1, so the first
   line of the case is line 2, both for [at] and for [ex-location]. *)
let module_source ~requires body =
  Printf.sprintf "(ns %s {:sexp-lang/core false}%s)\n%s" case_module requires body

let resolver source : E.resolver =
  { E.find =
      (fun name ->
         if name = case_module then Ok { E.source = case_source; bytes = source; exports = V.Map.empty }
         else Error "no such module in this test");
    visible = (fun ~requirer:_ ~required:_ -> Ok ()) }

(* Load the module of a case in a fresh evaluation. The value of a successful
   case is that of its definition [result]. *)
let evaluate ?(settings = defaults) ?(fixtures = []) ?(requires = "") body =
  let clock = ref 0. and started = Sys.time () in
  let now () =
    if Sys.time () -. started > watchdog_seconds then raise Watchdog;
    let t = !clock in
    clock := t +. (settings.clock_step_ms /. 1000.);
    t
  in
  let host =
    { E.resolver = resolver (module_source ~requires body); interfaces = Sexp_kernel.interface :: fixtures }
  in
  (* The memory limit counts from the heap at the start of the budget. *)
  if settings.memory_bytes < gibibyte then Gc.compact ();
  let budget =
    B.start ~now ~time_ms:settings.time_ms ~memory_bytes:settings.memory_bytes ~max_depth:settings.max_depth
  in
  let e = E.create budget ~namespace:root_namespace host in
  match E.load e case_module with
  | E.Value _ ->
    (match E.definition e ~namespace:case_module "result" with
     | Some { E.value = Some v; _ } -> ending ("value " ^ show v)
     | _ -> fail "the case's result" ~expected:"a definition named result" ~received:"none after a successful load")
  | E.Error x ->
    { headline = Printf.sprintf "error :%s %s" (show_name x.V.category) x.V.message;
      location = x.V.location; trace = x.V.trace }
  | E.Cancelled -> ending "cancelled"
  | E.Limit k -> ending ("limit " ^ kind_name k)
  | E.Reader_refusal r -> { (ending ("reader " ^ r.R.message)) with location = Some r.R.location }
  | E.Analysis_refusal r ->
    { headline = "refused " ^ r.E.message; location = Some r.E.location; trace = r.E.expansions }
  | E.Load_refusal r -> { (ending ("load refused " ^ r.E.message)) with location = r.E.location }

(* ---- the corpus format *)

type case = {
  where : string;  (** file:line of the [case] line *)
  id : string;
  settings : settings;
  input : string;
  expected : string;  (** the headline *)
  place : (int * int) option;
}

exception Corpus of string * string

let corpus_error where message = raise (Corpus (where, message))

let hex_value c =
  match c with
  | '0' .. '9' -> Some (Char.code c - Char.code '0')
  | 'a' .. 'f' -> Some (Char.code c - Char.code 'a' + 10)
  | 'A' .. 'F' -> Some (Char.code c - Char.code 'A' + 10)
  | _ -> None

(* The escapes of an [in] line: \n \t \r \s \\ and \xHH. *)
let unescape ~where s =
  let n = String.length s in
  let b = Buffer.create n in
  let rec go i =
    if i < n then
      if s.[i] <> '\\' then begin
        Buffer.add_char b s.[i];
        go (i + 1)
      end
      else if i + 1 >= n then corpus_error where "a backslash ends the input line"
      else
        match s.[i + 1] with
        | 'n' -> Buffer.add_char b '\n'; go (i + 2)
        | 't' -> Buffer.add_char b '\t'; go (i + 2)
        | 'r' -> Buffer.add_char b '\r'; go (i + 2)
        | 's' -> Buffer.add_char b ' '; go (i + 2)
        | '\\' -> Buffer.add_char b '\\'; go (i + 2)
        | 'x' ->
          let digit k = if i + k < n then hex_value s.[i + k] else None in
          (match (digit 2, digit 3) with
           | Some h, Some l -> Buffer.add_char b (Char.chr ((h * 16) + l)); go (i + 4)
           | _ -> corpus_error where "\\x needs two hexadecimal digits")
        | c -> corpus_error where (Printf.sprintf "unknown input escape \\%c" c)
  in
  go 0;
  Buffer.contents b

let split_at_space s =
  match String.index_opt s ' ' with
  | None -> (s, "")
  | Some i -> (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1))

let parse_place ~where s =
  match String.split_on_char ':' s with
  | [ l; c ] ->
    (match (int_of_string_opt l, int_of_string_opt c) with
     | Some l, Some c when l >= 1 && c >= 1 -> (l, c)
     | _ -> corpus_error where ("invalid location " ^ s))
  | _ -> corpus_error where ("invalid location " ^ s)

type draft = {
  d_where : string;
  d_id : string;
  mutable d_settings : settings;
  mutable d_input : string list;  (* reversed *)
  mutable d_expected : string option;
  mutable d_place : (int * int) option;
}

let valid_id id =
  id <> "" && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) id

let close_draft d =
  if d.d_input = [] then corpus_error d.d_where "a case needs an in line";
  match d.d_expected with
  | None -> corpus_error d.d_where "a case needs an expectation"
  | Some expected ->
    { where = d.d_where; id = d.d_id; settings = d.d_settings; input = String.concat "" (List.rev d.d_input);
      expected; place = d.d_place }

let parse_line ~where d word rest =
  let limit () =
    if d.d_input <> [] then corpus_error where "limits come before the in lines";
    match float_of_string_opt rest with
    | Some x when x > 0. -> x
    | _ -> corpus_error where (word ^ " needs a positive number")
  in
  let expectation text =
    if d.d_input = [] then corpus_error where "in lines come before the expectation";
    if d.d_expected <> None then corpus_error where "a case has one expectation";
    d.d_expected <- Some text
  in
  match word with
  | "max-depth" ->
    (match int_of_string_opt rest with
     | Some n when n > 0 && d.d_input = [] -> d.d_settings <- { d.d_settings with max_depth = n }
     | _ -> corpus_error where "max-depth needs a positive integer, before the in lines")
  | "time-ms" -> d.d_settings <- { d.d_settings with time_ms = limit () }
  | "memory-bytes" -> d.d_settings <- { d.d_settings with memory_bytes = limit () }
  | "clock-step-ms" -> d.d_settings <- { d.d_settings with clock_step_ms = limit () }
  | "in" ->
    if d.d_expected <> None then corpus_error where "in lines come before the expectation";
    d.d_input <- unescape ~where rest :: d.d_input
  | "value" ->
    if rest = "" then corpus_error where "value needs a printed value";
    expectation ("value " ^ rest)
  | "error" ->
    let category, message = split_at_space rest in
    if String.length category < 2 || category.[0] <> ':' || message = "" then
      corpus_error where "error needs a :category and a message";
    expectation ("error " ^ rest)
  | "refused" ->
    let place, message = split_at_space rest in
    if message = "" then corpus_error where "refused needs a location and a message";
    d.d_place <- Some (parse_place ~where place);
    expectation ("refused " ^ message)
  | "limit" ->
    if not (List.mem rest [ "time"; "memory"; "depth"; "grace" ]) then
      corpus_error where "limit needs time, memory, depth or grace";
    expectation ("limit " ^ rest)
  | "at" ->
    (match d.d_expected with
     | Some e when String.starts_with ~prefix:"error " e && d.d_place = None ->
       d.d_place <- Some (parse_place ~where rest)
     | _ -> corpus_error where "at follows an error expectation, once")
  | _ -> corpus_error where ("unknown line kind: " ^ word)

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in ic) (fun () -> really_input_string ic (in_channel_length ic))

let parse_corpus_file path =
  let lines = String.split_on_char '\n' (read_file path) in
  let cases = ref [] and current = ref None in
  let close () =
    Option.iter (fun d -> cases := close_draft d :: !cases) !current;
    current := None
  in
  List.iteri
    (fun index line ->
       let where = Printf.sprintf "%s:%d" path (index + 1) in
       let n = String.length line in
       if n > 0 && line.[0] <> '#' then begin
         (match line.[n - 1] with
          | ' ' | '\t' | '\r' -> corpus_error where "trailing whitespace (write a final space of an input as \\s)"
          | _ -> ());
         let word, rest = split_at_space line in
         if word = "case" then begin
           close ();
           if not (valid_id rest) then corpus_error where "a case id is made of a-z, 0-9 and -";
           current :=
             Some { d_where = where; d_id = rest; d_settings = defaults; d_input = []; d_expected = None; d_place = None }
         end
         else
           match !current with
           | None -> corpus_error where "line before the first case"
           | Some d -> parse_line ~where d word rest
       end)
    lines;
  close ();
  if !cases = [] then corpus_error path "no case in this file";
  List.rev !cases

(* ---- running the corpus *)

let run_case group seen c =
  in_case group ~where:c.where ~id:c.id (fun () ->
      (match Hashtbl.find_opt seen c.id with
       | Some first -> fail "corpus" ~expected:"a unique case id" ~received:("also defined at " ^ first)
       | None -> Hashtbl.add seen c.id c.where);
      let r = evaluate ~settings:c.settings c.input in
      if r.headline <> c.expected then fail "outcome" ~expected:c.expected ~received:(full r);
      (match c.place with
       | None -> ()
       | Some (line, column) ->
         let expected = Printf.sprintf "%s %d:%d" case_source line column in
         let received =
           match r.location with
           | None -> "no location"
           | Some l -> l.V.source ^ " " ^ show_place l
         in
         expect_text ("location of: " ^ c.expected) ~expected ~received);
      (* The same source in a fresh evaluation ends the same way. *)
      let again = evaluate ~settings:c.settings c.input in
      expect_text "a second, fresh evaluation" ~expected:(full r) ~received:(full again))

let run_corpus_file seen dir file =
  let group = new_group ("kernel corpus " ^ Filename.remove_extension file) in
  let malformed where message =
    in_case group ~where ~id:"corpus" (fun () ->
        fail "corpus format" ~expected:"a readable, well-formed corpus file" ~received:message)
  in
  (match parse_corpus_file (Filename.concat dir file) with
   | cases -> List.iter (run_case group seen) cases
   | exception Corpus (where, message) -> malformed where message
   | exception Sys_error message -> malformed file message);
  finish group

let run_corpus dir =
  let files =
    match Sys.readdir dir with
    | entries ->
      List.sort String.compare
        (List.filter (fun f -> Filename.check_suffix f ".cases") (Array.to_list entries))
    | exception Sys_error _ -> []
  in
  if files = [] then begin
    let group = new_group "kernel corpus" in
    in_case group ~where:dir ~id:"corpus" (fun () ->
        fail "corpus directory" ~expected:"at least one *.cases file" ~received:"none");
    finish group
  end;
  let seen = Hashtbl.create 4096 in
  List.iter (run_corpus_file seen dir) files

(* ---- the declared interface *)

let here = "kernel_test.ml"
let check group id f = in_case group ~where:here ~id f

(* The table of natives of the specification: name, accepted counts. *)
type counts = Just of int | From of int | Range of int * int

let natives =
  [ (* types, equality, order *)
    ("type", Just 1); ("=", From 1); ("compare", Just 2); ("identical?", Just 2);
    (* numbers *)
    ("+", From 0); ("*", From 0); ("-", From 1); ("/", From 1);
    ("quot", Just 2); ("rem", Just 2); ("mod", Just 2);
    ("<", From 1); ("<=", From 1); (">", From 1); (">=", From 1); ("==", From 1);
    ("double", Just 1); ("numerator", Just 1); ("denominator", Just 1); ("floor", Just 1);
    ("nan?", Just 1); ("infinite?", Just 1); ("parse-number", Just 1);
    (* strings and names *)
    ("str", From 0); ("pr-str", From 0); ("subs", Range (2, 3)); ("index-of", Range (2, 3));
    ("codepoints", Just 1); ("from-codepoints", Just 1); ("symbol", Range (1, 2)); ("keyword", Range (1, 2));
    ("name", Just 1); ("namespace", Just 1); ("gensym", Range (0, 1));
    (* collections *)
    ("list", From 0); ("vector", From 0); ("hash-set", From 0); ("hash-map", From 0);
    ("seq", Just 1); ("first", Just 1); ("rest", Just 1); ("cons", Just 2); ("count", Just 1);
    ("nth", Range (2, 3)); ("get", Range (2, 3)); ("contains?", Just 2); ("assoc", From 3);
    ("dissoc", From 1); ("conj", From 1); ("disj", From 1); ("keys", Just 1); ("vals", Just 1);
    ("peek", Just 1); ("pop", Just 1); ("subvec", Range (2, 3)); ("vec", Just 1);
    ("reduce", Range (2, 3)); ("sort", Range (1, 2)); ("apply", From 2);
    (* errors and metadata *)
    ("error", Range (3, 4)); ("ex-info", Range (2, 3)); ("ex-message", Just 1); ("ex-data", Just 1);
    ("ex-category", Just 1); ("ex-cause", Just 1); ("ex-location", Just 1); ("ex-trace", Just 1);
    ("meta", Just 1); ("with-meta", Just 2); ("macroexpand-1", Just 1); ("macroexpand", Just 1) ]

(* Far above every count of the table. *)
let probed_counts = 32

(* The counts a declaration accepts, as text, so that two ways of declaring
   the same counts are equal. *)
let describe_counts accepts =
  let small = List.filter accepts (List.init probed_counts Fun.id) in
  String.concat "," (List.map string_of_int small) ^ if accepts max_int then ",..." else ""

let accepted_by_table counts n =
  match counts with Just k -> n = k | From k -> n >= k | Range (a, b) -> n >= a && n <= b

let accepted_by_declaration arities n =
  List.exists (function E.Exactly k -> n = k | E.At_least k -> n >= k) arities

let interface_checks () =
  let g = new_group "interface" in
  let declared () = Sexp_kernel.interface.E.natives in
  check g "namespace" (fun () ->
      expect_text "namespace" ~expected:"sexp-lang.kernel" ~received:Sexp_kernel.interface.E.namespace);
  List.iter
    (fun (name, counts) ->
       check g ("native " ^ name) (fun () ->
           match List.filter (fun (d : E.native_definition) -> d.E.name = name) (declared ()) with
           | [ d ] ->
             expect_text "accepted argument counts"
               ~expected:(describe_counts (accepted_by_table counts))
               ~received:(describe_counts (accepted_by_declaration d.E.arities))
           | found ->
             fail "declarations of this native" ~expected:"exactly one"
               ~received:(string_of_int (List.length found))))
    natives;
  check g "no other native" (fun () ->
      let extra =
        List.filter_map
          (fun (d : E.native_definition) -> if List.mem_assoc d.E.name natives then None else Some d.E.name)
          (declared ())
      in
      expect_text "natives outside the table" ~expected:"" ~received:(String.concat " " extra));
  check g "an evaluation accepts the interface" (fun () ->
      let host = { E.resolver = resolver ""; interfaces = [ Sexp_kernel.interface ] } in
      ignore (E.create (ample ()) ~namespace:root_namespace host));
  finish g

(* ---- limits inside long-running natives *)

let fixture name arities call : E.native_definition = { E.name; arities; call }

let large = 1_000_000

(* [(big)] is a vector of [large] integers in descending order; [(big-strings)]
   a list of 4,000 strings of 64 KiB. Both are built once, outside every
   budget, so that only the native under test works or allocates. *)
let big =
  lazy
    (V.Vector
       ( V.Vector.of_list (ample ()) (List.init large (fun i -> V.Number (N.of_int (large - i)))),
         V.no_annotation ))

let big_strings =
  lazy
    (let s = V.String (String.make 65_536 'a') in
     V.List (List.init 4_000 (fun _ -> s), V.no_annotation))

let limit_fixtures =
  { E.namespace = fixture_namespace;
    natives =
      [ fixture "big" [ E.Exactly 0 ] (fun _ _ -> Lazy.force big);
        fixture "big-strings" [ E.Exactly 0 ] (fun _ _ -> Lazy.force big_strings) ] }

let limit_requires = " (:require [test.host :refer [big big-strings]])"

let evaluate_large settings expression =
  ignore (Lazy.force big);
  ignore (Lazy.force big_strings);
  evaluate ~settings ~fixtures:[ limit_fixtures ] ~requires:limit_requires
    (Printf.sprintf "(def result %s)" expression)

(* The limit must be reached inside the native: with the same limits, the case
   without the native under test ends with a value. The [finally] would turn
   the outcome into an error if it ran, and the [catch] into a value. *)
let limit_check g id settings ~control expression expected =
  check g id (fun () ->
      let without = evaluate_large settings control in
      if not (String.starts_with ~prefix:"value " without.headline) then
        fail "control under the same limits" ~expected:"a value" ~received:(full without);
      let r = evaluate_large settings expression in
      expect_text "outcome" ~expected ~received:r.headline;
      let guarded =
        evaluate_large settings
          (Printf.sprintf "(try %s (catch :default e :caught) (finally (quot 1 0)))" expression)
      in
      expect_text "outcome inside try" ~expected ~received:guarded.headline)

let limit_checks () =
  let g = new_group "limits" in
  (* Each reading of the clock adds one millisecond: a native that ticks in its
     loop over a million items checks far more than 200 times. *)
  let timed = { defaults with time_ms = 200.; clock_step_ms = 1. } in
  let control = "(count (big))" in
  List.iter
    (fun (id, expression) -> limit_check g id timed ~control expression "limit time")
    [ ("time in reduce", "(reduce + 0 (big))");
      ("time in reduce without an initial value", "(reduce + (big))");
      ("time in reduce with a closure", "(reduce (fn* [a x] x) 0 (big))");
      ("time in sort", "(sort (big))");
      ("time in sort with a comparator", "(sort (fn* [a b] (- a b)) (big))");
      ("time in str", "(str (big))");
      ("time in apply", "(apply + (big))") ];
  check g "an endless macroexpand" (fun () ->
      let r =
        evaluate ~settings:timed
          "(def ^:macro e (fn* [] (quote (e))))\n(def result (macroexpand (quote (e))))"
      in
      (* Which limit ends an endless expansion is unspecified. *)
      if not (String.starts_with ~prefix:"limit " r.headline) then
        fail "outcome" ~expected:"a limit" ~received:(full r));
  let small mib = { defaults with memory_bytes = mib *. mebibyte } in
  limit_check g "memory in reduce" (small 4.) ~control "(reduce conj [] (big))" "limit memory";
  limit_check g "memory in sort" (small 4.) ~control "(sort (big))" "limit memory";
  limit_check g "memory in str" (small 32.) ~control:"(count (big-strings))" "(apply str (big-strings))"
    "limit memory";
  limit_check g "memory in pr-str" (small 32.) ~control:"(count (big-strings))" "(pr-str (big-strings))"
    "limit memory";
  finish g

(* ---- determinism *)

let determinism_checks () =
  let g = new_group "determinism" in
  List.iteri
    (fun i body ->
       check g (Printf.sprintf "source %d" (i + 1)) (fun () ->
           let first = evaluate body in
           let second = evaluate body in
           expect_text "two fresh evaluations" ~expected:(full first) ~received:(full second)))
    [ "(def result [(gensym) (gensym \"a\") (syntax-quote [x# x#]) (gensym)])";
      "(def result (keys (hash-map \"b\" 1 :z 2 [3] 4 nil 5 2/3 6 1.5 7)))";
      "(def result (str (hash-set #{2 1} {:b 1 :a 2} \"x\" :x (quote x))))";
      "(def result (reduce conj [] (hash-set 9 3 7 1 5)))";
      "(def result (sort (fn* [a b] 0) (hash-set :c :a :b)))";
      "(def result (apply vector (hash-map :b 2 :a 1)))";
      "(def f (fn* f [x] (do (quot x 0) 1)))\n(def result (try (f 1) (catch :arithmetic e [(ex-trace e) (ex-location e)])))";
      "(def result (compare (fn* f [] 1) 1))";
      "(def ^:macro m (fn* [] (list (quote quote) (gensym))))\n(def result [(m) (m) (macroexpand (quote (m)))])" ];
  finish g

(* ---- host values *)

type V.Opaque.payload += Box of int
type E.Capability.resource += Test_resource

let boxed = function Box n -> n | _ -> invalid_arg "not a box"

let box_kind name ordered =
  V.Opaque.kind ~name
    ~print:(fun p -> string_of_int (boxed p))
    ~equal:(fun a b -> boxed a = boxed b)
    ~compare:(if ordered then Some (fun a b -> Int.compare (boxed a) (boxed b)) else None)

let value_fixtures =
  let unordered = box_kind "test.host/box" false and ordered = box_kind "test.host/obox" true in
  let maker name kind =
    fixture name [ E.Exactly 1 ] (fun _ args ->
        match args with
        | [ V.Number (N.Integer i) ] ->
          (match N.Integer.to_int i with
           | Some n -> V.Opaque.make kind (Box n)
           | None -> invalid_arg name)
        | _ -> invalid_arg name)
  in
  { E.namespace = fixture_namespace;
    natives =
      [ maker "box" unordered;
        maker "obox" ordered;
        fixture "cap" [ E.Exactly 0 ] (fun _ _ ->
            E.Capability.value (E.Capability.create ~name:"c" Test_resource)) ] }

let host_value_checks () =
  let g = new_group "host values" in
  let ends (id, expression, expected) =
    check g id (fun () ->
        let r =
          evaluate ~fixtures:[ value_fixtures ] ~requires:" (:require [test.host :refer [box obox cap]])"
            (Printf.sprintf "(def result %s)" expression)
        in
        expect_text expression ~expected ~received:r.headline)
  in
  List.iter ends
    [ ("type of an opaque value", "(type (box 1))", "value :test.host/box");
      ("type of a capability", "(type (cap))", "value :capability");
      ("equal by the host", "(= (box 1) (box 1))", "value true");
      ("unequal by the host", "(= (box 1) (box 2))", "value false");
      ("equal across types", "(= (box 1) (obox 1))", "value false");
      ("identical to itself", "(let* [b (box 1) c (cap)] [(identical? b b) (identical? c c)])", "value [true true]");
      ("identical to data", "(identical? (box 1) 1)", "value false");
      ("identical is identity", "[(identical? (box 1) (box 1)) (identical? (obox 1) (obox 1))]", "value [false false]");
      ("identical capabilities made twice", "(identical? (cap) (cap))", "value false");
      ("str", "(str (box 1))", "value \"#<test.host/box 1>\"");
      ("pr-str", "(pr-str (box 1) (cap))", "value \"#<test.host/box 1> #<capability c>\"");
      ("compare ordered", "(compare (obox 1) (obox 2))", "value -1");
      ("ordered after sets", "(compare #{} (obox 1))", "value -1");
      ("sort ordered", "(sort [(obox 2) (obox 1) 3])", "value (3 #<test.host/obox 1> #<test.host/obox 2>)");
      ("compare unordered", "(compare (box 1) 1)", "error :not-orderable not orderable: #<test.host/box 1>");
      ("unordered key", "(hash-map (box 1) 1)", "error :not-orderable not orderable: #<test.host/box 1>");
      ("type name in a type error", "(count (box 1))",
       "error :type count: argument 1: expected a collection or a string, got test.host/box");
      ("capability in a type error", "(+ 1 (cap))", "error :type +: argument 2: expected a number, got capability");
      ("not a name", "(name (box 1))", "error :type name: argument 1: expected a name, got test.host/box");
      ("no metadata", "(meta (box 1))", "value nil");
      ("no metadata to replace", "(with-meta (box 1) {})",
       "error :type with-meta: argument 1: expected a symbol or a collection, got test.host/box") ];
  finish g

(* ---- entry *)

(* A group that fails outside its cases fails alone. *)
let guarded name checks =
  try checks () with
  | e ->
    let group = new_group name in
    in_case group ~where:here ~id:name (fun () -> raise e);
    finish group

let () =
  let dir = if Array.length Sys.argv > 1 then Sys.argv.(1) else "tests/corpus/kernel" in
  run_corpus dir;
  guarded "interface" interface_checks;
  guarded "limits" limit_checks;
  guarded "determinism" determinism_checks;
  guarded "host values" host_value_checks;
  if !problems > 0 then begin
    Printf.printf "%d failures in %d groups\n%!" !problems !failed_groups;
    exit 1
  end
