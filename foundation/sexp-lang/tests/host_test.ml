(* A second host (milestone M0004, step 7): criteria 11 and 14.

   It registers the kernel and its own native interface [host-test.journal],
   whose natives are reached through capabilities, serves its modules from
   memory and [sexp-lang.core] from the file system, and checks the
   descriptions of interfaces and namespaces. Expected descriptions are built
   from the registered interfaces and from [Sexp_eval.definitions].

   The program is run from the project directory. It prints one line per check,
   never stops at the first failure, and also prints the time to load
   [sexp-lang.core], without any threshold. *)

module B = Sexp_budget
module N = Sexp_number
module V = Sexp_value
module P = Sexp_printer
module R = Sexp_reader
module E = Sexp_eval
module K = Sexp_kernel
module D = Sexp_describe

(* The limits of every evaluation and of the driver's own reads and printing. *)
let time_limit_ms = 60_000.
let memory_limit_bytes = 1024. *. 1024. *. 1024.
let depth_limit = 10_000

let timed_loads = 101

let root = "host-test.user"
let journal_name = "host-test.journal"
let core_name = "sexp-lang.core"
let kernel_name = "sexp-lang.kernel"
let core_path = "modules/core.sexp"

let budget () =
  B.start ~now:Sys.time ~time_ms:time_limit_ms ~memory_bytes:memory_limit_bytes ~max_depth:depth_limit

let show v = P.to_string (budget ()) v

(* ---- reporting *)

exception Check of string

let checks = ref 0
let failures = ref 0

let fail format = Printf.ksprintf (fun message -> raise (Check message)) format

let show_name (n : V.name) =
  match n.V.namespace with None -> n.V.name | Some s -> s ^ "/" ^ n.V.name

let show_error (e : V.error) = Printf.sprintf ":%s %s" (show_name e.V.category) e.V.message

let show_exception = function
  | Check message -> message
  | E.Raised e -> "Sexp_eval.Raised (" ^ show_error e ^ ")"
  | E.Refused r -> "Sexp_eval.Refused (" ^ r.E.message ^ ")"
  | e -> Printexc.to_string e

let check name f =
  incr checks;
  match f () with
  | () -> Printf.printf "PASS %s\n%!" name
  | exception e ->
    incr failures;
    Printf.printf "FAIL %s\n  %s\n%!" name (show_exception e)

let expect what ~expected ~received =
  if not (String.equal expected received) then
    fail "%s\n  expected: %s\n  received: %s" what expected received

let expect_true what condition = if not condition then fail "%s" what

(* ---- values *)

let string s = V.String s
let keyword name = V.Keyword { V.namespace = None; name }
let integer n = V.Number (N.of_int n)
let vector items = V.Vector (V.Vector.of_list (budget ()) items, V.no_annotation)

let map entries =
  let b = budget () in
  V.Map
    ( List.fold_left (fun m (k, v) -> V.Map.add b (keyword k) v m) V.Map.empty entries,
      V.no_annotation )

let field name = function
  | V.Map (m, _) ->
    (match V.Map.find (budget ()) (keyword name) m with
     | Some v -> v
     | None -> fail "no key :%s in the description" name)
  | v -> fail "not a map: %s" (show v)

let items = function
  | V.Vector (v, _) -> V.Vector.to_list (budget ()) v
  | v -> fail "not a vector: %s" (show v)

let text = function V.String s -> s | v -> fail "not a string: %s" (show v)

(* The names of the entries of a description, under [:natives] or [:definitions]. *)
let names_of key description = List.map (fun d -> text (field "name" d)) (items (field key description))

let join = String.concat " "

(* A value and the value read back from its canonical text are the same data. *)
let expect_data v =
  let printed = show v in
  match R.all (budget ()) R.Data ~source:"description" printed with
  | [ (_, back) ] ->
    expect_true "the description read back is not equal to itself" (V.equal (budget ()) v back);
    expect "printing the description read back" ~expected:printed ~received:(show back)
  | forms -> fail "%d forms read from a description" (List.length forms)

(* ---- the journal interface *)

(* The lines of a journal, the last one first. *)
type E.Capability.resource += Journal of string list ref

let raise_type message = raise (E.Raised (E.error ~category:"type" message))

let journal_of e v =
  match E.Capability.check e v with
  | Journal lines -> lines
  | _ -> raise_type "the capability is not a journal"

let journal : E.interface =
  { E.namespace = journal_name;
    natives =
      [ { E.name = "append!"; arities = [ E.Exactly 2 ];
          call =
            (fun e args ->
              match args with
              | [ cap; line ] ->
                let lines = journal_of e cap in
                (match line with
                 | V.String s -> lines := s :: !lines; V.Nil
                 | _ -> raise_type "append! expects a string")
              | _ -> invalid_arg "append!") };
        { E.name = "lines"; arities = [ E.Exactly 1 ];
          call =
            (fun e args ->
              match args with
              | [ cap ] ->
                let lines = journal_of e cap in
                V.Vector (V.Vector.of_list (E.budget e) (List.rev_map string !lines), V.no_annotation)
              | _ -> invalid_arg "lines") } ] }

(* ---- the resolver *)

let app_main =
  "(ns app.main (:require [host-test.journal :as journal]))\n\
   (def write (fn* [cap line] (journal/append! cap line)))\n"

(* A module with one definition of each kind that a description distinguishes. *)
let app_shapes =
  "(ns app.shapes)\n\
   (def declared)\n\
   (def ^:private hidden 1)\n\
   (def plain 2)\n\
   (def ^{:doc \"The first argument.\" :arglists '([x] [x & more])}\n\
  \  documented (fn* [x & more] x))\n\
   (def ^:macro same (fn* [x] x))\n"

let read_file path = In_channel.with_open_bin path In_channel.input_all

let resolver (extra : (string * string) list) : E.resolver =
  let modules = [ ("app.main", app_main); ("app.shapes", app_shapes) ] @ extra in
  let found source bytes = Ok { E.source; bytes; exports = V.Map.empty } in
  { E.find =
      (fun name ->
        if String.equal name core_name then
          match read_file core_path with
          | bytes -> found core_path bytes
          | exception Sys_error reason -> Error reason
        else
          match List.assoc_opt name modules with
          | Some bytes -> found (name ^ ".sexp") bytes
          | None -> Error "not in memory");
    visible = (fun ~requirer:_ ~required:_ -> Ok ()) }

(* ---- evaluations *)

let evaluation ?(modules = []) () =
  E.create (budget ()) ~namespace:root { E.resolver = resolver modules; interfaces = [ K.interface; journal ] }

let show_outcome = function
  | E.Value v -> "value " ^ show v
  | E.Error e -> "error " ^ show_error e
  | E.Cancelled -> "cancelled"
  | E.Limit _ -> "limit failure"
  | E.Reader_refusal r -> "reader refusal: " ^ r.R.message
  | E.Analysis_refusal r -> "analysis refusal: " ^ r.E.message
  | E.Load_refusal r -> "load refusal: " ^ r.E.message

let expect_outcome expected outcome = expect "outcome" ~expected ~received:(show_outcome outcome)

let run e bytes = E.run e ~source:"root.sexp" bytes

let value_of e bytes =
  match run e bytes with E.Value v -> v | outcome -> fail "%s: %s" bytes (show_outcome outcome)

let load e name =
  match E.load e name with
  | E.Value _ -> ()
  | outcome -> fail "load %s: %s" name (show_outcome outcome)

let defined e namespace name =
  match E.definition e ~namespace name with
  | Some { E.value = Some v; _ } -> v
  | _ -> fail "%s/%s has no value" namespace name

let public_definitions e namespace =
  List.filter
    (fun (d : E.definition) -> (not d.E.private_) && Option.is_some d.E.value)
    (E.definitions e ~namespace)

(* ---- capability checks (criterion 11) *)

(* What a host has after loading [app.main] and two functions of its own in the
   root namespace, with a capability on a fresh journal. *)
type world = {
  e : E.t;
  lines : string list ref;
  capability : E.Capability.t;
  held : V.t;  (** the value of [capability] *)
  write : V.t;
  try_write : V.t;
  read : V.t;
}

let world () =
  let e = evaluation () in
  load e "app.main";
  ignore
    (value_of e
       "(def try-write\n\
       \  (fn* [cap line]\n\
       \    (try (app.main/write cap line)\n\
       \      (catch :capability err (sexp-lang.kernel/ex-message err)))))\n\
        (def read-journal (fn* [cap] (host-test.journal/lines cap)))");
  let lines = ref [] in
  let capability = E.Capability.create ~name:"journal" (Journal lines) in
  { e; lines; capability; held = E.Capability.value capability;
    write = defined e "app.main" "write";
    try_write = defined e root "try-write";
    read = defined e root "read-journal" }

let expect_raised expected f =
  match f () with
  | v -> fail "expected %s, returned %s" expected (show v)
  | exception E.Raised error -> expect "error" ~expected ~received:(show_error error)

(* Whether [v] is [sought] or holds it in a collection. *)
let rec holds sought v =
  let any = List.exists (holds sought) in
  V.equal (budget ()) sought v
  ||
  match v with
  | V.List (l, _) -> any l
  | V.Vector (items, _) -> any (V.Vector.to_list (budget ()) items)
  | V.Set (s, _) -> any (V.Set.elements (budget ()) s)
  | V.Map (m, _) -> List.exists (fun (k, v) -> any [ k; v ]) (V.Map.bindings (budget ()) m)
  | _ -> false

(* A world whose host has also referred the capability into the root namespace,
   as [held], so that language code can try to keep it. *)
let holding () =
  let w = world () in
  E.refer w.e ~namespace:"host-test" "held" w.held;
  w

let capability_checks () =
  check "capability: language code holding it appends and reads" (fun () ->
      let w = world () in
      expect "write" ~expected:"nil" ~received:(show (E.apply w.e w.write [ w.held; string "one" ]));
      expect "write inside try" ~expected:"nil"
        ~received:(show (E.apply w.e w.try_write [ w.held; string "two" ]));
      expect "read" ~expected:{|["one" "two"]|} ~received:(show (E.apply w.e w.read [ w.held ]));
      expect "the host's journal" ~expected:"one two" ~received:(join (List.rev !(w.lines))));
  check "capability: after revoke the same function raises :capability" (fun () ->
      let w = world () in
      ignore (E.apply w.e w.write [ w.held; string "before" ]);
      E.Capability.revoke w.capability;
      let expected = ":capability capability journal is revoked" in
      expect_raised expected (fun () -> E.apply w.e w.write [ w.held; string "after" ]);
      expect_raised expected (fun () -> E.apply w.e w.read [ w.held ]);
      expect "the journal" ~expected:"before" ~received:(join (List.rev !(w.lines))));
  check "capability: the revoked error is caught by (catch :capability ...)" (fun () ->
      let w = world () in
      E.Capability.revoke w.capability;
      expect "caught message" ~expected:{|"capability journal is revoked"|}
        ~received:(show (E.apply w.e w.try_write [ w.held; string "after" ])));
  check "capability: a non-capability argument is a :type error" (fun () ->
      let w = world () in
      List.iter
        (fun (argument, type_name) ->
          let expected = ":type expected a capability, not a " ^ type_name in
          expect_raised expected (fun () -> E.apply w.e w.write [ argument; string "x" ]);
          expect_raised expected (fun () -> E.apply w.e w.read [ argument ]))
        [ (V.Nil, "nil"); (integer 1, "number"); (string "journal", "string"); (vector [ w.held ], "vector") ];
      expect "the journal" ~expected:"" ~received:(join !(w.lines)));
  check "capability: it is not a definition of any namespace" (fun () ->
      let w = world () in
      ignore (E.apply w.e w.write [ w.held; string "used" ]);
      ignore (E.apply w.e w.read [ w.held ]);
      List.iter
        (fun namespace ->
          List.iter
            (fun (d : E.definition) ->
              if Option.fold ~none:false ~some:(holds w.held) d.E.value then
                fail "%s/%s holds the capability" namespace d.E.name)
            (E.definitions w.e ~namespace))
        (E.namespaces w.e));
  List.iter
    (fun (what, form) ->
      check ("capability: def of " ^ what ^ " is refused") (fun () ->
          let w = holding () in
          expect_outcome "error :capability a definition cannot hold a capability" (run w.e form);
          expect_true "stolen has a value"
            (match E.definition w.e ~namespace:root "stolen" with
             | None | Some { E.value = None; _ } -> true
             | Some _ -> false)))
    [ ("it", "(def stolen held)"); ("a collection holding it", "(def stolen {:kept [held]})") ];
  List.iter
    (fun (what, body) ->
      check ("capability: a macro expansion " ^ what ^ " is refused") (fun () ->
          let w = holding () in
          expect_outcome
            "analysis refusal: the expansion of leak contains a value that is not code: capability"
            (run w.e ("(def ^:macro leak (fn* [] " ^ body ^ "))\n(leak)"))))
    [ ("that is it", "held"); ("holding it", "[1 held]") ];
  check "capability: it prints as #<capability NAME>" (fun () ->
      let w = holding () in
      expect "host printing" ~expected:"#<capability journal>" ~received:(show w.held);
      expect "pr-str" ~expected:{|"#<capability journal>"|}
        ~received:(show (value_of w.e "(sexp-lang.kernel/pr-str held)")));
  check "capability: reading its printed text is refused" (fun () ->
      let w = world () in
      let printed = show w.held in
      let expected = "unsupported reader notation #<" in
      List.iter
        (fun profile ->
          match R.all (budget ()) profile ~source:"printed" printed with
          | _ -> fail "%s was read" printed
          | exception R.Error error -> expect "reader" ~expected ~received:error.R.message)
        [ R.Code; R.Data ];
      expect_outcome ("reader refusal: " ^ expected) (run w.e printed));
  check "capability: a second one with the same name is not equal to the first" (fun () ->
      let w = holding () in
      let second = E.Capability.value (E.Capability.create ~name:"journal" (Journal (ref []))) in
      E.refer w.e ~namespace:"host-test" "second" second;
      expect_true "the first is not equal to itself" (V.equal (budget ()) w.held w.held);
      expect_true "equal for the host" (not (V.equal (budget ()) w.held second));
      expect "same printed form" ~expected:(show w.held) ~received:(show second);
      expect "equality in language code" ~expected:"[true false]"
        ~received:(show (value_of w.e "[(sexp-lang.kernel/= held held) (sexp-lang.kernel/= held second)]")));
  check "capability: a second one with the same name has a separate journal" (fun () ->
      let w = world () in
      let other = E.Capability.create ~name:"journal" (Journal (ref [])) in
      let second = E.Capability.value other in
      ignore (E.apply w.e w.write [ w.held; string "first" ]);
      ignore (E.apply w.e w.write [ second; string "second" ]);
      expect "first" ~expected:{|["first"]|} ~received:(show (E.apply w.e w.read [ w.held ]));
      expect "second" ~expected:{|["second"]|} ~received:(show (E.apply w.e w.read [ second ]));
      E.Capability.revoke w.capability;
      expect "second after the first is revoked" ~expected:{|["second"]|}
        ~received:(show (E.apply w.e w.read [ second ])))

(* ---- description of native interfaces (criterion 14) *)

let described_arity = function
  | E.Exactly n -> integer n
  | E.At_least n -> vector [ integer n; keyword "more" ]

let expected_interface (i : E.interface) =
  let natives =
    List.sort (fun (a : E.native_definition) b -> String.compare a.E.name b.E.name) i.E.natives in
  map
    [ ("namespace", string i.E.namespace);
      ( "natives",
        vector
          (List.map
             (fun (n : E.native_definition) ->
               map [ ("name", string n.E.name); ("arities", vector (List.map described_arity n.E.arities)) ])
             natives) ) ]

(* A module without [sexp-lang.core] that keeps each name in a definition:
   the kernel's names are referred implicitly, the journal's by an alias. *)
let interface_probe namespace names =
  let prefix, ns =
    if String.equal namespace kernel_name then ("", "(ns probe.native {:sexp-lang/core false})")
    else ("j/", "(ns probe.native {:sexp-lang/core false} (:require [" ^ namespace ^ " :as j]))")
  in
  ns ^ "\n" ^ join (List.mapi (fun i name -> Printf.sprintf "(def got-%d %s%s)" i prefix name) names)

let interface_checks (i : E.interface) absent =
  let name = i.E.namespace in
  check ("description: " ^ name ^ " equals the registered interface") (fun () ->
      let description = D.interface i in
      expect "description" ~expected:(show (expected_interface i)) ~received:(show description);
      expect_data description);
  check ("description: each described name of " ^ name ^ " resolves from language code") (fun () ->
      let names = names_of "natives" (D.interface i) in
      expect_true "no name is described" (names <> []);
      let e = evaluation ~modules:[ ("probe.native", interface_probe name names) ] () in
      load e "probe.native";
      List.iteri
        (fun index native ->
          match defined e "probe.native" (Printf.sprintf "got-%d" index) with
          | V.Function _ -> ()
          | v -> fail "%s resolves to %s" native (show v))
        names);
  check ("description: an undescribed name of " ^ name ^ " does not resolve") (fun () ->
      let described = names_of "natives" (D.interface i) in
      List.iter
        (fun native ->
          expect_true (native ^ " is described") (not (List.mem native described));
          let e = evaluation ~modules:[ ("probe.native", interface_probe name [ native ]) ] () in
          let written = if String.equal name kernel_name then native else "j/" ^ native in
          expect_outcome ("analysis refusal: unresolved symbol: " ^ written) (E.load e "probe.native");
          let qualified = name ^ "/" ^ native in
          expect_outcome ("analysis refusal: unresolved symbol: " ^ qualified)
            (run (evaluation ()) qualified))
        absent)

(* Names out of order and a variadic arity declared before a fixed one. *)
let arity_order_check () =
  check "description: natives sorted by name, arities in the order declared" (fun () ->
      let native name arities = { E.name; arities; call = (fun _ _ -> V.Nil) } in
      let i =
        { E.namespace = "host-test.shapes";
          natives =
            [ native "z" [ E.At_least 2; E.Exactly 0 ]; native "a" [ E.Exactly 1 ];
              native "B" [ E.At_least 0 ] ] }
      in
      let expected =
        {|{:namespace "host-test.shapes"
           :natives [{:name "B" :arities [[0 :more]]}
                     {:name "a" :arities [1]}
                     {:name "z" :arities [[2 :more] 0]}]}|}
      in
      match R.all (budget ()) R.Data ~source:"expected" expected with
      | [ (_, v) ] -> expect "description" ~expected:(show v) ~received:(show (D.interface i))
      | _ -> fail "the expected text is not one value")

(* ---- description of namespaces (criterion 14) *)

let expected_definition (d : E.definition) =
  let meta key =
    match d.E.metadata with
    | None -> []
    | Some m ->
      (match V.Map.find (budget ()) (keyword key) m with Some v -> [ (key, v) ] | None -> [])
  in
  map
    ([ ("name", string d.E.name); ("macro", V.Bool d.E.macro) ]
     @ meta "doc" @ meta "arglists"
     @ [ ("line", integer d.E.defined_at.V.line); ("column", integer d.E.defined_at.V.column);
         ("source", string d.E.defined_at.V.source) ])

let expected_namespace e namespace =
  map
    [ ("namespace", string namespace);
      ("definitions", vector (List.map expected_definition (public_definitions e namespace))) ]

(* Definition by definition, so that a difference shows one entry. *)
let expect_namespace e namespace =
  let description = D.namespace e namespace in
  let expected = expected_namespace e namespace in
  let entries v = List.map show (items (field "definitions" v)) in
  let rec compare_entries expected received =
    match expected, received with
    | [], [] -> ()
    | x :: xs, y :: ys -> expect "definition" ~expected:x ~received:y; compare_entries xs ys
    | x :: _, [] -> fail "not described: %s" x
    | [], y :: _ -> fail "described and not expected: %s" y
  in
  compare_entries (entries expected) (entries description);
  expect "description" ~expected:(show expected) ~received:(show description);
  expect_data description

let loaded name =
  let e = evaluation () in
  load e name;
  e

(* A function is used unqualified and by its full name; a macro cannot be a
   value, so syntax-quote says what its name resolves to. *)
let core_probe names macro =
  join
    ("(ns probe.core)\n"
     :: List.mapi
       (fun i name ->
         if macro name then Printf.sprintf "(def got-%d (syntax-quote %s))" i name
         else Printf.sprintf "(def got-%d [%s %s/%s])" i name core_name name)
       names)

let namespace_checks () =
  check "description: sexp-lang.core equals its public definitions with a value" (fun () ->
      let e = loaded core_name in
      expect_true "no public definition" (public_definitions e core_name <> []);
      expect_namespace e core_name);
  check "description: app.main equals its public definitions with a value" (fun () ->
      let e = loaded "app.main" in
      expect "names" ~expected:"write"
        ~received:(join (names_of "definitions" (D.namespace e "app.main")));
      expect_namespace e "app.main");
  check "description: each described name of app.main can be referred from another module" (fun () ->
      let names = names_of "definitions" (D.namespace (loaded "app.main") "app.main") in
      expect_true "no name is described" (names <> []);
      let probe =
        "(ns probe.app (:require [app.main :refer [" ^ join names ^ "]]))\n"
        ^ join (List.mapi (Printf.sprintf "(def got-%d %s)") names)
      in
      let e = evaluation ~modules:[ ("probe.app", probe) ] () in
      load e "probe.app";
      List.iteri
        (fun i name ->
          expect_true (name ^ " is another value")
            (V.equal (budget ()) (defined e "app.main" name) (defined e "probe.app" (Printf.sprintf "got-%d" i))))
        names);
  (* [sexp-lang.core] cannot be required: its names are referred implicitly. *)
  check "description: each described name of sexp-lang.core is referred in another module" (fun () ->
      let described = items (field "definitions" (D.namespace (loaded core_name) core_name)) in
      expect_true "no name is described" (described <> []);
      let names = List.map (fun d -> text (field "name" d)) described in
      let macros =
        List.filter_map
          (fun d ->
            match field "macro" d with V.Bool true -> Some (text (field "name" d)) | _ -> None)
          described
      in
      let macro name = List.mem name macros in
      let e = evaluation ~modules:[ ("probe.core", core_probe names macro) ] () in
      load e "probe.core";
      List.iteri
        (fun i name ->
          let got = defined e "probe.core" (Printf.sprintf "got-%d" i) in
          if macro name then expect name ~expected:(core_name ^ "/" ^ name) ~received:(show got)
          else
            let v = defined e core_name name in
            expect_true (name ^ " is another value") (V.equal (budget ()) got (vector [ v; v ])))
        names);
  check "description: private names of sexp-lang.core are absent" (fun () ->
      let e = loaded core_name in
      let described = names_of "definitions" (D.namespace e core_name) in
      let hidden = List.filter (fun (d : E.definition) -> d.E.private_) (E.definitions e ~namespace:core_name) in
      expect_true "type-error is not a private definition"
        (List.exists (fun (d : E.definition) -> String.equal d.E.name "type-error") hidden);
      List.iter
        (fun (d : E.definition) ->
          expect_true (d.E.name ^ " is described") (not (List.mem d.E.name described)))
        hidden);
  check "description: a private name of sexp-lang.core is refused on :refer" (fun () ->
      let probe = "(ns probe.private (:require [sexp-lang.core :refer [type-error]]))" in
      expect_outcome "load refusal: sexp-lang.core is referred implicitly and cannot be required"
        (E.load (evaluation ~modules:[ ("probe.private", probe) ] ()) "probe.private"));
  check "description: a private name of sexp-lang.core does not resolve from another module" (fun () ->
      List.iter
        (fun (form, expected) ->
          let e = evaluation ~modules:[ ("probe.private", "(ns probe.private)\n" ^ form) ] () in
          expect_outcome expected (E.load e "probe.private"))
        [ ("type-error", "analysis refusal: unresolved symbol: type-error");
          (core_name ^ "/type-error", "analysis refusal: type-error is private to " ^ core_name) ]);
  check "description: private and declared names are absent, :doc and :arglists only when given" (fun () ->
      let e = loaded "app.shapes" in
      expect "names" ~expected:"plain documented same"
        ~received:(join (names_of "definitions" (D.namespace e "app.shapes")));
      expect_namespace e "app.shapes");
  check "description: private and declared names of app.shapes are refused on :refer" (fun () ->
      List.iter
        (fun (name, message) ->
          let probe = "(ns probe.shapes (:require [app.shapes :refer [" ^ name ^ "]]))" in
          let e = evaluation ~modules:[ ("probe.shapes", probe) ] () in
          expect_outcome ("analysis refusal: " ^ message) (E.load e "probe.shapes"))
        [ ("hidden", "hidden is private to app.shapes"); ("declared", "app.shapes does not define declared") ]);
  check "description: the root namespace" (fun () ->
      let e = evaluation () in
      ignore (value_of e "(def ^{:doc \"One.\"} one 1)\n(def ^:private two 2)\n(def three)");
      expect "names" ~expected:"one" ~received:(join (names_of "definitions" (D.namespace e root)));
      expect_namespace e root);
  check "description: an unknown namespace raises Invalid_argument" (fun () ->
      let e = loaded "app.main" in
      List.iter
        (fun namespace ->
          match D.namespace e namespace with
          | v -> fail "%s is described: %s" namespace (show v)
          | exception Invalid_argument _ -> ())
        [ "no.such.namespace"; journal_name; kernel_name ])

(* ---- direct calls through the host and the real core macros *)

let place (l : V.location) = Printf.sprintf "%s:%d:%d" l.V.source l.V.line l.V.column

let direct_call_checks () =
  let expect_refusal ~location ~message outcome =
    expect_outcome ("analysis refusal: " ^ message) outcome;
    match outcome with
    | E.Analysis_refusal r ->
      expect "refusal location" ~expected:location ~received:(place r.E.location);
      r.E.expansions
    | _ -> assert false
  in
  List.iter
    (fun name ->
       check ("direct call of a function referred by the host: " ^ name) (fun () ->
           let e = evaluation () in
           let f = value_of e "(fn* internal [x] x)" in
           E.refer e ~namespace:"host-test.referred" "handed" f;
           expect_outcome "value :ok" (run e ("(" ^ name ^ " :ok)"));
           let frames =
             expect_refusal ~location:"root.sexp:1:1"
               ~message:"wrong number of arguments (0) passed to handed" (run e ("(" ^ name ^ ")"))
           in
           expect_true "no expansion frames" (frames = [])))
    [ "handed"; "host-test.referred/handed" ];
  List.iter
    (fun (macro, source, self, site) ->
       check ("direct call of the self name in " ^ macro) (fun () ->
           let e = evaluation ~modules:[ ("probe.direct", source) ] () in
           let frames =
             expect_refusal ~location:"probe.direct.sexp:3:3"
               ~message:("wrong number of arguments (0) passed to " ^ self)
               (E.load e "probe.direct")
           in
           (* The outer macro and the retained body form have specified sites.
              The reference does not prescribe intermediate library expansions. *)
           match List.rev frames with
           | { V.kind = V.Expansion; label; site = Some location } :: _ ->
             expect "outer expansion label" ~expected:macro ~received:label;
             expect "outer expansion site" ~expected:site ~received:(place location)
           | _ -> fail "no located outer expansion"))
    [ ("defn", "(ns probe.direct)\n(defn f [x]\n  (f))\n(f 1)", "f", "probe.direct.sexp:2:1");
      ("fn", "(ns probe.direct)\n(def f (fn self [x]\n  (self)))\n(f 1)", "self", "probe.direct.sexp:2:8") ];
  check "qualified name inside its own defn is checked at run time" (fun () ->
      let source = "(ns probe.direct)\n(defn f [x]\n  (probe.direct/f))\n(f 1)" in
      let e = evaluation ~modules:[ ("probe.direct", source) ] () in
      let outcome = E.load e "probe.direct" in
      expect_outcome "error :arity wrong number of arguments (0) passed to f" outcome;
      match outcome with
      | E.Error { V.location = Some location; _ } ->
        expect "error location" ~expected:"probe.direct.sexp:3:3" ~received:(place location)
      | _ -> fail "no error location")

let direct_call_budget_checks () =
  let time_limit name ~interfaces ~setup source =
    check name (fun () ->
        (* Read with a separate budget, and expire the evaluation's clock only
           after setup. Any limit in [eval] belongs to the form under test. *)
        let form =
          match R.all (budget ()) R.Code ~source:"direct-call-budget.sexp" source with
          | [ form ] -> form
          | _ -> fail "expected one form"
        in
        let clock = ref 0. in
        let b =
          B.start ~now:(fun () -> !clock) ~time_ms:1_000. ~memory_bytes:memory_limit_bytes ~max_depth:depth_limit
        in
        let e = E.create b ~namespace:root { E.resolver = resolver []; interfaces } in
        setup e;
        clock := 2.;
        let outcome =
          match E.eval e form with
          | v -> "value " ^ show v
          | exception B.Exhausted B.Time -> "Sexp_budget.Exhausted (time)"
          | exception exn -> show_exception exn
        in
        expect "eval" ~expected:"Sexp_budget.Exhausted (time)" ~received:outcome)
  in
  let native =
    { E.name = "p";
      arities = List.init 4_096 (fun i -> E.Exactly (i + 1));
      call = (fun _ _ -> V.Nil) }
  in
  time_limit "direct call: the time limit ends the check of 4,096 native arities"
    ~interfaces:[ { E.namespace = "api"; natives = [ native ] } ] ~setup:ignore "(api/p)";
  let call = "(f" ^ String.concat "" (List.init 100_000 (fun _ -> " nil")) ^ ")" in
  time_limit "direct call: the time limit ends the count of 100,000 arguments to a definition"
    ~interfaces:[] ~setup:(fun e -> expect_outcome "value nil" (run e "(def f (fn* [] nil))")) call;
  time_limit "direct call: the time limit ends the count of 100,000 arguments to a self name"
    ~interfaces:[] ~setup:ignore ("(fn* f [] " ^ call ^ ")")

(* ---- measurement *)

let measure_load () =
  check "measurement: sexp-lang.core loads in fresh evaluations" (fun () ->
      let one () =
        let e = evaluation () in
        let start = Sys.time () in
        let outcome = E.load e core_name in
        let stop = Sys.time () in
        expect_outcome "value nil" outcome;
        (stop -. start) *. 1000.
      in
      let times = List.sort Float.compare (List.init timed_loads (fun _ -> one ())) in
      Printf.printf "load %s: %.3f ms (median of %d)\n%!" core_name
        (List.nth times (timed_loads / 2)) timed_loads)

let () =
  capability_checks ();
  check "native names are unqualified, non-reserved symbols without a trailing #" (fun () ->
      List.iter (fun name ->
          expect_true ("should accept " ^ name) (E.native_name (budget ()) name))
        ["send!"; "/"; "if-rule"];
      List.iter (fun name ->
          expect_true ("should refuse " ^ name) (not (E.native_name (budget ()) name)))
        [""; "space here"; "qualified/name"; "generated#"; "if"; "ns"; "def"; "nil"; "true"; "false"]);
  interface_checks K.interface [ "no-such-native"; "map" ];
  interface_checks journal [ "no-such-native"; "clear!" ];
  arity_order_check ();
  namespace_checks ();
  direct_call_checks ();
  direct_call_budget_checks ();
  measure_load ();
  if !failures = 0 then Printf.printf "PASS host (%d checks)\n" !checks
  else Printf.printf "FAIL host (%d of %d checks failed)\n" !failures !checks;
  if !failures > 0 then exit 1
