(* Acceptance tests of the values, the canonical order and the canonical
   printer of the common language (SEXP-LANG-ADR-0001, milestone M0004).

   Every expected result below comes from the interfaces [sexp_value.mli] and
   [sexp_printer.mli] and from the step 1 specification, never from the output
   of an implementation. Values are built with constructors, [Sexp_number]
   and the [Vector], [Map] and [Set] modules: the reader is tested elsewhere.

   Output: one [PASS <group> (<count> cases)] line per group that passes; each
   failure on its own [FAIL] line with what was checked, what was expected and
   what was received. A failure never stops the run, and an exception that
   escapes a group fails that group only. *)

module B = Sexp_budget
module N = Sexp_number
module V = Sexp_value
module P = Sexp_printer

(* ------------------------------------------------------------------ *)
(* Harness                                                             *)
(* ------------------------------------------------------------------ *)

type group = { group_name : string; mutable cases : int; mutable failed : int }

let exn_text = function
  | V.Not_orderable _ -> "exception Not_orderable"
  | B.Exhausted B.Time -> "exception Exhausted Time"
  | B.Exhausted B.Memory -> "exception Exhausted Memory"
  | B.Exhausted B.Depth -> "exception Exhausted Depth"
  | e -> "exception " ^ Printexc.to_string e

let fail g what expected received =
  g.failed <- g.failed + 1;
  Printf.printf "FAIL %s: %s: expected %s, received %s\n%!" g.group_name what expected received

(* The ample budget of the brief: the process clock, 60 s, 1 GiB, depth 10,000. *)
let ample () =
  B.start ~now:Sys.time ~time_ms:60_000.0 ~memory_bytes:1073741824.0 ~max_depth:10_000

(* The budget of the running group, for building values and for checks that
   are not expected to raise. Checks expected to raise take a budget of their
   own, so that an unbalanced depth counter cannot disturb later checks. *)
let shared = ref None

let bud () =
  match !shared with
  | Some b -> b
  | None ->
      let b = ample () in
      shared := Some b;
      b

(* [check g what show expected thunk]: [thunk ()] must return [expected].
   Only used with results made of booleans, integers and strings. *)
let check g what show expected thunk =
  g.cases <- g.cases + 1;
  match thunk () with
  | r -> if r <> expected then fail g what (show expected) (show r)
  | exception e -> fail g what (show expected) (exn_text e)

let show_bool = string_of_bool
let show_int = string_of_int
let show_string s = Printf.sprintf "%S" s
let show_unit () = "()"

let show_int_list l =
  let n = List.length l in
  if n <= 12 then "[" ^ String.concat "; " (List.map string_of_int l) ^ "]"
  else
    let rec take k = function x :: r when k > 0 -> x :: take (k - 1) r | _ -> [] in
    Printf.sprintf "[%s; ... (%d items)]" (String.concat "; " (List.map string_of_int (take 12 l))) n

let check_bool g what expected thunk = check g what show_bool expected thunk
let check_int g what expected thunk = check g what show_int expected thunk
let check_string g what expected thunk = check g what show_string expected thunk

let is_nan_value = function V.Number (N.Double x) -> Float.is_nan x | _ -> false

(* [thunk ()] must raise [Not_orderable] carrying the NaN itself. *)
let check_not_orderable g what thunk =
  g.cases <- g.cases + 1;
  match thunk () with
  | _ -> fail g what "exception Not_orderable (the NaN)" "a result"
  | exception V.Not_orderable v ->
      if not (is_nan_value v) then
        fail g what "exception Not_orderable carrying the NaN itself"
          "exception Not_orderable carrying another value"
  | exception e -> fail g what "exception Not_orderable (the NaN)" (exn_text e)

let check_invalid g what thunk =
  g.cases <- g.cases + 1;
  match thunk () with
  | _ -> fail g what "exception Invalid_argument" "a result"
  | exception Invalid_argument _ -> ()
  | exception e -> fail g what "exception Invalid_argument" (exn_text e)

let run_group name f =
  let g = { group_name = name; cases = 0; failed = 0 } in
  shared := None;
  (try f g with e -> fail g "the whole group" "no escaping exception" (exn_text e));
  shared := None;
  if g.failed = 0 then (
    Printf.printf "PASS %s (%d cases)\n%!" name g.cases;
    true)
  else (
    Printf.printf "FAIL %s (%d failures in %d cases)\n%!" name g.failed g.cases;
    false)

let sign c = if c < 0 then -1 else if c > 0 then 1 else 0

(* ------------------------------------------------------------------ *)
(* Building values                                                     *)
(* ------------------------------------------------------------------ *)

let int i = V.Number (N.of_int i)

let big_integer s =
  match N.Integer.of_decimal (bud ()) s with
  | Some i -> i
  | None -> failwith ("test bug: not a decimal integer: " ^ s)

let big s = V.Number (N.integer (big_integer s))
let ratio n d = V.Number (N.ratio (bud ()) (N.Integer.of_int n) (N.Integer.of_int d))
let big_ratio n d = V.Number (N.ratio (bud ()) (big_integer n) (big_integer d))
let dbl x = V.Number (N.double x)
let nan_value () = dbl Float.nan
let str s = V.String s
let kw ?ns name = V.Keyword { V.namespace = ns; name }
let sym ?ns name = V.Symbol ({ V.namespace = ns; name }, V.no_annotation)
let list l = V.List (l, V.no_annotation)
let vector_of l = V.Vector.of_list (bud ()) l
let vec l = V.Vector (vector_of l, V.no_annotation)
let map_of kvs = List.fold_left (fun m (k, v) -> V.Map.add (bud ()) k v m) V.Map.empty kvs
let map kvs = V.Map (map_of kvs, V.no_annotation)
let set_of l = List.fold_left (fun s x -> V.Set.add (bud ()) x s) V.Set.empty l
let set l = V.Set (set_of l, V.no_annotation)
let pow10 n = "1" ^ String.make n '0'

(* A description for failure messages only; never an expected value. *)
let rec describe v =
  let b = bud () in
  let name n = match n.V.namespace with None -> n.V.name | Some ns -> ns ^ "/" ^ n.V.name in
  let items l = String.concat " " (List.map describe l) in
  match v with
  | V.Nil -> "nil"
  | V.Bool x -> string_of_bool x
  | V.Number (N.Integer i) -> N.Integer.to_decimal b i
  | V.Number (N.Ratio (n, d)) -> N.Integer.to_decimal b n ^ "/" ^ N.Integer.to_decimal b d
  | V.Number (N.Double x) -> Printf.sprintf "<double %h>" x
  | V.String s -> Printf.sprintf "%S" s
  | V.Keyword n -> ":" ^ name n
  | V.Symbol (n, _) -> name n
  | V.List (l, _) -> "(" ^ items l ^ ")"
  | V.Vector (x, _) -> "[" ^ items (V.Vector.to_list b x) ^ "]"
  | V.Map (m, _) ->
      "{" ^ String.concat " " (List.map (fun (k, x) -> describe k ^ " " ^ describe x) (V.Map.bindings b m)) ^ "}"
  | V.Set (s, _) -> "#{" ^ items (V.Set.elements b s) ^ "}"
  | V.Function _ -> "<function>"
  | V.Error e -> "<error " ^ e.V.message ^ ">"
  | V.Opaque o -> "<opaque " ^ V.Opaque.text o ^ ">"

let describe v =
  let d = try describe v with e -> "<undescribable: " ^ exn_text e ^ ">" in
  if String.length d > 120 then String.sub d 0 117 ^ "..." else d

(* Strict structural identity, for the test's own use: unlike [equal], it
   tells a list from a vector. Numbers are compared by representation. *)
let rec identical x y =
  let b = bud () in
  let all2 l1 l2 = List.length l1 = List.length l2 && List.for_all2 identical l1 l2 in
  match (x, y) with
  | V.Nil, V.Nil -> true
  | V.Bool a, V.Bool c -> a = c
  | V.Number (N.Integer a), V.Number (N.Integer c) -> N.Integer.equal a c
  | V.Number (N.Ratio (a, d)), V.Number (N.Ratio (c, e)) -> N.Integer.equal a c && N.Integer.equal d e
  | V.Number (N.Double a), V.Number (N.Double c) -> Int64.equal (Int64.bits_of_float a) (Int64.bits_of_float c)
  | V.String a, V.String c -> String.equal a c
  | V.Keyword a, V.Keyword c -> a = c
  | V.Symbol (a, _), V.Symbol (c, _) -> a = c
  | V.List (a, _), V.List (c, _) -> all2 a c
  | V.Vector (a, _), V.Vector (c, _) -> all2 (V.Vector.to_list b a) (V.Vector.to_list b c)
  | V.Map (a, _), V.Map (c, _) ->
      let la = V.Map.bindings b a and lc = V.Map.bindings b c in
      List.length la = List.length lc
      && List.for_all2 (fun (k1, v1) (k2, v2) -> identical k1 k2 && identical v1 v2) la lc
  | V.Set (a, _), V.Set (c, _) -> all2 (V.Set.elements b a) (V.Set.elements b c)
  | _ -> false

let to_int = function
  | V.Number (N.Integer i) -> ( match N.Integer.to_int i with Some k -> k | None -> min_int)
  | _ -> min_int

(* The test's own pseudo-random numbers: a 31-bit linear congruential
   generator, of which the 15 high bits are used. *)
let lcg_state = ref 1

let seed s = lcg_state := s land 0x7fffffff

let next () =
  lcg_state := ((!lcg_state * 1103515245) + 12345) land 0x7fffffff;
  !lcg_state lsr 16

let pick n = ((next () lsl 15) lor next ()) mod n

let shuffle a =
  let a = Array.copy a in
  for i = Array.length a - 1 downto 1 do
    let j = pick (i + 1) in
    let t = a.(i) in
    a.(i) <- a.(j);
    a.(j) <- t
  done;
  a

let location line = { V.source = "test"; line; column = 1 }

(* ------------------------------------------------------------------ *)
(* 1. Equality                                                         *)
(* ------------------------------------------------------------------ *)

(* [x] and [y] are orderable and equal: [equal] is true and [compare] is 0,
   both ways. *)
let same g what x y =
  let what = Printf.sprintf "%s: %s and %s" what (describe x) (describe y) in
  check_bool g ("equal, " ^ what) true (fun () -> V.equal (bud ()) x y);
  check_bool g ("equal reversed, " ^ what) true (fun () -> V.equal (bud ()) y x);
  check_int g ("compare, " ^ what) 0 (fun () -> sign (V.compare (bud ()) x y));
  check_int g ("compare reversed, " ^ what) 0 (fun () -> sign (V.compare (bud ()) y x))

(* [x] and [y] are orderable and different: [equal] is false and [compare]
   is not 0, both ways. *)
let differ g what x y =
  let what = Printf.sprintf "%s: %s and %s" what (describe x) (describe y) in
  check_bool g ("equal, " ^ what) false (fun () -> V.equal (bud ()) x y);
  check_bool g ("equal reversed, " ^ what) false (fun () -> V.equal (bud ()) y x);
  check_bool g ("compare is not 0, " ^ what) true (fun () -> V.compare (bud ()) x y <> 0);
  check_bool g ("compare reversed is not 0, " ^ what) true (fun () -> V.compare (bud ()) y x <> 0)

(* [equal] only: at least one side holds a NaN, so [compare] would raise. *)
let never_equal g what x y =
  let what = Printf.sprintf "%s: %s and %s" what (describe x) (describe y) in
  check_bool g ("equal, " ^ what) false (fun () -> V.equal (bud ()) x y);
  check_bool g ("equal reversed, " ^ what) false (fun () -> V.equal (bud ()) y x)

let equality g =
  (* Every pair of kinds. Indexes 6 and 7 are the list and the vector: the
     only two kinds that can be equal to each other. *)
  let a = sym "a" in
  let kinds_empty () =
    [| V.Nil; V.Bool false; int 0; str ""; kw "a"; sym "a"; list []; vec []; map []; set [] |]
  in
  let kinds_full () =
    [| V.Nil; V.Bool true; int 1; str "a"; kw "a"; sym "a"; list [ a ]; vec [ a ]; map [ (a, a) ]; set [ a ] |]
  in
  List.iter
    (fun (label, make) ->
      (* Two separate constructions, so that no pair is physically shared. *)
      let xs = make () and ys = make () in
      Array.iteri
        (fun i x ->
          Array.iteri
            (fun j y ->
              let what = Printf.sprintf "kinds (%s) %d and %d" label i j in
              if i = j || (i = 6 && j = 7) || (i = 7 && j = 6) then same g what x y else differ g what x y)
            ys)
        xs)
    [ ("empty", kinds_empty); ("one item", kinds_full) ];
  (* Look-alikes of different kinds. *)
  differ g "string and nil" (str "nil") V.Nil;
  differ g "symbol named nil and nil" (sym "nil") V.Nil;
  differ g "string and boolean" (str "true") (V.Bool true);
  differ g "string and number" (str "1") (int 1);
  differ g "string and keyword" (str ":a") (kw "a");
  differ g "string and symbol" (str "a") (sym "a");
  differ g "false and nil" (V.Bool false) V.Nil;
  differ g "zero and false" (int 0) (V.Bool false);
  differ g "zero and nil" (dbl 0.0) V.Nil;
  differ g "map and set" (map [ (int 1, int 1) ]) (set [ int 1 ]);
  differ g "booleans" (V.Bool true) (V.Bool false);
  (* Numbers. *)
  same g "integers" (int 1) (int 1);
  differ g "exact and double" (int 1) (dbl 1.0);
  differ g "exact and double" (ratio 1 2) (dbl 0.5);
  differ g "exact and double" (int 0) (dbl 0.0);
  differ g "exact and double" (int 0) (dbl (-0.0));
  differ g "the two zeros" (dbl 0.0) (dbl (-0.0));
  same g "negative zeros" (dbl (-0.0)) (dbl (-0.0));
  same g "doubles" (dbl 1.0) (dbl 1.0);
  same g "doubles" (dbl 0.1) (dbl 0.1);
  differ g "doubles" (dbl (0.1 +. 0.2)) (dbl 0.3);
  same g "infinities" (dbl infinity) (dbl infinity);
  same g "infinities" (dbl neg_infinity) (dbl neg_infinity);
  differ g "infinities" (dbl infinity) (dbl neg_infinity);
  differ g "exact and double beyond 2^53" (big "9007199254740993") (dbl 9007199254740992.0);
  differ g "exact and double at 2^53" (big "9007199254740992") (dbl 9007199254740992.0);
  same g "big integers" (big "123456789012345678901234567890") (big "123456789012345678901234567890");
  differ g "big integers" (big "123456789012345678901234567890") (big "123456789012345678901234567891");
  differ g "big integers" (big "123456789012345678901234567890") (big "-123456789012345678901234567890");
  same g "integer built two ways" (int 42) (big "0042");
  same g "integer built two ways" (int 4611686018427387903) (big "4611686018427387903");
  same g "integer built two ways" (int (-7)) (big "-7");
  same g "zero built two ways" (int 0) (big "-0");
  same g "ratios built differently" (ratio 2 4) (ratio 1 2);
  same g "ratios built differently" (ratio (-1) 2) (ratio 1 (-2));
  same g "ratios built differently" (ratio (-3) (-6)) (ratio 1 2);
  same g "ratios built differently" (big_ratio (pow10 30) ("3" ^ String.make 30 '0')) (ratio 1 3);
  same g "integral ratio and integer" (ratio 4 2) (int 2);
  same g "integral ratio and integer" (ratio 0 5) (int 0);
  differ g "ratios" (ratio 1 2) (ratio 1 3);
  differ g "ratios" (ratio 1 2) (ratio (-1) 2);
  differ g "ratio and integer" (ratio 1 2) (int 1);
  never_equal g "NaN and itself" (nan_value ()) (nan_value ());
  (let n = nan_value () in
   never_equal g "NaN and itself, one value" n n);
  never_equal g "NaN and a number" (nan_value ()) (int 1);
  never_equal g "NaN and a double" (nan_value ()) (dbl 0.0);
  never_equal g "NaN and nil" (nan_value ()) V.Nil;
  never_equal g "NaN of the other sign and NaN" (dbl (Float.neg Float.nan)) (nan_value ());
  (* Strings: by bytes. *)
  same g "strings" (str "") (str "");
  same g "strings" (str (String.make 1 'a')) (str "a");
  differ g "strings" (str "a") (str "A");
  differ g "strings" (str "a") (str "a\000");
  differ g "strings" (str "a") (str "ab");
  differ g "precomposed and decomposed e acute" (str "\xc3\xa9") (str "e\xcc\x81");
  same g "non-ASCII strings" (str "\xc3\xa9\xf0\x9f\x98\x80") (str "\xc3\xa9\xf0\x9f\x98\x80");
  (* Keywords and symbols. *)
  same g "keywords" (kw "a") (kw "a");
  same g "keywords" (kw ~ns:"a" "b") (kw ~ns:"a" "b");
  differ g "keyword with and without namespace" (kw ~ns:"a" "b") (kw "b");
  differ g "keyword with and without namespace" (kw ~ns:"a" "b") (kw "a");
  differ g "keywords" (kw ~ns:"a" "b") (kw ~ns:"b" "a");
  differ g "keywords" (kw ~ns:"a" "b") (kw ~ns:"a" "c");
  differ g "keywords" (kw ~ns:"a" "b") (kw ~ns:"c" "b");
  differ g "keywords" (kw "a") (kw "b");
  same g "symbols" (sym "a") (sym "a");
  same g "symbols" (sym ~ns:"a" "b") (sym ~ns:"a" "b");
  differ g "symbol with and without namespace" (sym ~ns:"a" "b") (sym "b");
  differ g "symbols" (sym ~ns:"a" "b") (sym ~ns:"b" "a");
  differ g "symbols" (sym "a") (sym "b");
  differ g "symbol and keyword" (sym "a") (kw "a");
  differ g "symbol and keyword" (sym ~ns:"a" "b") (kw ~ns:"a" "b");
  (* Sequences and nesting. *)
  same g "empty list and empty vector" (list []) (vec []);
  same g "list and vector" (list [ int 1; int 2 ]) (vec [ int 1; int 2 ]);
  differ g "order of items" (vec [ int 1; int 2 ]) (vec [ int 2; int 1 ]);
  differ g "prefix" (vec [ int 1; int 2 ]) (vec [ int 1; int 2; int 3 ]);
  differ g "prefix, list and vector" (list [ int 1; int 2 ]) (vec [ int 1; int 2; int 3 ]);
  differ g "list of nil and empty vector" (list [ V.Nil ]) (vec []);
  differ g "list and vector with a different item" (list [ int 1; int 2 ]) (vec [ int 1; dbl 2.0 ]);
  let nested leaf seq1 seq2 =
    seq1 [ int 1; seq2 [ int 2; seq1 [ int 3; map [ (kw "a", set [ leaf ]); (kw "b", seq2 [ leaf; str "x" ]) ] ] ] ]
  in
  same g "nested, built twice" (nested (int 1) vec list) (nested (int 1) vec list);
  same g "nested, lists and vectors swapped at every depth" (nested (int 1) vec list) (nested (int 1) list vec);
  same g "nested, all lists and all vectors" (nested (int 1) list list) (nested (int 1) vec vec);
  differ g "nested, an exact and a double at depth" (nested (int 1) vec list) (nested (dbl 1.0) vec list);
  differ g "nested, the two zeros at depth" (nested (dbl 0.0) vec list) (nested (dbl (-0.0)) list vec);
  (* Maps and sets. *)
  let entries = [ (int 1, str "one"); (kw "a", vec [ int 1 ]); (str "k", V.Nil); (vec [ int 1; int 2 ], set [ int 1 ]); (V.Nil, int 0) ] in
  same g "maps built in opposite orders" (map entries) (map (List.rev entries));
  same g "map and itself" (map entries) (map entries);
  differ g "a different value" (map entries) (map ((int 1, str "ONE") :: List.tl entries));
  differ g "a different key" (map entries) (map ((int 2, str "one") :: List.tl entries));
  differ g "a missing entry" (map entries) (map (List.tl entries));
  differ g "an entry and the empty map" (map [ (V.Nil, V.Nil) ]) (map []);
  differ g "exact and double keys" (map [ (int 1, int 1) ]) (map [ (dbl 1.0, int 1) ]);
  differ g "exact and double values" (map [ (int 1, int 1) ]) (map [ (int 1, dbl 1.0) ]);
  same g "vector key and list key" (map [ (vec [ int 1 ], int 1) ]) (map [ (list [ int 1 ], int 1) ]);
  same g "vector value and list value" (map [ (int 1, vec [ int 1 ]) ]) (map [ (int 1, list [ int 1 ]) ]);
  let items = [ int 3; str "s"; kw "k"; V.Nil; vec [ int 1 ]; int 1; dbl 1.0; V.Bool true ] in
  same g "sets built in opposite orders" (set items) (set (List.rev items));
  same g "set with a repeated item" (set (items @ items)) (set items);
  differ g "a missing item" (set items) (set (List.tl items));
  differ g "exact and double items" (set [ int 1 ]) (set [ dbl 1.0 ]);
  differ g "the two zeros as items" (set [ dbl 0.0 ]) (set [ dbl (-0.0) ]);
  same g "vector item and list item" (set [ vec [ int 1 ] ]) (set [ list [ int 1 ] ]);
  differ g "set and vector" (set [ int 1 ]) (vec [ int 1 ]);
  differ g "map and vector" (map [ (int 1, int 2) ]) (vec [ int 1; int 2 ]);
  (* Annotations take no part in equality or order. *)
  let meta = map_of [ (kw "doc", str "text") ] in
  let ann1 = { V.location = Some (location 1); metadata = None; literal = None } in
  let ann2 = { V.location = Some (location 2); metadata = Some meta; literal = Some [ int 9; int 8 ] } in
  List.iter
    (fun (label, v) ->
      same g (label ^ " with a location and without") (V.annotate ann1 v) v;
      same g (label ^ " with two annotations") (V.annotate ann1 v) (V.annotate ann2 v);
      differ g (label ^ " annotated, and nil") (V.annotate ann2 v) V.Nil)
    [
      ("symbol", sym "a");
      ("list", list [ int 1; sym "a" ]);
      ("vector", vec [ int 1; sym "a" ]);
      ("map", map [ (int 1, sym "a") ]);
      ("set", set [ int 1; sym "a" ]);
    ];
  same g "annotated at depth" (vec [ V.annotate ann2 (sym "a"); V.annotate ann1 (list []) ]) (list [ sym "a"; vec [] ]);
  (* [annotation] and [annotate]. *)
  let location_of v = match (V.annotation v).V.location with Some l -> l.V.line | None -> 0 in
  let plain v =
    let a = V.annotation v in
    a.V.location = None && a.V.metadata = None && a.V.literal = None
  in
  List.iter
    (fun (label, v) ->
      check_bool g ("a new " ^ label ^ " has no annotation") true (fun () -> plain v);
      check_int g ("annotate then annotation, " ^ label) 2 (fun () -> location_of (V.annotate ann2 v));
      check_bool g ("annotate keeps the literal, " ^ label) true (fun () ->
          match (V.annotation (V.annotate ann2 v)).V.literal with
          | Some [ x; y ] -> to_int x = 9 && to_int y = 8
          | _ -> false);
      check_bool g ("annotate keeps the metadata, " ^ label) true (fun () ->
          match (V.annotation (V.annotate ann2 v)).V.metadata with
          | Some m -> V.Map.cardinal m = 1
          | None -> false);
      check_int g ("annotate replaces, " ^ label) 1 (fun () -> location_of (V.annotate ann1 (V.annotate ann2 v)));
      check_bool g ("annotate leaves the original alone, " ^ label) true (fun () ->
          ignore (V.annotate ann2 v);
          plain v))
    [ ("symbol", sym "a"); ("list", list []); ("vector", vec []); ("map", map []); ("set", set []) ];
  List.iter
    (fun (label, v) ->
      check_bool g ("annotate returns " ^ label ^ " unchanged, without annotation") true (fun () ->
          let w = V.annotate ann2 v in
          identical v w && plain w))
    [ ("nil", V.Nil); ("a boolean", V.Bool true); ("a number", int 1); ("a string", str "a"); ("a keyword", kw "a") ];
  (* A value that holds a NaN, at any depth, is equal to nothing. *)
  List.iter
    (fun (label, make) ->
      let v = make () in
      never_equal g (label ^ " and itself, one value") v v;
      never_equal g (label ^ " and itself, built twice") v (make ());
      never_equal g (label ^ " and nil") v V.Nil)
    [
      ("list of a NaN", fun () -> list [ nan_value () ]);
      ("vector of a NaN", fun () -> vec [ int 1; nan_value () ]);
      ("map with a NaN value", fun () -> map [ (int 1, nan_value ()) ]);
      ("NaN at depth 5", fun () -> vec [ list [ vec [ list [ vec [ nan_value () ] ] ] ] ]);
      ( "NaN in a map value at depth",
        fun () -> vec [ int 1; list [ int 2; map [ (kw "k", list [ int 3; vec [ nan_value () ] ]) ] ] ] );
    ];
  never_equal g "list of a NaN and vector of a NaN" (list [ nan_value () ]) (vec [ nan_value () ]);
  (* A NaN in an annotation is outside the value: the annotation takes no
     part in equality or order. *)
  let nan_meta = { V.location = None; metadata = Some (map_of [ (kw "k", nan_value ()) ]); literal = Some [ nan_value () ] } in
  same g "symbol whose annotation holds a NaN" (V.annotate nan_meta (sym "a")) (sym "a");
  check g "check_orderable, vector whose annotation holds a NaN" show_unit () (fun () ->
      V.check_orderable (bud ()) (V.annotate nan_meta (vec [ int 1 ])))

(* ------------------------------------------------------------------ *)
(* 2. Canonical order: the ladder                                      *)
(* ------------------------------------------------------------------ *)

(* Distinct values, written by hand in strictly increasing canonical order.
   Each block justifies its order from the rules of [sexp_value.mli]. *)
let ladder () =
  let i = int and d = dbl in
  [
    (* Rank 1: nil. *)
    V.Nil;
    (* Rank 2: booleans, false then true. *)
    V.Bool false;
    V.Bool true;
    (* Rank 3: numbers by mathematical value, exact numbers and doubles
       together. -Inf is below every number, even an integer far below the
       finite doubles: -10^400 < -max_float (about -1.8e308) < -10^29. *)
    d neg_infinity;
    big ("-" ^ pow10 400);
    d (-.max_float);
    big ("-" ^ pow10 29);
    (* Around -2^53: -(2^53 + 1) is no double; at -2^53 the values tie and
       the exact comes first. *)
    big "-9007199254740993";
    big "-9007199254740992";
    d (-9007199254740992.0);
    i (-2);
    (* -3/2 = -1.5: a tie, the exact first. *)
    ratio (-3) 2;
    d (-1.5);
    i (-1);
    d (-1.0);
    ratio (-1) 2;
    d (-0.5);
    (* The double nearest to 1/3 is 0.333333333333333314829616256247...,
       below 1/3; so -1/3 < -0.3333333333333333. *)
    ratio (-1) 3;
    d (-0.3333333333333333);
    big_ratio "-1" (pow10 30);
    (* The smallest negative double, about -4.9e-324, is above -10^-30. *)
    d (-5e-324);
    (* The three zeros: the exact first, then -0.0 before 0.0. *)
    i 0;
    d (-0.0);
    d 0.0;
    d 5e-324;
    big_ratio "1" (pow10 30);
    d 0.3333333333333333;
    ratio 1 3;
    ratio 1 2;
    d 0.5;
    (* The double nearest to 2/3 is 0.66666666666666662965923251249478198587894439697265625,
       below 2/3. *)
    d 0.6666666666666666;
    ratio 2 3;
    d 0.9999999999999999;
    i 1;
    d 1.0;
    d 1.0000000000000002;
    ratio 3 2;
    d 1.5;
    i 2;
    d 2.0;
    ratio 7 3;
    i 10;
    (* 2^53 - 1, then 2^53 exact before 2^53 as a double, then 2^53 + 1, which
       no double holds, then 2^53 + 2 exact before its double. *)
    big "9007199254740991";
    big "9007199254740992";
    d 9007199254740992.0;
    big "9007199254740993";
    big "9007199254740994";
    d 9007199254740994.0;
    (* The double written 1e23 is exactly 99999999999999991611392: one below
       it, the equal integer (exact first), the double, then 10^23. *)
    big "99999999999999991611391";
    big "99999999999999991611392";
    d 1e23;
    big (pow10 23);
    (* The double written 1e29 is exactly 99999999999999991433150857216,
       below the integer 10^29. *)
    d 1e29;
    big (pow10 29);
    d max_float;
    (* An integer beyond every finite double is still below +Inf. *)
    big (pow10 400);
    d infinity;
    (* Rank 4: strings by UTF-8 bytes. The empty string is a prefix of all;
       "Z" (0x5A) < "a" (0x61); a strict prefix comes first ("Z" < "Za",
       "a" < "a\000" < "aa" < "ab"); decomposed e acute starts with 'e'
       (0x65), so it sorts among ASCII letters, after "e" as its extension;
       U+007F (0x7F) is the last one-byte string; then two-byte sequences
       (precomposed e acute C3 A9 < y diaeresis C3 BF), three bytes (euro
       sign E2 82 AC < U+FFFF EF BF BF), four bytes (emoji F0 9F 98 80). *)
    str "";
    str "\000";
    str " ";
    str "1";
    str "A";
    str "Z";
    str "Za";
    str "a";
    str "a\000";
    str "aa";
    str "ab";
    str "b";
    str "e";
    str "e\xcc\x81";
    str "nil";
    str "z";
    str "\x7f";
    str "\xc3\xa9";
    str "\xc3\xbf";
    str "\xe2\x82\xac";
    str "\xef\xbf\xbf";
    str "\xf0\x9f\x98\x80";
    (* Rank 5: keywords. Those without a namespace first, by name bytes
       (":A" < ":a" < ":ab" < ":b" < ":z"). Then by namespace bytes, then
       name bytes: namespace "a" (names "a" < "b" < "z"), then namespace
       "a-b", which extends "a" and so follows every ":a/..." -- comparing
       the printed texts would wrongly put ":a-b/a" before ":a/a" because
       '-' (0x2D) < '/' (0x2F) -- then "ab", then "b"; ":z" without a
       namespace is before ":a/a". *)
    kw "A";
    kw "a";
    kw "ab";
    kw "b";
    kw "z";
    kw ~ns:"A" "z";
    kw ~ns:"a" "a";
    kw ~ns:"a" "b";
    kw ~ns:"a" "z";
    kw ~ns:"a-b" "a";
    kw ~ns:"ab" "a";
    kw ~ns:"b" "a";
    kw ~ns:"b" "aa";
    (* Rank 6: symbols, as keywords; every symbol is after every keyword. *)
    sym "A";
    sym "a";
    sym "ab";
    sym "b";
    sym "z";
    sym ~ns:"A" "z";
    sym ~ns:"a" "a";
    sym ~ns:"a" "b";
    sym ~ns:"a" "z";
    sym ~ns:"a-b" "a";
    sym ~ns:"ab" "a";
    sym ~ns:"b" "a";
    (* Rank 7: lists and vectors, one rank, interleaved here. Item by item
       with the full order on items, a strict prefix first: the empty
       sequence; first item nil (then longer: second item nil < 1); first
       item false; first item 1 (alone, then second items 1 < 1.0 < 2, and
       [1 2] before its extension (1 2 3)); first item 1.0, after every
       sequence starting with 1; then 2; then by rank of the first item:
       string, keyword, symbol, sequence (the empty list, then its
       extension, then ([1])), map, set. *)
    list [];
    vec [ V.Nil ];
    list [ V.Nil; V.Nil ];
    vec [ V.Nil; i 1 ];
    list [ V.Bool false ];
    vec [ i 1 ];
    list [ i 1; i 1 ];
    vec [ i 1; d 1.0 ];
    list [ i 1; i 2 ];
    vec [ i 1; i 2; i 3 ];
    list [ d 1.0 ];
    vec [ i 2 ];
    list [ str "a" ];
    vec [ kw "a" ];
    list [ sym "a" ];
    vec [ list [] ];
    list [ vec []; list [] ];
    vec [ list [ i 1 ] ];
    list [ map [] ];
    vec [ set [] ];
    (* Rank 8: maps, entry by entry in canonical order, the key then the
       value, a strict prefix first. The empty map; first key nil; first
       key 1: value 1 (alone, then with a second entry), value 2 (alone,
       then extended), value "a" (a string is after every number); first
       key 1.0, after every map whose first key is 1 whatever the values;
       {1.0 nil 2 nil} extends {1.0 nil}; first key 2; first key :a: value 1
       (alone, then extended), value 2; first key :b; then keys of the
       sequence, map and set ranks. Note that {1 1, 2 1} is before {1 2}:
       the first entries have the same key and 1 < 2 decides. *)
    map [];
    map [ (V.Nil, i 9) ];
    map [ (i 1, i 1) ];
    map [ (i 1, i 1); (i 2, i 1) ];
    map [ (i 1, i 2) ];
    map [ (i 1, i 2); (i 2, i 0) ];
    map [ (i 1, str "a") ];
    map [ (d 1.0, V.Nil) ];
    map [ (d 1.0, V.Nil); (i 2, V.Nil) ];
    map [ (i 2, V.Nil) ];
    map [ (kw "a", i 1) ];
    map [ (kw "b", i 2); (kw "a", i 1) ];
    map [ (kw "a", i 2) ];
    map [ (kw "b", i 0) ];
    map [ (vec [ i 1 ], i 1) ];
    map [ (map [], V.Nil) ];
    map [ (set [], V.Nil) ];
    (* Rank 9: sets, item by item in canonical order, a strict prefix first.
       #{nil 1} is before #{1} (nil < 1 on the first item); #{1 2 3} is
       before #{1 3} (2 < 3 on the second item); #{1 1.0} is #{1} extended
       by 1.0 and is before #{1 2}; then first items of later ranks. *)
    set [];
    set [ V.Nil ];
    set [ i 1; V.Nil ];
    set [ i 1 ];
    set [ d 1.0; i 1 ];
    set [ i 2; i 1 ];
    set [ i 3; i 2; i 1 ];
    set [ i 3; i 1 ];
    set [ d 1.0 ];
    set [ i 2 ];
    set [ str "a" ];
    set [ kw "a" ];
    set [ sym "a" ];
    set [ vec [ i 1 ] ];
    set [ map [] ];
    set [ set [] ];
  ]

let canonical_order g =
  let values = Array.of_list (ladder ()) in
  let n = Array.length values in
  check_bool g "the ladder has at least 80 values" true (fun () -> n >= 80);
  let labels = Array.map describe values in
  Array.iteri
    (fun i v -> check g (Printf.sprintf "check_orderable, ladder %d: %s" i labels.(i)) show_unit () (fun () -> V.check_orderable (bud ()) v))
    values;
  for i = 0 to n - 1 do
    for j = 0 to n - 1 do
      let what = Printf.sprintf "ladder %d: %s, and %d: %s" i labels.(i) j labels.(j) in
      check_int g ("sign of compare, " ^ what) (sign (i - j)) (fun () -> sign (V.compare (bud ()) values.(i) values.(j)));
      check_bool g ("equal, " ^ what) (i = j) (fun () -> V.equal (bud ()) values.(i) values.(j))
    done
  done;
  (* A list and the vector of the same items hold the same place: the twin
     of each sequence of the ladder compares like it with every value. *)
  Array.iteri
    (fun i v ->
      let twin =
        match v with
        | V.List (l, _) -> Some (vec l)
        | V.Vector (x, _) -> Some (list (V.Vector.to_list (bud ()) x))
        | _ -> None
      in
      match twin with
      | None -> ()
      | Some t ->
          for j = 0 to n - 1 do
            let what = Printf.sprintf "twin of ladder %d: %s, and %d: %s" i labels.(i) j labels.(j) in
            check_int g ("sign of compare, " ^ what) (sign (i - j)) (fun () -> sign (V.compare (bud ()) t values.(j)));
            check_int g ("sign of compare reversed, " ^ what) (sign (j - i)) (fun () -> sign (V.compare (bud ()) values.(j) t));
            check_bool g ("equal, " ^ what) (i = j) (fun () -> V.equal (bud ()) t values.(j))
          done)
    values

(* ------------------------------------------------------------------ *)
(* 3. Order properties on a pseudo-random sample                       *)
(* ------------------------------------------------------------------ *)

(* Nested orderable values drawn from small pools, so that equal values,
   list and vector twins and near misses are frequent. *)
let rec random_value depth =
  let several () = List.init (pick 4) (fun _ -> random_value (depth - 1)) in
  match pick (if depth = 0 then 12 else 18) with
  | 0 -> V.Nil
  | 1 -> V.Bool (pick 2 = 0)
  | 2 | 3 -> int (pick 5 - 2)
  | 4 -> dbl [| -0.0; 0.0; 1.0; 0.5; infinity; -1.0; neg_infinity; 2.0 |].(pick 8)
  | 5 -> ratio (pick 5 - 2) (pick 3 + 1)
  | 6 | 7 -> str [| ""; "a"; "b"; "ab" |].(pick 4)
  | 8 -> kw [| "a"; "b" |].(pick 2)
  | 9 -> kw ~ns:[| "a"; "n" |].(pick 2) [| "a"; "b" |].(pick 2)
  | 10 -> sym [| "a"; "b" |].(pick 2)
  | 11 -> sym ~ns:[| "a"; "n" |].(pick 2) [| "a"; "b" |].(pick 2)
  | 12 | 13 -> list (several ())
  | 14 | 15 -> vec (several ())
  | 16 -> map (List.map (fun k -> (k, random_value (depth - 1))) (several ()))
  | _ -> set (several ())

let order_properties g =
  seed 20261222;
  let n = 90 in
  let sample = Array.init n (fun _ -> random_value 3) in
  let labels = Array.map describe sample in
  let c = Array.make_matrix n n 0 in
  let computed = ref true in
  for i = 0 to n - 1 do
    for j = 0 to n - 1 do
      match V.compare (bud ()) sample.(i) sample.(j) with
      | r -> c.(i).(j) <- sign r
      | exception e ->
          computed := false;
          g.cases <- g.cases + 1;
          fail g (Printf.sprintf "compare %s and %s" labels.(i) labels.(j)) "a result" (exn_text e)
    done
  done;
  if !computed then (
    for i = 0 to n - 1 do
      check_int g ("reflexivity: compare with itself, " ^ labels.(i)) 0 (fun () -> c.(i).(i));
      for j = 0 to n - 1 do
        let what = Printf.sprintf "%s and %s" labels.(i) labels.(j) in
        check_int g ("antisymmetry: sign of the reversed compare, " ^ what) (-c.(i).(j)) (fun () -> c.(j).(i));
        check_bool g ("equal agrees with compare = 0, " ^ what) (c.(i).(j) = 0) (fun () -> V.equal (bud ()) sample.(i) sample.(j))
      done
    done;
    (* Transitivity of <=, on every triple whose premises hold. *)
    for i = 0 to n - 1 do
      for j = 0 to n - 1 do
        if c.(i).(j) <= 0 then
          for k = 0 to n - 1 do
            if c.(j).(k) <= 0 then (
              g.cases <- g.cases + 1;
              let limit = if c.(i).(j) = 0 && c.(j).(k) = 0 then 0 else if c.(i).(j) = 0 || c.(j).(k) = 0 then c.(i).(j) + c.(j).(k) else -1 in
              if c.(i).(k) <> limit then
                fail g
                  (Printf.sprintf "transitivity: x = %s, y = %s, z = %s, with compare x y = %d and compare y z = %d; compare x z"
                     labels.(i) labels.(j) labels.(k) c.(i).(j) c.(j).(k))
                  (string_of_int limit) (string_of_int c.(i).(k)))
          done
      done
    done);
  (* Sorting gives one sequence whatever the starting order. Equal values
     may trade places (a list and its vector twin), so sequences are matched
     item by item with [compare]. *)
  let big_sample = Array.init 400 (fun _ -> random_value 3) in
  let sort a =
    let b = bud () in
    let a = Array.copy a in
    Array.stable_sort (fun x y -> V.compare b x y) a;
    a
  in
  let reference = sort big_sample in
  check_int g "sorted sample: first index out of order" (-1) (fun () ->
      let bad = ref (-1) in
      for i = Array.length reference - 2 downto 0 do
        if V.compare (bud ()) reference.(i) reference.(i + 1) > 0 then bad := i
      done;
      !bad);
  for round = 1 to 12 do
    let shuffled = if round = 1 then Array.of_list (List.rev (Array.to_list big_sample)) else shuffle big_sample in
    check_int g (Printf.sprintf "sorting shuffle %d: first index that differs from the reference" round) (-1) (fun () ->
        let sorted = sort shuffled in
        let bad = ref (-1) in
        for i = Array.length reference - 1 downto 0 do
          if V.compare (bud ()) reference.(i) sorted.(i) <> 0 || not (V.equal (bud ()) reference.(i) sorted.(i)) then bad := i
        done;
        !bad)
  done

(* ------------------------------------------------------------------ *)
(* 4. Values that are not orderable                                    *)
(* ------------------------------------------------------------------ *)

let non_orderable g =
  let offenders =
    [
      ("NaN", fun () -> nan_value ());
      ("NaN of the other sign", fun () -> dbl (Float.neg Float.nan));
      ("(NaN)", fun () -> list [ nan_value () ]);
      ("[NaN]", fun () -> vec [ nan_value () ]);
      ("[1 NaN]", fun () -> vec [ int 1; nan_value () ]);
      ("(1 2 3 NaN)", fun () -> list [ int 1; int 2; int 3; nan_value () ]);
      ("{1 NaN}", fun () -> map [ (int 1, nan_value ()) ]);
      ("{1 2, 3 [NaN]}", fun () -> map [ (int 1, int 2); (int 3, vec [ nan_value () ]) ]);
      ("(#{1} NaN)", fun () -> list [ set [ int 1 ]; nan_value () ]);
      ("[[[[[NaN]]]]]", fun () -> vec [ vec [ vec [ vec [ vec [ nan_value () ] ] ] ] ]);
      ("(1 [2 {:k (3 [NaN])}])", fun () -> list [ int 1; vec [ int 2; map [ (kw "k", list [ int 3; vec [ nan_value () ] ]) ] ] ]);
      ("[{:a {:b {:c {:d NaN}}}}]", fun () ->
        vec [ map [ (kw "a", map [ (kw "b", map [ (kw "c", map [ (kw "d", nan_value ()) ]) ]) ]) ] ]);
    ]
  in
  let filled_map () = map_of [ (int 1, int 1); (vec [ int 1; int 2 ], int 2); (str "s", int 3) ] in
  let filled_set () = set_of [ int 1; vec [ int 1; int 2 ]; str "s" ] in
  List.iter
    (fun (label, make) ->
      let v = make () in
      let others =
        [
          ("nil", V.Nil);
          ("1", int 1);
          ("[2]", vec [ int 2 ]);
          ("[0]", vec [ int 0 ]);
          ("()", list []);
          ("{}", map []);
          ("#{}", set []);
          ("\"s\"", str "s");
        ]
      in
      check_not_orderable g ("check_orderable " ^ label) (fun () -> V.check_orderable (ample ()) v);
      check_not_orderable g (Printf.sprintf "compare %s with itself" label) (fun () -> V.compare (ample ()) v v);
      check_not_orderable g (Printf.sprintf "compare %s with a second %s" label label) (fun () -> V.compare (ample ()) v (make ()));
      (* [compare] raises even when the other side, or an earlier item,
         would decide the order first. *)
      List.iter
        (fun (other_label, other) ->
          check_not_orderable g (Printf.sprintf "compare %s %s" label other_label) (fun () -> V.compare (ample ()) v other);
          check_not_orderable g (Printf.sprintf "compare %s %s" other_label label) (fun () -> V.compare (ample ()) other v))
        others;
      List.iter
        (fun (map_label, m) ->
          check_not_orderable g (Printf.sprintf "Map.add, key %s, %s map" label map_label) (fun () -> V.Map.add (ample ()) v V.Nil (m ()));
          check_not_orderable g (Printf.sprintf "Map.find, key %s, %s map" label map_label) (fun () -> V.Map.find (ample ()) v (m ()));
          check_not_orderable g (Printf.sprintf "Map.mem, key %s, %s map" label map_label) (fun () -> V.Map.mem (ample ()) v (m ()));
          check_not_orderable g (Printf.sprintf "Map.remove, key %s, %s map" label map_label) (fun () -> V.Map.remove (ample ()) v (m ())))
        [ ("empty", fun () -> V.Map.empty); ("filled", filled_map) ];
      List.iter
        (fun (set_label, s) ->
          check_not_orderable g (Printf.sprintf "Set.add, item %s, %s set" label set_label) (fun () -> V.Set.add (ample ()) v (s ()));
          check_not_orderable g (Printf.sprintf "Set.mem, item %s, %s set" label set_label) (fun () -> V.Set.mem (ample ()) v (s ()));
          check_not_orderable g (Printf.sprintf "Set.remove, item %s, %s set" label set_label) (fun () -> V.Set.remove (ample ()) v (s ())))
        [ ("empty", fun () -> V.Set.empty); ("filled", filled_set) ])
    offenders;
  (* A refused key or item leaves the collection as it was. *)
  check_int g "a refused Map.add leaves the map alone" 3 (fun () ->
      let m = filled_map () in
      (try ignore (V.Map.add (ample ()) (list [ nan_value () ]) V.Nil m) with V.Not_orderable _ -> ());
      V.Map.cardinal m);
  check_int g "a refused Set.add leaves the set alone" 3 (fun () ->
      let s = filled_set () in
      (try ignore (V.Set.add (ample ()) (list [ nan_value () ]) s) with V.Not_orderable _ -> ());
      V.Set.cardinal s);
  (* A NaN can be stored as a map value; the map is then not orderable. *)
  check_int g "a NaN is storable as a map value: cardinal" 1 (fun () ->
      V.Map.cardinal (V.Map.add (bud ()) (int 1) (nan_value ()) V.Map.empty));
  check_bool g "a NaN stored as a map value is found" true (fun () ->
      match V.Map.find (bud ()) (int 1) (V.Map.add (bud ()) (int 1) (nan_value ()) V.Map.empty) with
      | Some v -> is_nan_value v
      | None -> false);
  check_bool g "a NaN replaces a map value" true (fun () ->
      match V.Map.find (bud ()) (int 1) (V.Map.add (bud ()) (int 1) (nan_value ()) (map_of [ (int 1, int 2) ])) with
      | Some v -> is_nan_value v
      | None -> false);
  check_bool g "a NaN stored as a vector item is read back" true (fun () ->
      is_nan_value (V.Vector.get (V.Vector.push V.Vector.empty (nan_value ())) 0));
  (* The infinities and both zeros are orderable. *)
  List.iter
    (fun (label, v) ->
      check g ("check_orderable " ^ label) show_unit () (fun () -> V.check_orderable (bud ()) v);
      check_int g (Printf.sprintf "Set.add %s: cardinal" label) 1 (fun () -> V.Set.cardinal (V.Set.add (bud ()) v V.Set.empty)))
    [
      ("##Inf", dbl infinity);
      ("##-Inf", dbl neg_infinity);
      ("-0.0", dbl (-0.0));
      ("[##Inf {1 ##-Inf}]", vec [ dbl infinity; map [ (int 1, dbl neg_infinity) ] ]);
    ]

(* ------------------------------------------------------------------ *)
(* 5. Collections                                                      *)
(* ------------------------------------------------------------------ *)

let ints_of l = List.map to_int l
let range n = List.init n (fun i -> i)

let vectors g =
  check_int g "Vector.empty: length" 0 (fun () -> V.Vector.length V.Vector.empty);
  check_invalid g "Vector.pop on the empty vector" (fun () -> V.Vector.pop V.Vector.empty);
  check_invalid g "Vector.get on the empty vector" (fun () -> V.Vector.get V.Vector.empty 0);
  check_invalid g "Vector.set on the empty vector" (fun () -> V.Vector.set V.Vector.empty 0 V.Nil);
  check g "Vector.to_list of the empty vector" show_int_list [] (fun () -> ints_of (V.Vector.to_list (bud ()) V.Vector.empty));
  check_int g "Vector.of_list []: length" 0 (fun () -> V.Vector.length (V.Vector.of_list (bud ()) []));
  List.iter
    (fun n ->
      let at what = Printf.sprintf "Vector of %d items: %s" n what in
      (* Built by pushes; each push is checked as it is made. *)
      let v = ref V.Vector.empty in
      let push_ok = ref (-1) in
      for i = 0 to n - 1 do
        v := V.Vector.push !v (int i);
        if !push_ok < 0 && (V.Vector.length !v <> i + 1 || to_int (V.Vector.get !v i) <> i) then push_ok := i
      done;
      let v = !v in
      check_int g (at "first push whose length or last item is wrong") (-1) (fun () -> !push_ok);
      check_int g (at "length") n (fun () -> V.Vector.length v);
      let first_wrong ?(except = -1) ?(length = n) w =
        let bad = ref (-1) in
        for i = length - 1 downto 0 do
          if i <> except && to_int (V.Vector.get w i) <> i then bad := i
        done;
        !bad
      in
      check_int g (at "first index whose item is wrong (get)") (-1) (fun () -> first_wrong v);
      check g (at "to_list") show_int_list (range n) (fun () -> ints_of (V.Vector.to_list (bud ()) v));
      check g (at "fold visits the items in order") show_int_list (List.rev (range n)) (fun () ->
          V.Vector.fold (bud ()) (fun acc x -> to_int x :: acc) [] v);
      check_int g (at "of_list: length") n (fun () -> V.Vector.length (V.Vector.of_list (bud ()) (List.map int (range n))));
      check_int g (at "of_list: first index whose item is wrong") (-1) (fun () ->
          first_wrong (V.Vector.of_list (bud ()) (List.map int (range n))));
      check g (at "of_list then to_list") show_int_list (range n) (fun () ->
          ints_of (V.Vector.to_list (bud ()) (V.Vector.of_list (bud ()) (List.map int (range n)))));
      (* Bounds. *)
      List.iter
        (fun i ->
          check_invalid g (at (Printf.sprintf "get %d" i)) (fun () -> V.Vector.get v i);
          check_invalid g (at (Printf.sprintf "set %d" i)) (fun () -> V.Vector.set v i V.Nil))
        [ -1; n; n + 1; max_int; min_int ];
      (* [push] is persistent, and two pushes on one vector do not meet. *)
      check_bool g (at "push twice from the same vector") true (fun () ->
          let p = V.Vector.push v (int n) and q = V.Vector.push v (int (-5)) in
          V.Vector.length p = n + 1
          && V.Vector.length q = n + 1
          && to_int (V.Vector.get p n) = n
          && to_int (V.Vector.get q n) = -5
          && first_wrong ~length:n p = -1
          && first_wrong ~length:n q = -1);
      check_int g (at "length after pushes on copies") n (fun () -> V.Vector.length v);
      check_invalid g (at "get at the length, after pushes on copies") (fun () -> V.Vector.get v n);
      if n > 0 then (
        (* [set] changes one item of the result and nothing of the original. *)
        List.iter
          (fun i ->
            check_bool g (at (Printf.sprintf "set %d: the result" i)) true (fun () ->
                let w = V.Vector.set v i (int (-7)) in
                V.Vector.length w = n && to_int (V.Vector.get w i) = -7 && first_wrong ~except:i w = -1);
            check_int g (at (Printf.sprintf "set %d: the original is unchanged" i)) (-1) (fun () ->
                ignore (V.Vector.set v i (int (-7)));
                first_wrong v))
          (List.sort_uniq Stdlib.compare [ 0; n / 2; n - 1; (n - 1) / 32 * 32; max 0 (n - 33) ]);
        check_bool g (at "set twice from the same vector") true (fun () ->
            let p = V.Vector.set v 0 (int (-1)) and q = V.Vector.set v (n - 1) (int (-2)) in
            to_int (V.Vector.get p 0) = -1
            && to_int (V.Vector.get q (n - 1)) = -2
            && (n = 1 || (to_int (V.Vector.get q 0) = 0 && to_int (V.Vector.get p (n - 1)) = n - 1)));
        (* [pop]. *)
        check_bool g (at "pop: the result") true (fun () ->
            let w = V.Vector.pop v in
            V.Vector.length w = n - 1 && first_wrong ~length:(n - 1) w = -1);
        check_invalid g (at "pop then get the removed index") (fun () -> V.Vector.get (V.Vector.pop v) (n - 1));
        check_bool g (at "pop then push another item") true (fun () ->
            let w = V.Vector.push (V.Vector.pop v) (int (-9)) in
            V.Vector.length w = n && to_int (V.Vector.get w (n - 1)) = -9 && first_wrong ~except:(n - 1) w = -1);
        check_int g (at "the original is unchanged after pop and push on copies") (-1) (fun () -> first_wrong v);
        check_int g (at "length after pop on a copy") n (fun () -> V.Vector.length v);
        check_int g (at "pop down to empty: first length at which the last item or the length is wrong") (-1) (fun () ->
            let w = ref v and bad = ref (-1) in
            for len = n downto 1 do
              if !bad < 0 && (V.Vector.length !w <> len || to_int (V.Vector.get !w (len - 1)) <> len - 1) then bad := len;
              w := V.Vector.pop !w
            done;
            if !bad < 0 && V.Vector.length !w <> 0 then 0 else !bad);
        (* Refill after emptying part of the vector. *)
        check g (at "pop half then push it back") show_int_list (range n) (fun () ->
            let w = ref v in
            for _ = 1 to n / 2 do
              w := V.Vector.pop !w
            done;
            for i = n - (n / 2) to n - 1 do
              w := V.Vector.push !w (int i)
            done;
            ints_of (V.Vector.to_list (bud ()) !w))))
    [ 0; 1; 2; 31; 32; 33; 63; 64; 65; 1023; 1024; 1025; 1056; 1057; 32767; 32768; 32769; 33793; 100_000 ];
  (* Items of any kind, the vector itself included as an item. *)
  check_bool g "Vector of mixed items" true (fun () ->
      let inner = vec [ int 1 ] in
      let v = V.Vector.push (V.Vector.push (V.Vector.push V.Vector.empty V.Nil) (str "s")) inner in
      V.Vector.length v = 3
      && identical (V.Vector.get v 0) V.Nil
      && identical (V.Vector.get v 1) (str "s")
      && identical (V.Vector.get v 2) (vec [ int 1 ]))

(* More than 1,000 distinct keys of every kind, in canonical order:
   - numbers: for i from 0 to 399, the integer i, then (after 0 only) -0.0,
     then for i < 200 the double i (a tie: the exact first), then for i < 100
     the ratio (2i+1)/2 = i + 1/2 and for i < 50 the double i + 0.5 (a tie
     again); all below the integer i + 1;
   - strings "s000" to "s199": equal lengths, so byte order is digit order;
   - keywords :k00 to :k59 without a namespace, then :n/k00 to :n/k39;
   - symbols s00 to s29, then n/s00 to n/s19;
   - sequences: for i from 0 to 49, [i] then (i i), its extension, both
     below every sequence starting with i + 1; lists and vectors alternate;
   - maps {i i} for i from 0 to 49, by their only key;
   - sets #{i} for i from 0 to 49. *)
let canonical_keys () =
  let acc = ref [] in
  let add v = acc := v :: !acc in
  for i = 0 to 399 do
    add (int i);
    if i = 0 then add (dbl (-0.0));
    if i < 200 then add (dbl (float_of_int i));
    if i < 100 then add (ratio ((2 * i) + 1) 2);
    if i < 50 then add (dbl (float_of_int i +. 0.5))
  done;
  for i = 0 to 199 do
    add (str (Printf.sprintf "s%03d" i))
  done;
  for i = 0 to 59 do
    add (kw (Printf.sprintf "k%02d" i))
  done;
  for i = 0 to 39 do
    add (kw ~ns:"n" (Printf.sprintf "k%02d" i))
  done;
  for i = 0 to 29 do
    add (sym (Printf.sprintf "s%02d" i))
  done;
  for i = 0 to 19 do
    add (sym ~ns:"n" (Printf.sprintf "s%02d" i))
  done;
  for i = 0 to 49 do
    if i mod 2 = 0 then (
      add (vec [ int i ]);
      add (list [ int i; int i ]))
    else (
      add (list [ int i ]);
      add (vec [ int i; int i ]))
  done;
  for i = 0 to 49 do
    add (map [ (int i, int i) ])
  done;
  for i = 0 to 49 do
    add (set [ int i ])
  done;
  Array.of_list (List.rev !acc)

let insertion_orders n =
  seed 4004;
  let identity = Array.init n (fun i -> i) in
  let reversed = Array.init n (fun i -> n - 1 - i) in
  let inside_out = Array.init n (fun i -> if i mod 2 = 0 then (n / 2) + ((i + 1) / 2) else (n / 2) - ((i + 1) / 2)) in
  [ ("increasing", identity); ("decreasing", reversed); ("from the middle", inside_out) ]
  @ List.init 5 (fun k -> (Printf.sprintf "shuffle %d" (k + 1), shuffle identity))

let absent_keys () =
  [ int 400; int (-1); dbl 200.0; dbl 0.25; ratio 1 3; str "s200"; str "s00"; str ""; kw "k60"; kw ~ns:"m" "k00"; sym "k00"; sym ~ns:"n" "s20";
    V.Nil; V.Bool true; vec []; list [ int 0; int 1 ]; vec [ int 50 ]; map []; map [ (int 0, int 1) ]; set []; set [ int 0; int 1 ]; dbl infinity ]

let maps g =
  let keys = canonical_keys () in
  let n = Array.length keys in
  check_bool g "the key ladder has at least 1,000 keys" true (fun () -> n >= 1000);
  check_int g "Map.empty: cardinal" 0 (fun () -> V.Map.cardinal V.Map.empty);
  check_int g "Map.empty: bindings" 0 (fun () -> List.length (V.Map.bindings (bud ()) V.Map.empty));
  check_bool g "Map.empty: find" true (fun () -> V.Map.find (bud ()) (int 1) V.Map.empty = None);
  check_bool g "Map.empty: mem" false (fun () -> V.Map.mem (bud ()) (int 1) V.Map.empty);
  check_int g "Map.empty: remove" 0 (fun () -> V.Map.cardinal (V.Map.remove (bud ()) (int 1) V.Map.empty));
  let build order = Array.fold_left (fun m i -> V.Map.add (bud ()) keys.(i) (int i) m) V.Map.empty order in
  let values m = List.map (fun (_, v) -> to_int v) (V.Map.bindings (bud ()) m) in
  List.iter
    (fun (label, order) ->
      let at what = Printf.sprintf "Map of %d keys inserted in %s order: %s" n label what in
      let m = build order in
      check_int g (at "cardinal") n (fun () -> V.Map.cardinal m);
      (* Each key is bound to its index in the canonical ladder. *)
      check g (at "values of bindings, in order") show_int_list (range n) (fun () -> values m);
      check_int g (at "first binding whose key is not the expected one") (-1) (fun () ->
          let bad = ref (-1) in
          List.iteri (fun i (k, _) -> if !bad < 0 && not (i < n && identical k keys.(i)) then bad := i) (V.Map.bindings (bud ()) m);
          !bad);
      check g (at "fold visits entries in canonical order") show_int_list (List.rev (range n)) (fun () ->
          V.Map.fold (bud ()) (fun acc _ v -> to_int v :: acc) [] m);
      check_int g (at "fold: first key that is not the expected one") (-1) (fun () ->
          let _, bad = V.Map.fold (bud ()) (fun (i, bad) k _ -> (i + 1, if bad < 0 && not (i < n && identical k keys.(i)) then i else bad)) (0, -1) m in
          bad);
      check_int g (at "first key not found with its value") (-1) (fun () ->
          let bad = ref (-1) in
          for i = n - 1 downto 0 do
            match V.Map.find (bud ()) keys.(i) m with Some v when to_int v = i -> () | _ -> bad := i
          done;
          !bad);
      check_int g (at "first key that is not a member") (-1) (fun () ->
          let bad = ref (-1) in
          for i = n - 1 downto 0 do
            if not (V.Map.mem (bud ()) keys.(i) m) then bad := i
          done;
          !bad);
      List.iter
        (fun k ->
          check_bool g (at ("find an absent key, " ^ describe k)) true (fun () -> V.Map.find (bud ()) k m = None);
          check_bool g (at ("mem of an absent key, " ^ describe k)) false (fun () -> V.Map.mem (bud ()) k m);
          check g (at ("remove an absent key, " ^ describe k)) show_int_list (range n) (fun () -> values (V.Map.remove (bud ()) k m)))
        (absent_keys ());
      (* Replacing every value keeps the keys and their order; the map
         before the replacement is unchanged. *)
      let replaced = Array.fold_left (fun r i -> V.Map.add (bud ()) keys.(i) (int (i + 100_000)) r) m order in
      check_int g (at "cardinal after replacing every value") n (fun () -> V.Map.cardinal replaced);
      check g (at "values after replacing every value") show_int_list (List.map (fun i -> i + 100_000) (range n)) (fun () -> values replaced);
      check g (at "values of the original after replacements on a copy") show_int_list (range n) (fun () -> values m);
      (* Remove the keys of even index, in insertion order. *)
      let odd = Array.fold_left (fun r i -> if i mod 2 = 0 then V.Map.remove (bud ()) keys.(i) r else r) m order in
      check_int g (at "cardinal after removing every other key") (n / 2) (fun () -> V.Map.cardinal odd);
      check g (at "values after removing every other key") show_int_list (List.filter (fun i -> i mod 2 = 1) (range n)) (fun () -> values odd);
      check_int g (at "first removed key still found") (-1) (fun () ->
          let bad = ref (-1) in
          for i = n - 1 downto 0 do
            let found = V.Map.mem (bud ()) keys.(i) odd && V.Map.find (bud ()) keys.(i) odd <> None in
            if found <> (i mod 2 = 1) then bad := i
          done;
          !bad);
      check g (at "values of the original after removals on a copy") show_int_list (range n) (fun () -> values m);
      check_int g (at "cardinal of the original after removals on a copy") n (fun () -> V.Map.cardinal m);
      let none = Array.fold_left (fun r i -> V.Map.remove (bud ()) keys.(i) r) m order in
      check_int g (at "cardinal after removing every key") 0 (fun () -> V.Map.cardinal none);
      check_int g (at "bindings after removing every key") 0 (fun () -> List.length (V.Map.bindings (bud ()) none));
      (* Removed keys can be added again. *)
      let again = Array.fold_left (fun r i -> if i mod 2 = 0 then V.Map.add (bud ()) keys.(i) (int i) r else r) odd order in
      check g (at "values after adding the removed keys again") show_int_list (range n) (fun () -> values again))
    (insertion_orders n);
  (* A list and a vector with equal items are one key; the key kept is the
     first one, the value the last one. *)
  let v12 () = vec [ int 1; int 2 ] and l12 () = list [ int 1; int 2 ] in
  let is_vector = function V.Vector _ -> true | _ -> false in
  let is_list = function V.List _ -> true | _ -> false in
  check_bool g "add [1 2] then (1 2): one entry, the vector key, the new value" true (fun () ->
      let m = V.Map.add (bud ()) (l12 ()) (str "second") (V.Map.add (bud ()) (v12 ()) (str "first") V.Map.empty) in
      match V.Map.bindings (bud ()) m with [ (k, v) ] -> V.Map.cardinal m = 1 && is_vector k && identical v (str "second") | _ -> false);
  check_bool g "add (1 2) then [1 2]: one entry, the list key, the new value" true (fun () ->
      let m = V.Map.add (bud ()) (v12 ()) (str "second") (V.Map.add (bud ()) (l12 ()) (str "first") V.Map.empty) in
      match V.Map.bindings (bud ()) m with [ (k, v) ] -> V.Map.cardinal m = 1 && is_list k && identical v (str "second") | _ -> false);
  check_bool g "a vector key is found with the equal list" true (fun () ->
      let m = map_of [ (v12 (), str "x"); (int 1, int 1) ] in
      V.Map.mem (bud ()) (l12 ()) m && match V.Map.find (bud ()) (l12 ()) m with Some v -> identical v (str "x") | None -> false);
  check_int g "a vector key is removed with the equal list" 1 (fun () ->
      V.Map.cardinal (V.Map.remove (bud ()) (l12 ()) (map_of [ (v12 (), str "x"); (int 1, int 1) ])));
  check_bool g "nested: add [[1] (2)] then ((1) [2]) keeps the first key" true (fun () ->
      let first = vec [ vec [ int 1 ]; list [ int 2 ] ] and second = list [ list [ int 1 ]; vec [ int 2 ] ] in
      let m = V.Map.add (bud ()) second (int 2) (V.Map.add (bud ()) first (int 1) V.Map.empty) in
      match V.Map.bindings (bud ()) m with [ (k, v) ] -> identical k first && to_int v = 2 | _ -> false);
  (* The same through annotations: the key kept carries the first one. *)
  let line v = match (V.annotation v).V.location with Some l -> l.V.line | None -> 0 in
  let at_line n v = V.annotate { V.location = Some (location n); metadata = None; literal = None } v in
  check_bool g "add a symbol read at line 1 then the same at line 2: the key of line 1, the new value" true (fun () ->
      let m = V.Map.add (bud ()) (at_line 2 (sym "a")) (int 2) (V.Map.add (bud ()) (at_line 1 (sym "a")) (int 1) V.Map.empty) in
      match V.Map.bindings (bud ()) m with [ (k, v) ] -> line k = 1 && to_int v = 2 | _ -> false);
  check_bool g "a value keeps its own annotation" true (fun () ->
      let m = V.Map.add (bud ()) (int 1) (at_line 7 (sym "a")) V.Map.empty in
      match V.Map.find (bud ()) (int 1) m with Some v -> line v = 7 | None -> false);
  (* Exact and double keys, and the three zeros. *)
  check_bool g "1 and 1.0 are two keys, 1 first" true (fun () ->
      let m = map_of [ (dbl 1.0, str "double"); (int 1, str "exact") ] in
      V.Map.cardinal m = 2
      && (match V.Map.bindings (bud ()) m with
         | [ (k1, v1); (k2, v2) ] -> identical k1 (int 1) && identical v1 (str "exact") && identical k2 (dbl 1.0) && identical v2 (str "double")
         | _ -> false)
      && (match V.Map.find (bud ()) (int 1) m with Some v -> identical v (str "exact") | None -> false)
      && match V.Map.find (bud ()) (dbl 1.0) m with Some v -> identical v (str "double") | None -> false);
  check_bool g "0, -0.0 and 0.0 are three keys, in that order" true (fun () ->
      let m = map_of [ (dbl 0.0, int 3); (int 0, int 1); (dbl (-0.0), int 2) ] in
      V.Map.cardinal m = 3
      && (match V.Map.bindings (bud ()) m with
         | [ (k1, v1); (k2, v2); (k3, v3) ] ->
             identical k1 (int 0) && to_int v1 = 1 && identical k2 (dbl (-0.0)) && to_int v2 = 2 && identical k3 (dbl 0.0) && to_int v3 = 3
         | _ -> false)
      && (match V.Map.find (bud ()) (dbl (-0.0)) m with Some v -> to_int v = 2 | None -> false)
      && match V.Map.find (bud ()) (dbl 0.0) m with Some v -> to_int v = 3 | None -> false);
  check_bool g "removing 0.0 leaves -0.0 and 0" true (fun () ->
      let m = V.Map.remove (bud ()) (dbl 0.0) (map_of [ (dbl 0.0, int 3); (int 0, int 1); (dbl (-0.0), int 2) ]) in
      V.Map.cardinal m = 2 && V.Map.mem (bud ()) (dbl (-0.0)) m && V.Map.mem (bud ()) (int 0) m && not (V.Map.mem (bud ()) (dbl 0.0) m));
  check_bool g "1/2 and 0.5 are two keys; 2/4 is the key 1/2" true (fun () ->
      let m = map_of [ (dbl 0.5, int 2); (ratio 1 2, int 1); (ratio 2 4, int 3) ] in
      V.Map.cardinal m = 2 && match V.Map.find (bud ()) (ratio 1 2) m with Some v -> to_int v = 3 | None -> false);
  check_bool g "\"a\", :a and a are three keys" true (fun () ->
      V.Map.cardinal (map_of [ (str "a", V.Nil); (kw "a", V.Nil); (sym "a", V.Nil); (kw ~ns:"a" "a", V.Nil); (sym ~ns:"a" "a", V.Nil) ]) = 5);
  check_bool g "a map and a set are usable as keys" true (fun () ->
      let m = map_of [ (map [ (int 1, int 2) ], int 1); (set [ int 1; int 2 ], int 2) ] in
      (match V.Map.find (bud ()) (map [ (int 1, int 2) ]) m with Some v -> to_int v = 1 | None -> false)
      && match V.Map.find (bud ()) (set [ int 2; int 1 ]) m with Some v -> to_int v = 2 | None -> false)

let sets g =
  let keys = canonical_keys () in
  let n = Array.length keys in
  check_int g "Set.empty: cardinal" 0 (fun () -> V.Set.cardinal V.Set.empty);
  check_int g "Set.empty: elements" 0 (fun () -> List.length (V.Set.elements (bud ()) V.Set.empty));
  check_bool g "Set.empty: mem" false (fun () -> V.Set.mem (bud ()) (int 1) V.Set.empty);
  check_int g "Set.empty: remove" 0 (fun () -> V.Set.cardinal (V.Set.remove (bud ()) (int 1) V.Set.empty));
  let build order = Array.fold_left (fun s i -> V.Set.add (bud ()) keys.(i) s) V.Set.empty order in
  (* The first position at which the items are not exactly [expected]. *)
  let first_wrong expected s =
    let items = Array.of_list (V.Set.elements (bud ()) s) in
    let bad = ref (-1) in
    for i = max (Array.length items) (Array.length expected) - 1 downto 0 do
      if not (i < Array.length items && i < Array.length expected && identical items.(i) expected.(i)) then bad := i
    done;
    !bad
  in
  let odd_keys = Array.of_list (List.filteri (fun i _ -> i mod 2 = 1) (Array.to_list keys)) in
  List.iter
    (fun (label, order) ->
      let at what = Printf.sprintf "Set of %d items inserted in %s order: %s" n label what in
      let s = build order in
      check_int g (at "cardinal") n (fun () -> V.Set.cardinal s);
      check_int g (at "first item of elements that is not the expected one") (-1) (fun () -> first_wrong keys s);
      check_int g (at "fold: first item that is not the expected one") (-1) (fun () ->
          let count, bad = V.Set.fold (bud ()) (fun (i, bad) x -> (i + 1, if bad < 0 && not (i < n && identical x keys.(i)) then i else bad)) (0, -1) s in
          if bad < 0 && count <> n then count else bad);
      check_int g (at "first item that is not a member") (-1) (fun () ->
          let bad = ref (-1) in
          for i = n - 1 downto 0 do
            if not (V.Set.mem (bud ()) keys.(i) s) then bad := i
          done;
          !bad);
      List.iter
        (fun k ->
          check_bool g (at ("mem of an absent item, " ^ describe k)) false (fun () -> V.Set.mem (bud ()) k s);
          check_int g (at ("remove an absent item, " ^ describe k)) (-1) (fun () -> first_wrong keys (V.Set.remove (bud ()) k s)))
        (absent_keys ());
      let twice = Array.fold_left (fun r i -> V.Set.add (bud ()) keys.(i) r) s order in
      check_int g (at "cardinal after adding every item again") n (fun () -> V.Set.cardinal twice);
      check_int g (at "elements after adding every item again") (-1) (fun () -> first_wrong keys twice);
      let odd = Array.fold_left (fun r i -> if i mod 2 = 0 then V.Set.remove (bud ()) keys.(i) r else r) s order in
      check_int g (at "cardinal after removing every other item") (n / 2) (fun () -> V.Set.cardinal odd);
      check_int g (at "elements after removing every other item") (-1) (fun () -> first_wrong odd_keys odd);
      check_int g (at "first item whose membership is wrong after removals") (-1) (fun () ->
          let bad = ref (-1) in
          for i = n - 1 downto 0 do
            if V.Set.mem (bud ()) keys.(i) odd <> (i mod 2 = 1) then bad := i
          done;
          !bad);
      check_int g (at "elements of the original after removals on a copy") (-1) (fun () -> first_wrong keys s);
      check_int g (at "cardinal of the original after removals on a copy") n (fun () -> V.Set.cardinal s);
      let none = Array.fold_left (fun r i -> V.Set.remove (bud ()) keys.(i) r) s order in
      check_int g (at "cardinal after removing every item") 0 (fun () -> V.Set.cardinal none);
      let again = Array.fold_left (fun r i -> if i mod 2 = 0 then V.Set.add (bud ()) keys.(i) r else r) odd order in
      check_int g (at "elements after adding the removed items again") (-1) (fun () -> first_wrong keys again))
    (insertion_orders n);
  let v12 () = vec [ int 1; int 2 ] and l12 () = list [ int 1; int 2 ] in
  check_bool g "add [1 2] then (1 2): one item, the vector" true (fun () ->
      let s = V.Set.add (bud ()) (l12 ()) (V.Set.add (bud ()) (v12 ()) V.Set.empty) in
      match V.Set.elements (bud ()) s with [ V.Vector _ ] -> V.Set.cardinal s = 1 | _ -> false);
  check_bool g "add (1 2) then [1 2]: one item, the list" true (fun () ->
      let s = V.Set.add (bud ()) (v12 ()) (V.Set.add (bud ()) (l12 ()) V.Set.empty) in
      match V.Set.elements (bud ()) s with [ V.List _ ] -> V.Set.cardinal s = 1 | _ -> false);
  check_bool g "a vector item is a member through the equal list, and removed with it" true (fun () ->
      let s = set_of [ v12 (); int 1 ] in
      V.Set.mem (bud ()) (l12 ()) s && V.Set.cardinal (V.Set.remove (bud ()) (l12 ()) s) = 1);
  let line v = match (V.annotation v).V.location with Some l -> l.V.line | None -> 0 in
  let at_line k v = V.annotate { V.location = Some (location k); metadata = None; literal = None } v in
  check_bool g "add a symbol read at line 1 then the same at line 2: the item of line 1" true (fun () ->
      let s = V.Set.add (bud ()) (at_line 2 (sym "a")) (V.Set.add (bud ()) (at_line 1 (sym "a")) V.Set.empty) in
      match V.Set.elements (bud ()) s with [ x ] -> line x = 1 | _ -> false);
  check_int g "1 and 1.0 are two items, 1 first" (-1) (fun () -> first_wrong [| int 1; dbl 1.0 |] (set_of [ dbl 1.0; int 1; dbl 1.0; int 1 ]));
  check_int g "0, -0.0 and 0.0 are three items, in that order" (-1) (fun () ->
      first_wrong [| int 0; dbl (-0.0); dbl 0.0 |] (set_of [ dbl 0.0; dbl (-0.0); int 0; dbl 0.0; dbl (-0.0) ]));
  check_int g "1/2, 2/4 and 0.5 are two items" (-1) (fun () -> first_wrong [| ratio 1 2; dbl 0.5 |] (set_of [ dbl 0.5; ratio 2 4; ratio 1 2 ]));
  check_int g "items of every rank come out in rank order" (-1) (fun () ->
      first_wrong
        [| V.Nil; V.Bool false; V.Bool true; dbl neg_infinity; int 0; dbl infinity; str ""; kw "a"; sym "a"; list []; map []; set [] |]
        (set_of [ set []; map []; list []; sym "a"; kw "a"; str ""; dbl infinity; int 0; dbl neg_infinity; V.Bool true; V.Bool false; V.Nil ]))

(* ------------------------------------------------------------------ *)
(* 6. Canonical printer                                                *)
(* ------------------------------------------------------------------ *)

let read_vectors path =
  let text = In_channel.with_open_bin path In_channel.input_all in
  let vectors = List.filter_map
    (fun line ->
      if line = "" || line.[0] = '#' then None
      else
        match String.index_opt line '\t' with
        | Some i -> Some (String.sub line 0 i, String.sub line (i + 1) (String.length line - i - 1))
        | None -> failwith (Printf.sprintf "%s: a line without a tab: %S" path line))
    (String.split_on_char '\n' text) in
  if vectors = [] then failwith (path ^ ": no vector");
  vectors

let bytes_of_hex path hex =
  if hex = "-" then ""
  else if String.length hex mod 2 <> 0 then failwith (path ^ ": odd number of hexadecimal digits: " ^ hex)
  else String.init (String.length hex / 2) (fun i -> Char.chr (int_of_string ("0x" ^ String.sub hex (2 * i) 2)))

let prints g what expected value = check_string g ("print " ^ what) expected (fun () -> P.to_string (bud ()) value)

let printer dir g =
  let p expected value = prints g expected expected value in
  (* Scalars. *)
  p "nil" V.Nil;
  p "true" (V.Bool true);
  p "false" (V.Bool false);
  (* Integers in decimal. *)
  p "0" (int 0);
  p "1" (int 1);
  p "-1" (int (-1));
  p "42" (int 42);
  p "-4611686018427387904" (int min_int);
  p "4611686018427387903" (int max_int);
  p "9223372036854775808" (big "9223372036854775808");
  p "-9223372036854775809" (big "-9223372036854775809");
  p "123456789012345678901234567890" (big "123456789012345678901234567890");
  p "-123456789012345678901234567890" (big "-123456789012345678901234567890");
  p ("1" ^ String.make 400 '0') (big (pow10 400));
  prints g "the integer read from 007" "7" (big "007");
  prints g "the integer read from -0" "0" (big "-0");
  (* Ratios as N/D, reduced, the sign on the numerator. *)
  p "1/2" (ratio 1 2);
  p "-1/2" (ratio (-1) 2);
  p "22/7" (ratio 22 7);
  prints g "ratio 2 4" "1/2" (ratio 2 4);
  prints g "ratio 1 -2" "-1/2" (ratio 1 (-2));
  prints g "ratio -3 -6" "1/2" (ratio (-3) (-6));
  prints g "ratio 4 2" "2" (ratio 4 2);
  prints g "ratio 0 5" "0" (ratio 0 5);
  prints g "ratio -10 4" "-5/2" (ratio (-10) 4);
  p "1/1000000000000000000000000000000" (big_ratio "1" (pow10 30));
  (* 10^29 + 1 ends with 1: it shares no factor with 10. *)
  p "-100000000000000000000000000001/10" (big_ratio "-100000000000000000000000000001" "10");
  (* Doubles: the special values. Finite non-zero doubles come from the
     corpus below. *)
  p "0.0" (dbl 0.0);
  p "-0.0" (dbl (-0.0));
  p "##NaN" (nan_value ());
  prints g "a NaN of the other sign" "##NaN" (dbl (Float.neg Float.nan));
  prints g "a NaN with another payload" "##NaN" (dbl (Int64.float_of_bits 0x7ff0000000000001L));
  p "##Inf" (dbl infinity);
  p "##-Inf" (dbl neg_infinity);
  (* The boundaries of the format rule, also in the corpus: the exponent e
     of the first digit is positional from -7 to 20. *)
  p "1.0" (dbl 1.0);
  p "-1.0" (dbl (-1.0));
  p "0.1" (dbl 0.1);
  p "1.5" (dbl 1.5);
  p "100.0" (dbl 100.0);
  p "123456789.0" (dbl 123456789.0);
  p "100000000000000000000.0" (dbl 1e20);
  p "1.0e21" (dbl 1e21);
  p "0.0000001" (dbl 1e-7);
  p "1.0e-8" (dbl 1e-8);
  p "1.5e-8" (dbl 1.5e-8);
  p "1.2345e25" (dbl 1.2345e25);
  p "5.0e-324" (dbl 5e-324);
  p "1.7976931348623157e308" (dbl max_float);
  p "0.30000000000000004" (dbl (0.1 +. 0.2));
  List.iter
    (fun file ->
      let path = Filename.concat dir file in
      List.iter
        (fun (hex, expected) ->
          if String.length hex <> 16 then failwith (path ^ ": expected 16 hexadecimal digits: " ^ hex);
          let x = Int64.float_of_bits (Int64.of_string ("0x" ^ hex)) in
          prints g (Printf.sprintf "the double of bits %s (%s)" hex file) expected (dbl x);
          (* The rule prints the sign apart from the digits. *)
          let opposite = if expected.[0] = '-' then String.sub expected 1 (String.length expected - 1) else "-" ^ expected in
          prints g (Printf.sprintf "the opposite of the double of bits %s (%s)" hex file) opposite (dbl (-.x)))
        (read_vectors path))
    [ "doubles-hand.tsv"; "doubles-generated.tsv" ];
  (* Strings: the escapes. More in the corpus. *)
  p {|""|} (str "");
  p {|"a"|} (str "a");
  prints g "a string with a double quote" {|"\""|} (str "\"");
  prints g "a string with a backslash" {|"\\"|} (str "\\");
  prints g "a string with a line feed" {|"\n"|} (str "\n");
  prints g "a string with a tab" {|"\t"|} (str "\t");
  prints g "a string with a carriage return" {|"\r"|} (str "\r");
  prints g "a string with U+0000" {|"\u0000"|} (str "\000");
  prints g "a string with U+001F" {|"\u001f"|} (str "\x1f");
  prints g "a string with U+007F" {|"\u007f"|} (str "\x7f");
  prints g "a string with U+0080" "\"\xc2\x80\"" (str "\xc2\x80");
  prints g "a string with e acute" "\"\xc3\xa9\"" (str "\xc3\xa9");
  prints g "a string with an emoji" "\"\xf0\x9f\x98\x80\"" (str "\xf0\x9f\x98\x80");
  (let path = Filename.concat dir "strings.tsv" in
   List.iter
     (fun (hex, expected) -> prints g (Printf.sprintf "the string of bytes %s (strings.tsv)" hex) expected (str (bytes_of_hex path hex)))
     (read_vectors path));
  (* Keywords and symbols. *)
  p ":a" (kw "a");
  p ":ns/a" (kw ~ns:"ns" "a");
  p ":my.ns/long-name?" (kw ~ns:"my.ns" "long-name?");
  p ":+" (kw "+");
  p "a" (sym "a");
  p "ns/a" (sym ~ns:"ns" "a");
  p "my.ns/long-name!" (sym ~ns:"my.ns" "long-name!");
  p "+" (sym "+");
  p "\xc3\xa9t\xc3\xa9" (sym "\xc3\xa9t\xc3\xa9");
  (* Collections. *)
  p "()" (list []);
  p "[]" (vec []);
  p "{}" (map []);
  p "#{}" (set []);
  p "(1)" (list [ int 1 ]);
  p "[1]" (vec [ int 1 ]);
  p "{1 2}" (map [ (int 1, int 2) ]);
  p "#{1}" (set [ int 1 ]);
  p "(1 2 3)" (list [ int 1; int 2; int 3 ]);
  p "[1 2 3]" (vec [ int 1; int 2; int 3 ]);
  p "(quote a)" (list [ sym "quote"; sym "a" ]);
  p {|[nil true false 1 -1/2 1.5 "s" :k s]|}
    (vec [ V.Nil; V.Bool true; V.Bool false; int 1; ratio (-1) 2; dbl 1.5; str "s"; kw "k"; sym "s" ]);
  p {|[1 (2 "x") {:a #{1 2}} [] () {} #{}]|}
    (vec [ int 1; list [ int 2; str "x" ]; map [ (kw "a", set [ int 2; int 1 ]) ]; vec []; list []; map []; set [] ]);
  p "{:a {:b [1 2 {:c nil}]}}" (map [ (kw "a", map [ (kw "b", vec [ int 1; int 2; map [ (kw "c", V.Nil) ] ]) ]) ]);
  p "[[[[[]]]]]" (vec [ vec [ vec [ vec [ vec [] ] ] ] ]);
  p "((()))" (list [ list [ list [] ] ]);
  p "#{#{#{}}}" (set [ set [ set [] ] ]);
  p "{{} {}}" (map [ (map [], map []) ]);
  p {|("a b" "c,d")|} (list [ str "a b"; str "c,d" ]);
  (* A NaN is printable inside a collection, and as a map value. *)
  p "[##NaN (##Inf ##-Inf)]" (vec [ nan_value (); list [ dbl infinity; dbl neg_infinity ] ]);
  p "{1 ##NaN}" (map [ (int 1, nan_value ()) ]);
  (* Maps and sets print in canonical order, whatever the insertion order.
     The items below are in canonical order (see the ladder): nil; false,
     true; numbers -1 < 0 < -0.0 < 0.0 < 1/2 < 1 < 1.0; a string; keywords
     without then with a namespace; symbols likewise; the sequences () and
     [1]; a map; a set. *)
  let ordered () =
    [
      V.Nil; V.Bool false; V.Bool true; int (-1); int 0; dbl (-0.0); dbl 0.0; ratio 1 2; int 1; dbl 1.0; str "a"; kw "a"; kw "b";
      kw ~ns:"n" "a"; sym "a"; sym ~ns:"n" "a"; list []; vec [ int 1 ]; map []; set [];
    ]
  in
  let set_text = {|#{nil false true -1 0 -0.0 0.0 1/2 1 1.0 "a" :a :b :n/a a n/a () [1] {} #{}}|} in
  let map_text = {|{nil 0 false 1 true 2 -1 3 0 4 -0.0 5 0.0 6 1/2 7 1 8 1.0 9 "a" 10 :a 11 :b 12 :n/a 13 a 14 n/a 15 () 16 [1] 17 {} 18 #{} 19}|} in
  seed 606;
  let indexed = Array.of_list (List.mapi (fun i v -> (v, int i)) (ordered ())) in
  List.iter
    (fun (label, entries) ->
      let entries = Array.to_list entries in
      prints g ("a set built in " ^ label ^ " order") set_text (set (List.map fst entries));
      prints g ("a map built in " ^ label ^ " order") map_text (map entries))
    [
      ("increasing", indexed);
      ("decreasing", Array.of_list (List.rev (Array.to_list indexed)));
      ("shuffled (1)", shuffle indexed);
      ("shuffled (2)", shuffle indexed);
      ("shuffled (3)", shuffle indexed);
    ];
  prints g "a map of maps built in decreasing order" "{{1 1} :x {1 1 2 1} :y {1 2} :z}"
    (map [ (map [ (int 1, int 2) ], kw "z"); (map [ (int 2, int 1); (int 1, int 1) ], kw "y"); (map [ (int 1, int 1) ], kw "x") ]);
  prints g "a set of sequences built in decreasing order" "#{() [nil] (1) [1 2] (1.0) [2]}"
    (set [ vec [ int 2 ]; list [ dbl 1.0 ]; vec [ int 1; int 2 ]; list [ int 1 ]; vec [ V.Nil ]; list [] ]);
  (* A list and a vector are equal and print differently; a map keeps the
     first of two equal keys. *)
  prints g "the list (1 2)" "(1 2)" (list [ int 1; int 2 ]);
  prints g "the vector [1 2]" "[1 2]" (vec [ int 1; int 2 ]);
  prints g "a map given [1 2] then (1 2) as key" "{[1 2] :second}" (map [ (vec [ int 1; int 2 ], kw "first"); (list [ int 1; int 2 ], kw "second") ]);
  (* Annotations are not printed. *)
  let ann =
    {
      V.location = Some (location 3);
      metadata = Some (map_of [ (kw "doc", str "text") ]);
      literal = Some [ kw "z"; int 1; kw "a"; int 2 ];
    }
  in
  prints g "an annotated symbol" "a" (V.annotate ann (sym "a"));
  prints g "an annotated list" "(1 a)" (V.annotate ann (list [ int 1; V.annotate ann (sym "a") ]));
  prints g "an annotated vector" "[1 a]" (V.annotate ann (vec [ int 1; V.annotate ann (sym "a") ]));
  prints g "an annotated map, whose literal is in another order" "{:a 2 :z 1}" (V.annotate ann (map [ (kw "z", int 1); (kw "a", int 2) ]));
  prints g "an annotated set, whose literal is in another order" "#{1 2 :a :z}" (V.annotate ann (set [ kw "z"; int 1; kw "a"; int 2 ]));
  (* Byte stability: equal values built apart print the same bytes, and
     printing twice gives the same bytes. *)
  check_bool g "printing one value twice gives the same bytes" true (fun () ->
      let v = map [ (kw "b", vec [ dbl 0.1; ratio 1 3 ]); (kw "a", set [ str "x"; int 1 ]) ] in
      let once = P.to_string (bud ()) v in
      String.equal once (P.to_string (bud ()) v) && String.equal once {|{:a #{1 "x"} :b [0.1 1/3]}|});
  (* [print] appends to the buffer and adds no line end. *)
  check_string g "print appends to the buffer" "before [1 2] (3)" (fun () ->
      let buffer = Buffer.create 16 in
      Buffer.add_string buffer "before ";
      P.print (bud ()) buffer (vec [ int 1; int 2 ]);
      Buffer.add_char buffer ' ';
      P.print (bud ()) buffer (list [ int 3 ]);
      Buffer.contents buffer);
  (* [document]: each value on its own line, each line ended by a line feed. *)
  check_string g "document of no value" "" (fun () -> P.document (bud ()) []);
  check_string g "document of one value" "nil\n" (fun () -> P.document (bud ()) [ V.Nil ]);
  check_string g "document of several values" "nil\n1\n\"a\\nb\"\n[]\n{:a 1}\n#{1 2}\n(a b)\n-0.0\n" (fun () ->
      P.document (bud ())
        [ V.Nil; int 1; str "a\nb"; vec []; map [ (kw "a", int 1) ]; set [ int 2; int 1 ]; list [ sym "a"; sym "b" ]; dbl (-0.0) ]);
  (* A long collection prints whole. *)
  check_string g "a vector of 1,000 integers" ("[" ^ String.concat " " (List.map string_of_int (range 1000)) ^ "]") (fun () ->
      P.to_string (bud ()) (vec (List.map int (range 1000))));
  check_string g "a set of 1,000 integers built in decreasing order" ("#{" ^ String.concat " " (List.map string_of_int (range 1000)) ^ "}") (fun () ->
      P.to_string (bud ()) (set (List.rev_map int (range 1000))))

(* ------------------------------------------------------------------ *)
(* 7. Limits                                                           *)
(* ------------------------------------------------------------------ *)

(* [depth] vectors (or lists) around nil, built without recursion. *)
let nest_vectors depth =
  let v = ref V.Nil in
  for _ = 1 to depth do
    v := V.Vector (V.Vector.push V.Vector.empty !v, V.no_annotation)
  done;
  !v

let nest_lists depth =
  let v = ref V.Nil in
  for _ = 1 to depth do
    v := V.List ([ !v ], V.no_annotation)
  done;
  !v

(* Clarification V1: [equal], [compare], [check_orderable] and [print] count
   one nesting level per collection they enter, an empty one included, and
   raise [Exhausted Depth] beyond [max_depth]. [print] enters every
   collection; [equal] and the ordering part of [compare] enter what they
   need to decide. Where that applies, the right result is a failure too. *)
let beyond_depth g what thunk =
  g.cases <- g.cases + 1;
  match thunk () with
  | _ -> fail g what "exception Exhausted Depth" "a result"
  | exception B.Exhausted B.Depth -> ()
  | exception e -> fail g what "exception Exhausted Depth" (exn_text e)

(* V1 again: [check_orderable], and the orderability check of [compare], need
   not enter map keys and set items, which are orderable by construction;
   [Map.add] and [Set.add] may or may not count the depth of the key or item.
   For those, beyond the limit, two outcomes are accepted: [Exhausted Depth],
   or the right result. Anything else, a stack overflow included, fails. *)
let depth_or_result g what show expected thunk =
  g.cases <- g.cases + 1;
  match thunk () with
  | r -> if r <> expected then fail g what ("exception Exhausted Depth, or " ^ show expected) (show r)
  | exception B.Exhausted B.Depth -> ()
  | exception e -> fail g what ("exception Exhausted Depth, or " ^ show expected) (exn_text e)

let budget_of_depth max_depth = B.start ~now:Sys.time ~time_ms:60_000.0 ~memory_bytes:1073741824.0 ~max_depth

(* The ways to put one value one collection deeper, each with the canonical
   text of the result given the text of the value. *)
let wrappers () =
  [|
    ("list", (fun v -> list [ v ]), fun s -> "(" ^ s ^ ")");
    ("vector", (fun v -> vec [ v ]), fun s -> "[" ^ s ^ "]");
    ("map value", (fun v -> map [ (kw "k", v) ]), fun s -> "{:k " ^ s ^ "}");
    ("set item", (fun v -> set [ v ]), fun s -> "#{" ^ s ^ "}");
    ("map key", (fun v -> map [ (v, V.Nil) ]), fun s -> "{" ^ s ^ " nil}");
  |]

(* [nest_pattern pattern depth (leaf, leaf_text)]: the leaf inside [depth]
   collections, the outermost one made by [pattern.(0)], the next one by
   [pattern.(1)], and so on in a cycle; with its canonical text. The leaf is
   a scalar, so the value is exactly [depth] collections deep. *)
let nest_pattern pattern depth leaf =
  let w = wrappers () in
  let v = ref leaf in
  for level = depth downto 1 do
    let _, wrap, text = w.(pattern.((level - 1) mod Array.length pattern)) in
    v := (wrap (fst !v), text (snd !v))
  done;
  !v

(* The exact unit: [make ()] builds a value [depth] collections deep, whose
   canonical text is [text]. It passes with [max_depth = depth] and raises
   with [max_depth = depth - 1]. [depth] is at least 2: a limit is positive.

   [keyed] says that every collection of the deepest level is a set, or is
   reached only through a map key or a set item. An orderability check that
   trusts keys and items never enters that level: [check_orderable], and
   [compare] with a value of another rank, which only has orderability to
   check, may then return their result instead of raising. [equal], [print]
   and [compare] of two such values, which walks them to order them, raise
   in every shape. *)
let depth_unit g ~keyed label depth make text =
  let x = make () and y = make () in
  let at limit what = Printf.sprintf "%s, %d collections deep, max_depth %d: %s" label depth limit what in
  let exact () = budget_of_depth depth and short () = budget_of_depth (depth - 1) in
  check_bool g (at depth "equal") true (fun () -> V.equal (exact ()) x y);
  check_int g (at depth "compare") 0 (fun () -> V.compare (exact ()) x y);
  check g (at depth "check_orderable") show_unit () (fun () -> V.check_orderable (exact ()) x);
  check_string g (at depth "print") text (fun () -> P.to_string (exact ()) x);
  check_string g (at depth "document") (text ^ "\n" ^ text ^ "\n") (fun () -> P.document (exact ()) [ x; y ]);
  (* nil is below every collection; the deep side is still walked, since
     [compare] checks that both sides are orderable. *)
  check_int g (at depth "compare nil with it") (-1) (fun () -> sign (V.compare (exact ()) V.Nil x));
  check_int g (at depth "compare it with nil") 1 (fun () -> sign (V.compare (exact ()) x V.Nil));
  beyond_depth g (at (depth - 1) "equal") (fun () -> V.equal (short ()) x y);
  beyond_depth g (at (depth - 1) "compare") (fun () -> V.compare (short ()) x y);
  beyond_depth g (at (depth - 1) "equal with itself") (fun () -> V.equal (short ()) x x);
  beyond_depth g (at (depth - 1) "compare with itself") (fun () -> V.compare (short ()) x x);
  beyond_depth g (at (depth - 1) "print") (fun () -> P.to_string (short ()) x);
  if keyed then (
    depth_or_result g (at (depth - 1) "check_orderable") show_unit () (fun () -> V.check_orderable (short ()) x);
    depth_or_result g (at (depth - 1) "compare nil with it") show_int (-1) (fun () -> sign (V.compare (short ()) V.Nil x));
    depth_or_result g (at (depth - 1) "compare it with nil") show_int 1 (fun () -> sign (V.compare (short ()) x V.Nil)))
  else (
    beyond_depth g (at (depth - 1) "check_orderable") (fun () -> V.check_orderable (short ()) x);
    beyond_depth g (at (depth - 1) "compare nil with it") (fun () -> V.compare (short ()) V.Nil x);
    beyond_depth g (at (depth - 1) "compare it with nil") (fun () -> V.compare (short ()) x V.Nil))

let limits g =
  (* One level per collection entered, whatever the collection. *)
  List.iter
    (fun (label, pattern) ->
      List.iter
        (fun depth ->
          let make () = fst (nest_pattern pattern depth (V.Nil, "nil")) in
          (* Wrappers 3 and 4 are the set item and the map key. *)
          let keyed = Array.exists (fun w -> w = 3 || w = 4) (Array.sub pattern 0 (min depth (Array.length pattern))) in
          depth_unit g ~keyed label depth make (snd (nest_pattern pattern depth (V.Nil, "nil"))))
        [ 2; 3; 7; 33; 100 ])
    [
      ("lists", [| 0 |]);
      ("vectors", [| 1 |]);
      ("map values", [| 2 |]);
      ("set items", [| 3 |]);
      ("map keys", [| 4 |]);
      ("list, vector, map value, set item, map key in turn", [| 0; 1; 2; 3; 4 |]);
      ("set item, map value, vector, list in turn", [| 3; 2; 1; 0 |]);
      ("map value and map key in turn", [| 2; 4 |]);
      ("vector and list in turn", [| 1; 0 |]);
      ("map value, list and vector in turn", [| 2; 0; 1 |]);
      ("vector, list, vector, then a map key", [| 1; 0; 1; 4 |]);
      ("list, map value, list, map value, then a set item", [| 0; 2; 0; 2; 3 |]);
    ];
  (* An empty collection counts as entered: the innermost collection is
     empty. Under lists, vectors and map values only, every operation
     raises one level short, except that an orderability check has nothing
     to enter in a set. *)
  List.iter
    (fun (leaf_label, leaf, leaf_text, leaf_is_set) ->
      List.iter
        (fun (label, pattern, through_keys) ->
          List.iter
            (fun depth ->
              let build () = nest_pattern pattern (depth - 1) (leaf (), leaf_text) in
              depth_unit g ~keyed:(leaf_is_set || through_keys) (Printf.sprintf "%s inside %s" leaf_label label) depth
                (fun () -> fst (build ()))
                (snd (build ())))
            [ 2; 3; 8; 100 ])
        [
          ("lists", [| 0 |], false);
          ("vectors", [| 1 |], false);
          ("map values", [| 2 |], false);
          ("vector, list and map value in turn", [| 1; 0; 2 |], false);
          ("set items", [| 3 |], true);
          ("map keys", [| 4 |], true);
        ])
    [
      ("the empty list", (fun () -> list []), "()", false);
      ("the empty vector", (fun () -> vec []), "[]", false);
      ("the empty map", (fun () -> map []), "{}", false);
      ("the empty set", (fun () -> set []), "#{}", true);
    ];
  (* A list and a vector twin, equal and of the same depth. *)
  List.iter
    (fun depth ->
      let l = fst (nest_pattern [| 0 |] depth (int 1, "1")) and v = fst (nest_pattern [| 1 |] depth (int 1, "1")) in
      let at limit what = Printf.sprintf "%d lists and %d vectors around 1, max_depth %d: %s" depth depth limit what in
      check_bool g (at depth "equal") true (fun () -> V.equal (budget_of_depth depth) l v);
      check_int g (at depth "compare") 0 (fun () -> V.compare (budget_of_depth depth) l v);
      beyond_depth g (at (depth - 1) "equal") (fun () -> V.equal (budget_of_depth (depth - 1)) l v);
      beyond_depth g (at (depth - 1) "compare") (fun () -> V.compare (budget_of_depth (depth - 1)) l v))
    [ 2; 5; 64 ];
  (* Depth is the deepest nesting, not the number of collections: leaving a
     collection gives its level back. The deep items are first, last, or
     between shallow ones. *)
  List.iter
    (fun depth ->
      (* Deep items made of vectors, map values and lists only. *)
      let inner () = nest_pattern [| 1; 2; 0 |] (depth - 1) (int 1, "1") in
      let t = snd (inner ()) in
      let deep () = fst (inner ()) in
      let depth_unit g label depth make text =
        depth_unit g ~keyed:(String.length label > 5 && String.sub label 0 5 = "a set") label depth make text
      in
      depth_unit g "a vector of three deep items" depth (fun () -> vec [ deep (); deep (); deep () ]) (Printf.sprintf "[%s %s %s]" t t t);
      depth_unit g "a list whose last item is deep" depth
        (fun () -> list [ vec [ int 1 ]; list [ int 2 ]; map [ (int 3, int 4) ]; set [ int 5 ]; int 6; deep () ])
        (Printf.sprintf "([1] (2) {3 4} #{5} 6 %s)" t);
      depth_unit g "a vector whose first item is deep" depth
        (fun () -> vec [ deep (); int 6; set [ int 5 ]; map [ (int 3, int 4) ]; list [ int 2 ]; vec [ int 1 ] ])
        (Printf.sprintf "[%s 6 #{5} {3 4} (2) [1]]" t);
      depth_unit g "a map of two deep values" depth (fun () -> map [ (int 1, deep ()); (int 2, deep ()) ]) (Printf.sprintf "{1 %s 2 %s}" t t);
      (* Here the set has one item: the two deep ones are equal. *)
      depth_unit g "a set of a deep item and scalars" depth (fun () -> set [ deep (); int 1; deep (); str "s" ]) (Printf.sprintf "#{1 \"s\" %s}" t))
    [ 2; 3; 4; 9; 50 ];
  (* One deep item reachable through lists and vectors, another through a
     map key: the first one keeps every check strict. Then both through
     keys or items: orderability may trust them. *)
  List.iter
    (fun depth ->
      let plain () = nest_pattern [| 1; 0 |] (depth - 1) (int 1, "1") in
      let through_key () = nest_pattern [| 4; 1 |] (depth - 1) (int 1, "1") in
      let through_item () = nest_pattern [| 3; 0 |] (depth - 1) (int 1, "1") in
      depth_unit g ~keyed:false "a vector of an item deep through a map key and an item deep through vectors" depth
        (fun () -> vec [ fst (through_key ()); fst (plain ()) ])
        (Printf.sprintf "[%s %s]" (snd (through_key ())) (snd (plain ())));
      depth_unit g ~keyed:true "a vector of an item deep through a map key and an item deep through a set" depth
        (fun () -> vec [ fst (through_key ()); int 1; fst (through_item ()) ])
        (Printf.sprintf "[%s 1 %s]" (snd (through_key ())) (snd (through_item ())));
      depth_unit g ~keyed:false "a map whose key and whose value are deep" depth
        (fun () -> map [ (fst (plain ()), fst (plain ())) ])
        (Printf.sprintf "{%s %s}" (snd (plain ())) (snd (plain ())));
      depth_unit g ~keyed:true "a map whose key is deep and whose value is not" depth
        (fun () -> map [ (fst (plain ()), vec []) ])
        (Printf.sprintf "{%s []}" (snd (plain ()))))
    [ 3; 4; 9; 50 ];
  List.iter
    (fun (label, nest, opening, closing) ->
      (* Well within the limit: 40 levels under a limit of 100. *)
      let depth = 40 in
      let x = nest depth and y = nest depth in
      let text = String.make depth opening ^ "nil" ^ String.make depth closing in
      let at what = Printf.sprintf "%d nested %s, max_depth 100: %s" depth label what in
      check_bool g (at "equal") true (fun () -> V.equal (budget_of_depth 100) x y);
      check_int g (at "compare") 0 (fun () -> V.compare (budget_of_depth 100) x y);
      check g (at "check_orderable") show_unit () (fun () -> V.check_orderable (budget_of_depth 100) x);
      check_string g (at "print") text (fun () -> P.to_string (budget_of_depth 100) x);
      check_int g (at "compare with one level less") 1 (fun () -> sign (V.compare (budget_of_depth 100) x (nest (depth - 1))));
      (* Far beyond the limit: 10,000 levels under a limit of 100. *)
      let depth = 10_000 in
      let x = nest depth and y = nest depth in
      let text = String.make depth opening ^ "nil" ^ String.make depth closing in
      let at what = Printf.sprintf "%d nested %s, max_depth 100: %s" depth label what in
      beyond_depth g (at "equal") (fun () -> V.equal (budget_of_depth 100) x y);
      beyond_depth g (at "equal with itself") (fun () -> V.equal (budget_of_depth 100) x x);
      beyond_depth g (at "compare") (fun () -> V.compare (budget_of_depth 100) x y);
      beyond_depth g (at "check_orderable") (fun () -> V.check_orderable (budget_of_depth 100) x);
      beyond_depth g (at "print") (fun () -> P.to_string (budget_of_depth 100) x);
      beyond_depth g (at "document") (fun () -> P.document (budget_of_depth 100) [ V.Nil; x ]);
      depth_or_result g (at "Map.add as a key: cardinal") show_int 1 (fun () ->
          V.Map.cardinal (V.Map.add (budget_of_depth 100) x V.Nil V.Map.empty));
      depth_or_result g (at "Set.add as an item: cardinal") show_int 1 (fun () -> V.Set.cardinal (V.Set.add (budget_of_depth 100) x V.Set.empty));
      (* At the limit of the ample budget: 10,000 levels under a limit of
         10,000 work, without a stack overflow; 10,001 levels do not. *)
      let at what = Printf.sprintf "%d nested %s, max_depth 10000: %s" depth label what in
      check_bool g (at "equal") true (fun () -> V.equal (ample ()) x y);
      check_int g (at "compare") 0 (fun () -> V.compare (ample ()) x y);
      check g (at "check_orderable") show_unit () (fun () -> V.check_orderable (ample ()) x);
      check_string g (at "print") text (fun () -> P.to_string (ample ()) x);
      let x = nest (depth + 1) and y = nest (depth + 1) in
      let at what = Printf.sprintf "%d nested %s, max_depth 10000: %s" (depth + 1) label what in
      beyond_depth g (at "equal") (fun () -> V.equal (ample ()) x y);
      beyond_depth g (at "compare") (fun () -> V.compare (ample ()) x y);
      beyond_depth g (at "check_orderable") (fun () -> V.check_orderable (ample ()) x);
      beyond_depth g (at "print") (fun () -> P.to_string (ample ()) x))
    [ ("vectors", nest_vectors, '[', ']'); ("lists", nest_lists, '(', ')') ];
  (* Time: the host's clock jumps past the deadline after the budget opens.
     [tick] checks the limits every few hundred calls, and every loop whose
     length depends on its input ticks: 100,000 items cannot be walked. *)
  let late () =
    let clock = ref 0.0 in
    let b = B.start ~now:(fun () -> !clock) ~time_ms:1000.0 ~memory_bytes:1073741824.0 ~max_depth:10_000 in
    clock := 1.0e6;
    b
  in
  let exhausted_time what thunk =
    g.cases <- g.cases + 1;
    match thunk () with
    | _ -> fail g what "exception Exhausted Time" "a result"
    | exception B.Exhausted B.Time -> ()
    | exception e -> fail g what "exception Exhausted Time" (exn_text e)
  in
  let long_list n = list (List.init n int) in
  let l1 = long_list 100_000 and l2 = long_list 100_000 in
  let v1 = vec (List.init 100_000 int) in
  exhausted_time "equal on two lists of 100,000 items, past the deadline" (fun () -> V.equal (late ()) l1 l2);
  exhausted_time "equal on a list and a vector of 100,000 items, past the deadline" (fun () -> V.equal (late ()) l1 v1);
  exhausted_time "compare on two lists of 100,000 items, past the deadline" (fun () -> V.compare (late ()) l1 l2);
  exhausted_time "check_orderable on a list of 100,000 items, past the deadline" (fun () -> V.check_orderable (late ()) l1);
  exhausted_time "print a list of 100,000 items, past the deadline" (fun () -> P.to_string (late ()) l1);
  (* The same clock within the deadline changes nothing. *)
  check_bool g "equal on two lists of 100,000 items, clock stopped before the deadline" true (fun () ->
      let b = B.start ~now:(fun () -> 0.0) ~time_ms:1000.0 ~memory_bytes:1073741824.0 ~max_depth:10_000 in
      V.equal b l1 l2);
  (* Long sequences under an ample budget: no stack overflow. *)
  let n = 300_000 in
  let a = long_list n and b = long_list n in
  let last_differs = list (List.init n (fun i -> if i = n - 1 then int n else int i)) in
  let va = vec (List.init n int) in
  check_bool g "equal on two lists of 300,000 items" true (fun () -> V.equal (ample ()) a b);
  check_int g "compare on two lists of 300,000 items" 0 (fun () -> V.compare (ample ()) a b);
  check_bool g "equal on two lists of 300,000 items whose last items differ" false (fun () -> V.equal (ample ()) a last_differs);
  check_int g "compare on two lists of 300,000 items whose last items differ" (-1) (fun () -> sign (V.compare (ample ()) a last_differs));
  check_int g "compare, reversed, on two lists of 300,000 items whose last items differ" 1 (fun () -> sign (V.compare (ample ()) last_differs a));
  check_bool g "equal on a list and a vector of 300,000 items" true (fun () -> V.equal (ample ()) a va);
  check_int g "compare on a vector and a list of 300,000 items" 0 (fun () -> V.compare (ample ()) va b);
  check g "check_orderable on a list of 300,000 items" show_unit () (fun () -> V.check_orderable (ample ()) a);
  check_int g "print a list of 300,000 items: length of the text" (String.length (String.concat " " (List.init n string_of_int)) + 2) (fun () ->
      String.length (P.to_string (ample ()) a));
  check_not_orderable g "compare on two lists of 300,000 items ending with a NaN" (fun () ->
      let with_nan () = list (List.init n (fun i -> if i = n - 1 then nan_value () else int i)) in
      V.compare (ample ()) (with_nan ()) (with_nan ()))

(* ------------------------------------------------------------------ *)

let run dir =
  let groups =
    [
      ("equality", equality);
      ("canonical-order", canonical_order);
      ("order-properties", order_properties);
      ("non-orderable", non_orderable);
      ("vectors", vectors);
      ("maps", maps);
      ("sets", sets);
      ("printer", printer dir);
      ("limits", limits);
    ]
  in
  List.fold_left (fun ok (name, f) -> run_group name f && ok) true groups

let () = if not (run (if Array.length Sys.argv > 1 then Sys.argv.(1) else "tests/corpus/values")) then exit 1
