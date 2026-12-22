(* The order of the definitions of [sexp-lang.core] (milestone M0004, acceptance
   criterion 3): no definition uses a name defined after it, and none redefines
   one.

   The language itself refuses a second definition of a name, and the use of a
   name before its definition unless the name was declared ahead. So the module
   must declare no name, in its source or in its expansions, state
   [{:sexp-lang/core false}] and load over the kernel alone.

   Run from the project directory: [core_order_test [CORE_FILE]], the file
   being [lib/sexp-lang/core.sexp] unless given. Each rule is also checked
   against small sources that it must refuse. *)

module B = Sexp_budget
module V = Sexp_value
module R = Sexp_reader
module E = Sexp_eval

(* The limits of each read and of each load. *)
let time_ms = 60_000.
let memory_bytes = 1024. *. 1024. *. 1024.
let max_depth = 10_000

let core_name = "sexp-lang.core"
let root_namespace = "core-order-test.host"

let budget () = B.start ~now:Sys.time ~time_ms ~memory_bytes ~max_depth

(* ---- the rules *)

let place (l : V.location) = Printf.sprintf "%s:%d:%d" l.V.source l.V.line l.V.column
let at = function None -> "" | Some l -> " at " ^ place l

let forms ~source bytes = R.all (budget ()) R.Code ~source bytes

(* The declarations among the top-level forms, those inside a [do] at any depth
   included: [def] without a value, and calls of [declare], which expand to
   one. Each is a message and a place. *)
let declarations top =
  let rec visit found (location, form) =
    match form with
    | V.List (V.Symbol (head, _) :: parts, _) ->
      let inside part =
        let own = (V.annotation part).V.location in
        Option.value own ~default:location, part in
      let declared what = function
        | V.Symbol (name, _) ->
          Printf.sprintf "%s declares %s without a value" what name.V.name, location
        | _ -> Printf.sprintf "%s without a value" what, location in
      (match head, parts with
       | { V.namespace = None; name = "do" }, _ ->
         List.fold_left (fun found part -> visit found (inside part)) found parts
       | { V.namespace = None; name = "def" }, [ name ] -> declared "def" name :: found
       | { V.namespace = None | Some "sexp-lang.core"; name = "declare" }, names ->
         List.fold_left (fun found name -> declared "declare" name :: found) found names
       | _ -> found)
    | _ -> found in
  List.rev (List.fold_left visit [] top)

(* Whether the first form is the [ns] form of [sexp-lang.core] and states
   [{:sexp-lang/core false}]; the reason when it does not. *)
let header top =
  let plain name = { V.namespace = None; name } in
  match top with
  | (location, V.List (V.Symbol (ns, _) :: V.Symbol (name, _) :: parts, _)) :: _
    when ns = plain "ns" && name = plain core_name ->
    let attributes =
      match parts with
      | V.Map (map, _) :: _ | V.String _ :: V.Map (map, _) :: _ -> Some map
      | _ -> None in
    let key = V.Keyword { V.namespace = Some "sexp-lang"; name = "core" } in
    (match Option.bind attributes (V.Map.find (budget ()) key) with
     | Some (V.Bool false) -> Ok ()
     | _ -> Error ("the ns form does not state {:sexp-lang/core false} at " ^ place location))
  | (location, _) :: _ ->
    Error (Printf.sprintf "the first form is not (ns %s ...) at %s" core_name (place location))
  | [] -> Error "the source is empty"

(* Load [bytes] as [sexp-lang.core], with the kernel as the only interface and
   no other module. The reason when the load does not end as a value. *)
let load ~source bytes =
  let find name =
    if name = core_name then Ok { E.source; bytes; exports = V.Map.empty }
    else Error "only sexp-lang.core is known" in
  let resolver = { E.find; visible = (fun ~requirer:_ ~required:_ -> Ok ()) } in
  let host = { E.resolver; interfaces = [ Sexp_kernel.interface ] } in
  let evaluation = E.create (budget ()) ~namespace:root_namespace host in
  match E.load evaluation core_name with
  | E.Value _ -> Ok ()
  | E.Error e -> Error (e.V.message ^ at e.V.location)
  | E.Cancelled -> Error "cancelled"
  | E.Limit B.Time -> Error "time limit"
  | E.Limit B.Memory -> Error "memory limit"
  | E.Limit B.Depth -> Error "depth limit"
  | E.Limit B.Grace -> Error "grace limit"
  | E.Reader_refusal r -> Error (r.R.message ^ " at " ^ place r.R.location)
  | E.Analysis_refusal r -> Error (r.E.message ^ " at " ^ place r.E.location)
  | E.Load_refusal r -> Error (r.E.message ^ at r.E.location)

(* ---- the declarations that expansions make *)

(* A macro may declare a name, which the source does not show. So the forms of
   the module are also evaluated one by one, and their expansions examined.

   [Sexp_eval.load] gives no expansion. The forms are evaluated in the root
   namespace of an evaluation, named [sexp-lang.core], into which every native
   of the kernel is referred: they see the names that they see as a module
   without [sexp-lang.core]. The [ns] form, which the root namespace refuses and
   which evaluates nothing, is left out.

   Two nets: a [def] without a value in an expansion, at the top level or in
   nested [do]; and, after each top-level form, a definition of the namespace
   that has no value. *)

let module_evaluation () =
  let resolver =
    { E.find = (fun _ -> Error "no module is known");
      visible = (fun ~requirer:_ ~required:_ -> Ok ()) } in
  let host = { E.resolver; interfaces = [ Sexp_kernel.interface ] } in
  let evaluation = E.create (budget ()) ~namespace:core_name host in
  let kernel = Sexp_kernel.interface.E.namespace in
  let nowhere = { V.source = kernel; line = 1; column = 1 } in
  List.iter
    (fun (native : E.native_definition) ->
      let symbol = { V.namespace = Some kernel; name = native.E.name } in
      let value = E.eval evaluation (nowhere, V.Symbol (symbol, V.no_annotation)) in
      E.refer evaluation ~namespace:kernel native.E.name value)
    Sexp_kernel.interface.E.natives;
  evaluation

(* What the expansions of [top] declare, each a message and the place of the
   top-level form, then why the evaluation stopped before the end, if it did. *)
let expanded_declarations top =
  let body =
    match top with
    | (_, V.List (V.Symbol ({ V.namespace = None; name = "ns" }, _) :: _, _)) :: rest -> rest
    | _ -> top in
  let evaluation = module_evaluation () in
  (* The names already found without a value after a form. *)
  let undefined = Hashtbl.create 8 in
  let rec go found = function
    | [] -> List.rev found, None
    | (location, form) :: rest ->
      let stopped reason = List.rev found, Some (reason, location) in
      (match E.eval_expanded evaluation (location, form) with
       | exception E.Refused r -> stopped r.E.message
       | exception E.Raised e -> stopped e.V.message
       | exception x -> stopped (Printexc.to_string x)
       | expansion, _ ->
         let found =
           List.fold_left
             (fun found (message, _) -> ("expansion: " ^ message, location) :: found)
             found (declarations [ location, expansion ]) in
         let found =
           List.fold_left
             (fun found (d : E.definition) ->
               if Option.is_some d.E.value || Hashtbl.mem undefined d.E.name then found
               else begin
                 Hashtbl.add undefined d.E.name ();
                 (d.E.name ^ " has no value after the form", location) :: found
               end)
             found (E.definitions evaluation ~namespace:core_name) in
         go found rest) in
  go [] body

let expansion_findings top =
  let found, stopped = expanded_declarations top in
  let line (message, location) = message ^ " at " ^ place location in
  List.map line found
  @ match stopped with
    | None -> []
    | Some (reason, location) -> [ line ("evaluation stopped: " ^ reason, location) ]

(* ---- reporting *)

let checks = ref 0
let failures = ref 0

(* A check returns what to add to its [PASS] line, or the reasons it fails. An
   exception is the failure of that check only. *)
let check name f =
  incr checks;
  let result =
    try f () with
    | R.Error r -> Error [ r.R.message ^ " at " ^ place r.R.location ]
    | x -> Error [ Printexc.to_string x ] in
  match result with
  | Ok "" -> Printf.printf "PASS %s\n%!" name
  | Ok detail -> Printf.printf "PASS %s (%s)\n%!" name detail
  | Error reasons ->
    incr failures;
    List.iter (fun reason -> Printf.printf "FAIL %s: %s\n%!" name reason) reasons

(* ---- self-checks: each rule refuses what it must *)

let memory_source = "memory"
let header_line = "(ns sexp-lang.core {:sexp-lang/core false})\n"

(* The declarations found in [body] are exactly [expected]. *)
let flags name body expected =
  check name (fun () ->
    let found =
      List.map
        (fun (message, location) -> message ^ " at " ^ place location)
        (declarations (forms ~source:memory_source (header_line ^ body))) in
    if found = expected then Ok (String.concat "; " found)
    else Error [ Printf.sprintf "expected [%s], found [%s]"
                   (String.concat "; " expected) (String.concat "; " found) ])

(* The expansions of [body] give exactly the findings [expected]. *)
let flags_expanded name body expected =
  check name (fun () ->
    let found = expansion_findings (forms ~source:memory_source (header_line ^ body)) in
    if found = expected then Ok (String.concat "; " found)
    else Error [ Printf.sprintf "expected [%s], found [%s]"
                   (String.concat "; " expected) (String.concat "; " found) ])

(* The load of [body] is refused with [expected]. *)
let refuses name body expected =
  check name (fun () ->
    match load ~source:memory_source (header_line ^ body) with
    | Error reason when reason = expected -> Ok reason
    | Error reason -> Error [ Printf.sprintf "expected \"%s\", got \"%s\"" expected reason ]
    | Ok () -> Error [ Printf.sprintf "expected \"%s\", but the module loaded" expected ])

let self_checks () =
  flags "flags a def without a value" "(def x)\n(def x 1)\n"
    [ "def declares x without a value at memory:2:1" ];
  flags "flags a declaration inside nested do" "(do (def a 1) (do (def x)))\n"
    [ "def declares x without a value at memory:2:19" ];
  flags "flags a call of declare" "(declare x y)\n"
    [ "declare declares x without a value at memory:2:1";
      "declare declares y without a value at memory:2:1" ];
  flags_expanded "flags a declaration made by a macro"
    "(def ^:macro ahead (fn* [] '(def x)))\n(ahead)\n(def f (fn* [] x))\n(def x 1)\n"
    [ "expansion: def declares x without a value at memory:3:1";
      "x has no value after the form at memory:3:1" ];
  flags_expanded "flags a declaration that a macro defines within one form"
    "(def ^:macro whole (fn* [] '(do (def x) (def f (fn* [] x)) (def x 1))))\n(whole)\n"
    [ "expansion: def declares x without a value at memory:3:1" ];
  refuses "refuses a name used before its definition"
    "(def f (fn* [] (later)))\n(def later (fn* [] nil))\n"
    "unresolved symbol: later at memory:2:17";
  refuses "refuses a second definition" "(def x 1)\n(def x 2)\n"
    "x is already defined in this namespace at memory:3:6";
  refuses "refuses the definition of a kernel name" "(def first 1)\n"
    "first is already referred from sexp-lang.kernel in this namespace at memory:2:6"

(* ---- the module *)

let () =
  let path =
    match Sys.argv with
    | [| _ |] -> "lib/sexp-lang/core.sexp"
    | [| _; path |] -> path
    | _ ->
      prerr_endline "usage: core_order_test [CORE_FILE]";
      exit 2 in
  (match In_channel.with_open_bin path In_channel.input_all with
   | exception Sys_error reason -> check "reads the module" (fun () -> Error [ reason ])
   | bytes ->
     check "declares no name" (fun () ->
       match declarations (forms ~source:path bytes) with
       | [] -> Ok ""
       | found -> Error (List.map (fun (message, l) -> message ^ " at " ^ place l) found));
     check "declares no name in its expansions" (fun () ->
       match expansion_findings (forms ~source:path bytes) with
       | [] -> Ok ""
       | found -> Error found);
     check "states that it does not use itself" (fun () ->
       match header (forms ~source:path bytes) with Ok () -> Ok "" | Error reason -> Error [ reason ]);
     check "loads over the kernel alone" (fun () ->
       match load ~source:path bytes with Ok () -> Ok "" | Error reason -> Error [ reason ]));
  self_checks ();
  Printf.printf "%d checks, %d failures\n" !checks !failures;
  exit (if !failures = 0 then 0 else 1)
