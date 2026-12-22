(* Evaluator corpus driver and programmatic evaluator checks (milestone M0004,
   step 2).

   The corpus under [tests/corpus/eval] states how the evaluation of each
   source must end; its format and the test natives below are described in the
   README of that directory. Every expected result comes from the
   specification, never from the output of an implementation.

   [run dir] runs every corpus file of [dir], then the checks that do not fit
   a text corpus: limits, cancellation, the budget, function and error values,
   and the host interface. It prints one line per group and every failure, and
   never stops at the first failure. *)

module B = Sexp_budget
module N = Sexp_number
module V = Sexp_value
module P = Sexp_printer
module R = Sexp_reader
module E = Sexp_eval

let source_name = "eval-test"
let mebibyte = 1024. *. 1024.
let gibibyte = 1024. *. mebibyte

(* An ample budget, used by the driver itself: no check of this file comes
   near its limits, and it is never cancelled. *)
let ample () = B.start ~now:Sys.time ~time_ms:3_600_000. ~memory_bytes:(16. *. gibibyte) ~max_depth:100_000

let show v = P.to_string (ample ()) v

(* ---- reporting *)

type group = { name : string; mutable cases : int; mutable failed : int }

(* A failed assertion of a check: what, expected, received. *)
exception Check of string * string * string

(* Raised by the clock of a case that has used far more processor time than
   any case needs, so that a missing limit fails one case instead of hanging. *)
exception Watchdog

let watchdog_seconds = 600.
let problems = ref 0

let problem ~where ~id ~what ~expected ~received =
  incr problems;
  Printf.printf "FAIL %s: %s: %s\n  expected: %s\n  received: %s\n%!" where id what expected received

let kind_name = function B.Time -> "time" | B.Memory -> "memory" | B.Depth -> "depth" | B.Grace -> "grace"

let show_place (l : V.location) = Printf.sprintf "%d:%d" l.V.line l.V.column

let show_name (n : V.name) =
  match n.V.namespace with None -> n.V.name | Some s -> s ^ "/" ^ n.V.name

let describe_exception = function
  | B.Exhausted k -> "Sexp_budget.Exhausted (" ^ kind_name k ^ ")"
  | B.Cancelled -> "Sexp_budget.Cancelled"
  | E.Refused r -> Printf.sprintf "Sexp_eval.Refused (%s %s)" (show_place r.E.location) r.E.message
  | E.Raised e -> Printf.sprintf "Sexp_eval.Raised (:%s %s)" (show_name e.V.category) e.V.message
  | R.Error e -> Printf.sprintf "Sexp_reader.Error (%s %s)" (show_place e.R.location) e.R.message
  | V.Not_orderable _ -> "Sexp_value.Not_orderable"
  | Watchdog -> Printf.sprintf "no end after %.0f s of processor time" watchdog_seconds
  | Stack_overflow -> "Stack_overflow"
  | Out_of_memory -> "Out_of_memory"
  | e -> Printexc.to_string e

(* Run one case: an exception is that case's failure only. *)
let in_case group ~where ~id f =
  group.cases <- group.cases + 1;
  let before = !problems in
  (try f () with
   | Check (what, expected, received) -> problem ~where ~id ~what ~expected ~received
   | e -> problem ~where ~id ~what:"unexpected exception" ~expected:"no exception" ~received:(describe_exception e));
  if !problems > before then group.failed <- group.failed + 1

let finish group =
  if group.failed = 0 then Printf.printf "PASS %s (%d cases)\n%!" group.name group.cases
  else Printf.printf "FAIL %s (%d of %d cases failed)\n%!" group.name group.failed group.cases;
  group.failed = 0

let fail what ~expected ~received = raise (Check (what, expected, received))

let expect_text what ~expected ~received = if expected <> received then fail what ~expected ~received
let expect_bool what expected received =
  expect_text what ~expected:(string_of_bool expected) ~received:(string_of_bool received)

(* ---- the world of one case: its clock, log, budget and evaluation *)

type settings = {
  time_ms : float;
  memory_bytes : float;
  max_depth : int;
  clock_step_ms : float;  (** added to the fake clock by each reading *)
}

let defaults = { time_ms = 60_000.; memory_bytes = gibibyte; max_depth = 10_000; clock_step_ms = 0. }

type world = {
  clock : float ref;  (** the fake clock, in seconds *)
  log : string list ref;  (** what [record!] recorded, last first *)
  budget : B.t;
  eval : E.t;
}

(* ---- test natives (documented in the corpus README) *)

let no_note = V.no_annotation
let keyword_name s : V.name =
  match String.index_opt s '/' with
  | Some i when i > 0 ->
    { V.namespace = Some (String.sub s 0 i); name = String.sub s (i + 1) (String.length s - i - 1) }
  | _ -> { V.namespace = None; name = s }

let raise_error category message = raise (E.Raised (E.error ~category message))
let misuse name = raise_error "type" ("test native " ^ name ^ ": unexpected arguments")
let of_bool b = V.Bool b
let of_int n = V.Number (N.of_int n)

let int_of name = function
  | V.Number (N.Integer i) -> (match N.Integer.to_int i with Some n -> n | None -> misuse name)
  | _ -> misuse name

let float_of e name = function
  | V.Number n -> N.to_double (E.budget e) n
  | _ -> misuse name

let items_of e name = function
  | V.Nil -> []
  | V.List (items, _) -> items
  | V.Vector (v, _) -> V.Vector.to_list (E.budget e) v
  | _ -> misuse name

let error_of name = function V.Error e -> e | _ -> misuse name

let orderable f =
  try f () with V.Not_orderable v -> raise_error "not-orderable" ("test native: not orderable: " ^ show v)

let install_natives clock log eval =
  let define name f = E.refer eval name (E.native ~name f) in
  let arithmetic name operation =
    define name (fun e args ->
        match args with
        | [ V.Number a; V.Number b ] ->
          (match operation (E.budget e) a b with
           | n -> V.Number n
           | exception Division_by_zero -> raise_error "arithmetic" "division by zero")
        | _ -> misuse name)
  in
  arithmetic "+" N.add;
  arithmetic "-" N.sub;
  arithmetic "*" N.mul;
  arithmetic "/" N.div;
  define "<" (fun e args ->
      match args with
      | [ V.Number a; V.Number b ] ->
        of_bool (match N.compare (E.budget e) a b with Some c -> c < 0 | None -> false)
      | _ -> misuse "<");
  define "=" (fun e args -> match args with [ a; b ] -> of_bool (V.equal (E.budget e) a b) | _ -> misuse "=");
  define "list" (fun _ args -> V.List (args, no_note));
  define "vector" (fun e args -> V.Vector (V.Vector.of_list (E.budget e) args, no_note));
  define "conj" (fun e args ->
      match args with
      | [ V.Vector (v, _); x ] -> V.Vector (V.Vector.push v x, no_note)
      | [ V.List (l, _); x ] -> V.List (x :: l, no_note)
      | [ V.Set (s, _); x ] -> orderable (fun () -> V.Set (V.Set.add (E.budget e) x s, no_note))
      | _ -> misuse "conj");
  define "first" (fun e args ->
      match args with
      | [ c ] -> (match items_of e "first" c with [] -> V.Nil | x :: _ -> x)
      | _ -> misuse "first");
  define "rest" (fun e args ->
      match args with
      | [ c ] -> V.List ((match items_of e "rest" c with [] -> [] | _ :: r -> r), no_note)
      | _ -> misuse "rest");
  define "count" (fun e args ->
      match args with
      | [ V.Map (m, _) ] -> of_int (V.Map.cardinal m)
      | [ V.Set (s, _) ] -> of_int (V.Set.cardinal s)
      | [ c ] -> of_int (List.length (items_of e "count" c))
      | _ -> misuse "count");
  define "nth" (fun e args ->
      match args with
      | [ c; i ] ->
        let items = items_of e "nth" c and i = int_of "nth" i in
        if i < 0 || i >= List.length items then raise_error "out-of-bounds" "test native nth: index out of bounds"
        else List.nth items i
      | _ -> misuse "nth");
  define "get" (fun e args ->
      match args with
      | [ V.Map (m, _); k ] -> orderable (fun () -> Option.value (V.Map.find (E.budget e) k m) ~default:V.Nil)
      | _ -> misuse "get");
  define "apply" (fun e args -> match args with [ f; l ] -> E.apply e f (items_of e "apply" l) | _ -> misuse "apply");
  define "ex-info" (fun _ args ->
      match args with
      | [ V.String m; V.Map (data, _) ] -> V.Error (E.error ~category:"user" ~data m)
      | [ V.String m; V.Map (data, _); V.Error cause ] -> V.Error (E.error ~category:"user" ~data ~cause m)
      | _ -> misuse "ex-info");
  let reader name f = define name (fun e args -> match args with [ x ] -> f e (error_of name x) | _ -> misuse name) in
  reader "ex-message" (fun _ x -> V.String x.V.message);
  reader "ex-data" (fun _ x -> V.Map (x.V.data, no_note));
  reader "ex-category" (fun _ x -> V.Keyword x.V.category);
  reader "ex-cause" (fun _ x -> match x.V.cause with None -> V.Nil | Some c -> V.Error c);
  reader "ex-location" (fun e x ->
      match x.V.location with
      | None -> V.Nil
      | Some l ->
        V.Vector
          (V.Vector.of_list (E.budget e) [ V.String l.V.source; of_int l.V.line; of_int l.V.column ], no_note));
  reader "ex-trace" (fun e x ->
      V.Vector (V.Vector.of_list (E.budget e) (List.map (fun (f : V.frame) -> V.String f.V.label) x.V.trace), no_note));
  define "host-error" (fun _ args ->
      match args with
      | [ V.Keyword k; V.String m ] -> raise (E.Raised (E.error ~category:(show_name k) m))
      | _ -> misuse "host-error");
  (* OCaml exceptions that a native lets escape. *)
  define "escape-not-orderable" (fun _ args ->
      match args with [ x ] -> raise (V.Not_orderable x) | _ -> misuse "escape-not-orderable");
  define "escape-division-by-zero" (fun _ args ->
      match args with [] -> raise Division_by_zero | _ -> misuse "escape-division-by-zero");
  define "escape-defect" (fun _ args ->
      match args with [] -> raise (Failure "defect") | _ -> misuse "escape-defect");
  (* [record!] prints under a budget of its own: it never notices a
     cancellation, so the log holds everything whose recording started. *)
  define "record!" (fun _ args ->
      match args with
      | [ x ] ->
        log := show x :: !log;
        x
      | _ -> misuse "record!");
  define "cancel!" (fun e args ->
      List.iter (fun g -> B.cancel (E.budget e) ~grace_ms:(float_of e "cancel!" g)) args;
      V.Nil);
  define "advance-clock!" (fun e args ->
      match args with
      | [ ms ] ->
        clock := !clock +. (float_of e "advance-clock!" ms /. 1000.);
        V.Nil
      | _ -> misuse "advance-clock!");
  define "spin" (fun e args ->
      match args with
      | [ n ] ->
        for _ = 1 to int_of "spin" n do
          B.tick (E.budget e)
        done;
        V.Nil
      | _ -> misuse "spin")

let world ?(natives = true) settings =
  let clock = ref 0. and log = ref [] in
  let started = Sys.time () in
  let now () =
    if Sys.time () -. started > watchdog_seconds then raise Watchdog;
    let t = !clock in
    clock := t +. (settings.clock_step_ms /. 1000.);
    t
  in
  (* The memory limit counts from the heap at the start of the budget. *)
  if settings.memory_bytes < gibibyte then Gc.compact ();
  let budget =
    B.start ~now ~time_ms:settings.time_ms ~memory_bytes:settings.memory_bytes ~max_depth:settings.max_depth
  in
  let eval = E.create budget in
  if natives then install_natives clock log eval;
  { clock; log; budget; eval }

let run_in w source = E.run w.eval ~source:source_name source
let logged w = List.rev !(w.log)

(* ---- outcomes *)

(* What an outcome is, without its location and trace: the words of the
   expectation line of the corpus. *)
let headline = function
  | E.Value v -> "value " ^ show v
  | E.Error e -> Printf.sprintf "error :%s %s" (show_name e.V.category) e.V.message
  | E.Cancelled -> "cancelled"
  | E.Limit k -> "limit " ^ kind_name k
  | E.Reader_refusal r -> "reader " ^ r.R.message
  | E.Analysis_refusal r -> "refused " ^ r.E.message

let outcome_location = function
  | E.Error e -> e.V.location
  | E.Reader_refusal r -> Some r.R.location
  | E.Analysis_refusal r -> Some r.E.location
  | E.Value _ | E.Cancelled | E.Limit _ -> None

let show_location = function None -> "no location" | Some l -> show_place l
let show_frame ~sites (f : V.frame) =
  if sites then f.V.label ^ "@" ^ (match f.V.site with None -> "-" | Some l -> show_place l) else f.V.label

let show_words = function [] -> "(none)" | words -> String.concat " " words

let full_outcome o =
  let place = match outcome_location o with None -> "" | Some l -> " at " ^ show_place l in
  let trace =
    match o with
    | E.Error e -> " trace " ^ show_words (List.map (show_frame ~sites:true) e.V.trace)
    | _ -> ""
  in
  headline o ^ place ^ trace

let show_log = function [] -> "(empty)" | log -> String.concat " | " log

let check_log expected w = expect_text "log of record!" ~expected:(show_log expected) ~received:(show_log (logged w))

let expect_headline expected o =
  if headline o <> expected then fail "outcome" ~expected ~received:(full_outcome o)

let check_source_name what = function
  | None -> ()
  | Some (l : V.location) -> expect_text ("source name of " ^ what) ~expected:source_name ~received:l.V.source

(* ---- the corpus format *)

type place = Unchecked | At of int * int

(* The site of a trace frame: not stated, stated as absent, or a place. *)
type site = Any | Absent | Site of int * int

type case = {
  where : string;  (** file:line of the [case] line *)
  id : string;
  settings : settings;
  input : string;
  expected : string;  (** the headline *)
  place : place;
  trace : (string * site) list option;
  log : string list;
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

let parse_frame ~where word =
  if word = "" then corpus_error where "trace labels are separated by one space";
  match String.index_opt word '@' with
  | None -> (word, Any)
  | Some i ->
    let label = String.sub word 0 i in
    (match String.sub word (i + 1) (String.length word - i - 1) with
     | "-" -> (label, Absent)
     | place -> let l, c = parse_place ~where place in (label, Site (l, c)))

type draft = {
  d_where : string;
  d_id : string;
  mutable d_settings : settings;
  mutable d_input : string list;  (* reversed *)
  mutable d_expected : (string * place) option;
  mutable d_at : bool;
  mutable d_trace : (string * site) list option;
  mutable d_log : string list;  (* reversed *)
}

let valid_id id =
  id <> "" && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) id

let is_error expected = String.length expected >= 6 && String.sub expected 0 6 = "error "

let close_draft d =
  if d.d_input = [] then corpus_error d.d_where "a case needs an in line";
  match d.d_expected with
  | None -> corpus_error d.d_where "a case needs an expectation"
  | Some (expected, place) ->
    { where = d.d_where; id = d.d_id; settings = d.d_settings; input = String.concat "" (List.rev d.d_input);
      expected; place; trace = d.d_trace; log = List.rev d.d_log }

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in ic) (fun () -> really_input_string ic (in_channel_length ic))

let parse_line ~where d word rest =
  let limit () =
    if d.d_input <> [] then corpus_error where "limits come before the in lines";
    match float_of_string_opt rest with
    | Some x when x > 0. -> x
    | _ -> corpus_error where (word ^ " needs a positive number")
  in
  let expectation text place =
    if d.d_input = [] then corpus_error where "in lines come before the expectation";
    if d.d_expected <> None then corpus_error where "a case has one expectation";
    d.d_expected <- Some (text, place)
  in
  let of_error () =
    match d.d_expected with
    | Some (e, _) when is_error e -> ()
    | _ -> corpus_error where (word ^ " follows an error expectation")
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
    expectation ("value " ^ rest) Unchecked
  | "error" ->
    let category, message = split_at_space rest in
    if String.length category < 2 || category.[0] <> ':' || message = "" then
      corpus_error where "error needs a :category and a message";
    expectation ("error " ^ rest) Unchecked
  | "refused" | "reader" ->
    let place, message = split_at_space rest in
    if message = "" then corpus_error where (word ^ " needs a location and a message");
    let l, c = parse_place ~where place in
    expectation (word ^ " " ^ message) (At (l, c))
  | "cancelled" ->
    if rest <> "" then corpus_error where "cancelled stands alone";
    expectation "cancelled" Unchecked
  | "limit" ->
    if not (List.mem rest [ "time"; "memory"; "depth"; "grace" ]) then
      corpus_error where "limit needs time, memory, depth or grace";
    expectation ("limit " ^ rest) Unchecked
  | "at" ->
    of_error ();
    if d.d_at then corpus_error where "a case has one at line";
    d.d_at <- true;
    let l, c = parse_place ~where rest in
    d.d_expected <- Option.map (fun (e, _) -> (e, At (l, c))) d.d_expected
  | "trace" ->
    of_error ();
    if d.d_trace <> None then corpus_error where "a case has one trace line";
    d.d_trace <- Some (if rest = "" then [] else List.map (parse_frame ~where) (String.split_on_char ' ' rest))
  | "log" ->
    if d.d_expected = None then corpus_error where "log lines come after the expectation";
    if rest = "" then corpus_error where "log needs a printed value";
    d.d_log <- rest :: d.d_log
  | _ -> corpus_error where ("unknown line kind: " ^ word)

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
             Some
               { d_where = where; d_id = rest; d_settings = defaults; d_input = []; d_expected = None;
                 d_at = false; d_trace = None; d_log = [] }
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

(* ---- running a corpus case *)

let check_trace expected (trace : V.frame list) =
  let shown (label, site) =
    match site with
    | Any -> label
    | Absent -> label ^ "@-"
    | Site (l, c) -> Printf.sprintf "%s@%d:%d" label l c
  in
  (* A site is compared only where the expectation states one. *)
  let rec received expected (trace : V.frame list) =
    match (expected, trace) with
    | (_, Any) :: es, f :: fs -> show_frame ~sites:false f :: received es fs
    | (_, (Absent | Site _)) :: es, f :: fs -> show_frame ~sites:true f :: received es fs
    | [], fs -> List.map (show_frame ~sites:false) fs
    | _, [] -> []
  in
  expect_text "trace, innermost first" ~expected:(show_words (List.map shown expected))
    ~received:(show_words (received expected trace));
  List.iter
    (fun (f : V.frame) ->
       if f.V.kind <> V.Call then fail "kind of a trace frame" ~expected:"Call" ~received:"Expansion";
       check_source_name "a call site" f.V.site)
    trace

let run_case group seen c =
  in_case group ~where:c.where ~id:c.id (fun () ->
      (match Hashtbl.find_opt seen c.id with
       | Some first -> fail "corpus" ~expected:"a unique case id" ~received:("also defined at " ^ first)
       | None -> Hashtbl.add seen c.id c.where);
      let w = world c.settings in
      let o = run_in w c.input in
      expect_headline c.expected o;
      check_log c.log w;
      check_source_name "the outcome" (outcome_location o);
      (match c.place with
       | Unchecked -> ()
       | At (l, column) ->
         expect_text ("location of: " ^ c.expected) ~expected:(Printf.sprintf "%d:%d" l column)
           ~received:(show_location (outcome_location o)));
      match (c.trace, o) with
      | Some expected, E.Error e -> check_trace expected e.V.trace
      | _ -> ())

let run_corpus_file seen dir file =
  let group = { name = "eval corpus " ^ Filename.remove_extension file; cases = 0; failed = 0 } in
  let malformed where message =
    in_case group ~where ~id:"corpus" (fun () ->
        fail "corpus format" ~expected:"a readable, well-formed corpus file" ~received:message)
  in
  (match parse_corpus_file (Filename.concat dir file) with
   | cases -> List.iter (run_case group seen) cases
   | exception Corpus (where, message) -> malformed where message
   | exception Sys_error message -> malformed file message);
  finish group

(* ---- programmatic checks *)

let here = "eval_test.ml"
let new_group name = { name; cases = 0; failed = 0 }
let check group id f = in_case group ~where:here ~id f

(* [ends g id ~log source expected]: one source, the headline of its outcome
   and its log. *)
let ends group ?(settings = defaults) ?(log = []) id source expected =
  check group id (fun () ->
      let w = world settings in
      let o = run_in w source in
      expect_headline expected o;
      check_log log w)

let forms source = R.all (ample ()) R.Code ~source:source_name source

let form source =
  match forms source with
  | [ f ] -> f
  | l -> fail ("reading " ^ source) ~expected:"one form" ~received:(Printf.sprintf "%d forms" (List.length l))

(* ---- limits: criterion 8 *)

let repeat n s = String.concat "" (List.init n (fun _ -> s))

(* Recursion without end, one entry per place of §5 that adds a level; a call
   that a native makes through [Sexp_eval.apply] adds one too, wherever the
   call of the native is. Each defines [f] and is started by [(f 0)]. *)
let endless_recursions =
  [ ("an argument", "(def f (fn* f [n] (+ 1 (f (+ n 1)))))");
    ("the head of a call", "(def f (fn* f [n] ((f (+ n 1)) 1)))");
    ("a let* init", "(def f (fn* f [n] (let* [x (f (+ n 1))] x)))");
    ("a loop* init", "(def f (fn* f [n] (loop* [x (f (+ n 1))] x)))");
    ("a test", "(def f (fn* f [n] (if (f (+ n 1)) 1 2)))");
    ("a vector item", "(def f (fn* f [n] [(f (+ n 1))]))");
    ("a set item", "(def f (fn* f [n] #{(f (+ n 1))}))");
    ("a map value", "(def f (fn* f [n] {:k (f (+ n 1))}))");
    ("a body form that is not the last", "(def f (fn* f [n] (f (+ n 1)) 1))");
    ("a do form that is not the last", "(def f (fn* f [n] (do (f (+ n 1)) 1)))");
    ("a try body", "(def f (fn* f [n] (try (f (+ n 1)) (catch :user e 1))))");
    ("a catch body", "(def f (fn* f [n] (try (throw (ex-info \"m\" {})) (catch :user e (f (+ n 1))))))");
    ("a finally body", "(def f (fn* f [n] (try 1 (finally (f (+ n 1))))))");
    ("an argument, through a native", "(def f (fn* f [n] (+ 1 (apply f (list (+ n 1))))))");
    ("a tail call, through a native", "(def f (fn* f [n] (apply f (list (+ n 1)))))");
    ("an argument, between two functions",
     "(def f) (def g (fn* g [n] (+ 1 (f n)))) (def f (fn* f [n] (+ 1 (g (+ n 1)))))") ]

(* Every way for language code to notice a failure: none may run. *)
let guarded body =
  Printf.sprintf
    "(try (try %s (record! :after) (catch :user e (record! :user)) (finally (record! :inner))) (catch :default e (record! :caught)) (finally (record! :outer))) (record! :next-form)"
    body

let limit_checks () =
  let g = new_group "limits" in
  (* The memory checks come first, while the heap is still small. *)
  List.iter
    (fun (name, source) ->
       let settings = { defaults with memory_bytes = 16. *. mebibyte } in
       ends g ~settings ("memory: " ^ name) source "limit memory";
       ends g ~settings ("memory, not catchable: " ^ name) (guarded source) "limit memory")
    [ ("a vector that grows", "(loop* [v []] (recur (conj v 1)))");
      ("a list that grows", "(loop* [l ()] (recur (conj l 1)))");
      ("closures that keep one another", "(loop* [f nil] (recur (fn* [] f)))");
      ("a set that grows", "(loop* [n 0 s #{}] (recur (+ n 1) (conj s n)))") ];
  List.iter
    (fun max_depth ->
       let settings = { defaults with max_depth } in
       List.iter
         (fun (name, define) ->
            ends g ~settings (Printf.sprintf "max_depth %d: endless recursion in %s" max_depth name)
              (define ^ " (f 0)") "limit depth";
            ends g ~settings (Printf.sprintf "max_depth %d, not catchable: endless recursion in %s" max_depth name)
              (define ^ " " ^ guarded "(f 0)") "limit depth")
         endless_recursions;
       let sum = "(def f (fn* f [n] (if (= n 0) 0 (+ 1 (f (- n 1))))))" in
       let within = max_depth / 10 and beyond = max_depth * 10 in
       ends g ~settings (Printf.sprintf "max_depth %d: a recursion %d deep completes" max_depth within)
         (Printf.sprintf "%s (f %d)" sum within) (Printf.sprintf "value %d" within);
       ends g ~settings (Printf.sprintf "max_depth %d: a recursion %d deep does not" max_depth beyond)
         (Printf.sprintf "%s (f %d)" sum beyond) "limit depth";
       ends g ~settings (Printf.sprintf "max_depth %d: a recursion through a native %d deep completes" max_depth within)
         (Printf.sprintf "(def f (fn* f [n] (if (= n 0) :done (apply f (list (- n 1)))))) (f %d)" within) "value :done";
       ends g ~settings (Printf.sprintf "max_depth %d: siblings do not add up" max_depth)
         (Printf.sprintf "%s (loop* [i 0 total 0] (if (= i 100) total (recur (+ i 1) (+ total (f %d)))))" sum within)
         (Printf.sprintf "value %d" (100 * within)))
    [ 50; 1_000; 10_000 ];
  (* Nested source: 100,000 levels are beyond any maximum, 1,000 well within. *)
  List.iter
    (fun (name, opening, inner, closing, value) ->
       ends g (Printf.sprintf "100,000 nested %s" name) (repeat 100_000 opening ^ inner ^ repeat 100_000 closing)
         "limit depth";
       ends g (Printf.sprintf "1,000 nested %s" name) (repeat 1_000 opening ^ inner ^ repeat 1_000 closing)
         ("value " ^ value))
    [ ("do", "(do ", "7", ")", "7");
      ("if", "(if true ", "7", ")", "7");
      ("let*", "(let* [x 1] ", "x", ")", "1");
      ("let* inits", "(let* [x ", "7", "] x)", "7");
      ("calls", "(+ 1 ", "0", ")", "1000");
      ("vectors", "[", "7", "]", repeat 1_000 "[" ^ "7" ^ repeat 1_000 "]");
      ("try", "(try ", "7", ")", "7") ];
  (* Constant depth: ten million iterations with a maximum depth of 100. *)
  List.iter
    (fun (name, source) ->
       ends g ~settings:{ defaults with max_depth = 100 } ("10,000,000 iterations, max_depth 100: " ^ name) source
         "value :done")
    [ ("recur to loop*", "(loop* [n 10000000] (if (= n 0) :done (recur (- n 1))))");
      ("recur to a function", "((fn* [n] (if (= n 0) :done (recur (- n 1)))) 10000000)");
      ("a self tail call", "((fn* f [n] (if (= n 0) :done (f (- n 1)))) 10000000)");
      ("two functions that tail call each other",
       "(def b) (def a (fn* a [n] (if (= n 0) :done (b (- n 1))))) (def b (fn* b [n] (if (= n 0) :done (a (- n 1))))) (a 10000000)");
      ("a tail call through do, let* and loop*",
       "((fn* f [n] (if (= n 0) :done (do nil (let* [m (- n 1)] (loop* [k m] (f k)))))) 10000000)") ];
  (* Time, on a fake clock that each reading or a native moves. *)
  let ticking = { defaults with clock_step_ms = 100. } in
  List.iter
    (fun (name, settings, source) ->
       ends g ~settings ("time: " ^ name) source "limit time";
       ends g ~settings ("time, not catchable: " ^ name) (guarded source) "limit time")
    [ ("an endless loop*", ticking, "(loop* [] (recur))");
      ("an endless self tail call", ticking, "((fn* f [] (f)))");
      ("an endless recur to a function", ticking, "((fn* [] (recur)))");
      ("a loop after the clock jumped", defaults, "(do (advance-clock! 61000) (loop* [] (recur)))");
      ("a native after the clock jumped", defaults, "(do (advance-clock! 61000) (spin 1000000))");
      ("a loop that moves the clock", defaults, "(loop* [] (do (advance-clock! 1) (recur)))") ];
  ends g ~log:[ ":body" ] "time: a limit in a catch runs no finally"
    "(try (record! :body) (throw (ex-info \"m\" {})) (catch :default e (advance-clock! 61000) (spin 1000000) (record! :catch)) (finally (record! :finally)))"
    "limit time";
  ends g ~log:[ ":inner" ] "time: a limit in a finally runs no other finally"
    "(try (try 1 (finally (record! :inner) (advance-clock! 61000) (spin 1000000) (record! :rest))) (catch :default e (record! :caught)) (finally (record! :outer)))"
    "limit time";
  ends g ~log:[ ":caught"; ":finally" ] "an ordinary error is caught, in contrast"
    "(try (throw (ex-info \"m\" {})) (catch :default e (record! :caught)) (finally (record! :finally)))" "value :caught";
  finish g

(* ---- cancellation: criterion 8 *)

let cancellation_checks () =
  let g = new_group "cancellation" in
  (* A request is noticed at the next real check: [spin] always reaches one. *)
  let stop = "(cancel! 1000) (spin 1000000) (record! :after)" in
  let late = "(advance-clock! 2000) (spin 1000000)" in
  ends g "without any try" (Printf.sprintf "%s (record! :next-form)" stop) "cancelled";
  ends g "noticed in a loop" "(cancel! 1000) (loop* [] (recur))" "cancelled";
  ends g "noticed in an endless tail call" "(cancel! 1000) ((fn* f [] (f)))" "cancelled";
  ends g "the end of the form is not reached and later forms do not run"
    (Printf.sprintf "(let* [] %s) (record! :next-form)" stop) "cancelled";
  ends g ~log:[ ":finally" ] "no catch matches and finally runs"
    (Printf.sprintf "(try %s (catch :user e (record! :user)) (catch :default e (record! :caught)) (finally (record! :finally)))" stop)
    "cancelled";
  ends g ~log:[ ":inner"; ":middle"; ":outer" ] "enclosing finally blocks run innermost first"
    (Printf.sprintf
       "(try (try (try %s (finally (record! :inner))) (record! :between) (catch :default e (record! :caught)) (finally (record! :middle))) (catch :default e (record! :caught)) (finally (record! :outer)))"
       stop)
    "cancelled";
  ends g ~log:[ ":inner"; ":outer" ] "finally blocks of calling functions run"
    (Printf.sprintf
       "(def f (fn* f [] (try %s (finally (record! :inner))))) (def h (fn* h [] (try (f) (record! :between) (finally (record! :outer))))) (+ 1 (h))"
       stop)
    "cancelled";
  ends g ~log:[ ":finally" ] "noticed in a callback from a native"
    (Printf.sprintf "(try (apply (fn* [] %s) (list)) (catch :default e (record! :caught)) (finally (record! :finally)))" stop)
    "cancelled";
  ends g ~log:[ ":finally" ] "noticed in a catch body: the finally of that try runs"
    (Printf.sprintf "(try (throw (ex-info \"m\" {})) (catch :default e %s) (finally (record! :finally)))" stop)
    "cancelled";
  ends g ~log:[ ":inner"; ":outer" ] "an error in a finally is discarded and the outer finally still runs"
    (Printf.sprintf
       "(try (try %s (finally (record! :inner) (throw (ex-info \"m\" {})) (record! :rest))) (catch :default e (record! :caught)) (finally (record! :outer)))"
       stop)
    "cancelled";
  ends g ~log:[ ":outer" ] "an error in the last finally still ends as cancelled"
    (Printf.sprintf "(try %s (finally (record! :outer) (/ 1 0)))" stop) "cancelled";
  ends g ~log:[ "10" ] "a finally may loop within the grace period"
    (Printf.sprintf "(try %s (finally (advance-clock! 500) (record! (loop* [n 100000] (if (= n 10) n (recur (- n 1)))))))" stop)
    "cancelled";
  ends g ~log:[ ":inner" ] "past the grace period: limit grace, no outer finally"
    (Printf.sprintf
       "(try (try %s (finally (record! :inner) %s (record! :rest))) (catch :default e (record! :caught)) (finally (record! :outer)))"
       stop late)
    "limit grace";
  ends g ~log:[ ":inner" ] "a finally that loops without end is stopped by the grace period"
    (Printf.sprintf
       "(try (try %s (finally (record! :inner) (loop* [] (do (advance-clock! 1) (recur))))) (catch :default e (record! :caught)) (finally (record! :outer)))"
       stop)
    "limit grace";
  ends g ~log:[ ":inner"; ":outer" ] "the grace period covers all finally blocks together"
    (Printf.sprintf
       "(try (try %s (finally (record! :inner) (advance-clock! 600))) (finally (record! :outer) (advance-clock! 600) (spin 1000000) (record! :rest)))"
       stop)
    "limit grace";
  ends g ~log:[ ":inner" ] "two requests: the first, short grace holds"
    (Printf.sprintf "(try (cancel! 1000 50000) (spin 1000000) (finally (record! :inner) %s (record! :rest)))" late)
    "limit grace";
  ends g ~log:[ ":inner"; ":rest" ] "two requests: the first, long grace holds"
    (Printf.sprintf "(try (cancel! 50000 1000) (spin 1000000) (finally (record! :inner) %s (record! :rest)))" late)
    "cancelled";
  ends g ~log:[ ":inner"; ":rest" ] "a request made during the grace period is ignored"
    (Printf.sprintf "(try (cancel! 50000) (spin 1000000) (finally (record! :inner) (cancel! 1000) %s (record! :rest)))" late)
    "cancelled";
  ends g ~log:[ ":inner" ] "the time limit still runs during the grace period"
    "(try (try (cancel! 900000) (spin 1000000) (finally (record! :inner) (advance-clock! 61000) (spin 1000000) (record! :rest))) (finally (record! :outer)))"
    "limit time";
  ends g ~settings:{ defaults with max_depth = 1_000 } ~log:[ ":inner" ] "the depth limit holds during the grace period"
    (Printf.sprintf
       "(def f (fn* f [] (+ 1 (f)))) (try (try %s (finally (record! :inner) (f))) (finally (record! :outer)))" stop)
    "limit depth";
  (* An ordinary error inside a finally is still an ordinary error (G1). *)
  ends g ~log:[ ":inner"; ":caught"; ":nested"; ":rest"; ":outer" ] "a try inside a finally catches its own errors"
    (Printf.sprintf
       "(try (try %s (finally (record! :inner) (try (/ 1 0) (record! :no) (catch :user e (record! :user)) (catch :arithmetic e (record! :caught)) (finally (record! :nested))) (record! :rest))) (catch :default e (record! :no)) (finally (record! :outer)))"
       stop)
    "cancelled";
  ends g ~log:[ "\"m\""; ":rest" ] "a function called by a finally catches its own errors"
    (Printf.sprintf
       "(def f (fn* f [] (try (throw (ex-info \"m\" {})) (catch :default e (record! (ex-message e)))))) (try %s (finally (f) (record! :rest)))"
       stop)
    "cancelled";
  ends g ~log:[ ":nested"; ":outer" ] "an error that no try of the finally catches is discarded"
    (Printf.sprintf
       "(try (try %s (finally (try (/ 1 0) (catch :user e (record! :user)) (finally (record! :nested))) (record! :no))) (catch :default e (record! :no)) (finally (record! :outer)))"
       stop)
    "cancelled";
  ends g ~log:[ ":second"; ":outer" ] "an error in a catch of a finally is discarded too"
    (Printf.sprintf
       "(try (try %s (finally (try (/ 1 0) (catch :arithmetic e (record! :second) (throw e))) (record! :no))) (catch :default e (record! :no)) (finally (record! :outer)))"
       stop)
    "cancelled";
  (* The code that notices stops there, a finally body included (G2). *)
  ends g ~log:[ ":inner"; ":outer" ] "noticed in a finally after a value: its rest does not run"
    (Printf.sprintf
       "(try (try 1 (finally (record! :inner) %s)) (catch :default e (record! :no)) (finally (record! :outer)))" stop)
    "cancelled";
  ends g ~log:[ ":inner"; ":outer" ] "noticed in a finally after an error: the error is not caught"
    (Printf.sprintf
       "(try (try (/ 1 0) (finally (record! :inner) %s)) (catch :default e (record! :no)) (finally (record! :outer)))" stop)
    "cancelled";
  ends g ~log:[ ":inner"; ":outer" ] "noticed in a try inside a finally: both finally blocks run"
    (Printf.sprintf
       "(try (try 1 (finally (try %s (catch :default e (record! :no)) (finally (record! :inner))) (record! :no))) (record! :no) (finally (record! :outer)))"
       stop)
    "cancelled";
  (* Whether a request made at the very end is noticed is not specified; the
     outcome and [Sexp_budget.cancelled] must agree (G3). *)
  List.iter
    (fun (name, source, unnoticed) ->
       check g ("a request at the end is noticed or changes nothing: " ^ name) (fun () ->
           let w = world defaults in
           let o = run_in w source in
           expect_headline (if B.cancelled w.budget then "cancelled" else unnoticed) o))
    [ ("a value", "(cancel! 1000)", "value nil"); ("an error", "(throw (do (cancel! 1000) (ex-info \"m\" {})))", "error :user m") ];
  check g "a request after the end changes nothing" (fun () ->
      let w = world defaults in
      expect_text "the value" ~expected:"3" ~received:(show (E.eval w.eval (form "(+ 1 2)")));
      B.cancel w.budget ~grace_ms:1000.;
      expect_bool "cancelled" false (B.cancelled w.budget));
  check g "requested by the host before the evaluation" (fun () ->
      let w = world defaults in
      B.cancel w.budget ~grace_ms:1000.;
      expect_headline "cancelled" (run_in w "(spin 1000000) (record! :after)");
      check_log [] w);
  check g "requested by the host's clock, in the middle of a loop" (fun () ->
      let budget = ref None and readings = ref 0 in
      let now () =
        incr readings;
        if !readings = 5_000 then Option.iter (fun b -> B.cancel b ~grace_ms:1000.) !budget;
        if !readings > 10_000_000 then raise Watchdog;
        0.
      in
      let b = B.start ~now ~time_ms:60_000. ~memory_bytes:gibibyte ~max_depth:10_000 in
      budget := Some b;
      let log = ref [] in
      let e = E.create b in
      install_natives (ref 0.) log e;
      expect_headline "cancelled"
        (E.run e ~source:source_name
           "(try (loop* [] (recur)) (catch :default e (record! :caught)) (finally (record! :finally)))");
      expect_text "log of record!" ~expected:":finally" ~received:(show_log (List.rev !log)));
  finish g

(* ---- the budget interface *)

let check_raises what expected f =
  match f () with
  | () -> fail what ~expected ~received:"no exception"
  | exception e -> expect_text what ~expected ~received:(describe_exception e)

let check_invalid what f =
  match f () with
  | () -> fail what ~expected:"Invalid_argument" ~received:"no exception"
  | exception Invalid_argument _ -> ()
  | exception e -> fail what ~expected:"Invalid_argument" ~received:(describe_exception e)

let many_ticks b () =
  for _ = 1 to 1_000_000 do
    B.tick b
  done

let budget_checks () =
  let g = new_group "budget cancellation" in
  let start ?(time_ms = 60_000.) ?(max_depth = 100) () =
    let clock = ref 0. in
    (clock, B.start ~now:(fun () -> !clock) ~time_ms ~memory_bytes:gibibyte ~max_depth)
  in
  let cancelled = "Sexp_budget.Cancelled" in
  List.iter
    (fun (name, grace_ms) ->
       check g ("cancel refuses a grace of " ^ name ^ " and records nothing") (fun () ->
           let _, b = start () in
           check_invalid "cancel" (fun () -> B.cancel b ~grace_ms);
           B.check b;
           many_ticks b ();
           expect_bool "cancelled" false (B.cancelled b)))
    [ ("zero", 0.); ("minus one", -1.); ("minus infinity", neg_infinity); ("NaN", nan) ];
  check g "without a request nothing is raised" (fun () ->
      let _, b = start () in
      B.check b;
      many_ticks b ();
      B.enter b;
      B.leave b;
      B.reserve b 1.;
      expect_bool "cancelled" false (B.cancelled b));
  List.iter
    (fun (name, first) ->
       check g ("the request is noticed once, by " ^ name) (fun () ->
           let _, b = start () in
           B.cancel b ~grace_ms:1000.;
           expect_bool "cancelled before a check" false (B.cancelled b);
           check_raises "the first check" cancelled (fun () -> first b);
           expect_bool "cancelled after a check" true (B.cancelled b);
           (* The clock stands still: the grace period never expires. *)
           B.check b;
           B.reserve b 1.;
           B.enter b;
           B.leave b;
           many_ticks b ();
           expect_bool "cancelled later" true (B.cancelled b)))
    [ ("check", B.check); ("reserve", fun b -> B.reserve b 1.); ("enter", B.enter); ("tick", fun b -> many_ticks b ()) ];
  check g "the grace period starts when the request is noticed" (fun () ->
      let clock, b = start () in
      B.cancel b ~grace_ms:1000.;
      clock := 30.;
      check_raises "the first check" cancelled (fun () -> B.check b);
      clock := 30.5;
      B.check b;
      many_ticks b ();
      clock := 31.5;
      check_raises "a check after the grace period" "Sexp_budget.Exhausted (grace)" (fun () -> B.check b);
      check_raises "ticks after the grace period" "Sexp_budget.Exhausted (grace)" (many_ticks b));
  check g "the first request wins" (fun () ->
      let clock, b = start () in
      B.cancel b ~grace_ms:1000.;
      B.cancel b ~grace_ms:50_000.;
      check_raises "the first check" cancelled (fun () -> B.check b);
      B.cancel b ~grace_ms:50_000.;
      clock := 2.;
      check_raises "a check after the first grace" "Sexp_budget.Exhausted (grace)" (fun () -> B.check b));
  check g "a request after the notice does not raise Cancelled again" (fun () ->
      let clock, b = start () in
      B.cancel b ~grace_ms:50_000.;
      check_raises "the first check" cancelled (fun () -> B.check b);
      B.cancel b ~grace_ms:1000.;
      clock := 2.;
      B.check b);
  check g "the time limit still holds during the grace period" (fun () ->
      let clock, b = start () in
      B.cancel b ~grace_ms:900_000.;
      check_raises "the first check" cancelled (fun () -> B.check b);
      clock := 61.;
      check_raises "a check after the deadline" "Sexp_budget.Exhausted (time)" (fun () -> B.check b));
  check g "the depth limit still holds during the grace period" (fun () ->
      let _, b = start ~max_depth:10 () in
      B.cancel b ~grace_ms:1000.;
      check_raises "the first check" cancelled (fun () -> B.check b);
      check_raises "entering without leaving" "Sexp_budget.Exhausted (depth)" (fun () ->
          for _ = 1 to 100 do
            B.enter b
          done));
  finish g

(* ---- function and error values *)

let value_of w source =
  match run_in w source with
  | E.Value v -> v
  | o -> fail ("evaluating " ^ source) ~expected:"a value" ~received:(full_outcome o)

let value_checks () =
  let g = new_group "function and error values" in
  let b = ample () in
  let native name = E.native ~name (fun _ _ -> V.Nil) in
  let closure source = value_of (world defaults) source in
  let error () = V.Error (E.error ~category:"user" "m") in
  let vector items = V.Vector (V.Vector.of_list b items, no_note) in
  let equal what expected x y =
    expect_bool ("equal: " ^ what) expected (V.equal b x y);
    expect_bool ("equal, exchanged: " ^ what) expected (V.equal b y x)
  in
  check g "a function equals only itself" (fun () ->
      let f = native "f" and c = closure "(fn* c [x] x)" in
      equal "a native and itself" true f f;
      equal "a closure and itself" true c c;
      equal "two natives of one name" false f (native "f");
      equal "two closures of one source" false c (closure "(fn* c [x] x)");
      equal "a native and a closure" false f c;
      equal "a function and nil" false f V.Nil;
      equal "a function and its name" false f (V.String "f");
      equal "vectors of one function" true (vector [ f; c ]) (vector [ f; c ]);
      equal "vectors of two functions" false (vector [ f ]) (vector [ native "f" ]));
  check g "one fn* form evaluated twice makes two functions" (fun () ->
      let w = world defaults in
      match value_of w "(def make (fn* make [] (fn* c [] 1))) (vector (make) (make))" with
      | V.Vector (v, _) ->
        equal "the first and itself" true (V.Vector.get v 0) (V.Vector.get v 0);
        equal "the first and the second" false (V.Vector.get v 0) (V.Vector.get v 1)
      | v -> fail "the value" ~expected:"a vector" ~received:(show v));
  check g "an error equals only itself" (fun () ->
      let x = error () in
      equal "an error and itself" true x x;
      equal "two errors with equal fields" false x (error ());
      equal "an error and its message" false x (V.String "m");
      equal "vectors of one error" true (vector [ x ]) (vector [ x ]);
      equal "vectors of two errors" false (vector [ x ]) (vector [ error () ]));
  List.iter
    (fun (name, x) ->
       let not_orderable what f =
         match f () with
         | () -> fail what ~expected:"Sexp_value.Not_orderable" ~received:"no exception"
         | exception V.Not_orderable v ->
           if not (V.equal b v x) then fail (what ^ ": the innermost offending value") ~expected:(show x) ~received:(show v)
       in
       check g (name ^ " is not orderable") (fun () ->
           List.iter
             (fun (depth, y) ->
                not_orderable ("compare with itself" ^ depth) (fun () -> ignore (V.compare b y y));
                not_orderable ("compare with nil" ^ depth) (fun () -> ignore (V.compare b y V.Nil));
                not_orderable ("nil compared with it" ^ depth) (fun () -> ignore (V.compare b V.Nil y));
                not_orderable ("check_orderable" ^ depth) (fun () -> V.check_orderable b y);
                not_orderable ("Map.add" ^ depth) (fun () -> ignore (V.Map.add b y V.Nil V.Map.empty));
                not_orderable ("Set.add" ^ depth) (fun () -> ignore (V.Set.add b y V.Set.empty)))
             [ ("", x); (", in a vector", vector [ V.Nil; x ]); (", in a list", V.List ([ vector [ x ] ], no_note));
               (", as a map value", V.Map (V.Map.add b V.Nil x V.Map.empty, no_note)) ];
           expect_text "as a map value" ~expected:"1"
             ~received:(string_of_int (V.Map.cardinal (V.Map.add b V.Nil x V.Map.empty)))))
    [ ("a native", native "f"); ("a closure", closure "(fn* [x] x)"); ("an error", error ()) ];
  check g "printing" (fun () ->
      let prints expected v = expect_text "printing" ~expected ~received:(show v) in
      prints "#<fn f>" (native "f");
      prints "#<fn c>" (closure "(fn* c [x] x)");
      prints "#<fn>" (closure "(fn* [x] x)");
      prints "#<error user: m>" (error ());
      prints "#<error type: a \"b\" c>" (V.Error (E.error ~category:"type" "a \"b\" c"));
      prints "#<error build/missing: no file>" (V.Error (E.error ~category:"build/missing" "no file"));
      prints "[#<fn f> {:e #<error user: m>}]"
        (vector [ native "f"; V.Map (V.Map.add b (V.Keyword (keyword_name "e")) (error ()) V.Map.empty, no_note) ]));
  check g "both profiles refuse the printed forms" (fun () ->
      List.iter
        (fun (profile, text) ->
           match R.all b profile ~source:source_name text with
           | _ -> fail text ~expected:"unsupported reader notation #<" ~received:"values"
           | exception R.Error e -> expect_text text ~expected:"unsupported reader notation #<" ~received:e.R.message)
        [ (R.Code, "#<fn f>"); (R.Data, "#<fn f>"); (R.Code, "#<error user: m>"); (R.Data, "#<error user: m>") ]);
  check g "the fields of Sexp_eval.error" (fun () ->
      let data = V.Map.add b (V.Keyword (keyword_name "k")) (of_int 1) V.Map.empty in
      let cause = E.error ~category:"type" "why" in
      let x = E.error ~category:"build/missing" ~data ~cause "m" in
      expect_text "message" ~expected:"m" ~received:x.V.message;
      expect_text "category namespace" ~expected:"build" ~received:(Option.value x.V.category.V.namespace ~default:"(none)");
      expect_text "category name" ~expected:"missing" ~received:x.V.category.V.name;
      expect_text "data" ~expected:"{:k 1}" ~received:(show (V.Map (x.V.data, no_note)));
      (match x.V.cause with
       | Some c -> expect_bool "the cause is the one given" true (V.equal b (V.Error c) (V.Error cause))
       | None -> fail "cause" ~expected:"the error given" ~received:"None");
      let plain = E.error ~category:"user" "m" in
      expect_text "category namespace, absent" ~expected:"(none)"
        ~received:(Option.value plain.V.category.V.namespace ~default:"(none)");
      expect_text "data, absent" ~expected:"{}" ~received:(show (V.Map (plain.V.data, no_note)));
      expect_bool "cause, absent" true (plain.V.cause = None));
  finish g

(* ---- reserved names: every special form name in every binding position *)

let special_forms =
  [ "quote"; "if"; "do"; "def"; "let*"; "fn*"; "loop*"; "recur"; "throw"; "try"; "catch"; "finally"; "ns" ]

let reserved_checks () =
  let g = new_group "reserved names" in
  let bound name = name ^ " is a special form and cannot be defined or bound" in
  let used name = name ^ " is a special form and cannot be used as a value" in
  List.iter
    (fun (position, before, after, message) ->
       List.iter
         (fun name ->
            check g (Printf.sprintf "%s as %s" name position) (fun () ->
                (* The name is on line 2, after a string of two wide characters
                   and a space: five columns. *)
                let source = Printf.sprintf ":ok\n\"\xc3\xa9\xf0\x9f\x98\x80\" %s%s%s" before name after in
                let w = world defaults in
                let o = run_in w source in
                expect_headline ("refused " ^ message name) o;
                expect_text "location" ~expected:(Printf.sprintf "2:%d" (6 + String.length before))
                  ~received:(show_location (outcome_location o))))
         special_forms)
    [ ("a declared name", "(def ", ")", bound);
      ("a defined name", "(def ", " 1)", bound);
      ("a let* name", "(let* [", " 1] 2)", bound);
      ("a second let* name", "(let* [a 1 ", " 1] 2)", bound);
      ("a loop* name", "(loop* [", " 1] 2)", bound);
      ("a parameter", "(fn* [a ", "] 2)", bound);
      ("a rest parameter", "(fn* [a & ", "] 2)", bound);
      ("a parameter of a second arity", "(fn* ([] 1) ([", "] 2))", bound);
      ("a function name", "(fn* ", " [a] 2)", bound);
      ("the name of a catch", "(try 1 (catch :user ", " 2))", bound);
      ("a top-level form", "", "", used);
      ("an argument", "(vector 1 ", ")", used);
      ("an init", "(let* [a ", "] a)", used);
      ("a vector item", "[1 ", "]", used);
      ("a map value", "{:a ", "}", used);
      ("a function body", "(fn* [a] ", ")", used);
      ("a try body", "(try ", ")", used) ];
  finish g

(* ---- the host interface *)

let show_metadata = function None -> "None" | Some m -> show (V.Map (m, no_note))
let show_value = function None -> "None" | Some v -> show v

let definition_of w name =
  match E.definition w.eval name with
  | Some d -> d
  | None -> fail ("definition " ^ name) ~expected:"Some definition" ~received:"None"

let host_checks () =
  let g = new_group "host interface" in
  check g "refer makes a name resolve to its value" (fun () ->
      let w = world ~natives:false defaults in
      E.refer w.eval "x" (of_int 7);
      E.refer w.eval "a-b?" (V.String "s");
      expect_headline "value [7 \"s\"]" (run_in w "[x a-b?]"));
  check g "refer refuses a name already referred" (fun () ->
      let w = world ~natives:false defaults in
      E.refer w.eval "x" (of_int 7);
      check_invalid "refer" (fun () -> E.refer w.eval "x" (of_int 8)));
  check g "refer refuses a name already defined" (fun () ->
      let w = world ~natives:false defaults in
      ignore (E.eval w.eval (form "(def x 1)"));
      check_invalid "refer" (fun () -> E.refer w.eval "x" (of_int 8)));
  List.iter
    (fun name ->
       check g (Printf.sprintf "refer refuses the name %S" name) (fun () ->
           let w = world ~natives:false defaults in
           check_invalid "refer" (fun () -> E.refer w.eval name V.Nil)))
    ([ ""; "a/b"; "a/"; "//"; "1a"; "a b"; ":k"; "(a)"; "\xc3\xa9"; "'a"; "a."; "."; ".."; "a\n"; "nil"; "true"; "false"; "x#"; "a-b#" ]
     @ special_forms);
  check g "refer accepts any symbol name without namespace" (fun () ->
      let w = world ~natives:false defaults in
      List.iter (fun name -> E.refer w.eval name (V.String name)) [ "/"; "+"; "a.b"; "a'"; "atom"; "let"; "->x!?" ];
      expect_headline "value [\"/\" \"+\" \"a.b\" \"a'\" \"atom\" \"let\" \"->x!?\"]" (run_in w "[/ + a.b a' atom let ->x!?]"));
  check g "budget returns the budget of the evaluation" (fun () ->
      let w = world ~natives:false defaults in
      expect_bool "same budget" true (E.budget w.eval == w.budget));
  check g "definitions are in definition order, without referred names" (fun () ->
      let w = world defaults in
      expect_text "before any form" ~expected:"" ~received:(String.concat " " (List.map (fun (d : E.definition) -> d.E.name) (E.definitions w.eval)));
      expect_headline "value nil" (run_in w "(def zebra 1)\n(do (def apple 2)\n (def mango [zebra apple]))");
      let shown (d : E.definition) = d.E.name ^ "=" ^ show_value d.E.value in
      expect_text "definitions" ~expected:"zebra=1 apple=2 mango=[1 2]"
        ~received:(String.concat " " (List.map shown (E.definitions w.eval)));
      expect_text "definition apple" ~expected:"apple=2" ~received:(shown (definition_of w "apple"));
      List.iter
        (fun (d : E.definition) ->
           expect_text ("source of " ^ d.E.name) ~expected:source_name ~received:d.E.defined_at.V.source)
        (E.definitions w.eval);
      expect_text "defined_at: the names" ~expected:"1:6 2:10 3:7"
        ~received:(String.concat " " (List.map (fun (d : E.definition) -> show_place d.E.defined_at) (E.definitions w.eval)));
      expect_bool "a referred name is not a definition" true (E.definition w.eval "+" = None);
      expect_bool "an unknown name has no definition" true (E.definition w.eval "missing" = None));
  check g "metadata is kept and its values are evaluated" (fun () ->
      let w = world defaults in
      expect_headline "value nil"
        (run_in w
           "(def three 3)\n(def ^{:doc \"d\" :n (+ three 1) :v [three 'three]} x 5)\n(def ^:private y 6)\n(def ^:private ^{:n three} z 7)\n(def ^:private later)\n(def none 8)");
      List.iter
        (fun (name, value, metadata) ->
           let d = definition_of w name in
           expect_text ("value of " ^ name) ~expected:value ~received:(show_value d.E.value);
           expect_text ("metadata of " ^ name) ~expected:metadata ~received:(show_metadata d.E.metadata))
        [ ("x", "5", "{:doc \"d\" :n 4 :v [3 three]}"); ("y", "6", "{:private true}");
          ("z", "7", "{:n 3 :private true}"); ("later", "None", "{:private true}"); ("none", "8", "None") ]);
  check g "one entry per name, at its first def, described by its last one" (fun () ->
      let shown w =
        String.concat "; "
          (List.map
             (fun (d : E.definition) ->
                Printf.sprintf "%s=%s %s %s" d.E.name (show_value d.E.value) (show_metadata d.E.metadata) (show_place d.E.defined_at))
             (E.definitions w.eval))
      in
      let w = world defaults in
      expect_headline "value nil" (run_in w "(def ^:private a)\n(def ^{:doc \"d\"} b)\n(def c 3)\n");
      expect_text "after the declarations" ~expected:"a=None {:private true} 1:16; b=None {:doc \"d\"} 2:18; c=3 None 3:6"
        ~received:(shown w);
      let w = world defaults in
      expect_headline "value nil"
        (run_in w "(def ^:private a)\n(def ^{:doc \"d\"} b)\n(def c 3)\n(def ^{:n 1} b 2)\n(def\n  a 1)");
      expect_text "after the definitions" ~expected:"a=1 None 6:3; b=2 {:n 1} 4:14; c=3 None 3:6" ~received:(shown w));
  check g "a name only declared has no value" (fun () ->
      let w = world ~natives:false defaults in
      expect_headline "value nil" (run_in w "(def a)");
      expect_text "value of a" ~expected:"None" ~received:(show_value (definition_of w "a").E.value);
      let w = world ~natives:false defaults in
      expect_headline "value nil" (run_in w "(def a) (def a nil)");
      expect_text "value of a, defined as nil" ~expected:"nil" ~received:(show_value (definition_of w "a").E.value));
  check g "earlier definitions stay visible after a failure" (fun () ->
      let w = world defaults in
      expect_headline "error :arithmetic division by zero" (run_in w "(def a 1) (def b (/ 1 0)) (def c 2)");
      expect_text "value of a" ~expected:"1" ~received:(show_value (definition_of w "a").E.value);
      (match E.definition w.eval "b" with
       | Some { E.value = Some v; _ } -> fail "value of b, whose init raised" ~expected:"no value" ~received:(show v)
       | _ -> ());
      expect_bool "c was not reached" true (E.definition w.eval "c" = None));
  check g "eval returns the value of one form" (fun () ->
      let w = world defaults in
      expect_text "(+ 1 2)" ~expected:"3" ~received:(show (E.eval w.eval (form "(+ 1 2)")));
      expect_text "(def x 4)" ~expected:"nil" ~received:(show (E.eval w.eval (form "(def x 4)")));
      expect_text "(do 1 x)" ~expected:"4" ~received:(show (E.eval w.eval (form "(do 1 x)")));
      expect_text "x" ~expected:"4" ~received:(show (E.eval w.eval (form "x"))));
  check g "eval raises Refused on an analysis error" (fun () ->
      let w = world defaults in
      match E.eval w.eval (form "\n (vector (record! 1)\n  nope)") with
      | v -> fail "eval" ~expected:"Refused" ~received:(show v)
      | exception E.Refused r ->
        expect_text "refusal" ~expected:"3:3 unresolved symbol: nope" ~received:(show_place r.E.location ^ " " ^ r.E.message);
        check_source_name "the refusal" (Some r.E.location);
        check_log [] w);
  check g "eval raises Raised on an uncaught error" (fun () ->
      let w = world defaults in
      match E.eval w.eval (form "\n (vector 1\n  (throw (ex-info \"m\" {:k 1})))") with
      | v -> fail "eval" ~expected:"Raised" ~received:(show v)
      | exception E.Raised x ->
        expect_text "error" ~expected:"3:3 :user m {:k 1}"
          ~received:
            (Printf.sprintf "%s :%s %s %s" (show_location x.V.location) (show_name x.V.category) x.V.message
               (show (V.Map (x.V.data, no_note)))));
  check g "eval lets a limit through" (fun () ->
      let w = world { defaults with clock_step_ms = 100. } in
      check_raises "eval" "Sexp_budget.Exhausted (time)" (fun () -> ignore (E.eval w.eval (form "(loop* [] (recur))"))));
  check g "eval lets a cancellation through" (fun () ->
      let w = world defaults in
      check_raises "eval" "Sexp_budget.Cancelled" (fun () ->
          ignore (E.eval w.eval (form "(try (cancel! 1000) (spin 1000000) (finally (record! 1)))")));
      check_log [ "1" ] w);
  check g "apply calls a closure and a native" (fun () ->
      let w = world defaults in
      let f = value_of w "(def base 10) (fn* f ([a] (+ base a)) ([a b & r] [a b r]))" in
      let apply f args = show (E.apply w.eval f (List.map of_int args)) in
      expect_text "one argument" ~expected:"11" ~received:(apply f [ 1 ]);
      expect_text "two arguments" ~expected:"[1 2 nil]" ~received:(apply f [ 1; 2 ]);
      expect_text "four arguments" ~expected:"[1 2 (3 4)]" ~received:(apply f [ 1; 2; 3; 4 ]);
      expect_text "a native" ~expected:"(1 2)"
        ~received:(apply (E.native ~name:"l" (fun _ args -> V.List (args, no_note))) [ 1; 2 ]));
  List.iter
    (fun (name, value, args, expected) ->
       check g ("apply raises: " ^ name) (fun () ->
           let w = world defaults in
           match E.apply w.eval (value w) args with
           | v -> fail "apply" ~expected ~received:(show v)
           | exception E.Raised x -> expect_text "error" ~expected ~received:(full_outcome (E.Error x))))
    [ ("not callable", (fun _ -> of_int 1), [], "error :not-callable cannot call a number trace (none)");
      ("a keyword is not callable", (fun _ -> V.Keyword (keyword_name "k")), [ V.Nil ],
       "error :not-callable cannot call a keyword trace (none)");
      ("no such arity", (fun w -> value_of w "(fn* f [x] x)"), [],
       "error :arity wrong number of arguments (0) passed to f trace (none)");
      ("an error of a closure has the location of its throw", (fun w -> value_of w "(fn* f [x]\n (throw (ex-info x {})))"),
       [ V.String "boom" ], "error :user boom at 2:2 trace f@-");
      ("an error below a closure", (fun w -> value_of w "(fn* f [x]\n (+ 1 (/ x 0)))"), [ of_int 1 ],
       "error :arithmetic division by zero at 2:7 trace /@2:7 f@-");
      ("an error of a native has no location", (fun _ -> E.native ~name:"n" (fun _ _ -> raise_error "build/missing" "m")), [],
       "error :build/missing m trace n@-");
      ("no call form is in progress below a native", (fun w -> value_of w "apply"),
       [ E.native ~name:"n" (fun _ _ -> raise_error "build/missing" "m"); V.Nil ], "error :build/missing m trace n@- apply@-") ];
  List.iter
    (fun (name, source) ->
       check g ("a defect of a native ends the evaluation at once: " ^ name) (fun () ->
           let w = world defaults in
           (match run_in w source with
            | o -> fail "run" ~expected:"Failure \"defect\"" ~received:(full_outcome o)
            | exception Failure m -> expect_text "Failure" ~expected:"defect" ~received:m);
           check_log [] w))
    [ ("without a try", "(vector (escape-defect)) (record! :next)");
      ("no catch sees it and no finally runs", guarded "(escape-defect)");
      ("through a function", "(def f (fn* f [] (+ 1 (escape-defect)))) " ^ guarded "(f)");
      ("through apply", guarded "(apply escape-defect [])");
      ("through a callback", guarded "(apply (fn* [] (escape-defect)) [])");
      ("in a catch", "(try (/ 1 0) (catch :default e (escape-defect) (record! :rest)) (finally (record! :finally)))");
      ("in a finally", "(try (try 1 (finally (escape-defect) (record! :rest))) (catch :default e (record! :caught)) (finally (record! :outer)))") ];
  check g "eval and apply let a defect of a native through" (fun () ->
      let expect what f =
        match f () with
        | v -> fail what ~expected:"Failure \"defect\"" ~received:(show v)
        | exception Failure m -> expect_text what ~expected:"defect" ~received:m
      in
      let w = world defaults in
      expect "eval" (fun () -> E.eval w.eval (form "(try (escape-defect) (finally (record! 1)))"));
      check_log [] w;
      let w = world defaults in
      expect "apply" (fun () -> E.apply w.eval (E.native ~name:"n" (fun _ _ -> raise (Failure "defect"))) []));
  check g "metadata may mention the name being defined" (fun () ->
      let w = world defaults in
      expect_headline "value nil" (run_in w "(def ^{:early (try a (catch :undefined e :too-early)) :late (fn* [] a)} a 1)");
      match (definition_of w "a").E.metadata with
      | None -> fail "metadata" ~expected:"a map" ~received:"None"
      | Some m ->
        let value k =
          match V.Map.find (ample ()) (V.Keyword (keyword_name k)) m with
          | Some v -> v
          | None -> fail ("metadata :" ^ k) ~expected:"a value" ~received:"None"
        in
        expect_text ":early" ~expected:":too-early" ~received:(show (value "early"));
        expect_text ":late, called" ~expected:"1" ~received:(show (E.apply w.eval (value "late") [])));
  List.iter
    (fun (name, source) -> check g ("run gives Value Nil for " ^ name) (fun () ->
         expect_headline "value nil" (run_in (world ~natives:false defaults) source)))
    [ ("an empty source", ""); ("blanks and comments", " \n, ; c\n"); ("a discarded form", "#_ x") ];
  check g "run names the source in locations" (fun () ->
      let w = world ~natives:false defaults in
      match E.run w.eval ~source:"dir/file.sexp" "\n nope" with
      | E.Analysis_refusal r ->
        expect_text "location" ~expected:"dir/file.sexp:2:2" ~received:(r.E.location.V.source ^ ":" ^ show_place r.E.location)
      | o -> fail "outcome" ~expected:"refused unresolved symbol: nope" ~received:(full_outcome o));
  List.iter
    (fun (name, source) ->
       check g ("determinism: " ^ name) (fun () ->
           let once () =
             let w = world defaults in
             let o = run_in w source in
             let definition (d : E.definition) =
               Printf.sprintf "%s %s %s %s" d.E.name (show_metadata d.E.metadata) (show_value d.E.value) (show_place d.E.defined_at)
             in
             String.concat "\n" ((full_outcome o :: logged w) @ List.map definition (E.definitions w.eval))
           in
           expect_text "the second run" ~expected:(once ()) ~received:(once ())))
    [ ("a value", "(def ^{:doc \"d\"} f (fn* f [x] #{x (record! (+ x 1)) :k \"s\"})) {:b (f 1) :a [f (f 2)]}");
      ("an error", "(def f (fn* f [x] (/ x 0)))\n(def g (fn* g [x] (record! x) (+ 1 (f x))))\n(vector (g 1))");
      ("a refusal", "(record! 1) (let* [a 1] (recur))"); ("a reader refusal", "(record! 1) (a]");
      ("a cancellation", "(try (cancel! 10) (spin 1000000) (finally (record! 1)))");
      ("a depth limit", "(def f (fn* f [] (+ 1 (f)))) (f)") ];
  finish g

(* ---- entry point *)

let run dir =
  let files =
    match Sys.readdir dir with
    | entries -> List.sort compare (List.filter (fun f -> Filename.check_suffix f ".cases") (Array.to_list entries))
    | exception Sys_error _ -> []
  in
  let seen = Hashtbl.create 1024 in
  let corpus =
    if files = [] then begin
      Printf.printf "FAIL eval corpus: no .cases file in %s\n%!" dir;
      false
    end
    else List.fold_left (fun ok file -> run_corpus_file seen dir file && ok) true files
  in
  let checks =
    [ limit_checks; cancellation_checks; budget_checks; value_checks; reserved_checks; host_checks ]
  in
  List.fold_left (fun ok f -> f () && ok) corpus checks

let () = if not (run (if Array.length Sys.argv > 1 then Sys.argv.(1) else "tests/corpus/eval")) then exit 1
