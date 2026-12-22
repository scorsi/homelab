(* Module corpus driver and programmatic checks of the host interface
   (milestone M0004, step 4).

   The corpus under [tests/corpus/modules] states how loading modules, and
   evaluating forms after them, must end; its format, the natives of the test
   host and its small [sexp-lang.core] are described in the README of that
   directory. Every expected result comes from the specification, never from
   the output of an implementation.

   [run dir] runs every corpus file of [dir], then the checks that do not fit
   a text corpus: the host interface, opaque values, capabilities, generated
   symbols, limits and cancellation. It prints one line per group and every
   failure, and never stops at the first failure.

   The helpers shared with [eval_test.ml] are duplicated on purpose: a test
   program is one file. *)

module B = Sexp_budget
module N = Sexp_number
module V = Sexp_value
module P = Sexp_printer
module R = Sexp_reader
module E = Sexp_eval

(* The root namespace, and the native namespaces of the test host. *)
let root = "test.user"
let kernel_name = "sexp-lang.kernel"
let host_name = "test.host"
let core_name = "sexp-lang.core"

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

(* The resolver names the source of a module [NAME.src]; the corpus writes
   [NAME:LINE:COLUMN]. *)
let source_of name = name ^ ".src"

let short_source s = if Filename.check_suffix s ".src" then Filename.chop_suffix s ".src" else "?" ^ s
let show_place (l : V.location) = Printf.sprintf "%s:%d:%d" (short_source l.V.source) l.V.line l.V.column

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
let expect_int what expected received =
  expect_text what ~expected:(string_of_int expected) ~received:(string_of_int received)
let expect_bool what expected received =
  expect_text what ~expected:(string_of_bool expected) ~received:(string_of_bool received)

(* ---- the settings of one case *)

type settings = {
  time_ms : float;
  memory_bytes : float;
  max_depth : int;
  clock_step_ms : float;  (** added to the fake clock by each reading *)
}

let defaults = { time_ms = 60_000.; memory_bytes = gibibyte; max_depth = 10_000; clock_step_ms = 0. }

(* ---- the native interfaces of the test host (documented in the README) *)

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

(* A symbol that source code can write, from its text. *)
let symbol_of_text s =
  match R.all (ample ()) R.Data ~source:"" s with
  | [ (_, V.Symbol (n, _)) ] when show_name n = s && not (String.contains s '#') -> V.Symbol (n, no_note)
  | _ -> misuse "symbol"
  | exception R.Error _ -> misuse "symbol"

let kernel_arities =
  let two = [ E.Exactly 2 ] and one = [ E.Exactly 1 ] and any = [ E.At_least 0 ] in
  [ ("+", two); ("-", two); ("*", two); ("/", two); ("<", two); ("=", two); ("list", any); ("vector", any);
    ("conj", two); ("first", one); ("rest", one); ("count", one); ("nth", two); ("get", two); ("apply", two);
    ("ex-info", [ E.Exactly 2; E.Exactly 3 ]); ("ex-message", one); ("ex-category", one); ("ex-location", one);
    ("ex-trace", one); ("symbol", one); ("gensym", [ E.Exactly 0; E.Exactly 1 ]); ("meta", one); ("with-meta", two);
    ("escape-defect", [ E.Exactly 0 ]); ("record!", one); ("cancel!", one); ("advance-clock!", one); ("spin", one) ]

let kernel clock log : E.interface =
  let natives = ref [] in
  let define name call =
    match List.assoc_opt name kernel_arities with
    | Some arities -> natives := { E.name; arities; call } :: !natives
    | None -> failwith ("no arity is stated for the test native " ^ name)
  in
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
  reader "ex-category" (fun _ x -> V.Keyword x.V.category);
  reader "ex-location" (fun e x ->
      match x.V.location with
      | None -> V.Nil
      | Some l ->
        V.Vector
          (V.Vector.of_list (E.budget e) [ V.String l.V.source; of_int l.V.line; of_int l.V.column ], no_note));
  reader "ex-trace" (fun e x ->
      V.Vector (V.Vector.of_list (E.budget e) (List.map (fun (f : V.frame) -> V.String f.V.label) x.V.trace), no_note));
  define "symbol" (fun _ args -> match args with [ V.String s ] -> symbol_of_text s | _ -> misuse "symbol");
  define "gensym" (fun e args ->
      let make base = try E.gensym e base with Invalid_argument _ -> misuse "gensym" in
      match args with [] -> make "g" | [ V.String base ] -> make base | _ -> misuse "gensym");
  define "meta" (fun _ args ->
      match args with
      | [ x ] -> (match (V.annotation x).V.metadata with None -> V.Nil | Some m -> V.Map (m, no_note))
      | _ -> misuse "meta");
  define "with-meta" (fun _ args ->
      match args with
      | [ ((V.Symbol _ | V.List _ | V.Vector _ | V.Map _ | V.Set _) as x); V.Map (m, _) ] ->
        V.annotate { (V.annotation x) with V.metadata = Some m } x
      | _ -> misuse "with-meta");
  (* OCaml exceptions that a native lets escape. *)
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
      | _ -> misuse "spin");
  { E.namespace = kernel_name; natives = List.rev !natives }

type V.Opaque.payload += Point of int | Token of int
type E.Capability.resource += Door of string

(* Points print, compare and have an order; tokens print no text and have no
   order. *)
let point_kind =
  let number = function Point n -> n | _ -> failwith "a payload of another type reached test.host/point" in
  V.Opaque.kind ~name:"test.host/point"
    ~print:(fun p -> string_of_int (number p))
    ~equal:(fun a b -> number a = number b)
    ~compare:(Some (fun a b -> Int.compare (number a) (number b)))

let token_kind =
  let number = function Token n -> n | _ -> failwith "a payload of another type reached test.host/token" in
  V.Opaque.kind ~name:"test.host/token" ~print:(fun _ -> "") ~equal:(fun a b -> number a = number b) ~compare:None

let point n = V.Opaque.make point_kind (Point n)
let token n = V.Opaque.make token_kind (Token n)

let open_door e v =
  match E.Capability.check e v with
  | Door text -> V.String text
  | _ -> failwith "a capability returned the resource of another"

let test_host door : E.interface =
  let native name arities call = { E.name; arities; call } in
  let one = [ E.Exactly 1 ] in
  { E.namespace = host_name;
    natives =
      [ native "double" one (fun e args ->
            match args with
            | [ V.Number n ] -> V.Number (N.add (E.budget e) n n)
            | _ -> misuse "double");
        native "probe" [ E.Exactly 1; E.At_least 3 ] (fun _ args -> V.List (args, no_note));
        native "list" [ E.At_least 0 ] (fun e args -> V.Vector (V.Vector.of_list (E.budget e) args, no_note));
        native "none" [ E.Exactly 0 ] (fun _ _ -> V.Keyword (keyword_name "none"));
        native "point" one (fun _ args -> match args with [ n ] -> point (int_of "point" n) | _ -> misuse "point");
        native "token" [ E.Exactly 0 ] (fun _ _ -> token 0);
        native "door" [ E.Exactly 0 ] (fun _ _ -> E.Capability.value door);
        native "open" one (fun e args -> match args with [ v ] -> open_door e v | _ -> misuse "open") ] }

(* The small core that a [core] line provides. *)
let small_core =
  String.concat "\n"
    [ "(ns sexp-lang.core {:sexp-lang/core false})";
      "(def inc (fn* inc [x] (+ x 1)))";
      "(def ^:macro when1 (fn* [c & body] `(if ~c (do ~@body))))";
      "(def ^:private core-secret :core-secret)";
      "(def core-reveal (fn* [] core-secret))" ]

(* ---- the world of one case *)

(* What the test host serves, and hooks called by its resolver. *)
type host = {
  kernel : bool;
  native_host : bool;
  modules : (string * string) list;
  missing : (string * string) list;
  hidden : (string * string * string) list;  (** required, requirer, reason *)
  on_find : string -> unit;
  on_visible : E.module_info -> E.module_info -> unit;
}

let no_host =
  { kernel = true; native_host = false; modules = []; missing = []; hidden = []; on_find = ignore;
    on_visible = (fun _ _ -> ()) }

type world = {
  log : string list ref;  (** what [record!] recorded, last first *)
  budget : B.t;
  door : E.Capability.t;
  finds : string list ref;  (** the names asked to the resolver, last first *)
  edges : (E.module_info * E.module_info) list ref;  (** requirer, required; last first *)
  eval : E.t;
}

let exports_of name = V.Map.add (ample ()) (V.Keyword (keyword_name "module")) (V.String name) V.Map.empty

let world ?(settings = defaults) host =
  let clock = ref 0. and log = ref [] and finds = ref [] and edges = ref [] in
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
  let find name =
    finds := name :: !finds;
    host.on_find name;
    match List.assoc_opt name host.modules with
    | Some bytes -> Ok { E.source = source_of name; bytes; exports = exports_of name }
    | None -> Error (Option.value (List.assoc_opt name host.missing) ~default:"the test case does not declare it")
  in
  let visible ~(requirer : E.module_info) ~(required : E.module_info) =
    edges := (requirer, required) :: !edges;
    host.on_visible requirer required;
    match
      List.find_opt (fun (hidden, from, _) -> hidden = required.E.name && from = requirer.E.name) host.hidden
    with
    | Some (_, _, reason) -> Error reason
    | None -> Ok ()
  in
  let door = E.Capability.create ~name:"door" (Door "door") in
  let interfaces =
    (if host.kernel then [ kernel clock log ] else []) @ if host.native_host then [ test_host door ] else []
  in
  let eval = E.create budget ~namespace:root { E.resolver = { E.find; visible }; interfaces } in
  { log; budget; door; finds; edges; eval }

let logged w = List.rev !(w.log)
let root_source = source_of "root"
let run_in w source = E.run w.eval ~source:root_source source

(* As [run_in], through [E.eval_expanded]: the outcome, and the printed
   expansion of each top-level form that was evaluated. *)
let run_expanded w source =
  let expansions = ref [] in
  let rec go reader last =
    match R.next reader with
    | None -> last
    | Some f ->
      let expansion, value = E.eval_expanded w.eval f in
      expansions := show expansion :: !expansions;
      go reader value
  in
  let outcome =
    match go (R.start w.budget R.Code ~source:root_source source) V.Nil with
    | v -> E.Value v
    | exception E.Raised e -> E.Error e
    | exception E.Refused r -> E.Analysis_refusal r
    | exception R.Error e -> E.Reader_refusal e
    | exception B.Cancelled -> E.Cancelled
    | exception B.Exhausted k -> E.Limit k
  in
  (outcome, List.rev !expansions)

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
  | E.Load_refusal r -> "load-refused " ^ r.E.message

let show_location = function None -> "-" | Some l -> show_place l

let outcome_location = function
  | E.Error e -> show_location e.V.location
  | E.Reader_refusal r -> show_place r.R.location
  | E.Analysis_refusal r -> show_place r.E.location
  | E.Load_refusal r -> show_location r.E.location
  | E.Value _ | E.Cancelled | E.Limit _ -> "-"

(* A frame of an expansion is written with a [^] before its label. *)
let show_frame ~sites (f : V.frame) =
  let label = match f.V.kind with V.Call -> f.V.label | V.Expansion -> "^" ^ f.V.label in
  if sites then label ^ "@" ^ show_location f.V.site else label

let trace_of_outcome = function
  | E.Error e -> e.V.trace
  | E.Analysis_refusal r -> r.E.expansions
  | E.Value _ | E.Cancelled | E.Limit _ | E.Reader_refusal _ | E.Load_refusal _ -> []

let show_words = function [] -> "(none)" | words -> String.concat " " words
let show_lines = function [] -> "(none)" | lines -> String.concat "\n            " lines

let full_outcome o =
  let place = match outcome_location o with "-" -> "" | place -> " at " ^ place in
  match trace_of_outcome o with
  | [] -> headline o ^ place
  | trace -> headline o ^ place ^ " trace " ^ show_words (List.map (show_frame ~sites:true) trace)

let show_log = function [] -> "(empty)" | log -> String.concat " | " log
let check_log expected w = expect_text "log of record!" ~expected:(show_log expected) ~received:(show_log (logged w))

let expect_headline expected o =
  if headline o <> expected then fail "outcome" ~expected ~received:(full_outcome o)

let expect_outcome expected o = expect_text "outcome" ~expected ~received:(full_outcome o)

let source_names w = List.map (fun (f : E.found) -> short_source f.E.source) (E.sources w.eval)

(* The loaded modules: [E.namespaces] without the root namespace, its first. *)
let loaded w =
  match E.namespaces w.eval with
  | first :: rest when first = root -> rest
  | l -> fail "namespaces" ~expected:(root ^ ", first") ~received:(show_words l)

let show_definition (d : E.definition) =
  d.E.name
  ^ (if d.E.macro then ":macro" else "")
  ^ (if d.E.private_ then ":private" else "")
  ^ if d.E.value = None then ":declared" else ""

let definitions_of w namespace = List.map show_definition (E.definitions w.eval ~namespace)

(* ---- the corpus format *)

type step = Load of string | Run of string

type case = {
  where : string;  (** file:line of the [case] line *)
  id : string;
  settings : settings;
  host : host;
  steps : step list;
  expected : string;  (** the headline *)
  place : string option;  (** as [outcome_location] writes it; None: not checked *)
  trace : string list option;  (** frames, with or without their site; None: not checked *)
  log : string list;
  sources : string list option;
  namespaces : string list option;
  definitions : (string * string list) list;
  expansions : string list;  (** of the last forms of the last [run] *)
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

(* What the [in] lines being read belong to. *)
type text = No_text | Module_text of string | Run_text

type draft = {
  d_where : string;
  d_id : string;
  mutable d_settings : settings;
  mutable d_host : host;
  mutable d_text : text;
  mutable d_lines : string list;  (* reversed *)
  mutable d_steps : step list;  (* reversed *)
  mutable d_expected : (string * string option) option;
  mutable d_trace : string list option;
  mutable d_log : string list;  (* reversed *)
  mutable d_sources : string list option;
  mutable d_namespaces : string list option;
  mutable d_definitions : (string * string list) list;  (* reversed *)
  mutable d_expansions : string list;  (* reversed *)
}

let words s = if s = "" then [] else String.split_on_char ' ' s

let valid_id id =
  id <> "" && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) id

let close_text d =
  let text = String.concat "" (List.rev d.d_lines) in
  (match d.d_text with
   | No_text -> ()
   | (Module_text _ | Run_text) when d.d_lines = [] -> corpus_error d.d_where "a module or run line needs in lines"
   | Module_text name -> d.d_host <- { d.d_host with modules = (name, text) :: d.d_host.modules }
   | Run_text -> d.d_steps <- Run text :: d.d_steps);
  d.d_text <- No_text;
  d.d_lines <- []

let is_place s =
  s = "-"
  ||
  match List.rev (String.split_on_char ':' s) with
  | column :: line :: (_ :: _ as source) ->
    let positive n = match int_of_string_opt n with Some n -> n >= 1 | None -> false in
    positive column && positive line && not (List.mem "" source)
  | _ -> false

let parse_line ~where d word rest =
  let before_expectation () = if d.d_expected <> None then corpus_error where (word ^ " comes before the expectation") in
  let positive () =
    before_expectation ();
    match float_of_string_opt rest with
    | Some x when x > 0. -> x
    | _ -> corpus_error where (word ^ " needs a positive number")
  in
  let declares () =
    before_expectation ();
    if d.d_steps <> [] || d.d_text = Run_text then corpus_error where (word ^ " comes before the first load or run");
    close_text d
  in
  let new_module name text =
    if List.mem_assoc name d.d_host.modules then corpus_error where ("two modules " ^ name);
    d.d_text <- text
  in
  let expectation text place =
    close_text d;
    if d.d_steps = [] then corpus_error where "a case needs a load or a run before its expectation";
    if d.d_expected <> None then corpus_error where "a case has one expectation";
    d.d_expected <- Some (text, place)
  in
  let after_expectation () = if d.d_expected = None then corpus_error where (word ^ " comes after the expectation") in
  let follows prefixes =
    match d.d_expected with
    | Some (e, _) when List.exists (fun prefix -> String.starts_with ~prefix e) prefixes -> ()
    | _ -> corpus_error where (word ^ " follows another kind of expectation")
  in
  let place_of s = if is_place s then s else corpus_error where ("invalid location " ^ s) in
  let list_line set current =
    after_expectation ();
    if current then corpus_error where ("a case has one " ^ word ^ " line");
    set (words rest)
  in
  match word with
  | "max-depth" -> d.d_settings <- { d.d_settings with max_depth = int_of_float (positive ()) }
  | "time-ms" -> d.d_settings <- { d.d_settings with time_ms = positive () }
  | "memory-bytes" -> d.d_settings <- { d.d_settings with memory_bytes = positive () }
  | "clock-step-ms" -> d.d_settings <- { d.d_settings with clock_step_ms = positive () }
  | "no-kernel" when rest = "" -> declares (); d.d_host <- { d.d_host with kernel = false }
  | "native" when rest = host_name -> declares (); d.d_host <- { d.d_host with native_host = true }
  | "core" when rest = "" ->
    declares ();
    new_module core_name No_text;
    d.d_host <- { d.d_host with modules = (core_name, small_core) :: d.d_host.modules }
  | "module" when rest <> "" && not (String.contains rest ' ') -> declares (); new_module rest (Module_text rest)
  | "missing" ->
    declares ();
    (match split_at_space rest with
     | name, reason when name <> "" && reason <> "" ->
       d.d_host <- { d.d_host with missing = (name, reason) :: d.d_host.missing }
     | _ -> corpus_error where "missing needs a name and a reason")
  | "hidden" ->
    declares ();
    (match words rest with
     | name :: "from" :: requirer :: (_ :: _ as reason) ->
       d.d_host <- { d.d_host with hidden = (name, requirer, String.concat " " reason) :: d.d_host.hidden }
     | _ -> corpus_error where "hidden needs: NAME from NAME REASON")
  | "load" when rest <> "" && not (String.contains rest ' ') ->
    before_expectation ();
    close_text d;
    d.d_steps <- Load rest :: d.d_steps
  | "run" when rest = "" ->
    before_expectation ();
    close_text d;
    d.d_text <- Run_text
  | "in" ->
    if d.d_text = No_text then corpus_error where "in lines follow a module or run line";
    d.d_lines <- unescape ~where rest :: d.d_lines
  | "value" when rest <> "" -> expectation ("value " ^ rest) None
  | "error" ->
    let category, message = split_at_space rest in
    if String.length category < 2 || category.[0] <> ':' || message = "" then
      corpus_error where "error needs a :category and a message";
    expectation ("error " ^ rest) None
  | "refused" | "reader" | "load-refused" ->
    let place, message = split_at_space rest in
    if message = "" then corpus_error where (word ^ " needs a location and a message");
    if place = "-" && word <> "load-refused" then corpus_error where (word ^ " needs a location");
    expectation (word ^ " " ^ message) (Some (place_of place))
  | "cancelled" when rest = "" -> expectation "cancelled" None
  | "limit" when List.mem rest [ "time"; "memory"; "depth"; "grace" ] -> expectation ("limit " ^ rest) None
  | "at" ->
    follows [ "error " ];
    d.d_expected <-
      (match d.d_expected with
       | Some (e, None) -> Some (e, Some (place_of rest))
       | _ -> corpus_error where "a case has one at line")
  | "trace" ->
    follows [ "error "; "refused " ];
    if d.d_trace <> None then corpus_error where "a case has one trace line";
    let frames = words rest in
    List.iter
      (fun frame ->
         match String.index_opt frame '@' with
         | None -> if frame = "" then corpus_error where "frames are separated by one space"
         | Some i -> ignore (place_of (String.sub frame (i + 1) (String.length frame - i - 1))))
      frames;
    d.d_trace <- Some frames
  | "log" when rest <> "" -> after_expectation (); d.d_log <- rest :: d.d_log
  | "sources" -> list_line (fun l -> d.d_sources <- Some l) (d.d_sources <> None)
  | "namespaces" -> list_line (fun l -> d.d_namespaces <- Some l) (d.d_namespaces <> None)
  | "defs" when rest <> "" ->
    after_expectation ();
    let l = words rest in
    d.d_definitions <- (List.hd l, List.tl l) :: d.d_definitions
  | "expansion" when rest <> "" -> follows [ "value " ]; d.d_expansions <- rest :: d.d_expansions
  | _ -> corpus_error where ("malformed or unknown line: " ^ word)

let close_draft d =
  match d.d_expected with
  | None -> corpus_error d.d_where "a case needs an expectation"
  | Some (expected, place) ->
    (* Without a trace line, the trace of an error is not checked, and a
       refusal comes from no expansion. *)
    let trace =
      if d.d_trace = None && String.starts_with ~prefix:"refused " expected then Some [] else d.d_trace
    in
    { where = d.d_where; id = d.d_id; settings = d.d_settings; host = d.d_host; steps = List.rev d.d_steps;
      expected; place; trace; log = List.rev d.d_log; sources = d.d_sources; namespaces = d.d_namespaces;
      definitions = List.rev d.d_definitions; expansions = List.rev d.d_expansions }

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in ic) (fun () -> really_input_string ic (in_channel_length ic))

let parse_corpus_file path =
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
               { d_where = where; d_id = rest; d_settings = defaults; d_host = no_host; d_text = No_text;
                 d_lines = []; d_steps = []; d_expected = None; d_trace = None; d_log = [];
                 d_sources = None; d_namespaces = None; d_definitions = []; d_expansions = [] }
         end
         else
           match !current with
           | None -> corpus_error where "line before the first case"
           | Some d -> parse_line ~where d word rest
       end)
    (String.split_on_char '\n' (read_file path));
  close ();
  if !cases = [] then corpus_error path "no case in this file";
  List.rev !cases

(* ---- running a corpus case *)

(* A module that no case requires. Loading it first must change nothing. *)
let unrelated = "unrelated.noise"

let unrelated_source =
  String.concat "\n"
    [ "(ns unrelated.noise {:sexp-lang/core false})"; "(def x `x#)"; "(def ^:macro m (fn* [] `(quote [v# x#])))";
      "(def r [(m) (gensym) (m)])"; "(def f (fn* [y] `[~y t#]))"; "(def s (f 1))" ]

(* Each step in turn: every one but the last ends with a value. *)
let run_steps w ~run steps =
  let rec go = function
    | [] -> fail "corpus" ~expected:"a step" ~received:"none"
    | step :: rest ->
      let outcome, expansions = match step with Load name -> (E.load w.eval name, []) | Run source -> run w source in
      (match (outcome, rest) with
       | _, [] -> (outcome, expansions)
       | E.Value _, _ -> go rest
       | o, _ -> fail "an intermediate step" ~expected:"a value" ~received:(full_outcome o))
  in
  go steps

let rec last n l = if List.length l <= n then l else last n (List.tl l)

let check_trace expected trace =
  (* A site is compared only where the expectation states one. *)
  let rec received expected trace =
    match (expected, trace) with
    | e :: es, f :: fs -> show_frame ~sites:(String.contains e '@') f :: received es fs
    | [], fs -> List.map (show_frame ~sites:true) fs
    | _, [] -> []
  in
  expect_text "trace, innermost first" ~expected:(show_words expected) ~received:(show_words (received expected trace))

let run_case group seen c =
  in_case group ~where:c.where ~id:c.id (fun () ->
      (match Hashtbl.find_opt seen c.id with
       | Some first -> fail "corpus" ~expected:"a unique case id" ~received:("also defined at " ^ first)
       | None -> Hashtbl.add seen c.id c.where);
      let plain w source = (run_in w source, []) in
      let w = world ~settings:c.settings c.host in
      let o, _ = run_steps w ~run:plain c.steps in
      expect_headline c.expected o;
      check_log c.log w;
      Option.iter
        (fun place -> expect_text ("location of: " ^ c.expected) ~expected:place ~received:(outcome_location o))
        c.place;
      Option.iter (fun trace -> check_trace trace (trace_of_outcome o)) c.trace;
      Option.iter
        (fun l -> expect_text "sources read" ~expected:(show_words l) ~received:(show_words (source_names w)))
        c.sources;
      Option.iter
        (fun l -> expect_text "namespaces after the root" ~expected:(show_words l) ~received:(show_words (loaded w)))
        c.namespaces;
      List.iter
        (fun (namespace, l) ->
           expect_text ("definitions of " ^ namespace) ~expected:(show_words l)
             ~received:(show_words (definitions_of w namespace)))
        c.definitions;
      (* The same case in a fresh evaluation, the root forms one at a time. *)
      let again what w =
        let o', expansions = run_steps w ~run:run_expanded c.steps in
        expect_text ("outcome " ^ what) ~expected:(full_outcome o) ~received:(full_outcome o');
        check_log c.log w;
        if c.expansions <> [] then
          expect_text ("expansions of the last root forms, " ^ what) ~expected:(show_lines c.expansions)
            ~received:(show_lines (last (List.length c.expansions) expansions))
      in
      again "through eval_expanded" (world ~settings:c.settings c.host);
      (* And after an unrelated module, when no limit is part of the case. *)
      if c.host.kernel && c.settings = defaults then begin
        let host = { c.host with modules = (unrelated, unrelated_source) :: c.host.modules } in
        let w = world host in
        expect_headline "value nil" (E.load w.eval unrelated);
        again "after an unrelated module" w
      end)

let run_corpus_file seen dir file =
  let group =
    { name = Filename.basename dir ^ " corpus " ^ Filename.remove_extension file; cases = 0; failed = 0 }
  in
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

let new_group name = { name; cases = 0; failed = 0 }
let check group id f = in_case group ~where:"module_test.ml" ~id f

(* The [ns] form of a module without [sexp-lang.core], then its text. *)
let source ?(requires = []) ?(core = false) name forms =
  Printf.sprintf "(ns %s%s%s)\n%s" name
    (if core then "" else " {:sexp-lang/core false}")
    (if requires = [] then "" else " (:require " ^ String.concat " " requires ^ ")")
    (String.concat "\n" forms)

let modules l = { no_host with modules = l }
let expect_loaded w name = expect_outcome "value nil" (E.load w.eval name)

let expect_invalid what f =
  match f () with
  | () -> fail what ~expected:"Invalid_argument" ~received:"no exception"
  | exception Invalid_argument _ -> ()
  | exception e -> fail what ~expected:"Invalid_argument" ~received:(describe_exception e)

let value_in w namespace name =
  match E.definition w.eval ~namespace name with
  | Some { E.value = Some v; _ } -> v
  | Some { E.value = None; _ } -> fail ("definition " ^ name) ~expected:"a value" ~received:"a declaration"
  | None -> fail ("definition " ^ name) ~expected:"a definition" ~received:"none"

let expect_raised what expected f =
  match f () with
  | v -> fail what ~expected ~received:("the value " ^ show v)
  | exception E.Raised e -> expect_text what ~expected ~received:(headline (E.Error e))

(* ---- the host interface (§5) *)

let show_info (i : E.module_info) =
  Printf.sprintf "%s %s %s" i.E.name (show (V.Map (i.E.attributes, no_note))) (show (V.Map (i.E.exports, no_note)))

let edges_of w = List.rev_map (fun ((a : E.module_info), (b : E.module_info)) -> a.E.name ^ ">" ^ b.E.name) !(w.edges)
let finds_of w = show_words (List.rev !(w.finds))
let sorted_words l = show_words (List.sort String.compare l)

let host_checks () =
  let g = new_group "host interface" in
  let resolver = { E.find = (fun _ -> Error "none"); visible = (fun ~requirer:_ ~required:_ -> Ok ()) } in
  let native ?(arities = [ E.Exactly 1 ]) name = { E.name; arities; call = (fun _ _ -> V.Nil) } in
  let create ?(namespace = root) interfaces = ignore (E.create (ample ()) ~namespace { E.resolver; interfaces }) in
  let bad_names = [ ""; "a/b"; "a#"; "a#b"; "1a"; "a b"; "/"; ".a"; "a."; ":a"; "(a)"; "\xc3\xa9" ] in
  List.iter
    (fun name ->
       check g (Printf.sprintf "create refuses the root namespace %S" name) (fun () ->
           expect_invalid "create" (fun () -> create ~namespace:name []));
       check g (Printf.sprintf "create refuses the interface namespace %S" name) (fun () ->
           expect_invalid "create" (fun () -> create [ { E.namespace = name; natives = [ native "f" ] } ])))
    bad_names;
  List.iter
    (fun name ->
       check g (Printf.sprintf "create refuses the native name %S" name) (fun () ->
           expect_invalid "create" (fun () -> create [ { E.namespace = "h"; natives = [ native "f"; native name ] } ])))
    (List.filter (( <> ) "/") bad_names);
  List.iter
    (fun (what, interfaces) ->
       check g ("create refuses " ^ what) (fun () -> expect_invalid "create" (fun () -> create interfaces)))
    [ ("two interfaces of one namespace", [ { E.namespace = "h"; natives = [] }; { E.namespace = "h"; natives = [ native "f" ] } ]);
      ("two natives of one name", [ { E.namespace = "h"; natives = [ native "f"; native "g"; native "f" ] } ]);
      ("an empty arity list", [ { E.namespace = "h"; natives = [ native ~arities:[] "f" ] } ]);
      ("a negative fixed arity", [ { E.namespace = "h"; natives = [ native ~arities:[ E.Exactly (-1) ] "f" ] } ]);
      ("a negative variadic arity", [ { E.namespace = "h"; natives = [ native ~arities:[ E.At_least (-1) ] "f" ] } ]);
      ("two variadic arities", [ { E.namespace = "h"; natives = [ native ~arities:[ E.At_least 1; E.At_least 3 ] "f" ] } ]);
      ("two equal fixed arities", [ { E.namespace = "h"; natives = [ native ~arities:[ E.Exactly 1; E.Exactly 2; E.Exactly 1 ] "f" ] } ]);
      ("a fixed arity that the variadic one accepts", [ { E.namespace = "h"; natives = [ native ~arities:[ E.Exactly 3; E.At_least 2 ] "f" ] } ]);
      ("a fixed arity equal to the variadic minimum", [ { E.namespace = "h"; natives = [ native ~arities:[ E.At_least 2; E.Exactly 2 ] "f" ] } ]);
      ("a root namespace named as an interface", [ { E.namespace = root; natives = [ native "f" ] } ]) ];
  check g "create accepts valid interfaces, whatever their order, an empty one and one name in two of them" (fun () ->
      create
        [ { E.namespace = "h"; natives = [ native ~arities:[ E.Exactly 0; E.Exactly 2; E.At_least 4 ] "f"; native "/" ] };
          { E.namespace = "h.i"; natives = [] };
          { E.namespace = kernel_name; natives = [ native "f" ] } ];
      create []);
  check g "create asks nothing to the resolver" (fun () ->
      let w = world (modules [ ("a", source "a" []) ]) in
      expect_text "finds" ~expected:"(none)" ~received:(show_words !(w.finds));
      expect_text "sources" ~expected:"(none)" ~received:(show_words (source_names w));
      expect_text "namespace" ~expected:root ~received:(E.namespace w.eval);
      expect_text "namespaces" ~expected:root ~received:(show_words (E.namespaces w.eval)));
  (* The resolver. *)
  let diamond =
    [ ("a", source "a" ~requires:[ "[b :as b]"; "[c :as c]" ] []); ("b", source "b" ~requires:[ "[d :as d]" ] []);
      ("c", source "c" ~requires:[ "[d :refer []]" ] []); ("d", source "d" []) ]
  in
  check g "find is called once per namespace" (fun () ->
      let w = world (modules diamond) in
      expect_loaded w "a";
      expect_text "finds" ~expected:"a b d c" ~received:(finds_of w));
  check g "find is not called again by a later load" (fun () ->
      let w = world (modules (("e", source "e" ~requires:[ "[d]"; "[b]" ] []) :: diamond)) in
      List.iter (expect_loaded w) [ "a"; "a"; "d"; "e" ];
      expect_text "finds" ~expected:"a b d c e" ~received:(finds_of w));
  check g "find is called once for an implicit core" (fun () ->
      let w =
        world
          (modules
             [ (core_name, small_core); ("a", source ~core:true "a" ~requires:[ "[b]" ] []); ("b", source ~core:true "b" []) ])
      in
      expect_loaded w "a";
      expect_text "finds" ~expected:("a " ^ core_name ^ " b") ~received:(finds_of w));
  check g "visible is called once per written require" (fun () ->
      let w = world (modules diamond) in
      expect_loaded w "a";
      expect_text "edges" ~expected:"a>b a>c b>d c>d" ~received:(sorted_words (edges_of w));
      expect_loaded w "a";
      expect_loaded w "d";
      expect_text "edges after loading again" ~expected:"a>b a>c b>d c>d" ~received:(sorted_words (edges_of w)));
  check g "neither find nor visible is called for a native namespace" (fun () ->
      let w =
        world
          { (modules [ ("a", source "a" ~requires:[ "[test.host :as h]"; "[b]" ] []); ("b", source "b" ~requires:[ "[test.host]" ] []) ])
            with native_host = true }
      in
      expect_loaded w "a";
      expect_text "finds" ~expected:"a b" ~received:(finds_of w);
      expect_text "edges" ~expected:"a>b" ~received:(sorted_words (edges_of w));
      expect_outcome "load-refused test.host is a native namespace of the host" (E.load w.eval host_name);
      expect_text "finds after a load of it" ~expected:"a b" ~received:(finds_of w));
  check g "visible is called for the requires of a later load on loaded modules" (fun () ->
      let w = world (modules (("e", source "e" ~requires:[ "[d]" ] []) :: diamond)) in
      expect_loaded w "a";
      expect_loaded w "e";
      expect_text "edges" ~expected:"a>b a>c b>d c>d e>d" ~received:(sorted_words (edges_of w)));
  check g "visible is not called for the host's request nor for an implicit core" (fun () ->
      let w = world (modules [ (core_name, small_core); ("a", source ~core:true "a" []) ]) in
      expect_loaded w "a";
      expect_text "edges" ~expected:"(none)" ~received:(show_words (edges_of w)));
  check g "visible receives the names, attributes and exports of both sides" (fun () ->
      let w =
        world
          (modules
             [ ("a", "(ns a \"The a.\" {:sexp-lang/core false :team :x} (:require [lib.b :as b]))");
               ("lib.b", "(ns lib.b {:for [:x \"y\"] :sexp-lang/core false})") ])
      in
      expect_loaded w "a";
      match !(w.edges) with
      | [ (requirer, required) ] ->
        expect_text "requirer" ~expected:"a {:doc \"The a.\" :team :x :sexp-lang/core false} {:module \"a\"}"
          ~received:(show_info requirer);
        expect_text "required" ~expected:"lib.b {:for [:x \"y\"] :sexp-lang/core false} {:module \"lib.b\"}"
          ~received:(show_info required)
      | l -> fail "edges" ~expected:"one" ~received:(string_of_int (List.length l)));
  check g "visible receives an empty map when there is no attribute" (fun () ->
      let w =
        world
          (modules
             [ (core_name, small_core); ("a", "(ns a (:require [b]))"); ("b", "(ns b \"The b.\")") ])
      in
      expect_loaded w "a";
      match !(w.edges) with
      | [ (requirer, required) ] ->
        expect_text "requirer" ~expected:"a {} {:module \"a\"}" ~received:(show_info requirer);
        expect_text "required" ~expected:"b {:doc \"The b.\"} {:module \"b\"}" ~received:(show_info required)
      | l -> fail "edges" ~expected:"one" ~received:(string_of_int (List.length l)));
  check g "visible is called before anything is evaluated" (fun () ->
      let seen = ref [] and log = ref (fun () -> []) in
      let host =
        { (modules
             [ ("a", source "a" ~requires:[ "[b]"; "[c]" ] [ "(record! :a)" ]); ("b", source "b" [ "(record! :b)" ]);
               ("c", source "c" [ "(record! :c)" ]) ])
          with on_visible = (fun _ _ -> seen := List.length (!log ()) :: !seen) }
      in
      let w = world host in
      (log := fun () -> !(w.log));
      expect_loaded w "a";
      expect_text "length of the log at each call" ~expected:"0 0" ~received:(show_words (List.map string_of_int !seen));
      check_log [ ":b"; ":c"; ":a" ] w);
  (* Provenance. *)
  check g "sources gives the names, bytes and exports, in first-read order" (fun () ->
      let l = [ ("a", source "a" ~requires:[ "[b]" ] [ "(def x 1)" ]); ("b", source "b" [ "; \xc3\xa9" ]) ] in
      let w = world (modules l) in
      expect_loaded w "a";
      let shown (f : E.found) = Printf.sprintf "%s %S %s" f.E.source f.E.bytes (show (V.Map (f.E.exports, no_note))) in
      let expected (name, bytes) = Printf.sprintf "%s %S {:module %S}" (source_of name) bytes name in
      expect_text "sources" ~expected:(show_lines (List.map expected l)) ~received:(show_lines (List.map shown (E.sources w.eval))));
  check g "sources does not list the forms that the host evaluates" (fun () ->
      let w = world (modules []) in
      expect_outcome "value 1" (run_in w "1");
      expect_text "sources" ~expected:"(none)" ~received:(show_words (source_names w)));
  (* Namespaces and definitions. *)
  check g "definitions keeps metadata, values and locations" (fun () ->
      let w = world (modules [ ("a", source "a" [ "(def ^{:doc \"d\" :private true} x [1])"; " (def ^:macro m (fn* m [] 1))" ]) ]) in
      expect_loaded w "a";
      let shown (d : E.definition) =
        Printf.sprintf "%s %s %s %s" (show_definition d)
          (match d.E.metadata with None -> "no metadata" | Some m -> show (V.Map (m, no_note)))
          (match d.E.value with None -> "no value" | Some v -> show v)
          (show_place d.E.defined_at)
      in
      expect_text "definitions"
        ~expected:(show_lines [ "x:private {:doc \"d\" :private true} [1] a:2:32"; "m:macro {:macro true} #<fn m> a:3:15" ])
        ~received:(show_lines (List.map shown (E.definitions w.eval ~namespace:"a")));
      match E.definition w.eval ~namespace:"a" "m" with
      | Some d -> expect_text "definition" ~expected:"m:macro {:macro true} #<fn m> a:3:15" ~received:(shown d)
      | None -> fail "definition" ~expected:"m" ~received:"none");
  check g "definition finds only the names that the namespace defines" (fun () ->
      let w =
        world
          (modules
             [ (core_name, small_core); ("b", source "b" [ "(def y 1)" ]);
               ("a", source ~core:true "a" ~requires:[ "[b :refer [y]]" ] [ "(def x (inc y))" ]) ])
      in
      expect_loaded w "a";
      expect_outcome "value nil" (run_in w "(def z 1)");
      let found namespace name = E.definition w.eval ~namespace name <> None in
      List.iter
        (fun (namespace, name, expected) -> expect_bool (namespace ^ " " ^ name) expected (found namespace name))
        [ ("a", "x", true); ("a", "y", false); ("a", "inc", false); ("a", "+", false); ("a", "z", false); ("b", "y", true);
          (root, "z", true); (root, "x", false); (core_name, "inc", true) ];
      expect_text "namespaces" ~expected:(show_words [ root; core_name; "b"; "a" ]) ~received:(show_words (E.namespaces w.eval)));
  check g "definitions refuses a name that is not one of namespaces" (fun () ->
      let w = world { (modules [ ("a", source "a" []); ("b", source "b" []) ]) with native_host = true } in
      expect_loaded w "a";
      List.iter
        (fun namespace ->
           expect_invalid ("definitions of " ^ namespace) (fun () -> ignore (E.definitions w.eval ~namespace)))
        [ "b"; "nope"; ""; kernel_name; host_name ]);
  check g "definitions refuses the modules of a load refused before evaluation" (fun () ->
      let w = world (modules [ ("a", source "a" ~requires:[ "[b]" ] []) ]) in
      expect_headline "load-refused namespace b cannot be found: the test case does not declare it" (E.load w.eval "a");
      expect_invalid "definitions of a" (fun () -> ignore (E.definitions w.eval ~namespace:"a"));
      expect_text "namespaces" ~expected:root ~received:(show_words (E.namespaces w.eval)));
  (* Names that the host refers, beside the loaded ones. *)
  check g "the root namespace uses what the host refers and what it loads" (fun () ->
      let w = world (modules [ ("a", source "a" [ "(def x 1)"; "(def f (fn* [g] (g x)))" ]) ]) in
      E.refer w.eval ~namespace:"home" "wrap" (E.native ~name:"wrap" (fun _ args -> V.List (args, no_note)));
      expect_loaded w "a";
      expect_outcome "value ((1) (1) home/wrap)" (run_in w "(wrap (a/f wrap) (home/wrap a/x) `wrap)"));
  List.iter
    (fun (what, form) ->
       check g (what ^ " a name that the host refers into the root namespace") (fun () ->
           let w = world (modules []) in
           E.refer w.eval ~namespace:"home" "wrap" (of_int 1);
           expect_outcome "refused wrap is already referred from home in this namespace at root:1:6" (run_in w form)))
    [ ("defining", "(def wrap 2)"); ("declaring", "(def wrap)") ];
  check g "a name referred into the root namespace is not seen by a module" (fun () ->
      let w = world (modules [ ("a", source "a" [ "(def x wrap)" ]) ]) in
      E.refer w.eval ~namespace:"home" "wrap" (of_int 1);
      expect_outcome "refused unresolved symbol: wrap at a:2:8" (E.load w.eval "a"));
  check g "a defect of a native during a load reaches the host" (fun () ->
      let w =
        world
          (modules
             [ ("a", source "a" [ "(try (escape-defect) (catch :default e (record! 1)) (finally (record! 2)))" ]) ])
      in
      (match E.load w.eval "a" with
       | o -> fail "load" ~expected:"Failure \"defect\"" ~received:(full_outcome o)
       | exception Failure m -> expect_text "Failure" ~expected:"defect" ~received:m);
      check_log [] w);
  check g "a chain of 300 modules loads in order" (fun () ->
      let n = 300 in
      let name i = Printf.sprintf "m%d" i in
      let text i =
        if i = n then source (name i) [ "(def x 0)" ]
        else source (name i) ~requires:[ Printf.sprintf "[%s :as next]" (name (i + 1)) ] [ "(def x (+ next/x 1))" ]
      in
      let w = world (modules (List.init (n + 1) (fun i -> (name i, text i)))) in
      expect_loaded w "m0";
      expect_text "x" ~expected:(string_of_int n) ~received:(show (value_in w "m0" "x"));
      expect_int "sources" (n + 1) (List.length (E.sources w.eval)));
  finish g

(* ---- opaque values (§6) *)

let opaque_checks () =
  let g = new_group "opaque values" in
  let b = ample () in
  let vector l = V.Vector (V.Vector.of_list b l, no_note) in
  let ordered name =
    V.Opaque.kind ~name ~print:(function Point n -> string_of_int n | _ -> "?") ~equal:( = )
      ~compare:(Some Stdlib.compare)
  in
  let equal what expected x y =
    expect_bool what expected (V.equal b x y);
    expect_bool (what ^ ", reversed") expected (V.equal b y x)
  in
  check g "the name, payload and type of a value" (fun () ->
      match point 3 with
      | V.Opaque o ->
        expect_text "text" ~expected:"3" ~received:(V.Opaque.text o);
        expect_text "name" ~expected:"test.host/point" ~received:(V.Opaque.name (V.Opaque.kind_of o));
        expect_bool "is of its type" true (V.Opaque.is point_kind o);
        expect_bool "is of another type" false (V.Opaque.is token_kind o);
        expect_bool "payload" true (match V.Opaque.payload o with Point 3 -> true | _ -> false)
      | v -> fail "make" ~expected:"an opaque value" ~received:(show v));
  check g "printing with and without a text" (fun () ->
      List.iter
        (fun (expected, v) -> expect_text "printing" ~expected ~received:(show v))
        [ ("#<test.host/point 12>", point 12); ("#<test.host/token>", token 1);
          ("[#<test.host/point -1> (#<test.host/token>)]", vector [ point (-1); V.List ([ token 2 ], no_note) ]);
          ("#<t a (b) \"c\">", V.Opaque.make (V.Opaque.kind ~name:"t" ~print:(fun _ -> "a (b) \"c\"") ~equal:( = ) ~compare:None) (Point 0)) ]);
  check g "the reader refuses a printed opaque value" (fun () ->
      List.iter
        (fun profile ->
           match R.all (ample ()) profile ~source:root_source (show (point 1)) with
           | _ -> fail "reading" ~expected:"unsupported reader notation #<" ~received:"values"
           | exception R.Error e -> expect_text "reading" ~expected:"unsupported reader notation #<" ~received:e.R.message)
        [ R.Code; R.Data ]);
  check g "equality is the host's between values of one type" (fun () ->
      equal "equal points" true (point 1) (point 1);
      equal "different points" false (point 1) (point 2);
      equal "equal tokens" true (token 1) (token 1);
      equal "different tokens" false (token 1) (token 2);
      let modulo =
        V.Opaque.kind ~name:"mod" ~print:(fun _ -> "") ~compare:None
          ~equal:(fun x y -> match (x, y) with Point x, Point y -> x mod 10 = y mod 10 | _ -> false)
      in
      equal "by the host's function" true (V.Opaque.make modulo (Point 3)) (V.Opaque.make modulo (Point 13));
      equal "in collections" true (vector [ token 1 ]) (V.List ([ token 1 ], no_note));
      equal "in collections, different" false (vector [ token 1 ]) (vector [ token 2 ]));
  check g "values of two types, or of another kind, are unequal" (fun () ->
      equal "point and token" false (point 1) (token 1);
      (* Two types of one name are two types; the payloads are equal. *)
      equal "two types of one name" false
        (V.Opaque.make (ordered "same") (Point 1))
        (V.Opaque.make (ordered "same") (Point 1));
      List.iter
        (fun v -> equal ("a point and " ^ show v) false (point 1) v)
        [ V.Nil; V.Bool true; of_int 1; V.String "1"; V.Keyword (keyword_name "k"); vector [ point 1 ]; V.Map (V.Map.empty, no_note);
          V.Set (V.Set.empty, no_note); E.native ~name:"f" (fun _ _ -> V.Nil); V.Error (E.error ~category:"user" "m") ]);
  let before what x y =
    let sign = Int.compare (V.compare b x y) 0 and opposite = Int.compare (V.compare b y x) 0 in
    expect_int (what ^ ": first compared to second") (-1) sign;
    expect_int (what ^ ": second compared to first") 1 opposite
  in
  check g "an ordered type ranks after sets, then by type name, then by its order" (fun () ->
      let a = ordered "a/t" and z = ordered "z/t" in
      let make = V.Opaque.make in
      let full_set = V.Set (V.Set.add b (vector [ of_int 9 ]) V.Set.empty, no_note) in
      List.iter
        (fun v -> before (show v ^ " before a point") v (point (-5)))
        [ V.Nil; V.Bool true; of_int 9; V.String "z"; V.Keyword (keyword_name "z"); V.Symbol (keyword_name "z", no_note);
          vector [ of_int 9 ]; V.Map (V.Map.empty, no_note); V.Set (V.Set.empty, no_note); full_set ];
      before "by the host's order" (point 1) (point 2);
      before "by type name first" (make a (Point 9)) (make z (Point 1));
      before "by the bytes of the name" (make (ordered "B") (Point 9)) (make a (Point 1));
      before "in vectors" (vector [ point 1; of_int 9 ]) (vector [ point 2; of_int 1 ]);
      expect_int "equal values" 0 (V.compare b (point 4) (point 4)));
  check g "two ordered types of one name cannot be compared" (fun () ->
      let x = V.Opaque.make (ordered "same") (Point 1) and y = V.Opaque.make (ordered "same") (Point 2) in
      expect_invalid "compare" (fun () -> ignore (V.compare b x y));
      expect_invalid "compare, reversed" (fun () -> ignore (V.compare b y x));
      expect_invalid "compare, nested" (fun () -> ignore (V.compare b (vector [ x ]) (vector [ y ]))));
  check g "as map keys and set items" (fun () ->
      let add k v m = V.Map.add b k v m in
      let m = add (point 2) (of_int 2) (add (V.Set (V.Set.empty, no_note)) (of_int 0) (add (point 1) (of_int 1) V.Map.empty)) in
      expect_text "map" ~expected:"{#{} 0 #<test.host/point 1> 1 #<test.host/point 2> 2}" ~received:(show (V.Map (m, no_note)));
      expect_text "find" ~expected:"2" ~received:(match V.Map.find b (point 2) m with Some v -> show v | None -> "none");
      expect_bool "find another" true (V.Map.find b (point 3) m = None);
      expect_int "adding an equal key" 3 (V.Map.cardinal (add (point 1) V.Nil m));
      expect_int "removing" 2 (V.Map.cardinal (V.Map.remove b (point 1) m));
      let s = List.fold_left (fun s n -> V.Set.add b (point n) s) V.Set.empty [ 3; 1; 3; 2 ] in
      expect_text "set" ~expected:"#{#<test.host/point 1> #<test.host/point 2> #<test.host/point 3>}" ~received:(show (V.Set (s, no_note))));
  check g "a type without an order is not orderable" (fun () ->
      let refuses what f =
        match f () with
        | () -> fail what ~expected:"Not_orderable" ~received:"no exception"
        | exception V.Not_orderable v ->
          expect_text (what ^ ": the innermost offending value") ~expected:"#<test.host/token>" ~received:(show v)
      in
      refuses "compare" (fun () -> ignore (V.compare b (token 1) (token 1)));
      refuses "compare, second" (fun () -> ignore (V.compare b V.Nil (token 1)));
      refuses "compare, nested" (fun () -> ignore (V.compare b (vector [ vector [ token 1 ] ]) (of_int 1)));
      refuses "check_orderable" (fun () -> V.check_orderable b (vector [ point 1; token 1 ]));
      refuses "Map.add" (fun () -> ignore (V.Map.add b (vector [ token 1 ]) V.Nil V.Map.empty));
      refuses "Map.find" (fun () -> ignore (V.Map.find b (token 1) V.Map.empty));
      refuses "Set.add" (fun () -> ignore (V.Set.add b (token 1) V.Set.empty));
      V.check_orderable b (vector [ point 1 ]));
  finish g

(* ---- capabilities (§7) *)

let revoked name = Printf.sprintf "error :capability capability %s is revoked" name

let capability_checks () =
  let g = new_group "capabilities" in
  let b = ample () in
  let create name = E.Capability.create ~name (Door name) in
  let host forms = { (modules [ ("a", source "a" ~requires:[ "[test.host :as h]" ] forms) ]) with native_host = true } in
  let loaded_with forms =
    let w = world (host forms) in
    expect_loaded w "a";
    w
  in
  let apply w name args = E.apply w.eval (value_in w "a" name) args in
  check g "printing, and what the reader makes of it" (fun () ->
      let printed = show (E.Capability.value (create "store/read")) in
      expect_text "printing" ~expected:"#<capability store/read>" ~received:printed;
      match R.all (ample ()) R.Code ~source:root_source printed with
      | _ -> fail "reading" ~expected:"unsupported reader notation #<" ~received:"values"
      | exception R.Error e -> expect_text "reading" ~expected:"unsupported reader notation #<" ~received:e.R.message);
  check g "a capability equals only itself" (fun () ->
      let c = create "c" and same_name = create "c" in
      let v = E.Capability.value c in
      expect_bool "itself" true (V.equal b v v);
      expect_bool "itself, asked twice" true (V.equal b v (E.Capability.value c));
      expect_bool "another of the same name" false (V.equal b v (E.Capability.value same_name));
      expect_bool "a string" false (V.equal b v (V.String "c"));
      E.Capability.revoke c;
      expect_bool "itself, revoked" true (V.equal b v (E.Capability.value c)));
  check g "a capability is not orderable" (fun () ->
      let v = E.Capability.value (create "c") in
      List.iter
        (fun (what, f) ->
           match f () with
           | () -> fail what ~expected:"Not_orderable" ~received:"no exception"
           | exception V.Not_orderable x -> expect_text what ~expected:"#<capability c>" ~received:(show x))
        [ ("compare", fun () -> ignore (V.compare b v v)); ("Map.add", fun () -> ignore (V.Map.add b v V.Nil V.Map.empty));
          ("Set.add", fun () -> ignore (V.Set.add b v V.Set.empty)) ]);
  check g "revoked tells the state" (fun () ->
      let c = create "c" and other = create "c" in
      expect_bool "at first" false (E.Capability.revoked c);
      E.Capability.revoke c;
      expect_bool "after revoke" true (E.Capability.revoked c);
      expect_bool "the other one" false (E.Capability.revoked other);
      E.Capability.revoke c;
      expect_bool "after a second revoke" true (E.Capability.revoked c));
  check g "check on a live, a revoked and another value" (fun () ->
      let w = world no_host in
      let c = create "c" in
      let checked v () = match E.Capability.check w.eval v with Door s -> V.String s | _ -> V.Nil in
      expect_text "resource" ~expected:"\"c\"" ~received:(show (checked (E.Capability.value c) ()));
      E.Capability.revoke c;
      expect_raised "revoked" (revoked "c") (checked (E.Capability.value c));
      List.iter
        (fun (v, name) ->
           expect_raised ("check of " ^ show v) ("error :type expected a capability, not a " ^ name) (checked v))
        [ (V.Nil, "nil"); (of_int 1, "number"); (V.String "c", "string"); (V.List ([ E.Capability.value c ], no_note), "list");
          (E.native ~name:"f" (fun _ _ -> V.Nil), "function"); (point 1, "test.host/point") ]);
  (* Criterion 11. *)
  check g "a function given a capability uses it, and fails once it is revoked" (fun () ->
      let w = loaded_with [ "(def use (fn* use [c]"; "  [(h/open c)]))" ] in
      let c = E.Capability.value w.door in
      expect_text "used" ~expected:"[\"door\"]" ~received:(show (apply w "use" [ c ]));
      E.Capability.revoke w.door;
      match apply w "use" [ c ] with
      | v -> fail "after revoke" ~expected:(revoked "door") ~received:(show v)
      | exception E.Raised e ->
        expect_outcome (revoked "door" ^ " at a:3:4 trace open@a:3:4 use@-") (E.Error e));
  check g "a closure keeps the capability it was given, until it is revoked" (fun () ->
      let w = loaded_with [ "(def keep (fn* [c] (fn* [] (h/open c))))" ] in
      let closure = apply w "keep" [ E.Capability.value w.door ] in
      let call () = E.apply w.eval closure [] in
      expect_text "first call" ~expected:"\"door\"" ~received:(show (call ()));
      expect_text "second call" ~expected:"\"door\"" ~received:(show (call ()));
      E.Capability.revoke w.door;
      expect_raised "after revoke" (revoked "door") call;
      expect_raised "after revoke, again" (revoked "door") call);
  check g "the use of a revoked capability is an ordinary error of its category" (fun () ->
      let w = loaded_with [ "(def use (fn* [c] (try (h/open c) (catch :capability e (ex-message e)))))" ] in
      E.Capability.revoke w.door;
      expect_text "caught" ~expected:"\"capability door is revoked\"" ~received:(show (apply w "use" [ E.Capability.value w.door ])));
  check g "a revoked capability is still a value" (fun () ->
      let w = loaded_with [ "(def same (fn* [c d] [c (= c d)]))" ] in
      E.Capability.revoke w.door;
      let c = E.Capability.value w.door in
      expect_text "kept and compared" ~expected:"[#<capability door> true]" ~received:(show (apply w "same" [ c; c ])));
  check g "revoking one capability leaves the others" (fun () ->
      let w = loaded_with [ "(def use (fn* [c] (h/open c)))" ] in
      let other = create "other" in
      E.Capability.revoke w.door;
      expect_text "the other" ~expected:"\"other\"" ~received:(show (apply w "use" [ E.Capability.value other ])));
  let held = "error :capability a definition cannot hold a capability" in
  check g "no definition of a refused form holds the capability" (fun () ->
      let w = world (host [ "(def before 1)"; "(def d {:k [(h/door)]})"; "(def after 1)" ]) in
      expect_headline held (E.load w.eval "a");
      let holds (d : E.definition) = match d.E.value with None -> false | Some v -> String.contains (show v) '<' in
      let l = E.definitions w.eval ~namespace:"a" in
      expect_bool "a definition holds it" false (List.exists holds l);
      expect_bool "after was reached" false (List.exists (fun (d : E.definition) -> d.E.name = "after") l));
  check g "a revoked capability cannot be defined either" (fun () ->
      let w = world (host [ "(def d [(h/door)])" ]) in
      E.Capability.revoke w.door;
      expect_headline held (E.load w.eval "a"));
  finish g

(* ---- generated symbols (criterion 6) *)

let generated_checks () =
  let g = new_group "generated symbols" in
  let macros =
    [ ("b", source "b" [ "(def ^:macro or2 (fn* [a b] `(let* [v# ~a] (if v# v# ~b))))"; "(def kept `v#)";
                         "(def ^:macro pair (fn* [x] `(let* [~kept 1 v# ~x] [~kept v#])))" ]);
      ("c", source "c" [ "(def ^:macro and2 (fn* [a b] `(let* [v# ~a] (if v# ~b v#))))"; "(def kept `v#)" ]);
      ("a", source "a" ~requires:[ "[b :refer [or2 pair]]"; "[c :refer [and2]]" ]
         [ "(def r (or2 nil (and2 1 (pair (or2 false 3)))))"; "(def ^:macro q (fn* [] `(quote [v# ~(gensym \"v\")])))"; "(def s (q))" ]);
      ("noise", source "noise" [ "(def r [`v# `v# (gensym)])" ]); ("noise.two", source "noise.two" ~requires:[ "[noise]" ] [ "(def r `v#)" ]) ]
  in
  let root_forms = "(b/or2 nil (c/and2 1 (b/pair (b/or2 false 3)))) (a/q) `[v# w#] b/kept c/kept a/s a/r" in
  let expansions w =
    match run_expanded w root_forms with
    | E.Value _, l -> show_lines l
    | o, _ -> fail "root forms" ~expected:"a value" ~received:(full_outcome o)
  in
  let expected =
    show_lines
      [ "(let* [test.user/v#1 nil] (if test.user/v#1 test.user/v#1 (let* [test.user/v#2 1] (if test.user/v#2 (let* [b/v#1 1 test.user/v#3 (let* [test.user/v#4 false] (if test.user/v#4 test.user/v#4 3))] [b/v#1 test.user/v#3]) test.user/v#2))))";
        "(quote [test.user/v#5 test.user/v#6])"; "(syntax-quote [v# w#])"; "b/kept"; "c/kept"; "a/s"; "a/r" ]
  in
  check g "macros of two namespaces expand into one form without a collision" (fun () ->
      let w = world (modules macros) in
      expect_loaded w "a";
      expect_text "expansions" ~expected ~received:(expansions w);
      expect_text "r" ~expected:"[1 3]" ~received:(show (value_in w "a" "r"));
      expect_text "s, after the four symbols of r" ~expected:"[a/v#5 a/v#6]" ~received:(show (value_in w "a" "s"));
      expect_text "kept in b" ~expected:"b/v#1" ~received:(show (value_in w "b" "kept"));
      expect_text "kept in c" ~expected:"c/v#1" ~received:(show (value_in w "c" "kept")));
  check g "they stay identical when unrelated modules are loaded before, or when others were loaded alone" (fun () ->
      List.iter
        (fun first ->
           let w = world (modules macros) in
           List.iter (expect_loaded w) first;
           expect_loaded w "a";
           let what = "after " ^ show_words first in
           expect_text ("expansions " ^ what) ~expected ~received:(expansions w);
           expect_text ("s " ^ what) ~expected:"[a/v#5 a/v#6]" ~received:(show (value_in w "a" "s")))
        [ [ "noise" ]; [ "noise.two" ]; [ "c"; "noise" ]; [ "b"; "noise.two"; "c" ] ]);
  check g "Sexp_eval.gensym counts in the namespace being evaluated" (fun () ->
      let w = world (modules [ ("a", source "a" [ "(def r [(gensym) (gensym \"t\")])" ]) ]) in
      expect_text "before" ~expected:"test.user/x#1" ~received:(show (E.gensym w.eval "x"));
      expect_loaded w "a";
      expect_text "in the module" ~expected:"[a/g#1 a/t#2]" ~received:(show (value_in w "a" "r"));
      expect_text "after" ~expected:"test.user/x#2" ~received:(show (E.gensym w.eval "x"));
      expect_text "namespace is still the root" ~expected:root ~received:(E.namespace w.eval));
  finish g

(* ---- limits and cancellation during a load *)

let guarded body =
  Printf.sprintf
    "(try (try %s (record! :after) (catch :user e (record! :user)) (finally (record! :inner))) (catch :default e (record! :caught)) (finally (record! :outer))) (record! :next-form)"
    body

let limit_checks () =
  let g = new_group "limits of a load" in
  let endless = "(def f (fn* f [n] (+ 1 (f (+ n 1)))))" in
  let ends ?(settings = defaults) ?(log = []) id expected l =
    check g id (fun () ->
        let w = world ~settings (modules l) in
        expect_outcome expected (E.load w.eval "a");
        check_log log w)
  in
  List.iter
    (fun max_depth ->
       let settings = { defaults with max_depth } in
       let titled s = Printf.sprintf "max_depth %d: %s" max_depth s in
       ends ~settings (titled "recursion without end in a required module") "limit depth"
         [ ("b", source "b" [ endless; guarded "(f 0)" ]); ("a", source "a" ~requires:[ "[b]" ] [ "(record! :a)" ]) ];
       ends ~settings (titled "recursion without end through two modules") "limit depth"
         [ ("b", source "b" [ "(def call (fn* call [f x] (+ 1 (f x))))" ]);
           ("a", source "a" ~requires:[ "[b :refer [call]]" ] [ "(def f (fn* f [n] (call f n)))"; guarded "(f 0)" ]) ])
    [ 60; 1_000; 10_000 ];
  let ticking = { defaults with time_ms = 1_000.; clock_step_ms = 5. } in
  ends ~settings:ticking "a loop without end in a required module" "limit time"
    [ ("b", source "b" [ guarded "(loop* [] (recur))" ]); ("a", source "a" ~requires:[ "[b]" ] [ "(record! :a)" ]) ];
  ends ~settings:ticking "a loop without end in a macro of another module" "limit time"
    [ ("b", source "b" [ "(def ^:macro m (fn* [] (loop* [] (recur))))" ]);
      ("a", source "a" ~requires:[ "[b :refer [m]]" ] [ guarded "(m)" ]) ];
  ends ~settings:{ defaults with memory_bytes = 16. *. mebibyte } "a vector that grows in a module" "limit memory"
    [ ("a", source "a" [ guarded "(loop* [v []] (recur (conj v 1)))" ]) ];
  ends "cancelled in a required module" "cancelled" ~log:[ ":inner"; ":outer" ]
    [ ("b", source "b" [ guarded "(do (cancel! 1000) (spin 1000000))" ]); ("a", source "a" ~requires:[ "[b]" ] [ "(record! :a)" ]) ];
  ends "the grace period expires in a finally of a module" ~settings:{ defaults with clock_step_ms = 1. } "limit grace" ~log:[ ":one" ]
    [ ("a", source "a" [ "(try (do (cancel! 50) (spin 1000000)) (finally (record! :one) (loop* [] (recur))))" ]) ];
  (* The host asks for the cancellation while the graph is being resolved. *)
  let from_the_resolver id hooks =
    check g id (fun () ->
        let budget = ref None in
        let cancel () = Option.iter (fun b -> B.cancel b ~grace_ms:1_000.) !budget in
        let w =
          world
            (hooks cancel
               (modules
                  [ ("b", source "b" [ "(spin 1000000)"; "(record! :b)" ]); ("a", source "a" ~requires:[ "[b]" ] [ "(record! :a)" ]) ]))
        in
        budget := Some w.budget;
        expect_outcome "cancelled" (E.load w.eval "a");
        check_log [] w)
  in
  from_the_resolver "cancelled while find runs" (fun cancel h -> { h with on_find = (fun _ -> cancel ()) });
  from_the_resolver "cancelled while visible runs" (fun cancel h -> { h with on_visible = (fun _ _ -> cancel ()) });
  check g "the budget of the evaluation bounds a load after other loads" (fun () ->
      let w =
        world ~settings:ticking
          (modules [ ("b", source "b" [ "(record! :b)" ]); ("a", source "a" ~requires:[ "[b]" ] [ guarded "(loop* [] (recur))" ]) ])
      in
      expect_loaded w "b";
      expect_outcome "limit time" (E.load w.eval "a");
      check_log [ ":b" ] w);
  finish g

(* ---- entry point *)

let run dir =
  let files =
    match Sys.readdir dir with
    | names ->
      List.sort String.compare (List.filter (fun f -> Filename.check_suffix f ".cases") (Array.to_list names))
    | exception Sys_error _ -> []
  in
  let corpus =
    if files = [] then begin
      Printf.printf "FAIL %s corpus: no .cases file in %s\n%!" (Filename.basename dir) dir;
      false
    end
    else begin
      let seen = Hashtbl.create 512 in
      List.fold_left (fun ok file -> run_corpus_file seen dir file && ok) true files
    end
  in
  let checks =
    [ host_checks; opaque_checks; capability_checks; generated_checks; limit_checks ]
  in
  List.fold_left (fun ok f -> f () && ok) corpus checks

let () =
  let dir = if Array.length Sys.argv > 1 then Sys.argv.(1) else "tests/corpus/modules" in
  if not (run dir) then exit 1
