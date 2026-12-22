module B = Sexp_budget
module V = Sexp_value

type refusal = { location : V.location; message : string }

exception Refused of refusal
exception Raised of V.error

(* A name of the namespace. [origin] is the name symbol of the [def] that describes it, absent
   for a referred name. [settled] is true once a [def] with an init has been accepted for it,
   and for a referred name: nothing may define it again. *)
type global = {
  symbol : string;
  mutable origin : V.location option;
  mutable settled : bool;
  mutable content : V.t option;
  mutable meta : V.map option;
}

(* The resolved tree that analysis produces and evaluation runs. A local lives in a slot of
   the frame of its function arity, or of its top-level form; a closure copies the locals it
   uses out of the enclosing frames when it is made, and reads them as [Captured]. *)
type node =
  | Const of V.t
  | Local of int
  | Captured of int
  | Global of global * V.location option
  | If of node * node * node
  | Do of node array  (** never empty *)
  | Let of int * node array * node  (** the first slot, the inits, the body *)
  | Loop of int * node array * node
  | Recur of int * node array
  | Fn of template * node array  (** the locals to capture *)
  | Call of call
  | Throw of V.location option * node
  | Try of node * clause array * node option
  | Def of global * V.location * (V.t * node) list * node option
  | Vector_of of node array
  | Map_of of V.location option * node array
  | Set_of of V.location option * node array

and call = { at : V.location option; head : node; arguments : node array; tail : bool }
and template = { named : string option; fixed : arity array; variadic : arity option }

(* Parameters take the slots from 0; [self] is the slot of the function's own name, or -1. *)
and arity = { count : int; rest : bool; self : int; size : int; body : node }

(* [only] is the category caught, absent for [:default]. *)
and clause = { only : V.name option; slot : int; handler : node }

type t = {
  budget : B.t;
  names : (string, global) Hashtbl.t;  (** looked up, never iterated *)
  mutable defined : global list;  (** by language code, the latest first *)
  mutable trace : V.frame list;  (** the calls in progress *)
}

type V.Function.implementation +=
  | Closure of template * V.t array
  | Native of (t -> V.t list -> V.t)

let create budget = { budget; names = Hashtbl.create 64; defined = []; trace = [] }
let budget e = e.budget

let nested e f =
  B.enter e.budget;
  match f () with
  | r -> B.leave e.budget; r
  | exception x -> B.leave e.budget; raise x

let text { V.namespace; name } =
  match namespace with Some namespace -> namespace ^ "/" ^ name | None -> name

(* Evaluation *)

(* What evaluating a form in tail position gives: a value, a jump to the enclosing [loop*] or
   function arity whose slots were rebound, or a call left to the caller's caller to run, so
   that a tail call uses neither the native stack nor the nesting depth. *)
type result =
  | Done of V.t
  | Again
  | Enter of V.func * V.t array * arity * V.t array * V.location option
  | Invoke of V.func * (t -> V.t list -> V.t) * V.t list * V.location option

let truthy = function V.Nil | V.Bool false -> false | _ -> true

let type_name = function
  | V.Nil -> "nil"
  | V.Bool _ -> "boolean"
  | V.Number _ -> "number"
  | V.String _ -> "string"
  | V.Keyword _ -> "keyword"
  | V.Symbol _ -> "symbol"
  | V.List _ -> "list"
  | V.Vector _ -> "vector"
  | V.Map _ -> "map"
  | V.Set _ -> "set"
  | V.Function _ -> "function"
  | V.Error _ -> "error"

(* The nearest call form in progress: where an error that has no place of its own is located. *)
let nearest trace = List.find_map (fun (frame : V.frame) -> frame.site) trace

let fail e location category fmt =
  Printf.ksprintf
    (fun message ->
      let category = { V.namespace = None; name = category } in
      let location = if Option.is_some location then location else nearest e.trace in
      raise (Raised { V.message; data = V.Map.empty; category; location; trace = e.trace; cause = None }))
    fmt

let orderable e at f =
  try f ()
  with V.Not_orderable x ->
    fail e at "not-orderable" "not orderable: %s cannot be a map key or set item"
      (Sexp_printer.to_string e.budget x)

let called fn = match V.Function.name fn with Some name -> name | None -> "fn"
let entered fn site trace = { V.kind = V.Call; label = called fn; site } :: trace

let arity t n =
  let rec go i =
    if i < Array.length t.fixed then if t.fixed.(i).count = n then Some t.fixed.(i) else go (i + 1)
    else match t.variadic with Some a when n >= a.count -> t.variadic | _ -> None in
  go 0

(* Check that [f] can be called with the [n] values of [args], and bind them. *)
let ready e at f n args =
  match f with
  | V.Function fn ->
    (match V.Function.implementation fn with
     | Closure (t, captured) ->
       (match arity t n with
        | None -> fail e at "arity" "wrong number of arguments (%d) passed to %s" n (called fn)
        | Some a ->
          if a.size > 64 then B.reserve e.budget (float_of_int (8 * a.size));
          let frame = Array.make a.size V.Nil in
          let rec bind i args =
            if i < a.count then (match args with x :: more -> frame.(i) <- x; bind (i + 1) more | [] -> ())
            else if a.rest then
              frame.(i) <- (match args with [] -> V.Nil | _ -> V.List (args, V.no_annotation)) in
          bind 0 args;
          if a.self >= 0 then frame.(a.self) <- f;
          Enter (fn, captured, a, frame, at))
     | Native g -> Invoke (fn, g, args, at)
     | _ -> fail e at "not-callable" "cannot call a %s" (type_name f))
  | _ -> fail e at "not-callable" "cannot call a %s" (type_name f)

type ending = Returned of V.t | Failed of exn

(* [exec] evaluates a form for its value; [step] evaluates a form in tail position. Every
   native recursion of one into the other goes through [sub], which counts a nesting level,
   or follows the nesting of the tree, which analysis counted. *)
let rec exec e fr env node =
  B.tick e.budget;
  match node with
  | Const v -> v
  | Local i -> fr.(i)
  | Captured i -> env.(i)
  | Global (g, at) ->
    (match g.content with
     | Some v -> v
     | None -> fail e at "undefined" "%s is declared but not defined yet" g.symbol)
  | If _ | Do _ | Let _ | Loop _ | Recur _ -> finish e (step e fr env node)
  | Call c -> finish e (call e fr env c)
  | Fn (t, sources) ->
    let captured = Array.map (exec e fr env) sources in
    V.Function (V.Function.make ~name:t.named (Closure (t, captured)))
  | Throw (at, x) ->
    (match sub e fr env x with
     | V.Error ({ V.location = None; _ } as err) ->
       raise (Raised { err with V.location = at; trace = e.trace })
     | V.Error err -> raise (Raised err)
     | v -> fail e at "type" "throw expects an error, not a %s" (type_name v))
  | Try (body, clauses, finally) -> attempt e fr env body clauses finally
  | Def (g, at, meta, init) ->
    let b = e.budget in
    let add m (k, node) =
      let v = sub e fr env node in
      V.Map.add b k v m in
    let metadata = match meta with [] -> None | _ -> Some (List.fold_left add V.Map.empty meta) in
    (match init with
     | None -> ()
     | Some init ->
       let v = sub e fr env init in
       g.content <- Some v);
    g.meta <- metadata;
    g.origin <- Some at;
    V.Nil
  | Vector_of items ->
    let items = values e fr env items in
    V.Vector (V.Vector.of_list e.budget items, V.no_annotation)
  | Map_of (at, items) ->
    let b = e.budget in
    let rec build m = function
      | k :: v :: more ->
        if orderable e at (fun () -> V.Map.mem b k m) then
          fail e at "duplicate-key" "duplicate key in a map: %s" (Sexp_printer.to_string b k);
        build (V.Map.add b k v m) more
      | _ -> m in
    V.Map (build V.Map.empty (values e fr env items), V.no_annotation)
  | Set_of (at, items) ->
    let b = e.budget in
    let rec build s = function
      | x :: more ->
        if orderable e at (fun () -> V.Set.mem b x s) then
          fail e at "duplicate-key" "duplicate item in a set: %s" (Sexp_printer.to_string b x);
        build (V.Set.add b x s) more
      | [] -> s in
    V.Set (build V.Set.empty (values e fr env items), V.no_annotation)

(* One level deeper. A leaf cannot fail: it needs no handler. *)
and sub e fr env node =
  let b = e.budget in
  B.enter b;
  match node with
  | Const v -> B.tick b; B.leave b; v
  | Local i -> B.tick b; B.leave b; fr.(i)
  | Captured i -> B.tick b; B.leave b; env.(i)
  | _ ->
    match exec e fr env node with
    | v -> B.leave b; v
    | exception x -> B.leave b; raise x

(* From left to right. *)
and values e fr env nodes =
  let acc = ref [] in
  for i = 0 to Array.length nodes - 1 do
    acc := sub e fr env nodes.(i) :: !acc
  done;
  List.rev !acc

and call e fr env c =
  let f = sub e fr env c.head in
  let args = values e fr env c.arguments in
  ready e c.at f (Array.length c.arguments) args

and step e fr env node =
  B.tick e.budget;
  match node with
  | If (test, yes, no) -> step e fr env (if truthy (sub e fr env test) then yes else no)
  | Do nodes ->
    let last = Array.length nodes - 1 in
    for i = 0 to last - 1 do
      ignore (sub e fr env nodes.(i))
    done;
    step e fr env nodes.(last)
  | Let (base, inits, body) -> bind e fr env base inits; step e fr env body
  | Loop (base, inits, body) -> bind e fr env base inits; repeat e fr env body
  | Recur (base, [| x |]) -> fr.(base) <- sub e fr env x; Again
  | Recur (base, args) ->
    (* Every argument is evaluated before any slot is rebound. *)
    List.iteri (fun i v -> fr.(base + i) <- v) (values e fr env args);
    Again
  | Call c when c.tail -> call e fr env c
  | _ -> Done (exec e fr env node)

and bind e fr env base inits =
  for i = 0 to Array.length inits - 1 do
    fr.(base + i) <- sub e fr env inits.(i)
  done

(* The body of a [loop*] or of a function arity, run again after each [recur]. *)
and repeat e fr env body =
  match step e fr env body with Again -> repeat e fr env body | r -> r

and finish e r =
  match r with
  | Done v -> v
  | Again -> invalid_arg "Sexp_eval: recur without a target"
  | Enter _ | Invoke _ ->
    let saved = e.trace in
    let v = bounce e saved r in
    e.trace <- saved;
    v

(* Run a call, then the tail calls it ends with: each replaces the frame of its caller. *)
and bounce e saved r =
  match r with
  | Done v -> v
  | Again -> invalid_arg "Sexp_eval: recur without a target"
  | Enter (fn, captured, a, frame, at) ->
    e.trace <- entered fn at saved;
    bounce e saved (repeat e frame captured a.body)
  | Invoke (fn, g, args, at) ->
    let trace = entered fn at saved in
    e.trace <- trace;
    (try g e args with
     | Raised ({ V.location = None; trace = []; _ } as err) ->
       raise (Raised { err with V.location = nearest trace; trace })
     | V.Not_orderable x ->
       e.trace <- trace;
       fail e at "not-orderable" "not orderable: %s" (Sexp_printer.to_string e.budget x)
     | Division_by_zero ->
       e.trace <- trace;
       fail e at "arithmetic" "division by zero")

(* A cancellation is never caught: each [finally] it crosses runs, an error escaping one is
   dropped, and it goes on. A limit failure is not handled here at all. *)
and attempt e fr env body clauses finally =
  let saved = e.trace in
  let ending =
    match sub e fr env body with
    | v -> Returned v
    | exception B.Cancelled -> Failed B.Cancelled
    | exception (Raised err as x) ->
      e.trace <- saved;
      let catches c =
        match c.only with
        | None -> true
        | Some { V.namespace; name } ->
          Option.equal String.equal namespace err.V.category.V.namespace
          && String.equal name err.V.category.V.name in
      let rec find i =
        if i = Array.length clauses then Failed x
        else if catches clauses.(i) then begin
          fr.(clauses.(i).slot) <- V.Error err;
          match sub e fr env clauses.(i).handler with
          | v -> Returned v
          | exception ((Raised _ | B.Cancelled) as x) -> Failed x
        end
        else find (i + 1) in
      find 0 in
  match finally, ending with
  | None, Returned v -> v
  | None, Failed x -> raise x
  | Some f, Returned v -> ignore (sub e fr env f); v
  | Some f, Failed x ->
    e.trace <- saved;
    (match x with
     | B.Cancelled -> (try ignore (sub e fr env f) with Raised _ -> ())
     | _ -> ignore (sub e fr env f));
    raise x

(* Analysis *)

(* The slots of one function arity or top-level form. [closure] is the function the frame
   belongs to: it records what that function captures from the frame around it. *)
type frame = {
  mutable vars : (string * int) list;  (** the innermost first *)
  mutable next : int;
  mutable size : int;
  closure : capture option;
}

and capture = {
  outer : frame;
  mutable seen : (string * int) list;
  mutable sources : node list;  (** the latest first *)
  mutable captured : int;
}

type target = Nowhere | Across_try | Slots of int * int

(* [tail]: in tail position of the function, where a call replaces its caller. [last]: in
   tail position of [target], the nearest [loop*] or function arity. [top]: the top-level
   form itself. *)
type context = { frame : frame; tail : bool; last : bool; target : target; top : bool }

let refuse at fmt = Printf.ksprintf (fun message -> raise (Refused { location = at; message })) fmt
let place (a : V.annotation) at = match a.location with Some at -> at | None -> at
let in_order f l = List.rev (List.rev_map f l)

let reserved = function
  | "quote" | "if" | "do" | "def" | "let*" | "fn*" | "loop*" | "recur" | "throw" | "try" | "catch"
  | "finally" | "ns" -> true
  | _ -> false

let difference = function
  | "atom" | "swap!" | "reset!" | "deref" | "ref" | "agent" | "volatile!" | "alter-var-root"
  | "set!" | "add-watch" -> Some "there are no mutable references"
  | "binding" | "with-redefs" | "with-local-vars" | "var" | "var-get" | "intern" ->
    Some "there are no dynamic variables"
  | "eval" | "load" | "load-file" | "load-string" | "read-string" | "resolve" | "ns-resolve"
  | "require" | "use" | "refer" | "in-ns" | "import" -> Some "code is loaded only by the ns form"
  | "lazy-seq" | "lazy-cat" | "delay" | "force" | "iterate" | "repeat" | "cycle" | "repeatedly"
  | "line-seq" -> Some "evaluation is strict: there are no lazy or infinite sequences"
  | "defprotocol" | "defmulti" | "defmethod" | "extend-type" | "extend-protocol" | "deftype"
  | "defrecord" | "reify" | "proxy" -> Some "there is no extension registry shared between modules"
  | "new" | "doto" | "memfn" | "bean" -> Some "there is no host interop"
  | "println" | "print" | "prn" | "pr" | "printf" | "slurp" | "spit" | "read-line" | "flush"
  | "newline" -> Some "evaluation has no input or output"
  | "rand" | "rand-int" | "rand-nth" | "shuffle" | "random-uuid" -> Some "evaluation is deterministic"
  | "future" | "promise" | "pmap" | "pcalls" | "locking" | "time" | "System/currentTimeMillis"
  | "Thread/sleep" -> Some "evaluation has no clock, thread or process"
  | "unchecked-add" | "unchecked-multiply" | "bigint" | "bigdec" | "long" | "int" | "short"
  | "byte" -> Some "integers are exact and of any size"
  | _ -> None

let generated name = String.ends_with ~suffix:"#" name

(* A name about to be defined or bound. *)
let bindable at name =
  if generated name then refuse at "%s is only valid inside syntax-quote" name;
  if reserved name then refuse at "%s is a special form and cannot be defined or bound" name

let slot frame name =
  let s = frame.next in
  frame.next <- s + 1;
  if frame.next > frame.size then frame.size <- frame.next;
  frame.vars <- (name, s) :: frame.vars;
  s

let rec local frame name =
  match List.assoc_opt name frame.vars with
  | Some s -> Some (Local s)
  | None ->
    match frame.closure with
    | None -> None
    | Some c ->
      match List.assoc_opt name c.seen with
      | Some i -> Some (Captured i)
      | None ->
        match local c.outer name with
        | None -> None
        | Some source ->
          let i = c.captured in
          c.captured <- i + 1;
          c.seen <- (name, i) :: c.seen;
          c.sources <- source :: c.sources;
          Some (Captured i)

let ampersand = function V.Symbol ({ V.namespace = None; name = "&" }, _) -> true | _ -> false

(* How many parameters come before the [&], and whether there is one. *)
let shape params =
  let rec go n = function
    | [] -> n, false
    | form :: more -> if ampersand form then n, true else go (n + 1) more in
  go 0 params

(* The fixed parameters and the rest parameter of the [fn*] at [at]. *)
let parameters e at params =
  let parameter seen form =
    match form with
    | V.Symbol ({ V.namespace = None; name }, a) ->
      let at = place a at in
      bindable at name;
      if List.mem name seen then refuse at "malformed fn*: duplicate parameter %s" name;
      name
    | _ ->
      refuse (place (V.annotation form) at) "malformed fn*: a parameter must be a symbol without namespace"
  in
  let rec go seen = function
    | [] -> List.rev seen, None
    | V.Symbol ({ V.namespace = None; name = "&" }, a) :: more ->
      (match more with
       | [ last ] when not (ampersand last) -> List.rev seen, Some (parameter seen last)
       | _ ->
         refuse (place a at) "malformed fn*: & must be followed by exactly one parameter, the last")
    | form :: more -> B.tick e.budget; go (parameter seen form :: seen) more in
  go [] params

let block = function [] -> Const V.Nil | [ node ] -> node | nodes -> Do (Array.of_list nodes)

(* Of several refusals, the one reported is that of the first form met depth-first, from left
   to right: a form is checked for what is refused at it, then its forms are analyzed in
   order. *)
let rec analyze e ctx at form =
  B.tick e.budget;
  let inner = { ctx with tail = false; last = false; top = false } in
  match form with
  | V.Symbol (name, a) -> resolve e ctx (place a at) name
  | V.List ([], _) -> Const form
  | V.List (head :: args, a) ->
    let at = place a at in
    nested e (fun () ->
      match head with
      | V.Symbol ({ V.namespace = None; name }, a) when reserved name ->
        (match name, args with
         | "quote", [ x ] -> Const x
         | "quote", _ -> refuse at "malformed quote: expected (quote form)"
         | "if", ([ _; _ ] | [ _; _; _ ]) ->
           let branch = { ctx with top = false } in
           let test = analyze e inner at (List.hd args) in
           let yes = analyze e branch at (List.nth args 1) in
           let no = match args with [ _; _; no ] -> analyze e branch at no | _ -> Const V.Nil in
           If (test, yes, no)
         | "if", _ -> refuse at "malformed if: expected (if test then) or (if test then else)"
         | "do", _ -> sequence e ctx at args
         | "def", _ -> define e ctx at args
         | ("let*" | "loop*"), _ -> binding e ctx at name args
         | "fn*", _ -> closure e ctx at args
         | "recur", _ ->
           (match ctx.target with
            | Nowhere -> refuse at "recur has no enclosing loop* or function"
            | Across_try -> refuse at "recur cannot cross try"
            | Slots (base, n) ->
              if not ctx.last then refuse at "recur must be in tail position";
              let m = List.length args in
              if m <> n then refuse at "recur takes %d arguments here, not %d" n m;
              Recur (base, nodes e inner at args))
         | "throw", [ x ] -> Throw (Some at, analyze e inner at x)
         | "throw", _ -> refuse at "malformed throw: expected (throw error)"
         | "try", _ -> protect e ctx at args
         | ("catch" | "finally"), _ -> refuse at "%s is only allowed inside try" name
         (* [ns] is reserved, and means nothing yet. *)
         | _ -> refuse (place a at) "unresolved symbol: %s" name)
      | _ ->
        let head = analyze e inner at head in
        let arguments = nodes e inner at args in
        Call { at = Some at; head; arguments; tail = ctx.tail })
  | V.Vector (v, a) ->
    let at = place a at in
    nested e (fun () -> Vector_of (nodes e inner at (V.Vector.to_list e.budget v)))
  | V.Map (m, a) ->
    let at = place a at in
    let forms =
      match a.V.literal with
      | Some forms -> forms
      | None -> List.rev (V.Map.fold e.budget (fun acc k v -> v :: k :: acc) [] m) in
    nested e (fun () -> Map_of (Some at, nodes e inner at forms))
  | V.Set (s, a) ->
    let at = place a at in
    let forms = match a.V.literal with Some forms -> forms | None -> V.Set.elements e.budget s in
    nested e (fun () -> Set_of (Some at, nodes e inner at forms))
  | V.Nil | V.Bool _ | V.Number _ | V.String _ | V.Keyword _ | V.Function _ | V.Error _ -> Const form

and nodes e ctx at forms = Array.of_list (in_order (analyze e ctx at) forms)

(* A local, else a definition or a referred name. A value already there is final: a name is
   defined once. *)
and resolve e ctx at name =
  let symbol = text name in
  if generated name.V.name then refuse at "%s is only valid inside syntax-quote" symbol;
  let known =
    match name.V.namespace with
    | Some _ -> None
    | None ->
      if reserved symbol then refuse at "%s is a special form and cannot be used as a value" symbol;
      match local ctx.frame symbol with
      | Some _ as node -> node
      | None ->
        match Hashtbl.find_opt e.names symbol with
        | Some { content = Some v; _ } -> Some (Const v)
        | Some g -> Some (Global (g, Some at))
        | None -> None in
  match known, difference symbol with
  | Some node, _ -> node
  | None, Some reason -> refuse at "%s is not supported: %s" symbol reason
  | None, None -> refuse at "unresolved symbol: %s" symbol

(* The forms of a body: only the last one stays in tail position. *)
and sequence e ctx at forms =
  let ctx = { ctx with top = false } in
  let rec go acc = function
    | [] -> List.rev acc
    | [ last ] -> List.rev (analyze e ctx at last :: acc)
    | form :: more ->
      let node = analyze e { ctx with tail = false; last = false } at form in
      go (node :: acc) more in
  block (go [] forms)

(* The name exists from here on, so that its init may refer to it; a refused form leaves
   the namespace as it found it. *)
and define e ctx at args =
  if not ctx.top then refuse at "def is only allowed at top level";
  let name, init =
    match args with
    | [ name ] -> name, None
    | [ name; init ] -> name, Some init
    | _ -> refuse at "malformed def: expected (def name) or (def name init)" in
  let symbol, origin, metadata =
    match name with
    | V.Symbol ({ V.namespace = None; name = symbol }, a) -> symbol, place a at, a.V.metadata
    | _ ->
      refuse (place (V.annotation name) at) "malformed def: the name must be a symbol without namespace"
  in
  bindable origin symbol;
  let declared = Hashtbl.find_opt e.names symbol in
  (match declared with
   | Some { settled = false; _ } when Option.is_none init ->
     refuse origin "%s is already declared in this namespace" symbol
   | Some { settled = true; _ } -> refuse origin "%s is already defined in this namespace" symbol
   | Some _ | None -> ());
  let g =
    match declared with
    | Some g -> g
    | None ->
      let g = { symbol; origin = Some origin; settled = false; content = None; meta = None } in
      Hashtbl.replace e.names symbol g;
      e.defined <- g :: e.defined;
      g in
  g.settled <- Option.is_some init;
  let inner = { ctx with tail = false; last = false; top = false } in
  match
    let entries = match metadata with Some m -> V.Map.bindings e.budget m | None -> [] in
    let meta = in_order (fun (k, v) -> k, analyze e inner at v) entries in
    let init = Option.map (analyze e inner at) init in
    Def (g, origin, meta, init)
  with
  | node -> node
  | exception x ->
    g.settled <- false;
    if Option.is_none declared then begin
      Hashtbl.remove e.names symbol;
      e.defined <- List.filter (fun other -> other != g) e.defined
    end;
    raise x

and binding e ctx at form args =
  match args with
  | V.Vector (v, a) :: body ->
    let within = place a at and frame = ctx.frame in
    let pairs = V.Vector.to_list e.budget v in
    if List.length pairs land 1 = 1 then
      refuse within "malformed %s: bindings need an even number of forms" form;
    let rec names acc = function
      | V.Symbol ({ V.namespace = None; name }, a) :: init :: more ->
        bindable (place a at) name;
        names ((name, init) :: acc) more
      | name :: _ :: _ ->
        refuse (place (V.annotation name) at)
          "malformed %s: a binding name must be a symbol without namespace" form
      | _ -> List.rev acc in
    let pairs = names [] pairs in
    let vars = frame.vars and base = frame.next in
    let inner = { ctx with tail = false; last = false; top = false } in
    let init (name, form) =
      let node = analyze e inner within form in
      ignore (slot frame name);
      node in
    let inits = nested e (fun () -> Array.of_list (in_order init pairs)) in
    let node =
      if form = "loop*" then
        let target = Slots (base, Array.length inits) in
        Loop (base, inits, sequence e { ctx with last = true; target } at body)
      else Let (base, inits, sequence e ctx at body) in
    frame.vars <- vars;
    frame.next <- base;
    node
  | _ -> refuse at "malformed %s: expected (%s [name init ...] body...)" form form

and closure e ctx at forms =
  let malformed () =
    refuse at
      "malformed fn*: expected (fn* name? [param...] body...) or (fn* name? ([param...] body...)...)" in
  let name, forms =
    match forms with
    | V.Symbol ({ V.namespace = Some _; _ }, _) :: _ -> malformed ()
    | V.Symbol ({ V.name; _ }, a) :: more -> Some (name, place a at), more
    | _ -> None, forms in
  (* Each arity: its own list when it has one, its parameters, their shape and its body. *)
  let arity own params body =
    let params = V.Vector.to_list e.budget params in
    own, params, shape params, body in
  let arities =
    match forms with
    | V.Vector (params, _) :: body -> [ arity None params body ]
    | V.List (V.Vector _ :: _, _) :: _ ->
      in_order
        (function
          | V.List (V.Vector (params, _) :: body, a) -> arity (Some (place a at)) params body
          | _ -> malformed ())
        forms
    | _ -> malformed () in
  let named = Option.map (fun (name, at) -> bindable at name; name) name in
  let most =
    List.fold_left
      (fun most (_, _, (n, variadic), _) -> if variadic && most = max_int then n else most)
      max_int arities in
  (* Every arity is checked, from left to right, before any body is analyzed. *)
  let rec check counts variadic acc = function
    | [] -> List.rev acc
    | (own, params, (n, rest), body) :: more ->
      let here = Option.value own ~default:at in
      if rest && variadic then refuse here "malformed fn*: more than one variadic arity";
      if (not rest) && List.mem n counts then refuse here "malformed fn*: two arities take %d parameters" n;
      if (not rest) && n > most then
        refuse here "malformed fn*: a fixed arity takes more parameters than the variadic arity";
      let fixed, last = parameters e at params in
      let counts = if rest then counts else n :: counts in
      check counts (variadic || rest) ((own, here, fixed, last, body) :: acc) more in
  let arities = check [] false [] arities in
  let capture = { outer = ctx.frame; seen = []; sources = []; captured = 0 } in
  let build (own, here, fixed, last, body) =
    let frame = { vars = []; next = 0; size = 0; closure = Some capture } in
    List.iter (fun name -> ignore (slot frame name)) fixed;
    Option.iter (fun name -> ignore (slot frame name)) last;
    let total = frame.next in
    (* The function's own name is looked up last: a parameter of that name hides it. *)
    let self =
      match named with
      | None -> -1
      | Some name ->
        let vars = frame.vars in
        let s = slot frame name in
        frame.vars <- vars @ [ name, s ];
        s in
    let ctx = { frame; tail = true; last = true; target = Slots (0, total); top = false } in
    let body =
      if Option.is_some own then nested e (fun () -> sequence e ctx here body)
      else sequence e ctx here body in
    { count = List.length fixed; rest = Option.is_some last; self; size = frame.size; body } in
  let arities = in_order build arities in
  let fixed = Array.of_list (List.filter (fun a -> not a.rest) arities) in
  let variadic = List.find_opt (fun a -> a.rest) arities in
  Fn ({ named; fixed; variadic }, Array.of_list (List.rev capture.sources))

(* Body forms, then [catch] clauses, then at most one [finally], the last form: the whole
   shape is checked, from left to right, before any part is analyzed. *)
and protect e ctx at forms =
  let frame = ctx.frame in
  let target = match ctx.target with Nowhere -> Nowhere | Across_try | Slots _ -> Across_try in
  let inside = { frame; tail = false; last = false; target; top = false } in
  let misplaced form =
    refuse (place (V.annotation form) at)
      "malformed try: catch and finally clauses come last, and finally once, at the end" in
  let rec split body catches = function
    | [] -> List.rev body, List.rev catches, None
    | V.List (V.Symbol ({ V.namespace = None; name = "finally" }, _) :: forms, a) :: more ->
      (match more with
       | [] -> List.rev body, List.rev catches, Some (place a at, forms)
       | form :: _ -> misplaced form)
    | V.List (V.Symbol ({ V.namespace = None; name = "catch" }, _) :: clause, a) :: more ->
      let here = place a at in
      (match clause with
       | V.Keyword category :: V.Symbol ({ V.namespace = None; name }, a) :: forms ->
         let only = if category = { V.namespace = None; name = "default" } then None else Some category in
         if List.exists (fun (other, _, _, _) -> other = only) catches then
           refuse here "malformed try: two catch clauses for :%s" (text category);
         bindable (place a at) name;
         split body ((only, name, here, forms) :: catches) more
       | _ -> refuse here "malformed try: expected (catch :category name body...)")
    | form :: more ->
      (match catches with [] -> split (form :: body) catches more | _ :: _ -> misplaced form) in
  let body, catches, finally = split [] [] forms in
  let body = block (in_order (analyze e inside at) body) in
  let clause (only, name, here, forms) =
    let vars = frame.vars and next = frame.next in
    let slot = slot frame name in
    let handler = nested e (fun () -> sequence e inside here forms) in
    frame.vars <- vars;
    frame.next <- next;
    { only; slot; handler } in
  let clauses = Array.of_list (in_order clause catches) in
  let finally =
    Option.map (fun (here, forms) -> nested e (fun () -> sequence e inside here forms)) finally in
  Try (body, clauses, finally)

(* The interface *)

let error ~category ?(data = V.Map.empty) ?cause message =
  let n = String.length category in
  let category =
    match String.index_opt category '/' with
    | Some i when i > 0 && i < n - 1 ->
      { V.namespace = Some (String.sub category 0 i); name = String.sub category (i + 1) (n - i - 1) }
    | Some _ | None -> { V.namespace = None; name = category } in
  { V.message; data; category; location = None; trace = []; cause }

let native ~name f = V.Function (V.Function.make ~name:(Some name) (Native f))

(* A valid name is one that the reader gives back as a symbol without namespace. *)
let refer e name value =
  let valid =
    match Sexp_reader.all e.budget Sexp_reader.Data ~source:"" name with
    | [ _, V.Symbol ({ V.namespace = None; name = read }, _) ] -> String.equal read name
    | _ -> false
    | exception Sexp_reader.Error _ -> false in
  if (not valid) || reserved name || generated name || Hashtbl.mem e.names name then
    invalid_arg ("Sexp_eval.refer: " ^ name);
  Hashtbl.replace e.names name
    { symbol = name; origin = None; settled = true; content = Some value; meta = None }

(* A native that calls back is one more evaluation in progress. *)
let apply e f args =
  let b = e.budget and saved = e.trace in
  B.enter b;
  match
    let n = List.fold_left (fun n _ -> B.tick b; n + 1) 0 args in
    finish e (ready e None f n args)
  with
  | v -> B.leave b; v
  | exception x ->
    B.leave b;
    e.trace <- saved;
    raise x

(* A top-level [do] is a sequence of top-level forms: each is analyzed once those before it
   have run. *)
let rec eval_top e at form =
  match form with
  | V.List (V.Symbol ({ V.namespace = None; name = "do" }, _) :: forms, a) ->
    let at = place a at in
    nested e (fun () -> List.fold_left (fun _ form -> eval_top e at form) V.Nil forms)
  | _ ->
    let frame = { vars = []; next = 0; size = 0; closure = None } in
    let node = analyze e { frame; tail = false; last = false; target = Nowhere; top = true } at form in
    exec e (Array.make frame.size V.Nil) [||] node

let eval e (at, form) = eval_top e at form

type definition = {
  name : string;
  metadata : V.map option;
  value : V.t option;
  defined_at : V.location;
}

let describe g =
  Option.map (fun defined_at -> { name = g.symbol; metadata = g.meta; value = g.content; defined_at })
    g.origin

let definitions e = List.rev (List.filter_map describe e.defined)
let definition e name = Option.bind (Hashtbl.find_opt e.names name) describe

type outcome =
  | Value of V.t
  | Error of V.error
  | Cancelled
  | Limit of B.kind
  | Reader_refusal of Sexp_reader.error
  | Analysis_refusal of refusal

let run e ~source bytes =
  match
    let reader = Sexp_reader.start e.budget Sexp_reader.Code ~source bytes in
    let rec go last = match Sexp_reader.next reader with None -> last | Some form -> go (eval e form) in
    go V.Nil
  with
  | v -> Value v
  | exception Raised err -> Error err
  | exception B.Cancelled -> Cancelled
  | exception B.Exhausted kind -> Limit kind
  | exception Sexp_reader.Error refusal -> Reader_refusal refusal
  | exception Refused refusal -> Analysis_refusal refusal
