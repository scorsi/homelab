(* Acceptance tests of [Sexp_number] and [Sexp_budget] (SEXP-LANG-ADR-0001,
   milestone M0004, acceptance criterion 12).

   The expected values come from the vector files of [tests/corpus/numbers],
   whose oracles are derived independently of the implementation (see the
   README.md of that directory), and from algebraic properties checked on a
   deterministic pseudo-random sample.

   Usage: number_test [corpus-directory]   (default: tests/corpus/numbers)

   Every failure is printed with the vector's file and line, the operation,
   the expected and the received value; the run never stops at the first one. *)

module B = Sexp_budget
module N = Sexp_number
module I = Sexp_number.Integer

(* An ample budget for a test that is not about budgets. One is opened per
   vector, so that a slow operation cannot starve the following ones. *)
let ample () =
  B.start ~now:Sys.time ~time_ms:60_000. ~memory_bytes:1_073_741_824. ~max_depth:10_000

(* ------------------------------------------------------------------ *)
(* Reporting                                                          *)

type group = { name : string; mutable cases : int; mutable failed : int }

let all_passed = ref true
let open_groups : group list ref = ref []

let group name =
  let g = { name; cases = 0; failed = 0 } in
  open_groups := g :: !open_groups;
  g

(* Print the verdict of every group opened since the last call. *)
let report_groups () =
  List.iter
    (fun g ->
      if g.failed = 0 && g.cases > 0 then Printf.printf "PASS %s (%d cases)\n" g.name g.cases
      else begin
        all_passed := false;
        Printf.printf "FAIL %s (%d of %d cases failed)\n" g.name g.failed g.cases
      end)
    (List.rev !open_groups);
  open_groups := [];
  flush stdout

let abbreviate s =
  let n = String.length s in
  if n <= 160 then s
  else Printf.sprintf "%s...%s (%d characters)" (String.sub s 0 70) (String.sub s (n - 70) 70) n

let short s =
  let n = String.length s in
  if n <= 40 then s else Printf.sprintf "%s...(%d characters)" (String.sub s 0 24) n

let fail g where operation expected received =
  g.failed <- g.failed + 1;
  Printf.printf "FAIL %s: %s\n  expected: %s\n  received: %s\n" where operation
    (abbreviate expected) (abbreviate received)

let kind_name = function B.Time -> "Time" | B.Memory -> "Memory" | B.Depth -> "Depth" | B.Grace -> "Grace"

(* The rendering of a computation: its result, or the name of what it raised. *)
let outcome f =
  match f () with
  | s -> (s, "")
  | exception Division_by_zero -> ("Division_by_zero", "")
  | exception Invalid_argument m -> ("Invalid_argument", Printf.sprintf " (Invalid_argument %S)" m)
  | exception B.Exhausted k -> ("Exhausted " ^ kind_name k, "")
  | exception e -> ("exception " ^ Printexc.to_string e, "")

(* One case: [f ()] must render as [expected]. *)
let check g where operation expected f =
  g.cases <- g.cases + 1;
  let received, detail = outcome f in
  if not (String.equal received expected) then fail g where operation expected (received ^ detail)

(* One case of a property: [f ()] gives two renderings that must be equal. *)
let property g where name f =
  g.cases <- g.cases + 1;
  match outcome (fun () ->
            let expected, received = f () in
            if String.equal expected received then "" else expected ^ "\000" ^ received)
  with
  | "", _ -> ()
  | s, detail -> (
    match String.index_opt s '\000' with
    | Some i ->
      fail g where name (String.sub s 0 i) (String.sub s (i + 1) (String.length s - i - 1))
    | None -> fail g where name "no exception" (s ^ detail))

(* ------------------------------------------------------------------ *)
(* Reading and rendering values                                       *)

let integer_of b s =
  match I.of_decimal b s with
  | Some x -> x
  | None -> failwith (Printf.sprintf "Integer.of_decimal refused %S" (short s))

let dec b x = I.to_decimal b x

(* A double is written x and the 16 hexadecimal digits of its IEEE 754 bits. *)
let bits_of_token s =
  if String.length s = 17 && s.[0] = 'x' then Int64.of_string ("0x" ^ String.sub s 1 16)
  else failwith (Printf.sprintf "malformed double %S" (short s))

let double_of_token s = Int64.float_of_bits (bits_of_token s)
let token_of_bits bits = Printf.sprintf "x%016Lx" bits

(* Doubles are compared bit for bit, except that every NaN is "nan". *)
let show_double f = if Float.is_nan f then "nan" else token_of_bits (Int64.bits_of_float f)
let flip_sign token = token_of_bits (Int64.logxor (bits_of_token token) Int64.min_int)

(* An exact number is written N or N/D; anything starting with x is a double. *)
let number_of b s =
  if s <> "" && s.[0] = 'x' then N.double (double_of_token s)
  else
    match String.index_opt s '/' with
    | None -> N.integer (integer_of b s)
    | Some i ->
      N.ratio b
        (integer_of b (String.sub s 0 i))
        (integer_of b (String.sub s (i + 1) (String.length s - i - 1)))

(* The representation, observed through the private type: an expected text
   N/D therefore also asserts a reduced [Ratio] with the sign on N, and an
   expected N asserts an [Integer]. *)
let show b = function
  | N.Integer n -> dec b n
  | N.Ratio (n, d) -> dec b n ^ "/" ^ dec b d
  | N.Double f -> show_double f

let negate_decimal s =
  if s = "0" then s
  else if s.[0] = '-' then String.sub s 1 (String.length s - 1)
  else "-" ^ s

let sign_of_decimal s = if s = "0" then 0 else if s.[0] = '-' then -1 else 1
let sign_text c = if c < 0 then "-1" else if c > 0 then "1" else "0"

let unquote s =
  let n = String.length s in
  if n >= 2 && s.[0] = '"' && s.[n - 1] = '"' then String.sub s 1 (n - 2)
  else failwith (Printf.sprintf "malformed quoted text %s" (short s))

(* Call [f where fields] on every vector of [file]: tab-separated fields, one
   vector per line; empty lines and lines starting with # are skipped. The
   group [g] counts the vectors read; an unreadable file, an empty one and a
   vector of an unknown form are its failures. *)
let each_vector g dir file f =
  let path = Filename.concat dir file in
  match open_in_bin path with
  | exception Sys_error m ->
    g.cases <- g.cases + 1;
    fail g path "open the vector file" "a readable file" m
  | ic ->
    let rec loop number seen =
      match input_line ic with
      | exception End_of_file -> seen
      | line ->
        if line = "" || line.[0] = '#' then loop (number + 1) seen
        else begin
          g.cases <- g.cases + 1;
          f (Printf.sprintf "%s:%d" file number) (String.split_on_char '\t' line);
          loop (number + 1) (seen + 1)
        end
    in
    let seen = loop 1 0 in
    close_in ic;
    if seen = 0 then begin
      g.cases <- g.cases + 1;
      fail g path "read the vector file" "at least one vector" "none"
    end

let malformed g where fields =
  fail g where "read the vector" "a vector of a known form" (String.concat " | " (List.map short fields))

(* ------------------------------------------------------------------ *)
(* Budgets                                                            *)

let gibibyte = 1_073_741_824.

let budget_tests () =
  let g = group "budget" in
  let quiet f () = f (); "no exception" in
  let started f () = ignore (f () : B.t); "started" in
  let now () = 0. in
  check g "budget" "start with positive limits" "started"
    (started (fun () -> B.start ~now ~time_ms:1. ~memory_bytes:1. ~max_depth:1));
  List.iter
    (fun (what, time_ms, memory_bytes, max_depth) ->
      check g "budget" ("start with " ^ what) "Invalid_argument"
        (started (fun () -> B.start ~now ~time_ms ~memory_bytes ~max_depth)))
    [ ("a zero time limit", 0., gibibyte, 100);
      ("a negative time limit", -1., gibibyte, 100);
      ("a zero memory limit", 1000., 0., 100);
      ("a negative memory limit", 1000., -1., 100);
      ("a zero depth limit", 1000., gibibyte, 0);
      ("a negative depth limit", 1000., gibibyte, -1);
      ("all limits zero", 0., 0., 0) ];

  (* Time, with a fake clock: one second allowed. *)
  let timed () =
    let clock = ref 0. in
    (clock, B.start ~now:(fun () -> !clock) ~time_ms:1000. ~memory_bytes:gibibyte ~max_depth:100)
  in
  let big () = integer_of (ample ()) ("1" ^ String.make 600 '7') in
  let factor () = integer_of (ample ()) "123456789012345678901234567891" in
  check g "budget" "check, ticks and multiplications before the deadline" "no exception"
    (quiet (fun () ->
         let clock, b = timed () in
         clock := 0.5;
         B.check b;
         for _ = 1 to 100_000 do B.tick b done;
         let big = big () and factor = factor () in
         for _ = 1 to 1_000 do ignore (I.mul b big factor : I.t) done;
         B.check b));
  check g "budget" "check after the clock jumped past the deadline" "Exhausted Time"
    (quiet (fun () ->
         let clock, b = timed () in
         clock := 5.;
         B.check b));
  check g "budget" "100000 ticks after the clock jumped past the deadline" "Exhausted Time"
    (quiet (fun () ->
         let clock, b = timed () in
         clock := 5.;
         for _ = 1 to 100_000 do B.tick b done));
  check g "budget" "multiplication chain after the clock jumped past the deadline" "Exhausted Time"
    (quiet (fun () ->
         let big = big () and factor = factor () in
         let clock, b = timed () in
         clock := 5.;
         let acc = ref big in
         for _ = 1 to 5_000 do acc := I.mul b !acc factor done));
  check g "budget" "multiplication chain with the clock jumping in the middle" "Exhausted Time"
    (quiet (fun () ->
         let big = big () and factor = factor () in
         let clock, b = timed () in
         let acc = ref big in
         for i = 1 to 5_000 do
           if i = 100 then clock := 3600.;
           acc := I.mul b !acc factor
         done));

  (* Depth. *)
  let deep max_depth = B.start ~now:Sys.time ~time_ms:60_000. ~memory_bytes:gibibyte ~max_depth in
  check g "budget" "enter max_depth times" "no exception"
    (quiet (fun () ->
         let b = deep 3 in
         B.enter b; B.enter b; B.enter b));
  check g "budget" "enter beyond max_depth" "Exhausted Depth"
    (quiet (fun () ->
         let b = deep 3 in
         B.enter b; B.enter b; B.enter b; B.enter b));
  check g "budget" "enter beyond a max_depth of 1" "Exhausted Depth"
    (quiet (fun () ->
         let b = deep 1 in
         B.enter b; B.enter b));
  check g "budget" "leave restores the level" "no exception"
    (quiet (fun () ->
         let b = deep 3 in
         B.enter b; B.enter b; B.enter b; B.leave b; B.enter b; B.leave b; B.leave b; B.enter b;
         B.enter b));
  check g "budget" "enter beyond max_depth after a leave and an enter" "Exhausted Depth"
    (quiet (fun () ->
         let b = deep 3 in
         B.enter b; B.enter b; B.enter b; B.leave b; B.enter b; B.enter b));
  check g "budget" "10000 balanced enter and leave under a max_depth of 1" "no exception"
    (quiet (fun () ->
         let b = deep 1 in
         for _ = 1 to 10_000 do B.enter b; B.leave b done));

  (* Memory: 3^(2^22) needs more than 800 kB, twelve times the limit, and every
     intermediate square stays reachable. Ten minutes of real processor time,
     so that the time limit cannot be the first one exhausted. *)
  Gc.compact ();
  check g "budget" "repeated squaring under a 64 KiB memory limit" "Exhausted Memory"
    (quiet (fun () ->
         let b = B.start ~now:Sys.time ~time_ms:600_000. ~memory_bytes:65_536. ~max_depth:100 in
         let x = ref (I.of_int 3) in
         let kept = ref [] in
         for _ = 1 to 22 do
           x := I.mul b !x !x;
           kept := !x :: !kept
         done;
         B.check b;
         ignore (Sys.opaque_identity !kept)));
  check g "budget" "reserve far more than the memory limit" "Exhausted Memory"
    (quiet (fun () ->
         let b = B.start ~now:Sys.time ~time_ms:600_000. ~memory_bytes:1_048_576. ~max_depth:100 in
         B.reserve b 1e12));
  check g "budget" "reserve, tick, check, enter and leave under an ample budget" "no exception"
    (quiet (fun () ->
         let b = ample () in
         B.reserve b 64.; B.tick b; B.check b; B.enter b; B.leave b));
  Gc.compact ();
  report_groups ()

(* ------------------------------------------------------------------ *)
(* Hand-written cases                                                 *)

let basic_tests () =
  let g = group "integer and int" in
  let b = ample () in
  let w = "basic" in
  check g w "Integer.zero" "0" (fun () -> dec b I.zero);
  check g w "Integer.one" "1" (fun () -> dec b I.one);
  let ints =
    [ 0; 1; -1; 2; -2; 9; 10; -10; 255; 256; 32767; 32768; 65535; 65536; 999_999_999; 1_000_000_000;
      1 lsl 24; 1 lsl 30; (1 lsl 30) - 1; 1 lsl 31; (1 lsl 31) - 1; 1 lsl 32; (1 lsl 32) - 1;
      -(1 lsl 31); -(1 lsl 32); 1 lsl 53; 1 lsl 60; (1 lsl 60) - 1; 1 lsl 61; max_int; max_int - 1;
      min_int; min_int + 1; 1_000_000_000_000_000_000; -1_000_000_000_000_000_000 ]
  in
  List.iter
    (fun n ->
      let text = string_of_int n in
      check g w ("to_decimal (of_int " ^ text ^ ")") text (fun () -> dec b (I.of_int n));
      check g w ("to_int (of_int " ^ text ^ ")") text (fun () ->
          match I.to_int (I.of_int n) with Some m -> string_of_int m | None -> "None");
      check g w ("to_int (of_decimal " ^ text ^ ")") text (fun () ->
          match I.to_int (integer_of b text) with Some m -> string_of_int m | None -> "None");
      check g w ("equal (of_int " ^ text ^ ") (of_decimal)") "true" (fun () ->
          string_of_bool (I.equal (I.of_int n) (integer_of b text)));
      check g w ("sign (of_int " ^ text ^ ")") (string_of_int (compare n 0)) (fun () ->
          string_of_int (I.sign (I.of_int n))))
    ints;
  let no_int what x =
    check g w ("to_int " ^ what) "None" (fun () ->
        match I.to_int (x ()) with Some m -> string_of_int m | None -> "None")
  in
  no_int "(max_int + 1)" (fun () -> I.add b (I.of_int max_int) I.one);
  no_int "(min_int - 1)" (fun () -> I.sub b (I.of_int min_int) I.one);
  no_int "(negate min_int)" (fun () -> I.negate (I.of_int min_int));
  no_int "2^64" (fun () -> integer_of b "18446744073709551616");
  no_int "-(2^64)" (fun () -> integer_of b "-18446744073709551616");
  no_int "10^30" (fun () -> integer_of b ("1" ^ String.make 30 '0'));
  check g w "to_int (negate (max_int + 1))" (string_of_int min_int) (fun () ->
      match I.to_int (I.negate (I.add b (I.of_int max_int) I.one)) with
      | Some m -> string_of_int m
      | None -> "None");
  check g w "abs (of_int min_int)" (negate_decimal (string_of_int min_int)) (fun () ->
      dec b (I.abs (I.of_int min_int)));
  check g w "max_int * max_int" "21267647932558653957237540927630737409" (fun () ->
      if Sys.int_size = 63 then dec b (I.mul b (I.of_int max_int) (I.of_int max_int))
      else "21267647932558653957237540927630737409");
  check g w "divmod 7 0" "Division_by_zero" (fun () ->
      let q, r = I.divmod b (I.of_int 7) I.zero in
      dec b q ^ " " ^ dec b r);
  check g w "divmod 0 0" "Division_by_zero" (fun () ->
      let q, r = I.divmod b I.zero I.zero in
      dec b q ^ " " ^ dec b r);
  check g w "of_decimal with a line feed" "None" (fun () ->
      match I.of_decimal b "1\n" with Some x -> dec b x | None -> "None");
  check g w "of_decimal with a tab" "None" (fun () ->
      match I.of_decimal b "\t1" with Some x -> dec b x | None -> "None");
  check g w "of_decimal with a NUL" "None" (fun () ->
      match I.of_decimal b "1\0002" with Some x -> dec b x | None -> "None");

  let g = group "constructors" in
  let int n = N.of_int n and i s = integer_of b s in
  check g w "of_int 5" "5" (fun () -> show b (int 5));
  check g w "of_int (-5)" "-5" (fun () -> show b (int (-5)));
  check g w "integer (of_decimal 10^30)" ("1" ^ String.make 30 '0') (fun () ->
      show b (N.integer (i ("1" ^ String.make 30 '0'))));
  check g w "double 1.5" "x3ff8000000000000" (fun () -> show b (N.double 1.5));
  check g w "double (-0.0)" "x8000000000000000" (fun () -> show b (N.double (-0.0)));
  check g w "double nan" "nan" (fun () -> show b (N.double Float.nan));
  check g w "double infinity" "x7ff0000000000000" (fun () -> show b (N.double Float.infinity));
  check g w "is_exact 1" "true" (fun () -> string_of_bool (N.is_exact (int 1)));
  check g w "is_exact 1/2" "true" (fun () -> string_of_bool (N.is_exact (N.ratio b (i "1") (i "2"))));
  check g w "is_exact 1.0" "false" (fun () -> string_of_bool (N.is_exact (N.double 1.0)));
  check g w "is_exact nan" "false" (fun () -> string_of_bool (N.is_exact (N.double Float.nan)));
  check g w "is_exact (1 + 1.0)" "false" (fun () ->
      string_of_bool (N.is_exact (N.add b (int 1) (N.double 1.0))));
  check g w "negate 5" "-5" (fun () -> show b (N.negate (int 5)));
  check g w "negate 0" "0" (fun () -> show b (N.negate (int 0)));
  check g w "negate 3/2" "-3/2" (fun () -> show b (N.negate (N.ratio b (i "3") (i "2"))));
  check g w "negate -3/2" "3/2" (fun () -> show b (N.negate (N.ratio b (i "-3") (i "2"))));
  check g w "negate 1.5" "xbff8000000000000" (fun () -> show b (N.negate (N.double 1.5)));
  check g w "negate -infinity" "x7ff0000000000000" (fun () ->
      show b (N.negate (N.double Float.neg_infinity)));
  check g w "negate nan" "nan" (fun () -> show b (N.negate (N.double Float.nan)));

  (* The sentences of the decision and of acceptance criterion 12, one by one. *)
  let g = group "acceptance criterion 12" in
  let w = "criterion 12" in
  let e s () = number_of b s and f x () = N.double x in
  let cmp x y () = match N.compare b (x ()) (y ()) with Some c -> sign_text c | None -> "None" in
  let ratio n d = N.ratio b (i n) (i d) in
  check g w "ratio 6 4 is reduced" "3/2" (fun () -> show b (ratio "6" "4"));
  check g w "ratio 6 -4 carries the sign on the numerator" "-3/2" (fun () -> show b (ratio "6" "-4"));
  check g w "ratio 4 2 is an integer" "2" (fun () -> show b (ratio "4" "2"));
  check g w "ratio 0 5 is the integer 0" "0" (fun () -> show b (ratio "0" "5"));
  check g w "1/2 + 1/2 is an integer" "1" (fun () -> show b (N.add b (ratio "1" "2") (ratio "1" "2")));
  check g w "1 / 3 is a ratio" "1/3" (fun () -> show b (N.div b (int 1) (int 3)));
  check g w "exact and double give a double: 1/2 + 0.5" "x3ff0000000000000" (fun () ->
      show b (N.add b (ratio "1" "2") (N.double 0.5)));
  check g w "to_double 9007199254740993 (tie to even)" "x4340000000000000" (fun () ->
      show_double (N.to_double b (N.integer (i "9007199254740993"))));
  check g w "to_double 9007199254740995 (tie to even)" "x4340000000000002" (fun () ->
      show_double (N.to_double b (N.integer (i "9007199254740995"))));
  check g w "to_double 1/3" "x3fd5555555555555" (fun () -> show_double (N.to_double b (ratio "1" "3")));
  check g w "to_double 1/10" "x3fb999999999999a" (fun () -> show_double (N.to_double b (ratio "1" "10")));
  check g w "1 and 1.0 differ in exactness (= is false)" "true false" (fun () ->
      Printf.sprintf "%b %b" (N.is_exact (int 1)) (N.is_exact (N.double 1.0)));
  check g w "compare 1 1.0 (== is true)" "0" (cmp (e "1") (f 1.0));
  check g w "compare 9007199254740993 9007199254740992.0 (== is false)" "1"
    (cmp (e "9007199254740993") (f 9007199254740992.0));
  check g w "compare 9007199254740992.0 9007199254740993" "-1"
    (cmp (f 9007199254740992.0) (e "9007199254740993"));
  check g w "compare 1/3 0.3333333333333333" "1" (cmp (e "1/3") (f 0.3333333333333333));
  check g w "compare -0.0 0.0" "0" (cmp (f (-0.0)) (f 0.0));
  check g w "compare 0 -0.0" "0" (cmp (e "0") (f (-0.0)));
  check g w "compare 0.0 0" "0" (cmp (f 0.0) (e "0"));
  check g w "to_exact -0.0" "0" (fun () ->
      match N.to_exact b (N.double (-0.0)) with Some v -> show b v | None -> "None");
  check g w "to_double of a negative exact rounding to zero is -0.0" "x8000000000000000" (fun () ->
      show_double (N.to_double b (ratio "-1" ("1" ^ String.make 400 '0'))));
  check g w "1 / 0 (exact by exact zero)" "Division_by_zero" (fun () -> show b (N.div b (int 1) (int 0)));
  check g w "0 / 0 (exact by exact zero)" "Division_by_zero" (fun () -> show b (N.div b (int 0) (int 0)));
  check g w "1/2 / 0 (exact by exact zero)" "Division_by_zero" (fun () ->
      show b (N.div b (ratio "1" "2") (int 0)));
  check g w "ratio 1 0" "Division_by_zero" (fun () -> show b (ratio "1" "0"));
  check g w "ratio 0 0" "Division_by_zero" (fun () -> show b (ratio "0" "0"));
  check g w "1 / 0.0" "x7ff0000000000000" (fun () -> show b (N.div b (int 1) (N.double 0.0)));
  check g w "1 / -0.0" "xfff0000000000000" (fun () -> show b (N.div b (int 1) (N.double (-0.0))));
  check g w "0 / 0.0" "nan" (fun () -> show b (N.div b (int 0) (N.double 0.0)));
  check g w "1.0 / 0" "x7ff0000000000000" (fun () -> show b (N.div b (N.double 1.0) (int 0)));
  check g w "compare nan nan" "None" (cmp (f Float.nan) (f Float.nan));
  check g w "compare nan 1" "None" (cmp (f Float.nan) (e "1"));
  check g w "compare 1 nan" "None" (cmp (e "1") (f Float.nan));
  check g w "compare infinity 10^400" "1"
    (cmp (f Float.infinity) (e ("1" ^ String.make 400 '0')));
  check g w "double_of_decimal with a line feed" "Invalid_argument" (fun () ->
      show_double (N.double_of_decimal "1\n"));
  check g w "double_of_decimal with a NUL" "Invalid_argument" (fun () ->
      show_double (N.double_of_decimal "1\0005"));
  report_groups ()

(* ------------------------------------------------------------------ *)
(* Vector files                                                       *)

let integer_vectors dir =
  let file = group "integer.tsv vectors read" in
  let g_add = group "integer add and sub" and g_mul = group "integer mul" in
  let g_div = group "integer divmod" and g_gcd = group "integer gcd" in
  let g_cmp = group "integer compare and equal" and g_dec = group "integer of_decimal" in
  let g_unary = group "integer sign, negate, abs and to_decimal" in
  each_vector file dir "integer.tsv" (fun where fields ->
      let b = ample () in
      let int = integer_of b in
      let op name x y = Printf.sprintf "%s %s %s" name (short x) (short y) in
      (* What the canonical text of an operand says about it. *)
      let unary s =
        let u name expected f = check g_unary where (name ^ " " ^ short s) expected f in
        u "to_decimal of of_decimal" s (fun () -> dec b (int s));
        u "sign" (string_of_int (sign_of_decimal s)) (fun () -> string_of_int (I.sign (int s)));
        u "negate" (negate_decimal s) (fun () -> dec b (I.negate (int s)));
        u "abs" (if sign_of_decimal s < 0 then negate_decimal s else s) (fun () -> dec b (I.abs (int s)));
        u "compare with itself" "0 true" (fun () ->
            Printf.sprintf "%d %b" (I.compare (int s) (int s)) (I.equal (int s) (int s)))
      in
      let divmod x y () =
        let q, r = I.divmod b (int x) (int y) in
        dec b q ^ " " ^ dec b r
      in
      match fields with
      | [ "add"; x; y; r ] ->
        check g_add where (op "add" x y) r (fun () -> dec b (I.add b (int x) (int y)));
        check g_add where (op "add (swapped)" y x) r (fun () -> dec b (I.add b (int y) (int x)));
        check g_add where (op "sub from the sum" r y) x (fun () -> dec b (I.sub b (int r) (int y)));
        unary x; unary y
      | [ "sub"; x; y; r ] ->
        check g_add where (op "sub" x y) r (fun () -> dec b (I.sub b (int x) (int y)));
        check g_add where (op "sub (swapped)" y x) (negate_decimal r) (fun () ->
            dec b (I.sub b (int y) (int x)));
        check g_add where (op "add the negation" x y) r (fun () ->
            dec b (I.add b (int x) (I.negate (int y))));
        unary x; unary y
      | [ "mul"; x; y; r ] ->
        check g_mul where (op "mul" x y) r (fun () -> dec b (I.mul b (int x) (int y)));
        check g_mul where (op "mul (swapped)" y x) r (fun () -> dec b (I.mul b (int y) (int x)));
        check g_mul where (op "mul (first negated)" x y) (negate_decimal r) (fun () ->
            dec b (I.mul b (I.negate (int x)) (int y)));
        unary x; unary y
      | [ "divmod"; x; y; "Division_by_zero" ] ->
        check g_div where (op "divmod" x y) "Division_by_zero" (divmod x y)
      | [ "divmod"; x; y; q; r ] ->
        check g_div where (op "divmod" x y) (q ^ " " ^ r) (divmod x y);
        unary x; unary y
      | [ "gcd"; x; y; r ] ->
        check g_gcd where (op "gcd" x y) r (fun () -> dec b (I.gcd b (int x) (int y)));
        check g_gcd where (op "gcd (swapped)" y x) r (fun () -> dec b (I.gcd b (int y) (int x)));
        check g_gcd where (op "gcd (first negated)" x y) r (fun () ->
            dec b (I.gcd b (I.negate (int x)) (int y)))
      | [ "cmp"; x; y; c ] ->
        check g_cmp where (op "compare" x y) c (fun () -> sign_text (I.compare (int x) (int y)));
        check g_cmp where (op "compare (swapped)" y x) (negate_decimal c) (fun () ->
            sign_text (I.compare (int y) (int x)));
        check g_cmp where (op "equal" x y) (string_of_bool (c = "0")) (fun () ->
            string_of_bool (I.equal (int x) (int y)))
      | [ "of_decimal"; text; r ] ->
        check g_dec where ("of_decimal " ^ short text) r (fun () ->
            match I.of_decimal b (unquote text) with Some x -> dec b x | None -> "None")
      | _ -> malformed file where fields);
  report_groups ()

let ratio_vectors dir =
  let file = group "ratio.tsv vectors read" in
  let g_make = group "ratio construction" and g_arith = group "ratio arithmetic" in
  let g_canon = group "ratio operands keep their canonical form" in
  each_vector file dir "ratio.tsv" (fun where fields ->
      let b = ample () in
      let num = number_of b in
      let operand s = check g_canon where ("build " ^ short s) s (fun () -> show b (num s)) in
      let binary name f x y r =
        check g_arith where (Printf.sprintf "%s %s %s" name (short x) (short y)) r (fun () ->
            show b (f b (num x) (num y)))
      in
      match fields with
      | [ "ratio"; n; d; r ] ->
        check g_make where (Printf.sprintf "ratio %s %s" (short n) (short d)) r (fun () ->
            let v = N.ratio b (integer_of b n) (integer_of b d) in
            if N.is_exact v then show b v else "inexact " ^ show b v)
      | [ "add"; x; y; r ] ->
        binary "add" N.add x y r; binary "add (swapped)" N.add y x r; operand x; operand y
      | [ "sub"; x; y; r ] ->
        binary "sub" N.sub x y r;
        check g_arith where (Printf.sprintf "add the negation %s %s" (short x) (short y)) r (fun () ->
            show b (N.add b (num x) (N.negate (num y))));
        operand x; operand y
      | [ "mul"; x; y; r ] ->
        binary "mul" N.mul x y r; binary "mul (swapped)" N.mul y x r; operand x; operand y
      | [ "div"; x; y; r ] -> binary "div" N.div x y r; operand x; operand y
      | [ "neg"; x; r ] ->
        check g_arith where ("negate " ^ short x) r (fun () -> show b (N.negate (num x)));
        operand x
      | _ -> malformed file where fields);
  report_groups ()

let to_double_vectors dir =
  let file = group "to_double.tsv vectors read" in
  let g = group "to_double" and g_neg = group "to_double of the negation" in
  let g_same = group "to_double of a double, to_exact of an exact" in
  each_vector file dir "to_double.tsv" (fun where fields ->
      let b = ample () in
      match fields with
      | [ x; bits ] ->
        check g where ("to_double " ^ short x) bits (fun () -> show_double (N.to_double b (number_of b x)));
        if x <> "0" then
          check g_neg where ("to_double (negate " ^ short x ^ ")") (flip_sign bits) (fun () ->
              show_double (N.to_double b (N.negate (number_of b x))));
        check g_same where ("to_double (double " ^ bits ^ ")") bits (fun () ->
            show_double (N.to_double b (N.double (double_of_token bits))));
        check g_same where ("to_exact " ^ short x) x (fun () ->
            match N.to_exact b (number_of b x) with Some v -> show b v | None -> "None")
      | _ -> malformed file where fields);
  report_groups ()

let to_exact_vectors dir =
  let file = group "to_exact.tsv vectors read" in
  let g = group "to_exact" and g_back = group "to_double of to_exact" in
  each_vector file dir "to_exact.tsv" (fun where fields ->
      let b = ample () in
      match fields with
      | [ bits; r ] ->
        check g where ("to_exact " ^ bits) r (fun () ->
            match N.to_exact b (N.double (double_of_token bits)) with
            | Some v -> if N.is_exact v then show b v else "inexact " ^ show b v
            | None -> "None");
        (* -0.0 is the one finite double that does not come back. *)
        if r <> "None" && bits <> "x8000000000000000" then
          check g_back where ("to_double (to_exact " ^ bits ^ ")") bits (fun () ->
              match N.to_exact b (N.double (double_of_token bits)) with
              | Some v -> show_double (N.to_double b v)
              | None -> "None")
      | _ -> malformed file where fields);
  report_groups ()

let compare_vectors dir =
  let file = group "compare.tsv vectors read" in
  let g = group "compare" and g_swap = group "compare (swapped)" in
  each_vector file dir "compare.tsv" (fun where fields ->
      let b = ample () in
      let cmp x y () =
        match N.compare b (number_of b x) (number_of b y) with Some c -> sign_text c | None -> "None"
      in
      match fields with
      | [ x; y; r ] ->
        check g where (Printf.sprintf "compare %s %s" (short x) (short y)) r (cmp x y);
        check g_swap where (Printf.sprintf "compare %s %s" (short y) (short x))
          (if r = "None" then r else negate_decimal r)
          (cmp y x)
      | _ -> malformed file where fields);
  report_groups ()

let mixed_vectors dir =
  let file = group "mixed.tsv vectors read" in
  let g = group "arithmetic with a double" and g_swap = group "arithmetic with a double (swapped)" in
  each_vector file dir "mixed.tsv" (fun where fields ->
      let b = ample () in
      let run g name f x y r =
        check g where (Printf.sprintf "%s %s %s" name (short x) (short y)) r (fun () ->
            show b (f b (number_of b x) (number_of b y)))
      in
      match fields with
      | [ "add"; x; y; r ] -> run g "add" N.add x y r; run g_swap "add" N.add y x r
      | [ "sub"; x; y; r ] -> run g "sub" N.sub x y r
      | [ "mul"; x; y; r ] -> run g "mul" N.mul x y r; run g_swap "mul" N.mul y x r
      | [ "div"; x; y; r ] -> run g "div" N.div x y r
      | _ -> malformed file where fields);
  report_groups ()

(* The text d.ddd…e<exponent> that a (digits, exponent) pair stands for. *)
let scientific digits exponent =
  let n = String.length digits in
  String.sub digits 0 1 ^ (if n > 1 then "." ^ String.sub digits 1 (n - 1) else "") ^ "e" ^ exponent

let decimal_double_vectors dir =
  let file = group "decimal_double.tsv vectors read" in
  let g_parse = group "double_of_decimal" and g_short = group "shortest_decimal" in
  let g_neg = group "shortest_decimal of the negation" in
  let g_back = group "double_of_decimal of the shortest decimal" in
  each_vector file dir "decimal_double.tsv" (fun where fields ->
      let shortest bits () =
        let digits, e = N.shortest_decimal (double_of_token bits) in
        Printf.sprintf "%s %d" digits e
      in
      match fields with
      | [ "parse"; text; r ] ->
        check g_parse where ("double_of_decimal " ^ short text) r (fun () ->
            show_double (N.double_of_decimal (unquote text)))
      | [ "shortest"; bits; "Invalid_argument" ] ->
        check g_short where ("shortest_decimal " ^ bits) "Invalid_argument" (shortest bits)
      | [ "shortest"; bits; digits; e ] ->
        let expected = digits ^ " " ^ e in
        check g_short where ("shortest_decimal " ^ bits) expected (shortest bits);
        check g_neg where ("shortest_decimal " ^ flip_sign bits) expected (shortest (flip_sign bits));
        check g_back where ("double_of_decimal " ^ scientific digits e) bits (fun () ->
            show_double (N.double_of_decimal (scientific digits e)));
        check g_back where ("double_of_decimal -" ^ scientific digits e) (flip_sign bits) (fun () ->
            show_double (N.double_of_decimal ("-" ^ scientific digits e)))
      | _ -> malformed file where fields);
  report_groups ()

(* ------------------------------------------------------------------ *)
(* Properties on a deterministic pseudo-random sample                 *)

(* A linear congruential generator modulo 2^63 (OCaml's native int on a
   64-bit host); the top 30 bits of the state are the output. *)
let lcg = ref 0

let next () =
  lcg := (!lcg * 2862933555777941757) + 3037000493;
  (!lcg lsr 33) land 0x3FFFFFFF

let below n = next () mod n

(* The canonical decimal text of a pseudo-random integer of at most [max_digits] digits. *)
let random_decimal max_digits =
  let k = 1 + below max_digits in
  let magnitude =
    match below 14 with
    | 0 -> "0"
    | 1 -> "1" ^ String.make (k - 1) '0'
    | 2 -> String.make k '9'
    | 3 -> string_of_int (1 + below 20)
    | _ -> String.init k (fun i -> Char.chr (48 + if i = 0 then 1 + below 9 else below 10))
  in
  if magnitude <> "0" && below 2 = 0 then "-" ^ magnitude else magnitude

let random_size () = match below 10 with 0 -> 400 | 1 | 2 | 3 -> 70 | _ -> 25

let random_bits () =
  let part () = Int64.of_int (next ()) in
  let hi = part () and mid = part () and lo = part () in
  Int64.logxor (Int64.shift_left hi 34) (Int64.logxor (Int64.shift_left mid 8) lo)

(* A finite double with pseudo-random bits. *)
let random_finite () =
  let f = Int64.float_of_bits (random_bits ()) in
  if Float.is_finite f then f
  else Int64.float_of_bits (Int64.logand (Int64.bits_of_float f) 0xBFFF_FFFF_FFFF_FFFFL)

let integer_properties () =
  let g_round = group "property: of_decimal and to_decimal are inverse" in
  let g_ring = group "property: integer ring laws" in
  let g_div = group "property: integer division" in
  let g_gcd = group "property: integer gcd" in
  let g_cmp = group "property: integer compare" in
  for i = 1 to 400 do
    let b = ample () in
    let ta = random_decimal (random_size ()) and tb = random_decimal (random_size ()) in
    let tc = random_decimal (random_size ()) in
    let where = Printf.sprintf "property #%d (a = %s, b = %s, c = %s)" i (short ta) (short tb) (short tc) in
    let int = integer_of b in
    let padded =
      if ta.[0] = '-' then "-00" ^ String.sub ta 1 (String.length ta - 1) else "+00" ^ ta
    in
    let a () = int ta and b' () = int tb and c () = int tc in
    let ( + ) x y = I.add b x y and ( - ) x y = I.sub b x y and ( * ) x y = I.mul b x y in
    let d = dec b in
    property g_round where "to_decimal (of_decimal a) = a" (fun () -> (ta, d (a ())));
    property g_round where "of_decimal accepts leading zeros and +" (fun () -> (ta, d (int padded)));
    property g_ring where "a + b = b + a" (fun () -> (d (a () + b' ()), d (b' () + a ())));
    property g_ring where "(a + b) - b = a" (fun () -> (ta, d (a () + b' () - b' ())));
    property g_ring where "(a - b) + b = a" (fun () -> (ta, d (a () - b' () + b' ())));
    property g_ring where "a - a = 0" (fun () -> ("0", d (a () - a ())));
    property g_ring where "a + negate a = 0" (fun () -> ("0", d (a () + I.negate (a ()))));
    property g_ring where "(a + b) + c = a + (b + c)" (fun () ->
        (d (a () + b' () + c ()), d (a () + (b' () + c ()))));
    property g_ring where "a * b = b * a" (fun () -> (d (a () * b' ()), d (b' () * a ())));
    property g_ring where "(a * b) * c = a * (b * c)" (fun () ->
        (d (a () * b' () * c ()), d (a () * (b' () * c ()))));
    property g_ring where "a * (b + c) = a * b + a * c" (fun () ->
        (d (a () * (b' () + c ())), d ((a () * b' ()) + (a () * c ()))));
    property g_ring where "a * 1 = a, a * 0 = 0, a * -1 = negate a" (fun () ->
        ( Printf.sprintf "%s 0 %s" ta (negate_decimal ta),
          Printf.sprintf "%s %s %s" (d (a () * I.one)) (d (a () * I.zero)) (d (a () * I.of_int (-1))) ));
    property g_ring where "sign (a * b) = sign a * sign b" (fun () ->
        ( string_of_int (Stdlib.( * ) (sign_of_decimal ta) (sign_of_decimal tb)),
          string_of_int (I.sign (a () * b' ())) ));
    if tb <> "0" then begin
      property g_div where "divmod (a * b) b = (a, 0)" (fun () ->
          let q, r = I.divmod b (a () * b' ()) (b' ()) in
          (ta ^ " 0", d q ^ " " ^ d r));
      property g_div where "a = q * b + r" (fun () ->
          let q, r = I.divmod b (a ()) (b' ()) in
          (ta, d ((q * b' ()) + r)));
      property g_div where "|r| < |b|, r has the sign of a or is zero, q truncates toward zero" (fun () ->
          let q, r = I.divmod b (a ()) (b' ()) in
          let r_small = I.compare (I.abs r) (I.abs (b' ())) < 0 in
          let r_sign = I.sign r = 0 || I.sign r = sign_of_decimal ta in
          let q_sign =
            I.sign q = 0 || I.sign q = Stdlib.( * ) (sign_of_decimal ta) (sign_of_decimal tb)
          in
          ("true true true", Printf.sprintf "%b %b %b" r_small r_sign q_sign));
      property g_div where "divmod a a = (1, 0) for a <> 0" (fun () ->
          let q, r = I.divmod b (b' ()) (b' ()) in
          ("1 0", d q ^ " " ^ d r))
    end;
    property g_div where "divmod a 0 raises Division_by_zero" (fun () ->
        ( "Division_by_zero",
          match I.divmod b (a ()) I.zero with
          | q, r -> d q ^ " " ^ d r
          | exception Division_by_zero -> "Division_by_zero" ));
    property g_gcd where "gcd a b = gcd b a, never negative" (fun () ->
        let x = I.gcd b (a ()) (b' ()) in
        (d (I.gcd b (b' ()) (a ())) ^ " true", Printf.sprintf "%s %b" (d x) (I.sign x >= 0)));
    property g_gcd where "gcd a 0 = |a|" (fun () -> (d (I.abs (a ())), d (I.gcd b (a ()) I.zero)));
    if ta <> "0" || tb <> "0" then begin
      property g_gcd where "gcd a b divides a and b" (fun () ->
          let x = I.gcd b (a ()) (b' ()) in
          let _, ra = I.divmod b (a ()) x and _, rb = I.divmod b (b' ()) x in
          ("0 0", d ra ^ " " ^ d rb));
      property g_gcd where "a / gcd and b / gcd are coprime" (fun () ->
          let x = I.gcd b (a ()) (b' ()) in
          let qa, _ = I.divmod b (a ()) x and qb, _ = I.divmod b (b' ()) x in
          ("1", d (I.gcd b qa qb)))
    end;
    property g_gcd where "gcd (a * c) (b * c) = gcd a b * |c|" (fun () ->
        (d (I.gcd b (a ()) (b' ()) * I.abs (c ())), d (I.gcd b (a () * c ()) (b' () * c ()))));
    property g_cmp where "compare a b = - compare b a" (fun () ->
        ( sign_text (I.compare (a ()) (b' ())),
          sign_text (Stdlib.( ~- ) (I.compare (b' ()) (a ()))) ));
    property g_cmp where "compare a b = sign (a - b)" (fun () ->
        (string_of_int (I.sign (a () - b' ())), sign_text (I.compare (a ()) (b' ()))));
    property g_cmp where "equal a b = (compare a b = 0) = (a and b have the same text)" (fun () ->
        ( Printf.sprintf "%b %b" (ta = tb) (ta = tb),
          Printf.sprintf "%b %b" (I.equal (a ()) (b' ())) (I.compare (a ()) (b' ()) = 0) ));
    property g_cmp where "a < a + 1 and a - 1 < a" (fun () ->
        ( "-1 -1",
          Printf.sprintf "%s %s"
            (sign_text (I.compare (a ()) (a () + I.one)))
            (sign_text (I.compare (a () - I.one) (a ()))) ))
  done;
  report_groups ()

(* "ok" when [v] satisfies the invariants of the type, else what is wrong. *)
let invariant b v =
  match v with
  | N.Integer _ -> "ok"
  | N.Double _ -> "a double where an exact number is expected: " ^ show b v
  | N.Ratio (n, d) ->
    if I.sign d <= 0 then "denominator not positive: " ^ show b v
    else if I.equal d I.one then "denominator 1: " ^ show b v
    else if I.sign n = 0 then "zero numerator: " ^ show b v
    else if not (I.equal (I.gcd b n d) I.one) then "not reduced: " ^ show b v
    else "ok"

let number_properties () =
  let g_inv = group "property: every exact result is an integer or a reduced ratio" in
  let g_field = group "property: exact field laws" in
  let g_cmp = group "property: number compare" in
  let g_double = group "property: to_double is the nearest double" in
  let g_exact = group "property: to_exact and to_double are inverse on doubles" in
  let g_short = group "property: shortest_decimal is the shortest and nearest decimal that reads back" in
  let zero = N.of_int 0 in
  let cmp b x y = match N.compare b x y with Some c -> sign_text c | None -> "None" in
  let random_exact_text () =
    let n = random_decimal (random_size ()) in
    if below 4 = 0 then (n, "1")
    else
      let d = random_decimal (random_size ()) in
      (n, if d = "0" then "7" else d)
  in
  for i = 1 to 300 do
    let b = ample () in
    let (xn, xd) = random_exact_text () and (yn, yd) = random_exact_text () in
    let (zn, zd) = random_exact_text () in
    let where =
      Printf.sprintf "property #%d (x = %s / %s, y = %s / %s, z = %s / %s)" i (short xn) (short xd)
        (short yn) (short yd) (short zn) (short zd)
    in
    let mk n d () = N.ratio b (integer_of b n) (integer_of b d) in
    let x = mk xn xd and y = mk yn yd and z = mk zn zd in
    let ( +: ) p q = N.add b p q and ( -: ) p q = N.sub b p q in
    let ( *: ) p q = N.mul b p q and ( /: ) p q = N.div b p q in
    let s = show b in
    let y_zero = yn = "0" and x_zero = xn = "0" in
    List.iter
      (fun (name, f) -> property g_inv where ("invariants of " ^ name) (fun () -> ("ok", invariant b (f ()))))
      ([ ("x", x); ("negate x", fun () -> N.negate (x ())); ("x + y", fun () -> x () +: y ());
         ("x - y", fun () -> x () -: y ()); ("x * y", fun () -> x () *: y ());
         ("x * y + z", fun () -> (x () *: y ()) +: z ()) ]
      @ if y_zero then [] else [ ("x / y", fun () -> x () /: y ()); ("(x - z) / y", fun () -> (x () -: z ()) /: y ()) ]);
    property g_field where "x + y = y + x" (fun () -> (s (x () +: y ()), s (y () +: x ())));
    property g_field where "x * y = y * x" (fun () -> (s (x () *: y ()), s (y () *: x ())));
    property g_field where "(x + y) - y = x" (fun () -> (s (x ()), s (x () +: y () -: y ())));
    property g_field where "x - y = x + negate y" (fun () -> (s (x () -: y ()), s (x () +: N.negate (y ()))));
    property g_field where "x + negate x = 0" (fun () -> ("0", s (x () +: N.negate (x ()))));
    property g_field where "(x + y) + z = x + (y + z)" (fun () ->
        (s (x () +: y () +: z ()), s (x () +: (y () +: z ()))));
    property g_field where "(x * y) * z = x * (y * z)" (fun () ->
        (s (x () *: y () *: z ()), s (x () *: (y () *: z ()))));
    property g_field where "x * (y + z) = x * y + x * z" (fun () ->
        (s (x () *: (y () +: z ())), s ((x () *: y ()) +: (x () *: z ()))));
    if not y_zero then begin
      property g_field where "(x * y) / y = x" (fun () -> (s (x ()), s (x () *: y () /: y ())));
      property g_field where "(x / y) * y = x" (fun () -> (s (x ()), s (x () /: y () *: y ())));
      property g_field where "y / y = 1" (fun () -> ("1", s (y () /: y ())));
      property g_field where "x / y = x * (1 / y)" (fun () ->
          (s (x () /: y ()), s (x () *: (N.of_int 1 /: y ()))))
    end;
    property g_field where "x / 0 raises Division_by_zero" (fun () ->
        ( "Division_by_zero",
          match x () /: zero with v -> s v | exception Division_by_zero -> "Division_by_zero" ));
    property g_field where "ratio n d = integer n / integer d" (fun () ->
        (s (x ()), s (N.integer (integer_of b xn) /: N.integer (integer_of b xd))));

    (* compare, over exact numbers and doubles *)
    let f1 = random_finite () in
    let pool =
      [ ("x", x); ("y", y); ("a random double", fun () -> N.double f1);
        ("to_double x", fun () -> N.double (N.to_double b (x ()))); ("0.0", fun () -> N.double 0.0);
        ("-0.0", fun () -> N.double (-0.0)); ("infinity", fun () -> N.double Float.infinity);
        ("-infinity", fun () -> N.double Float.neg_infinity); ("0", fun () -> zero) ]
    in
    List.iter
      (fun (pn, p) ->
        property g_cmp where (Printf.sprintf "compare %s %s = 0" pn pn) (fun () -> ("0", cmp b (p ()) (p ())));
        property g_cmp where (Printf.sprintf "compare %s nan and compare nan %s" pn pn) (fun () ->
            ( "None None",
              cmp b (p ()) (N.double Float.nan) ^ " " ^ cmp b (N.double Float.nan) (p ()) ));
        List.iter
          (fun (qn, q) ->
            property g_cmp where (Printf.sprintf "compare %s %s = - compare %s %s" pn qn qn pn) (fun () ->
                (cmp b (p ()) (q ()), negate_decimal (cmp b (q ()) (p ())))))
          pool)
      pool;
    property g_cmp where "compare x y = compare (x - y) 0" (fun () ->
        (cmp b (x () -: y ()) zero, cmp b (x ()) (y ())));
    property g_cmp where "compare x 0 is the sign of the numerator" (fun () ->
        (string_of_int (sign_of_decimal xn * sign_of_decimal xd), cmp b (x ()) zero));
    property g_cmp where "x is between -infinity and infinity" (fun () ->
        ( "1 -1",
          cmp b (x ()) (N.double Float.neg_infinity) ^ " " ^ cmp b (x ()) (N.double Float.infinity) ));

    (* to_double: no neighbouring double is closer, and a tie goes to the even one *)
    let exact_of f =
      match N.to_exact b (N.double f) with Some v -> v | None -> failwith "to_exact of a finite double is None"
    in
    let distance v f =
      let d = v -: exact_of f in
      match N.compare b d zero with Some c when c < 0 -> N.negate d | _ -> d
    in
    property g_double where "to_double x is at least as close to x as its neighbours" (fun () ->
        let f = N.to_double b (x ()) in
        if not (Float.is_finite f) then
          (* only a huge x may give an infinity: it is then beyond the largest double *)
          ( (if f > 0. then "1" else "-1"),
            cmp b (x ()) (N.double (if f > 0. then Float.max_float else -.Float.max_float)) )
        else
          let verdict neighbour =
            if not (Float.is_finite neighbour) then "ok"
            else
              match N.compare b (distance (x ()) f) (distance (x ()) neighbour) with
              | Some c when c < 0 -> "ok"
              | Some 0 ->
                if Int64.logand (Int64.bits_of_float f) 1L = 0L then "ok" else "a tie went to the odd double"
              | _ -> Printf.sprintf "%s is closer than %s" (show_double neighbour) (show_double f)
          in
          ("ok ok", verdict (Float.pred f) ^ " " ^ verdict (Float.succ f)));
    property g_double where "to_double x has the sign of x" (fun () ->
        ( string_of_bool (x_zero || sign_of_decimal xn = sign_of_decimal xd),
          string_of_bool (not (Float.sign_bit (N.to_double b (x ())))) ));
    property g_double where "compare x (to_double x) = compare x (to_exact (to_double x))" (fun () ->
        let f = N.to_double b (x ()) in
        if Float.is_finite f then (cmp b (x ()) (exact_of f), cmp b (x ()) (N.double f)) else ("", ""));
    property g_double where "to_double (negate x) = -. to_double x" (fun () ->
        if x_zero then ("", "")
        else (show_double (-.N.to_double b (x ())), show_double (N.to_double b (N.negate (x ())))));
    property g_double where "x + double = to_double x +. double" (fun () ->
        (show_double (N.to_double b (x ()) +. f1), s (x () +: N.double f1)));
    property g_double where "double * x = double *. to_double x" (fun () ->
        (show_double (f1 *. N.to_double b (x ())), s (N.double f1 *: x ())));

    (* doubles *)
    let f2 = random_finite () in
    let where = Printf.sprintf "property #%d (doubles %s and %s)" i (show_double f1) (show_double f2) in
    List.iter
      (fun f ->
        property g_exact where "to_double (to_exact d) = d" (fun () ->
            (show_double (if f = 0. then 0. else f), show_double (N.to_double b (exact_of f))));
        property g_exact where "to_exact d is exact and compares equal to d" (fun () ->
            ("ok 0", invariant b (exact_of f) ^ " " ^ cmp b (exact_of f) (N.double f)));
        property g_exact where "to_exact (negate d) = negate (to_exact d)" (fun () ->
            (s (N.negate (exact_of f)), s (exact_of (-.f))));
        if f <> 0. then begin
          property g_short where "double_of_decimal (shortest_decimal d) = |d|" (fun () ->
              let digits, e = N.shortest_decimal f in
              ( show_double (Float.abs f),
                show_double (N.double_of_decimal (scientific digits (string_of_int e))) ));
          property g_short where "shortest_decimal gives 1 to 17 digits, the first and last not 0" (fun () ->
              let digits, _ = N.shortest_decimal f in
              let n = String.length digits in
              ( "true",
                string_of_bool
                  (n >= 1 && n <= 17
                  && String.for_all (fun c -> c >= '0' && c <= '9') digits
                  && digits.[0] <> '0'
                  && digits.[n - 1] <> '0') ));
          (* The definition itself. Decimals that read back as |d| form a range
             around |d|: if a decimal of fewer digits read back, one of the two
             decimals of n - 1 digits around |d| would. *)
          property g_short where "no decimal with one digit less reads back" (fun () ->
              let digits, e = N.shortest_decimal f in
              let n = String.length digits in
              if n < 2 then ("", "")
              else
                let below = integer_of b (String.sub digits 0 (n - 1)) in
                let place = string_of_int (e - n + 2) in
                let reads t = N.double_of_decimal (dec b t ^ "e" ^ place) = Float.abs f in
                ("false false", Printf.sprintf "%b %b" (reads below) (reads (I.add b below I.one))));
          property g_short where "no neighbouring decimal that reads back is nearer, a tie goes to the even digit"
            (fun () ->
              let digits, e = N.shortest_decimal f in
              let n = String.length digits in
              let place = e - n + 1 in
              let t = integer_of b digits in
              let ten k = integer_of b ("1" ^ String.make k '0') in
              let exact u = if place >= 0 then N.integer (I.mul b u (ten place)) else N.ratio b u (ten (-place)) in
              let x = exact_of (Float.abs f) in
              let away u =
                let d = exact u -: x in
                match N.compare b d zero with Some c when c < 0 -> N.negate d | _ -> d
              in
              let text u = dec b u ^ "e" ^ string_of_int place in
              let verdict u =
                if I.sign u <= 0 || N.double_of_decimal (text u) <> Float.abs f then "ok"
                else
                  match N.compare b (away t) (away u) with
                  | Some c when c < 0 -> "ok"
                  | Some 0 ->
                    if (Char.code digits.[n - 1] - 48) mod 2 = 0 then "ok" else "a tie went to the odd digit"
                  | _ -> text u ^ " is nearer"
              in
              ("ok ok", verdict (I.sub b t I.one) ^ " " ^ verdict (I.add b t I.one)));
          property g_short where "shortest_decimal d = shortest_decimal (-. d)" (fun () ->
              let d1, e1 = N.shortest_decimal f and d2, e2 = N.shortest_decimal (-.f) in
              (Printf.sprintf "%s %d" d1 e1, Printf.sprintf "%s %d" d2 e2))
        end)
      [ f1; f2 ];
    property g_cmp where "compare of two doubles follows their order" (fun () ->
        (sign_text (Float.compare f1 f2), cmp b (N.double f1) (N.double f2)));
    property g_field where "double + double is IEEE addition" (fun () ->
        (show_double (f1 +. f2), s (N.double f1 +: N.double f2)));
    property g_field where "double / double is IEEE division" (fun () ->
        (show_double (f1 /. f2), s (N.double f1 /: N.double f2)))
  done;
  report_groups ()

(* ------------------------------------------------------------------ *)

(* Run every test against the vectors of [corpus]; true when all passed. *)
let run corpus =
  all_passed := true;
  open_groups := [];
  lcg := 20_240_004;
  (* A section that raises outside of its cases fails as a whole; the others still run. *)
  let section name f =
    try f ()
    with e ->
      let g = group name in
      g.cases <- 1;
      fail g name "run the section" "no exception outside of a case" (Printexc.to_string e);
      report_groups ()
  in
  section "budget" budget_tests;
  section "hand-written cases" basic_tests;
  section "integer.tsv" (fun () -> integer_vectors corpus);
  section "ratio.tsv" (fun () -> ratio_vectors corpus);
  section "to_double.tsv" (fun () -> to_double_vectors corpus);
  section "to_exact.tsv" (fun () -> to_exact_vectors corpus);
  section "compare.tsv" (fun () -> compare_vectors corpus);
  section "mixed.tsv" (fun () -> mixed_vectors corpus);
  section "decimal_double.tsv" (fun () -> decimal_double_vectors corpus);
  section "integer properties" integer_properties;
  section "number properties" number_properties;
  !all_passed

let () =
  let corpus = if Array.length Sys.argv > 1 then Sys.argv.(1) else "tests/corpus/numbers" in
  if not (run corpus) then exit 1
