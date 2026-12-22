(* The order of the definitions of [sexp-lang.core] (milestone M0004, acceptance
   criterion 3): no definition uses a name defined after it, and none redefines
   one.

   The language itself refuses a second definition of a name, and the use of a
   name before its definition unless the name was declared ahead. So the module
   must declare no name, state [{:sexp-lang/core false}] and load over the
   kernel alone.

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
     check "states that it does not use itself" (fun () ->
       match header (forms ~source:path bytes) with Ok () -> Ok "" | Error reason -> Error [ reason ]);
     check "loads over the kernel alone" (fun () ->
       match load ~source:path bytes with Ok () -> Ok "" | Error reason -> Error [ reason ]));
  self_checks ();
  Printf.printf "%d checks, %d failures\n" !checks !failures;
  exit (if !failures = 0 then 0 else 1)
