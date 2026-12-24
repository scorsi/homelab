module B = Sexp_budget
module V = Sexp_value
module M = Sexp_module
module Names = Map.Make (String)
module Counts = Set.Make (Int)

module Categories = Set.Make (struct
  type t = V.name option

  let compare = compare
end)

type refusal = { location : V.location; message : string; expansions : V.frame list }

exception Refused of refusal
exception Raised of V.error

(* An argument count that a native accepts. *)
type arity = Exactly of int | At_least of int

(* A name of a namespace. [home] is the namespace that qualifies it: the one that defines it,
   and for a name that the host refers into the root namespace or for a native, its own.
   [origin] is the name symbol of the [def] that describes it, absent for those. [settled] is
   true once a [def] with an init has been accepted for it, and for those: nothing may define
   it again. A macro is usable once it has its [content]. [hidden]: private to its namespace. *)
type global = {
  symbol : string;
  home : string;
  mutable origin : V.location option;
  mutable settled : bool;
  mutable macro : bool;
  mutable hidden : bool;
  mutable content : V.t option;
  mutable meta : V.map option;
}

(* Where a resolved form stands: its location and the expansions it comes from, innermost
   first. Every form of one expansion shares one list. *)
type where = { at : V.location option; chain : V.frame list }

(* The resolved tree that analysis produces and evaluation runs. A local lives in a slot of
   the frame of its function arity, or of its top-level form; a closure copies the locals it
   uses out of the enclosing frames when it is made, and reads them as [Captured]. *)
type node =
  | Const of V.t
  | Local of int
  | Captured of int
  | Global of global * where
  | If of node * node * node
  | Do of node array  (** never empty *)
  | Let of int * node array * node  (** the first slot, the inits, the body *)
  | Loop of int * node array * node
  | Recur of int * node array
  | Fn of template * node array  (** the locals to capture *)
  | Call of call
  | Throw of where * node
  | Try of node * clause array * node option
  | Def of defining
  | Vector_of of node array
  | Map_of of where * node array
  | Set_of of where * node array
  | Quasi of string array * pattern  (** the bases of its generated symbols, the template *)

and call = { site : where; head : node; arguments : node array; tail : bool }

(* [fixed] is indexed by the number of parameters. *)
and template = { named : string option; fixed : overload option array; variadic : overload option }

(* Parameters take the slots from 0; [self] is the slot of the function's own name, or -1. *)
and overload = { count : int; rest : bool; self : int; size : int; body : node }

(* [only] is the category caught, absent for [:default]. *)
and clause = { only : V.name option; slot : int; handler : node }

(* [named_at] is the name symbol, [form] the [def] list. *)
and defining = {
  target : global;
  named_at : V.location;
  form : where;
  about : (V.t * node) list;
  init : node option;
  expands : bool;
}

(* A syntax-quote template. *)
and pattern =
  | Same of V.t
  | Hole of node  (** an unquote *)
  | Named of V.name * shell
  | Fresh of int * shell  (** the generated symbol of that base *)
  | Items of kind * piece array * shell
  | Pairs of pattern array * shell  (** a map: key, value, key, value, … *)

and kind = As_list | As_vector | As_set
and piece = One of pattern | Splice of where * node

(* What a templated symbol or collection carries: the location of its template and its
   templated metadata, as the keys and values of a map. *)
and shell = { place : V.location option; notes : pattern array; spot : where }

(* The functions entered and not yet returned, the innermost first, and the expansions around
   a macro whose function runs: a tail call of that function does not replace them. [frames]
   is the trace of an error raised there, built by the first error that needs it and shared by
   the next ones: a stack entered never has an empty one. *)
type stack = Bottom | Entered of entered | Expanding of V.frame list * stack
and entered = { fn : V.func; from : where; under : stack; mutable frames : V.frame list }

(* A namespace: the root one, a module, or a native namespace of the host. [names] has its
   definitions and, in the root namespace, what the host refers into it. [refers] has the names
   it refers explicitly, and [implicit] the namespaces whose public names it refers without
   saying: sexp-lang.core, then the kernel. [reach] has the namespaces usable under their full
   names: those it requires, directly or through others; the root namespace has none, and
   uses every other namespace. [described]: what a module declares, and whether it refers
   sexp-lang.core. *)
type space = {
  ns : string;
  native : bool;
  names : (string, global) Hashtbl.t;  (** looked up, never iterated *)
  mutable defined : global list;  (** by language code, the latest first *)
  mutable generated : int;  (** the counter of generated symbols *)
  aliases : space Names.t;
  mutable refers : global Names.t;
  implicit : space list;
  reach : space Names.t option;
  described : (M.info * bool) option;
}

type t = {
  budget : B.t;
  host : M.resolver;
  root : space;
  spaces : (string, space) Hashtbl.t;  (** every namespace; looked up, never iterated *)
  mutable loaded : space list;  (** the modules, the latest first *)
  mutable current : space;  (** the namespace being evaluated *)
  mutable read : M.found list;  (** the sources, the latest first *)
  mutable loading : bool;
  mutable stack : stack;
}

(* [Native]: the counts it accepts, when it belongs to an interface. *)
type V.Function.implementation +=
  | Closure of template * V.t array
  | Native of arity list option * (t -> V.t list -> V.t)

(* A capability is an opaque value of one type, which only this module makes. *)
type resource = ..
type capability = { title : string; resource : resource; mutable revoked : bool }
type V.Opaque.payload += Held of capability

let capabilities =
  V.Opaque.kind ~name:"capability"
    ~print:(function Held c -> c.title | _ -> "")
    ~equal:(fun x y -> match x, y with Held x, Held y -> x == y | _ -> false)
    ~compare:None

let namespace e = e.root.ns
let budget e = e.budget

let nested e f =
  B.enter e.budget;
  match f () with
  | r -> B.leave e.budget; r
  | exception x -> B.leave e.budget; raise x

(* Loops over lists whose length depends on the input: each step ticks. *)

let length b l = List.fold_left (fun n _ -> B.tick b; n + 1) 0 l
let in_order b f l = List.rev (List.fold_left (fun acc x -> B.tick b; f x :: acc) [] l)

(* The images of the items by [f], a pair, as two lists. *)
let in_order2 b f l =
  let xs, ys =
    List.fold_left
      (fun (xs, ys) item -> B.tick b; let x, y = f item in x :: xs, y :: ys)
      ([], []) l in
  List.rev xs, List.rev ys

(* [l] before [under], which is shared. A long copy is reserved: three words for each item. *)
let prepend b l under =
  match l with
  | [] -> under
  | _ ->
    let n, reversed = List.fold_left (fun (n, acc) x -> B.tick b; n + 1, x :: acc) (0, []) l in
    if n > 64 then B.reserve b (float_of_int (24 * n));
    List.fold_left (fun acc x -> B.tick b; x :: acc) under reversed

let text { V.namespace; name } =
  match namespace with Some namespace -> namespace ^ "/" ^ name | None -> name

(* [BASE#N] in a namespace: what only [fresh] makes. *)
let is_generated b { V.namespace; name } =
  let n = String.length name in
  let rec digits i = B.tick b; i = n || (name.[i] >= '0' && name.[i] <= '9' && digits (i + 1)) in
  Option.is_some namespace
  && match String.rindex_opt name '#' with Some i -> i > 0 && i < n - 1 && digits (i + 1) | None -> false

(* A generated symbol belongs to the namespace being evaluated. *)
let fresh e base =
  let space = e.current in
  space.generated <- space.generated + 1;
  { V.namespace = Some space.ns; name = base ^ "#" ^ string_of_int space.generated }

(* Evaluation *)

(* What evaluating a form in tail position gives: a value, or a call left to the caller's caller
   to run, so that a tail call uses neither the native stack nor the nesting depth. *)
type progress =
  | Done of V.t
  | Enter of V.func * V.t array * overload * V.t array * where
  | Invoke of V.func * (t -> V.t list -> V.t) * V.t list * where

let nowhere = { at = None; chain = [] }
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
  | V.Opaque o -> V.Opaque.name (V.Opaque.kind_of o)

let called fn = match V.Function.name fn with Some name -> name | None -> "fn"

(* The trace is only built when an error is raised: a call costs one entry of the stack. Each
   entry is a [Call] frame, then the expansions its call form comes from. A trace may be far
   larger than the stack, since each call has its own copy of its expansions: building it is
   charged to the budget. *)
let frames b stack =
  let rec missing acc stack =
    B.tick b;
    match stack with
    | Bottom -> acc, []
    | Entered { frames = _ :: _ as frames; _ } -> acc, frames
    | Entered { under; _ } | Expanding (_, under) -> missing (stack :: acc) under in
  let entries, known = missing [] stack in
  List.fold_left
    (fun under entry ->
      B.tick b;
      match entry with
      | Entered entered ->
        let call = { V.kind = V.Call; label = called entered.fn; site = entered.from.at } in
        entered.frames <- call :: prepend b entered.from.chain under;
        entered.frames
      | Expanding (chain, _) -> prepend b chain under
      | Bottom -> under)
    known entries

let trace e w = prepend e.budget w.chain (frames e.budget e.stack)

(* The nearest form in progress: where an error that has no place of its own is located. *)
let rec nearest b = function
  | [] -> None
  | { V.site = Some _ as site; _ } :: _ -> site
  | _ :: more -> B.tick b; nearest b more

let fail e w category fmt =
  Printf.ksprintf
    (fun message ->
      let category = { V.namespace = None; name = category } and trace = trace e w in
      let location = if Option.is_some w.at then w.at else nearest e.budget trace in
      raise (Raised { V.message; data = V.Map.empty; category; location; trace; cause = None }))
    fmt

let orderable e w f =
  try f ()
  with V.Not_orderable x ->
    fail e w "not-orderable" "not orderable: %s cannot be a map key or set item"
      (Sexp_printer.to_string e.budget x)

(* The map of keys and values given in order, the set of items given in order. *)
let map_of e w items =
  let b = e.budget in
  let rec build m = function
    | k :: v :: more ->
      if orderable e w (fun () -> V.Map.mem b k m) then
        fail e w "duplicate-key" "duplicate key in a map: %s" (Sexp_printer.to_string b k);
      build (V.Map.add b k v m) more
    | _ -> m in
  build V.Map.empty items

let set_of e w items =
  let b = e.budget in
  let rec build s = function
    | x :: more ->
      if orderable e w (fun () -> V.Set.mem b x s) then
        fail e w "duplicate-key" "duplicate item in a set: %s" (Sexp_printer.to_string b x);
      build (V.Set.add b x s) more
    | [] -> s in
  build V.Set.empty items

let overload t n =
  match if n < Array.length t.fixed then t.fixed.(n) else None with
  | Some _ as fixed -> fixed
  | None -> match t.variadic with Some a when n >= a.count -> t.variadic | _ -> None

(* Whether one of the arities accepts the count [n]: a host may declare any number of them. *)
let accepted e n arities =
  List.exists
    (fun arity -> B.tick e.budget; match arity with Exactly m -> n = m | At_least m -> n >= m)
    arities

(* Check that [f] can be called with the [n] values of [args], and bind them. *)
let ready e w f n args =
  match f with
  | V.Function fn ->
    (match V.Function.implementation fn with
     | Closure (t, captured) ->
       (match overload t n with
        | None -> fail e w "arity" "wrong number of arguments (%d) passed to %s" n (called fn)
        | Some a ->
          if a.size > 64 then B.reserve e.budget (float_of_int (8 * a.size));
          let frame = Array.make a.size V.Nil in
          let rec bind i args =
            if i < a.count then (match args with x :: more -> frame.(i) <- x; bind (i + 1) more | [] -> ())
            else if a.rest then
              frame.(i) <- (match args with [] -> V.Nil | _ -> V.List (args, V.no_annotation)) in
          bind 0 args;
          if a.self >= 0 then frame.(a.self) <- f;
          Enter (fn, captured, a, frame, w))
     | Native (accepts, g) ->
       (match accepts with
        | Some arities when not (accepted e n arities) ->
          fail e w "arity" "wrong number of arguments (%d) passed to %s" n (called fn)
        | Some _ | None -> Invoke (fn, g, args, w))
     | _ -> fail e w "not-callable" "cannot call a %s" (type_name f))
  | _ -> fail e w "not-callable" "cannot call a %s" (type_name f)

type ending = Returned of V.t | Failed of exn

(* Whether a value holds a capability: in its collections at any depth, and in the data and
   the causes of its errors. Map keys and set items are orderable: they hold none. The values
   still to visit are kept in lists, so that no depth of a value uses the native stack. *)
let holds e v =
  let b = e.budget in
  let keep acc v =
    match v with V.List _ | V.Vector _ | V.Map _ | V.Error _ | V.Opaque _ -> v :: acc | _ -> acc in
  let values acc m = V.Map.fold b (fun acc _ v -> keep acc v) acc m in
  let rec visit items more =
    match items with
    | [] -> (match more with [] -> false | items :: more -> B.tick b; visit items more)
    | v :: rest ->
      B.tick b;
      match v with
      | V.Opaque o -> V.Opaque.is capabilities o || visit rest more
      | V.List (l, _) -> visit l (rest :: more)
      | V.Vector (items, _) -> visit (V.Vector.fold b keep [] items) (rest :: more)
      | V.Map (m, _) -> visit (values [] m) (rest :: more)
      | V.Error { V.data; cause; _ } ->
        let causes = match cause with Some cause -> [ V.Error cause ] | None -> [] in
        visit (values causes data) (rest :: more)
      | _ -> visit rest more in
  visit [ v ] []

(* [exec] evaluates a form for its value; [step] evaluates a form in tail position. The native
   stack that a level of depth may use is bounded, whatever the tree: every native recursion
   goes through [sub], [nested] or [apply], which count a level, and [step] calls itself in
   tail position only. *)
let rec exec e fr env node =
  B.tick e.budget;
  match node with
  | Const v -> v
  | Local i -> fr.(i)
  | Captured i -> env.(i)
  | Global (g, w) ->
    (match g.content with
     | Some v -> v
     | None -> fail e w "undefined" "%s is declared but not defined yet" g.symbol)
  | If _ | Do _ | Let _ | Loop _ -> finish e (step e fr env node node)
  | Recur _ -> invalid_arg "Sexp_eval: recur without a target"
  | Call c -> finish e (call e fr env c)
  | Fn (t, sources) ->
    let captured = Array.map (exec e fr env) sources in
    V.Function (V.Function.make ~name:t.named (Closure (t, captured)))
  | Throw (w, x) ->
    (match sub e fr env x with
     | V.Error ({ V.location = None; _ } as err) ->
       raise (Raised { err with V.location = w.at; trace = trace e w })
     | V.Error err -> raise (Raised err)
     | v -> fail e w "type" "throw expects an error, not a %s" (type_name v))
  | Try (body, clauses, finally) -> attempt e fr env body clauses finally
  | Def d ->
    let b = e.budget and g = d.target in
    let add m (k, node) =
      let v = sub e fr env node in
      V.Map.add b k v m in
    let metadata = match d.about with [] -> None | l -> Some (List.fold_left add V.Map.empty l) in
    (match d.init with
     | None -> ()
     | Some init ->
       let v = sub e fr env init in
       (match v with
        | V.Function _ -> ()
        | _ -> if d.expands then fail e d.form "type" "a macro must be a function, not a %s" (type_name v));
       if holds e v then fail e d.form "capability" "a definition cannot hold a capability";
       g.content <- Some v);
    g.meta <- metadata;
    g.origin <- Some d.named_at;
    V.Nil
  | Vector_of items ->
    let items = values e fr env items in
    V.Vector (V.Vector.of_list e.budget items, V.no_annotation)
  | Map_of (w, items) -> V.Map (map_of e w (values e fr env items), V.no_annotation)
  | Set_of (w, items) -> V.Set (set_of e w (values e fr env items), V.no_annotation)
  | Quasi (bases, pattern) ->
    let names = if bases = [||] then [||] else Array.make (Array.length bases) None in
    build e fr env bases names pattern

(* One level deeper. A leaf needs no handler: its level is left before the tick, which may
   raise a cancellation that evaluation goes on from. *)
and sub e fr env node =
  let b = e.budget in
  B.enter b;
  match node with
  | Const v -> B.leave b; B.tick b; v
  | Local i -> B.leave b; B.tick b; fr.(i)
  | Captured i -> B.leave b; B.tick b; env.(i)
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
  ready e c.site f (Array.length c.arguments) args

(* [again] is the body of the nearest [loop*] or function arity, which [recur] runs again once
   the slots are rebound. A [loop*] in tail position replaces the one around it: nothing can
   come back to that one. *)
and step e fr env again node =
  B.tick e.budget;
  match node with
  | If (test, yes, no) -> step e fr env again (if truthy (sub e fr env test) then yes else no)
  | Do nodes ->
    let last = Array.length nodes - 1 in
    for i = 0 to last - 1 do
      ignore (sub e fr env nodes.(i))
    done;
    step e fr env again nodes.(last)
  | Let (base, inits, body) -> bind e fr env base inits; step e fr env again body
  | Loop (base, inits, body) -> bind e fr env base inits; step e fr env body body
  | Recur (base, [| x |]) -> fr.(base) <- sub e fr env x; step e fr env again again
  | Recur (base, args) ->
    (* Every argument is evaluated before any slot is rebound. *)
    List.iteri (fun i v -> fr.(base + i) <- v) (values e fr env args);
    step e fr env again again
  | Call c when c.tail -> call e fr env c
  | _ -> Done (exec e fr env node)

and bind e fr env base inits =
  for i = 0 to Array.length inits - 1 do
    fr.(base + i) <- sub e fr env inits.(i)
  done

and finish e r =
  match r with
  | Done v -> v
  | Enter _ | Invoke _ ->
    let saved = e.stack in
    let v = bounce e saved r in
    e.stack <- saved;
    v

(* Run a call, then the tail calls it ends with. A closure replaces the entry of its caller, so
   that a loop of tail calls keeps one entry. A native ends the loop: it goes above the entry of
   its caller, still the latest one, so that a trace tells who called it. *)
and bounce e saved r =
  match r with
  | Done v -> v
  | Enter (fn, captured, a, frame, w) ->
    e.stack <- Entered { fn; from = w; under = saved; frames = [] };
    bounce e saved (step e frame captured a.body a.body)
  | Invoke (fn, g, args, w) ->
    let stack = Entered { fn; from = w; under = e.stack; frames = [] } in
    e.stack <- stack;
    (try g e args with
     | Raised ({ V.location = None; trace = []; _ } as err) ->
       let trace = frames e.budget stack in
       raise (Raised { err with V.location = nearest e.budget trace; trace })
     | V.Not_orderable x ->
       e.stack <- stack;
       fail e nowhere "not-orderable" "not orderable: %s" (Sexp_printer.to_string e.budget x)
     | Division_by_zero ->
       e.stack <- stack;
       fail e nowhere "arithmetic" "division by zero")

(* A cancellation is never caught: each [finally] it crosses runs, an error escaping one is
   dropped, and it goes on. A limit failure is not handled here at all. *)
and attempt e fr env body clauses finally =
  let saved = e.stack in
  let ending =
    match sub e fr env body with
    | v -> Returned v
    | exception B.Cancelled -> Failed B.Cancelled
    | exception (Raised err as x) ->
      e.stack <- saved;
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
          Returned (sub e fr env clauses.(i).handler)
        end
        else begin
          B.tick e.budget;
          find (i + 1)
        end in
      (try find 0 with (Raised _ | B.Cancelled) as x -> Failed x) in
  match finally, ending with
  | None, Returned v -> v
  | None, Failed x -> raise x
  | Some f, Returned v -> ignore (sub e fr env f); v
  | Some f, Failed x ->
    e.stack <- saved;
    (match x with
     | B.Cancelled -> (try ignore (sub e fr env f) with Raised _ -> ())
     | _ -> ignore (sub e fr env f));
    raise x

(* A new value from a template, in source order; a collection and a metadata map each count one
   level. [names] holds the generated symbols made so far by this evaluation of the
   syntax-quote. *)
and build e fr env bases names pattern =
  B.tick e.budget;
  match pattern with
  | Same v -> v
  | Hole node -> sub e fr env node
  | Named (name, shell) -> V.Symbol (name, dress e fr env bases names shell)
  | Fresh (i, shell) ->
    let annotation = dress e fr env bases names shell in
    let name =
      match names.(i) with
      | Some name -> name
      | None ->
        let name = fresh e bases.(i) in
        names.(i) <- Some name;
        name in
    V.Symbol (name, annotation)
  | Items (kind, pieces, shell) ->
    nested e (fun () -> build_items e fr env bases names kind pieces shell)
  | Pairs (parts, shell) ->
    nested e (fun () ->
      let annotation = dress e fr env bases names shell in
      let items = in_turn e fr env bases names parts in
      V.Map (map_of e shell.spot items, { annotation with V.literal = Some items }))

and build_items e fr env bases names kind pieces shell =
  let b = e.budget in
  let annotation = dress e fr env bases names shell in
  let acc = ref [] in
  let add x = B.tick b; acc := x :: !acc in
  for i = 0 to Array.length pieces - 1 do
    match pieces.(i) with
    | One p -> add (build e fr env bases names p)
    | Splice (w, node) ->
      (match sub e fr env node with
       | V.Nil -> ()
       | V.List (l, _) -> List.iter add l
       | V.Vector (v, _) -> V.Vector.fold b (fun () x -> add x) () v
       | v -> fail e w "type" "unquote-splicing needs a list or a vector, not a %s" (type_name v))
  done;
  let items = List.rev !acc in
  match kind with
  | As_list -> V.List (items, annotation)
  | As_vector -> V.Vector (V.Vector.of_list b items, annotation)
  | As_set -> V.Set (set_of e shell.spot items, { annotation with V.literal = Some items })

and in_turn e fr env bases names parts =
  let acc = ref [] in
  for i = 0 to Array.length parts - 1 do
    acc := build e fr env bases names parts.(i) :: !acc
  done;
  List.rev !acc

and dress e fr env bases names shell =
  let metadata =
    if shell.notes = [||] then None
    else
      Some (nested e (fun () -> map_of e shell.spot (in_turn e fr env bases names shell.notes))) in
  { V.location = shell.place; metadata; literal = None }

(* Analysis *)

(* The slots of one function arity or top-level form. [closure] is the function the frame
   belongs to: it records what that function captures from the frame around it. [itself]: the
   slot of the own name of that function, and the counts that all its arities accept. *)
type frame = {
  mutable vars : int Names.t;  (** the slot of each visible name *)
  mutable next : int;
  mutable size : int;
  mutable itself : (int * arity list) option;
  closure : capture option;
}

and capture = {
  outer : frame;
  mutable seen : int Names.t;
  mutable sources : node list;  (** the latest first *)
  mutable captured : int;
}

(* The bases of the [x#] symbols of one syntax-quote, each with its index. *)
type bases = { mutable indices : int Names.t; mutable latest : string list; mutable number : int }

type target = Nowhere | Across_try | Slots of int * int

(* [tail]: in tail position of the function, where a call replaces its caller. [last]: in
   tail position of [target], the nearest [loop*] or function arity. [top]: the top-level
   form itself. [chain]: the expansions the form comes from. *)
type context = {
  frame : frame;
  tail : bool;
  last : bool;
  target : target;
  top : bool;
  chain : V.frame list;
}

let refuse ctx at fmt =
  Printf.ksprintf
    (fun message -> raise (Refused { location = at; message; expansions = ctx.chain }))
    fmt

(* Where a form is: a form without location is at the macro call whose expansion it is in,
   else where the form around it is. *)
let place ctx (a : V.annotation) at =
  match a.location, ctx.chain with
  | Some at, _ | None, { V.site = Some at; _ } :: _ -> at
  | None, _ -> at

let spot ctx at = { at = Some at; chain = ctx.chain }

let unchanged e forms forms' =
  List.for_all2 (fun form form' -> B.tick e.budget; form == form') forms forms'

let reserved = function
  | "quote" | "if" | "do" | "def" | "let*" | "fn*" | "loop*" | "recur" | "throw" | "try" | "catch"
  | "finally" | "ns" | "syntax-quote" | "unquote" | "unquote-splicing" | "fn-shorthand" -> true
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
  | "&form" | "&env" -> Some "a macro receives only its argument forms"
  | _ -> None

(* [x#], the notation of a generated symbol inside syntax-quote. *)
let pending name = String.ends_with ~suffix:"#" name

(* A name without namespace about to be defined or bound. *)
let bindable ctx at name =
  if pending name then refuse ctx at "%s is only valid inside syntax-quote" name;
  if reserved name then refuse ctx at "%s is a special form and cannot be defined or bound" name

(* What a binding form binds: a symbol without namespace or a generated symbol. Locals are
   known by the text of their symbol. *)
let binder e ctx at form =
  match form with
  | V.Symbol ({ V.namespace = None; name }, a) -> bindable ctx (place ctx a at) name; Some name
  | V.Symbol (name, _) when is_generated e.budget name -> Some (text name)
  | _ -> None

let slot frame name =
  let s = frame.next in
  frame.next <- s + 1;
  if frame.next > frame.size then frame.size <- frame.next;
  frame.vars <- Names.add name s frame.vars;
  s

(* Where a name is read in a frame. Each function between that frame and the one that binds the
   name captures it, the outermost first. *)
let local e frame name =
  let capture source c =
    B.tick e.budget;
    let i = c.captured in
    c.captured <- i + 1;
    c.seen <- Names.add name i c.seen;
    c.sources <- source :: c.sources;
    Captured i in
  let rec look crossed frame =
    B.tick e.budget;
    match Names.find_opt name frame.vars with
    | Some s -> Some (List.fold_left capture (Local s) crossed)
    | None ->
      match frame.closure with
      | None -> None
      | Some c ->
        match Names.find_opt name c.seen with
        | Some i -> Some (List.fold_left capture (Captured i) crossed)
        | None -> look (c :: crossed) c.outer in
  look [] frame

(* The counts accepted by the function whose own name a local is; none for any other local. *)
let rec own_arities e frame name =
  B.tick e.budget;
  match Names.find_opt name frame.vars, frame.itself, frame.closure with
  | Some s, Some (own, arities), _ when s = own -> Some arities
  | Some _, _, _ | None, _, None -> None
  | None, _, Some c -> own_arities e c.outer name

(* A public definition of a namespace. *)
let public name space =
  match Hashtbl.find_opt space.names name with
  | Some { hidden = false; _ } as found -> found
  | Some _ | None -> None

(* The home of a name that a namespace refers: explicitly, implicitly, or from the host. *)
let referred space name =
  match Hashtbl.find_opt space.names name with
  | Some g -> if String.equal g.home space.ns then None else Some g.home
  | None ->
    match Names.find_opt name space.refers with
    | Some g -> Some g.home
    | None -> Option.map (fun g -> g.home) (List.find_map (public name) space.implicit)

(* What a symbol names in the namespace being evaluated, locals apart. Without namespace: a
   definition of the namespace, a name it refers, a public name of those it refers implicitly.
   Qualified: by the namespace's own name, by the home of a name that the host refers, by the
   full name of a namespace within reach, or by an alias; the name is then a definition of that
   namespace, public unless it is this one. The full name of a namespace that exists, even out
   of reach, is never an alias: no module can change what an expansion names. *)
let global e ctx at { V.namespace; name } =
  let here = e.current in
  let defined space =
    match Hashtbl.find_opt space.names name with
    | Some { hidden = true; _ } when space != here -> refuse ctx at "%s is private to %s" name space.ns
    | Some g when String.equal g.home space.ns -> Some g
    | Some _ | None -> None in
  match namespace with
  | None ->
    (match Hashtbl.find_opt here.names name with
     | Some _ as own -> own
     | None ->
       match Names.find_opt name here.refers with
       | Some _ as referred -> referred
       | None -> List.find_map (public name) here.implicit)
  | Some qualifier ->
    let alias =
      if Hashtbl.mem e.spaces qualifier then None else Names.find_opt qualifier here.aliases in
    match alias with
    | Some space -> defined space
    | None ->
      if String.equal qualifier here.ns then defined here
      else
        match Hashtbl.find_opt here.names name with
        | Some g when String.equal g.home qualifier -> Some g
        | Some _ | None ->
          let space =
            match here.reach with
            | Some reach -> Names.find_opt qualifier reach
            | None -> Hashtbl.find_opt e.spaces qualifier in
          Option.bind space defined

let ampersand = function V.Symbol ({ V.namespace = None; name = "&" }, _) -> true | _ -> false

(* How many parameters come before the [&], and whether there is one. *)
let shape e params =
  let rec go n = function
    | [] -> n, false
    | form :: more -> B.tick e.budget; if ampersand form then n, true else go (n + 1) more in
  go 0 params

(* The fixed parameters and the rest parameter of the [fn*] at [at]. *)
let parameters e ctx at params =
  let parameter seen form =
    match binder e ctx at form with
    | Some name ->
      if Names.mem name seen then
        refuse ctx (place ctx (V.annotation form) at) "malformed fn*: duplicate parameter %s" name;
      name
    | None ->
      refuse ctx (place ctx (V.annotation form) at)
        "malformed fn*: a parameter must be a symbol without namespace" in
  (* [seen] has the names of [acc], the latest first. *)
  let rec go seen acc = function
    | [] -> List.rev acc, None
    | V.Symbol ({ V.namespace = None; name = "&" }, a) :: more ->
      (match more with
       | [ last ] when not (ampersand last) -> List.rev acc, Some (parameter seen last)
       | _ ->
         refuse ctx (place ctx a at) "malformed fn*: & must be followed by exactly one parameter, the last")
    | form :: more ->
      B.tick e.budget;
      let name = parameter seen form in
      go (Names.add name () seen) (name :: acc) more in
  go Names.empty [] params

(* [%] and [%1] to [%20]: the position of a parameter of a function shorthand. *)
let positional name =
  let n = String.length name in
  let digit i = name.[i] >= '0' && name.[i] <= '9' in
  if name = "%" then Some 1
  else if n < 2 || n > 3 || name.[0] <> '%' || name.[1] = '0' || not (digit 1 && digit (n - 1)) then None
  else
    let i = int_of_string (String.sub name 1 (n - 1)) in
    if i <= 20 then Some i else None

(* The forms of a map or set literal: in source order when it was read. *)
let pairs e m (a : V.annotation) =
  match a.literal with
  | Some forms -> forms
  | None -> List.rev (V.Map.fold e.budget (fun acc k v -> v :: k :: acc) [] m)

let members e s (a : V.annotation) =
  match a.literal with Some forms -> forms | None -> V.Set.elements e.budget s

(* The highest [%N] written in the body of a function shorthand, at any depth, and whether [%&]
   is. *)
let rec positions e ((highest, rest) as found) form =
  B.tick e.budget;
  let all forms = nested e (fun () -> List.fold_left (positions e) found forms) in
  match form with
  | V.Symbol ({ V.namespace = None; name = "%&" }, _) -> highest, true
  | V.Symbol ({ V.namespace = None; name }, _) ->
    (match positional name with Some i -> Int.max highest i, rest | None -> found)
  | V.List (l, _) -> all l
  | V.Vector (v, _) -> all (V.Vector.to_list e.budget v)
  | V.Map (m, a) -> all (pairs e m a)
  | V.Set (s, a) -> all (members e s a)
  | _ -> found

(* An expansion is code: no function, error or opaque value at any depth, metadata included. *)
let rec code e complain form =
  B.tick e.budget;
  let all forms = nested e (fun () -> List.iter (code e complain) forms) in
  (match (V.annotation form).V.metadata with
   | Some m -> all (pairs e m V.no_annotation)
   | None -> ());
  match form with
  | V.Function _ | V.Error _ | V.Opaque _ -> complain (type_name form)
  | V.List (l, _) -> all l
  | V.Vector (v, _) -> all (V.Vector.to_list e.budget v)
  | V.Map (m, a) -> all (pairs e m a)
  | V.Set (s, a) -> all (members e s a)
  | _ -> ()

let block = function [] -> Const V.Nil | [ node ] -> node | nodes -> Do (Array.of_list nodes)

(* The macro that the head of a list names, with its function: a local hides it. *)
let expander e ctx at name =
  let hidden = Option.is_none name.V.namespace && Option.is_some (local e ctx.frame name.V.name) in
  match if hidden then None else global e ctx at name with
  | Some ({ macro = true; _ } as g) ->
    (match g.content with
     | Some f -> Some (g, f)
     | None -> refuse ctx at "macro %s is used before its definition" g.symbol)
  | Some _ | None -> None

(* Call the function of a macro on the argument forms of the call at [at]. The context of
   the result has one more expansion. *)
let expand e ctx at (g, f) args =
  let chain = { V.kind = V.Expansion; label = g.symbol; site = Some at } :: ctx.chain in
  let saved = e.stack in
  e.stack <- Expanding (chain, saved);
  let n = length e.budget args in
  let result = finish e (ready e { at = Some at; chain = [] } f n args) in
  e.stack <- saved;
  code e (fun kind -> refuse ctx at "the expansion of %s contains a value that is not code: %s" g.symbol kind) result;
  { ctx with chain }, result

(* Check the count of arguments of the call at [at] when its head, resolved to [node], is a symbol
   whose function is known: a definition or a native that has its value, or the own name of a
   function around the call. A value already there is final, so the call would enter that function. *)
let check_count e ctx at head node args =
  let known =
    match head, node with
    | V.Symbol (name, _), Const (V.Function fn) ->
      (match V.Function.implementation fn with
       | Closure (t, _) -> Some (name.V.name, fun n -> Option.is_some (overload t n))
       | Native (Some arities, _) -> Some (name.V.name, fun n -> accepted e n arities)
       | _ -> None)
    | V.Symbol (name, _), (Local _ | Captured _) ->
      let symbol = text name in
      Option.map (fun arities -> symbol, fun n -> accepted e n arities) (own_arities e ctx.frame symbol)
    | _ -> None in
  match known with
  | None -> ()
  | Some (name, takes) ->
    let n = length e.budget args in
    if not (takes n) then refuse ctx at "wrong number of arguments (%d) passed to %s" n name

(* Analysis gives the resolved tree of a form and its expansion: the form in which every macro
   call is replaced by what was analyzed in its place. Of several refusals, the one reported
   is that of the first form met depth-first, from left to right: a special form checks its
   own shape, then its parts are analyzed in order; a call resolves its head, then checks its
   count, then its arguments are analyzed. *)
let rec analyze e ctx at form =
  B.tick e.budget;
  let inner = { ctx with tail = false; last = false; top = false } in
  match form with
  | V.Symbol (name, a) -> resolve e ctx (place ctx a at) name, form
  | V.List ([], _) -> Const form, form
  | V.List (head :: args, a) ->
    let at = place ctx a at in
    let relist forms = if unchanged e args forms then form else V.List (head :: forms, a) in
    nested e (fun () ->
      match head with
      | V.Symbol ({ V.namespace = None; name }, a) when reserved name ->
        (match name, args with
         | "quote", [ x ] -> Const x, form
         | "quote", _ -> refuse ctx at "malformed quote: expected (quote form)"
         | "if", test :: yes :: ([] | [ _ ] as no) ->
           let branch = { ctx with top = false } in
           let test, test' = analyze e inner at test in
           let yes, yes' = analyze e branch at yes in
           let no, no' =
             match no with
             | [ no ] ->
               let no, no' = analyze e branch at no in
               no, [ no' ]
             | _ -> Const V.Nil, [] in
           If (test, yes, no), relist (test' :: yes' :: no')
         | "if", _ -> refuse ctx at "malformed if: expected (if test then) or (if test then else)"
         | "do", _ ->
           let node, forms = sequence e ctx at args in
           node, relist forms
         | "def", _ ->
           let node, forms = define e ctx at args in
           node, relist forms
         | ("let*" | "loop*"), _ ->
           let node, forms = binding e ctx at name args in
           node, relist forms
         | "fn*", _ ->
           let node, forms = closure e ctx at args in
           node, relist forms
         | "recur", _ ->
           (match ctx.target with
            | Nowhere -> refuse ctx at "recur has no enclosing loop* or function"
            | Across_try -> refuse ctx at "recur cannot cross try"
            | Slots (base, n) ->
              if not ctx.last then refuse ctx at "recur must be in tail position";
              let m = length e.budget args in
              if m <> n then refuse ctx at "recur takes %d arguments here, not %d" n m;
              let nodes, forms = several e inner at args in
              Recur (base, nodes), relist forms)
         | "throw", [ x ] ->
           let node, x' = analyze e inner at x in
           Throw (spot ctx at, node), relist [ x' ]
         | "throw", _ -> refuse ctx at "malformed throw: expected (throw error)"
         | "try", _ ->
           let node, forms = protect e ctx at args in
           node, relist forms
         | ("catch" | "finally"), _ -> refuse ctx at "%s is only allowed inside try" name
         | "syntax-quote", [ template ] ->
           let bases = { indices = Names.empty; latest = []; number = 0 } in
           let pattern, template' = pattern e ctx bases ~shorthand:false at template in
           Quasi (Array.of_list (List.rev bases.latest), pattern), relist [ template' ]
         | "fn-shorthand", [ body ] ->
           let node, body' = shorthand e ctx at body in
           node, relist [ body' ]
         | ("syntax-quote" | "fn-shorthand"), _ ->
           refuse ctx at "malformed %s: expected (%s form)" name name
         | ("unquote" | "unquote-splicing"), _ -> refuse ctx at "%s is only valid inside syntax-quote" name
         | "ns", _ -> refuse ctx at "ns is only allowed as the first form of a module"
         | _ -> refuse ctx (place ctx a at) "unresolved symbol: %s" name)
      | _ ->
        let macro =
          match head with V.Symbol (name, a) -> expander e ctx (place ctx a at) name | _ -> None in
        match macro with
        | Some macro ->
          let ctx, result = expand e ctx at macro args in
          analyze e ctx at result
        | None ->
          let node, head' = analyze e inner at head in
          check_count e ctx at head node args;
          let arguments, forms = several e inner at args in
          let form = if head' == head && unchanged e args forms then form else V.List (head' :: forms, a) in
          Call { site = spot ctx at; head = node; arguments; tail = ctx.tail }, form)
  | V.Vector (v, a) ->
    let at = place ctx a at and items = V.Vector.to_list e.budget v in
    let nodes, forms = nested e (fun () -> several e inner at items) in
    let form = if unchanged e items forms then form else V.Vector (V.Vector.of_list e.budget forms, a) in
    Vector_of nodes, form
  | V.Map (m, a) ->
    let at = place ctx a at in
    let items = pairs e m a in
    let nodes, forms = nested e (fun () -> several e inner at items) in
    Map_of (spot ctx at, nodes), remap e form a items forms
  | V.Set (s, a) ->
    let at = place ctx a at and items = members e s a in
    let nodes, forms = nested e (fun () -> several e inner at items) in
    Set_of (spot ctx at, nodes), reset e form a items forms
  | V.Nil | V.Bool _ | V.Number _ | V.String _ | V.Keyword _ | V.Function _ | V.Error _ | V.Opaque _ ->
    Const form, form

(* The expansion of a map or set literal. When its expanded forms cannot be the keys or items
   of one (two are equal, or one is not orderable), the literal is left as written. *)
and remap e form a items forms =
  if unchanged e items forms then form
  else
    let b = e.budget in
    let rec build m = function
      | k :: v :: more ->
        let m' = V.Map.add b k v m in
        if V.Map.cardinal m' = V.Map.cardinal m then None else build m' more
      | _ -> Some m in
    match build V.Map.empty forms with
    | Some m -> V.Map (m, { a with V.literal = Some forms })
    | None | (exception V.Not_orderable _) -> form

and reset e form a items forms =
  if unchanged e items forms then form
  else
    let b = e.budget in
    let rec build s = function
      | x :: more ->
        let s' = V.Set.add b x s in
        if V.Set.cardinal s' = V.Set.cardinal s then None else build s' more
      | [] -> Some s in
    match build V.Set.empty forms with
    | Some s -> V.Set (s, { a with V.literal = Some forms })
    | None | (exception V.Not_orderable _) -> form

(* Forms in order: their nodes and their expansions. *)
and several e ctx at forms =
  let nodes, forms = in_order2 e.budget (analyze e ctx at) forms in
  Array.of_list nodes, forms

(* A local, else what the symbol names in the namespace; a generated symbol, a local only. A
   value already there is final: a name is defined once. *)
and resolve e ctx at name =
  let symbol = text name in
  if is_generated e.budget name then
    match local e ctx.frame symbol with
    | Some node -> node
    | None -> refuse ctx at "unresolved symbol: %s" symbol
  else begin
    if pending name.V.name then refuse ctx at "%s is only valid inside syntax-quote" symbol;
    let plain = Option.is_none name.V.namespace in
    if plain && reserved symbol then
      refuse ctx at "%s is a special form and cannot be used as a value" symbol;
    let known =
      match if plain then local e ctx.frame symbol else None with
      | Some _ as node -> node
      | None ->
        match global e ctx at name with
        | Some { macro = true; symbol = macro; _ } ->
          refuse ctx at "%s is a macro and cannot be used as a value" macro
        | Some { content = Some v; _ } -> Some (Const v)
        | Some g -> Some (Global (g, spot ctx at))
        | None -> None in
    match known, difference symbol with
    | Some node, _ -> node
    | None, Some reason -> refuse ctx at "%s is not supported: %s" symbol reason
    | None, None -> refuse ctx at "unresolved symbol: %s" symbol
  end

(* The forms of a body: only the last one stays in tail position. *)
and sequence e ctx at forms =
  let ctx = { ctx with top = false } in
  let rec go nodes forms' = function
    | [] -> block (List.rev nodes), List.rev forms'
    | form :: more ->
      let ctx = match more with [] -> ctx | _ :: _ -> { ctx with tail = false; last = false } in
      let node, form' = analyze e ctx at form in
      go (node :: nodes) (form' :: forms') more in
  go [] [] forms

(* The name exists from here on, so that its init may refer to it; a refused form leaves
   the namespace as it found it. *)
and define e ctx at args =
  if not ctx.top then refuse ctx at "def is only allowed at top level";
  let name, init =
    match args with
    | [ name ] -> name, None
    | [ name; init ] -> name, Some init
    | _ -> refuse ctx at "malformed def: expected (def name) or (def name init)" in
  let symbol, origin, metadata =
    match name with
    | V.Symbol ({ V.namespace = None; name = symbol }, a) -> symbol, place ctx a at, a.V.metadata
    | V.Symbol (generated, a) when is_generated e.budget generated ->
      refuse ctx (place ctx a at) "a generated symbol cannot be defined"
    | _ ->
      refuse ctx (place ctx (V.annotation name) at)
        "malformed def: the name must be a symbol without namespace"
  in
  bindable ctx origin symbol;
  (* What the name states about itself, as it was read. *)
  let states key =
    match Option.bind metadata (V.Map.find e.budget (V.Keyword { V.namespace = None; name = key })) with
    | None -> false
    | Some (V.Bool stated) -> stated
    | Some _ -> refuse ctx origin "malformed def: :%s must be true or false" key in
  let expands = states "macro" in
  let hidden = states "private" in
  let space = e.current in
  (match referred space symbol with
   | Some home -> refuse ctx origin "%s is already referred from %s in this namespace" symbol home
   | None -> ());
  let declared = Hashtbl.find_opt space.names symbol in
  (match declared with
   | Some { settled = false; _ } when Option.is_none init ->
     refuse ctx origin "%s is already declared in this namespace" symbol
   | Some { settled = true; _ } -> refuse ctx origin "%s is already defined in this namespace" symbol
   | Some { macro; _ } when macro <> expands ->
     refuse ctx origin "%s is declared and defined with different :macro values" symbol
   | Some g when g.hidden <> hidden ->
     refuse ctx origin "%s is declared and defined with different :private values" symbol
   | Some _ | None -> ());
  let g =
    match declared with
    | Some g -> g
    | None ->
      let g =
        { symbol; home = space.ns; origin = Some origin; settled = false; macro = false; hidden = false;
          content = None; meta = None } in
      Hashtbl.replace space.names symbol g;
      space.defined <- g :: space.defined;
      g in
  g.settled <- Option.is_some init;
  g.macro <- expands;
  g.hidden <- hidden;
  let inner = { ctx with tail = false; last = false; top = false } in
  match
    let entries = match metadata with Some m -> V.Map.bindings e.budget m | None -> [] in
    let about = in_order e.budget (fun (k, v) -> k, fst (analyze e inner at v)) entries in
    let init = Option.map (analyze e inner at) init in
    let form = spot ctx at and node = Option.map fst init in
    ( Def { target = g; named_at = origin; form; about; init = node; expands },
      name :: Option.to_list (Option.map snd init) )
  with
  | result -> result
  | exception x ->
    g.settled <- false;
    if Option.is_none declared then begin
      Hashtbl.remove space.names symbol;
      (* It is the latest one, unless the host defined others meanwhile. *)
      let rec without = function
        | [] -> []
        | other :: more -> if other == g then more else other :: without more in
      space.defined <- without space.defined
    end;
    raise x

and binding e ctx at form args =
  match args with
  | V.Vector (v, a) :: body ->
    let within = place ctx a at and frame = ctx.frame in
    let pairs = V.Vector.to_list e.budget v in
    if length e.budget pairs land 1 = 1 then
      refuse ctx within "malformed %s: bindings need an even number of forms" form;
    let rec names acc = function
      | name :: init :: more ->
        B.tick e.budget;
        (match binder e ctx at name with
         | Some key -> names ((name, key, init) :: acc) more
         | None ->
           refuse ctx (place ctx (V.annotation name) at)
             "malformed %s: a binding name must be a symbol without namespace" form)
      | _ -> List.rev acc in
    let pairs = names [] pairs in
    let vars = frame.vars and base = frame.next in
    let inner = { ctx with tail = false; last = false; top = false } in
    let init (name, key, form) =
      let node, form' = analyze e inner within form in
      ignore (slot frame key);
      node, (name, form') in
    let nodes, forms' = nested e (fun () -> in_order2 e.budget init pairs) in
    let nodes = Array.of_list nodes in
    let forms' =
      List.fold_left (fun acc (name, form') -> B.tick e.budget; form' :: name :: acc) [] forms' in
    let bindings = V.Vector (V.Vector.of_list e.budget (List.rev forms'), a) in
    let node, forms =
      if form = "loop*" then
        let target = Slots (base, Array.length nodes) in
        let body, forms = sequence e { ctx with last = true; target } at body in
        Loop (base, nodes, body), forms
      else
        let body, forms = sequence e ctx at body in
        Let (base, nodes, body), forms in
    frame.vars <- vars;
    frame.next <- base;
    node, bindings :: forms
  | _ -> refuse ctx at "malformed %s: expected (%s [name init ...] body...)" form form

and closure e ctx at forms =
  let malformed () =
    refuse ctx at
      "malformed fn*: expected (fn* name? [param...] body...) or (fn* name? ([param...] body...)...)" in
  let name, forms =
    match forms with
    | (V.Symbol (self, a) as form) :: more ->
      if Option.is_some self.V.namespace && not (is_generated e.budget self) then malformed ();
      Some (form, self, place ctx a at), more
    | _ -> None, forms in
  (* Each arity: how to write it again, its own place, its parameters, their shape, its body. *)
  let arity again own params body =
    let params = V.Vector.to_list e.budget params in
    again, own, params, shape e params, body in
  let arities =
    match forms with
    | (V.Vector (params, _) as vector) :: body -> [ arity (fun body -> vector :: body) None params body ]
    | V.List (V.Vector _ :: _, _) :: _ ->
      in_order e.budget
        (function
          | V.List ((V.Vector (params, _) as vector) :: body, a) ->
            arity (fun body -> [ V.List (vector :: body, a) ]) (Some (place ctx a at)) params body
          | _ -> malformed ())
        forms
    | _ -> malformed () in
  let named =
    Option.map
      (fun (_, self, at) ->
        if Option.is_none self.V.namespace then bindable ctx at self.V.name;
        text self)
      name in
  let most =
    List.fold_left
      (fun most (_, _, _, (n, variadic), _) ->
        B.tick e.budget;
        if variadic && most = max_int then n else most)
      max_int arities in
  (* Every arity is checked, from left to right, before any body is analyzed. *)
  let rec check counts variadic acc = function
    | [] -> List.rev acc
    | (again, own, params, (n, rest), body) :: more ->
      B.tick e.budget;
      let here = Option.value own ~default:at in
      if rest && variadic then refuse ctx here "malformed fn*: more than one variadic arity";
      if (not rest) && Counts.mem n counts then
        refuse ctx here "malformed fn*: two arities take %d parameters" n;
      if (not rest) && n > most then
        refuse ctx here "malformed fn*: a fixed arity takes more parameters than the variadic arity";
      let fixed, last = parameters e ctx at params in
      let counts = if rest then counts else Counts.add n counts in
      check counts (variadic || rest) ((again, own, here, fixed, last, body) :: acc) more in
  let counts =
    in_order e.budget (fun (_, _, _, (n, rest), _) -> if rest then At_least n else Exactly n) arities in
  let arities = check Counts.empty false [] arities in
  let capture = { outer = ctx.frame; seen = Names.empty; sources = []; captured = 0 } in
  let build (again, own, here, fixed, last, body) =
    let frame = { vars = Names.empty; next = 0; size = 0; itself = None; closure = Some capture } in
    List.iter (fun name -> B.tick e.budget; ignore (slot frame name)) fixed;
    let count = frame.next in
    Option.iter (fun name -> ignore (slot frame name)) last;
    let total = frame.next in
    (* The function's own name is looked up last: a parameter of that name hides it. *)
    let self =
      match named with
      | None -> -1
      | Some name ->
        let vars = frame.vars in
        let s = slot frame name in
        if Names.mem name vars then frame.vars <- vars;
        frame.itself <- Some (s, counts);
        s in
    let ctx = { ctx with frame; tail = true; last = true; target = Slots (0, total); top = false } in
    let body, forms =
      if Option.is_some own then nested e (fun () -> sequence e ctx here body)
      else sequence e ctx here body in
    { count; rest = Option.is_some last; self; size = frame.size; body }, again forms in
  let arities, forms = in_order2 e.budget build arities in
  let forms = List.fold_left (fun under l -> prepend e.budget l under) [] (List.rev forms) in
  let widest =
    List.fold_left
      (fun most a -> B.tick e.budget; if a.rest then most else Int.max most a.count) (-1) arities in
  let fixed = Array.make (widest + 1) None in
  let variadic =
    List.fold_left
      (fun variadic a ->
        B.tick e.budget;
        if a.rest then Some a else (fixed.(a.count) <- Some a; variadic))
      None arities in
  let node = Fn ({ named; fixed; variadic }, Array.of_list (List.rev capture.sources)) in
  node, (match name with Some (form, _, _) -> form :: forms | None -> forms)

(* A function of the parameters [%1] to [%N], N the highest written, and of the rest
   parameter [%&] when it is written; [%] is [%1]. *)
and shorthand e ctx at body =
  let count, rest = positions e (0, false) body in
  let capture = { outer = ctx.frame; seen = Names.empty; sources = []; captured = 0 } in
  let frame = { vars = Names.empty; next = 0; size = 0; itself = None; closure = Some capture } in
  for i = 1 to count do
    ignore (slot frame ("%" ^ string_of_int i))
  done;
  if count > 0 then frame.vars <- Names.add "%" 0 frame.vars;
  if rest then ignore (slot frame "%&");
  let target = Slots (0, frame.next) in
  let node, body' = analyze e { ctx with frame; tail = true; last = true; target; top = false } at body in
  let arity = { count; rest; self = -1; size = frame.size; body = node } in
  let fixed = if rest then [||] else Array.make (count + 1) None in
  if not rest then fixed.(count) <- Some arity;
  let variadic = if rest then Some arity else None in
  Fn ({ named = None; fixed; variadic }, Array.of_list (List.rev capture.sources)), body'

(* Body forms, then [catch] clauses, then at most one [finally], the last form: the whole
   shape is checked, from left to right, before any part is analyzed. *)
and protect e ctx at forms =
  let frame = ctx.frame in
  let target = match ctx.target with Nowhere -> Nowhere | Across_try | Slots _ -> Across_try in
  let inside = { ctx with tail = false; last = false; target; top = false } in
  let misplaced form =
    refuse ctx (place ctx (V.annotation form) at)
      "malformed try: catch and finally clauses come last, and finally once, at the end" in
  (* [caught] has the categories of [catches]. *)
  let rec split caught body catches forms =
    B.tick e.budget;
    match forms with
    | [] -> List.rev body, List.rev catches, None
    | V.List ((V.Symbol ({ V.namespace = None; name = "finally" }, _) as head) :: forms, a) :: more ->
      (match more with
       | [] -> List.rev body, List.rev catches, Some (head, a, forms)
       | form :: _ -> misplaced form)
    | (V.List (V.Symbol ({ V.namespace = None; name = "catch" }, _) :: clause, a) as form) :: more ->
      let here = place ctx a at in
      let malformed () = refuse ctx here "malformed try: expected (catch :category name body...)" in
      (match clause with
       | V.Keyword category :: (V.Symbol (bound, _) as name) :: forms
         when Option.is_none bound.V.namespace || is_generated e.budget bound ->
         let only = if category = { V.namespace = None; name = "default" } then None else Some category in
         if Categories.mem only caught then
           refuse ctx here "malformed try: two catch clauses for :%s" (text category);
         (match binder e ctx at name with
          | Some key -> split (Categories.add only caught) body ((only, key, form, forms) :: catches) more
          | None -> malformed ())
       | _ -> malformed ())
    | form :: more ->
      (match catches with [] -> split caught (form :: body) catches more | _ :: _ -> misplaced form) in
  let body, catches, finally = split Categories.empty [] [] forms in
  let body, body' = several e inside at body in
  let clause (only, key, form, forms) =
    match form with
    | V.List (head :: category :: name :: _, a) ->
      let vars = frame.vars and next = frame.next in
      let slot = slot frame key in
      let handler, forms = nested e (fun () -> sequence e inside (place ctx a at) forms) in
      frame.vars <- vars;
      frame.next <- next;
      { only; slot; handler }, V.List (head :: category :: name :: forms, a)
    | _ -> invalid_arg "Sexp_eval: catch clause" in
  let handlers, clauses = in_order2 e.budget clause catches in
  let finally =
    Option.map
      (fun (head, a, forms) ->
        let node, forms = nested e (fun () -> sequence e inside (place ctx a at) forms) in
        node, V.List (head :: forms, a))
      finally in
  let body = match body with [||] -> Const V.Nil | [| node |] -> node | nodes -> Do nodes in
  let node = Try (body, Array.of_list handlers, Option.map fst finally) in
  let last = Option.to_list (Option.map snd finally) in
  node, prepend e.budget body' (prepend e.budget clauses last)

(* A template of syntax-quote and its expansion. [bases] collects the bases of the [x#]
   symbols of the syntax-quote; inside a function shorthand, its parameters are themselves. *)
and pattern e ctx bases ~shorthand at form =
  B.tick e.budget;
  let inner = { ctx with tail = false; last = false; top = false } in
  let unquote form head name args a =
    let at = place ctx a at in
    if Option.is_some a.V.metadata then refuse ctx at "metadata on an unquote is not supported";
    match args with
    | [ x ] ->
      let node, x' = nested e (fun () -> analyze e inner at x) in
      node, at, if x' == x then form else V.List ([ head; x' ], a)
    | _ -> refuse ctx at "malformed %s: expected (%s form)" name name in
  (* An item of a list, vector or set, which may be spliced. *)
  let piece ~shorthand form =
    match form with
    | V.List ((V.Symbol ({ V.namespace = None; name = "unquote-splicing" as name }, _) as head) :: args, a)
      ->
      let node, at, form' = unquote form head name args a in
      Splice (spot ctx at, node), form'
    | _ ->
      let pattern, form' = pattern e ctx bases ~shorthand at form in
      One pattern, form' in
  let shell a at =
    let entries = match a.V.metadata with Some m -> V.Map.bindings e.budget m | None -> [] in
    let note acc (k, v) =
      let k = fst (pattern e ctx bases ~shorthand at k) in
      let v = fst (pattern e ctx bases ~shorthand at v) in
      v :: k :: acc in
    let notes =
      match entries with
      | [] -> [||]
      | _ -> Array.of_list (List.rev (nested e (fun () -> List.fold_left note [] entries))) in
    { place = a.V.location; notes; spot = spot ctx at } in
  let items kind a forms rebuild =
    let at = place ctx a at in
    let shell = shell a at in
    let shorthand =
      shorthand
      || match kind, forms with
         | As_list, V.Symbol ({ V.namespace = None; name = "fn-shorthand" }, _) :: _ -> true
         | _ -> false in
    let pieces, forms' = nested e (fun () -> in_order2 e.budget (piece ~shorthand) forms) in
    ( Items (kind, Array.of_list pieces, shell),
      if unchanged e forms forms' then form else rebuild forms' ) in
  match form with
  | V.Symbol (name, a) ->
    let at = place ctx a at in
    let plain = Option.is_none name.V.namespace and symbol = name.V.name in
    let bare = { a with V.metadata = None } in
    let whole result =
      if Option.is_none a.V.metadata then Same (V.Symbol (result, bare)), form
      else Named (result, shell a at), form in
    if not plain then begin
      (* A generated symbol is itself; any other one names what it would in code. *)
      if is_generated e.budget name then whole name
      else
        match global e ctx at name with
        | Some g -> whole { V.namespace = Some g.home; name = g.symbol }
        | None -> refuse ctx at "cannot resolve %s in syntax-quote" (text name)
    end
    else if reserved symbol || symbol = "&" then whole name
    else if shorthand && (symbol = "%&" || Option.is_some (positional symbol)) then whole name
    else if pending symbol then begin
      let base = String.sub symbol 0 (String.length symbol - 1) in
      let index =
        match Names.find_opt base bases.indices with
        | Some i -> i
        | None ->
          let i = bases.number in
          bases.indices <- Names.add base i bases.indices;
          bases.latest <- base :: bases.latest;
          bases.number <- i + 1;
          i in
      Fresh (index, shell a at), form
    end
    else begin
      match global e ctx at name with
      | Some g -> whole { V.namespace = Some g.home; name = symbol }
      | None ->
        refuse ctx at
          "cannot resolve %s in syntax-quote: use %s# for a generated local, ~'%s for the bare symbol"
          symbol symbol symbol
    end
  | V.List ((V.Symbol ({ V.namespace = None; name = "unquote" as name }, _) as head) :: args, a) ->
    let node, _, form' = unquote form head name args a in
    Hole node, form'
  | V.List (V.Symbol ({ V.namespace = None; name = "unquote-splicing" }, _) :: _, a) ->
    refuse ctx (place ctx a at) "unquote-splicing is only valid inside a list, vector or set"
  | V.List (V.Symbol ({ V.namespace = None; name = "syntax-quote" }, _) :: _, a) ->
    refuse ctx (place ctx a at) "nested syntax-quote is not supported"
  | V.List (forms, a) -> items As_list a forms (fun forms -> V.List (forms, a))
  | V.Vector (v, a) ->
    let rebuild forms = V.Vector (V.Vector.of_list e.budget forms, a) in
    items As_vector a (V.Vector.to_list e.budget v) rebuild
  | V.Set (s, a) ->
    let forms = members e s a in
    items As_set a forms (fun forms' -> reset e form a forms forms')
  | V.Map (m, a) ->
    let at = place ctx a at in
    let shell = shell a at in
    let forms = pairs e m a in
    let parts, forms' =
      nested e (fun () -> in_order2 e.budget (pattern e ctx bases ~shorthand at) forms) in
    Pairs (Array.of_list parts, shell), remap e form a forms forms'
  | V.Nil | V.Bool _ | V.Number _ | V.String _ | V.Keyword _ | V.Function _ | V.Error _ | V.Opaque _ ->
    Same form, form

(* The interface *)

(* A valid name is one that the reader gives back as a symbol without namespace. *)
let symbol_name b name =
  match Sexp_reader.all b Sexp_reader.Data ~source:"" name with
  | [ _, V.Symbol ({ V.namespace = None; name = read }, _) ] -> String.equal read name
  | _ -> false
  | exception Sexp_reader.Error _ -> false

(* What may qualify a symbol, and what a generated symbol may start with. *)
let simple_name b name =
  symbol_name b name && not (String.contains name '/' || String.contains name '#')

type found = M.found = { source : string; bytes : string; exports : V.map }
type module_info = M.info = { name : string; attributes : V.map; exports : V.map }

type resolver = M.resolver = {
  find : string -> (found, string) result;
  visible : requirer:module_info -> required:module_info -> (unit, string) result;
}

type native_definition = { name : string; arities : arity list; call : t -> V.t list -> V.t }
type interface = { namespace : string; natives : native_definition list }
type host = { resolver : resolver; interfaces : interface list }

(* At least one arity, and no count that two of them accept. *)
let rec distinct = function
  | [] -> true
  | arity :: more ->
    let apart other =
      match arity, other with
      | Exactly n, Exactly m -> n <> m
      | Exactly n, At_least m | At_least m, Exactly n -> n < m
      | At_least _, At_least _ -> false in
    List.for_all apart more && distinct more

let valid arities =
  arities <> [] && List.for_all (function Exactly n | At_least n -> n >= 0) arities && distinct arities

(* A native is resolved as a symbol without namespace of its interface. *)
let native_name budget name = symbol_name budget name && not (reserved name || pending name)

let create budget ~namespace (host : host) =
  if not (simple_name budget namespace) then invalid_arg ("Sexp_eval.create: " ^ namespace);
  let space ns ~native =
    { ns; native; names = Hashtbl.create 64; defined = []; generated = 0; aliases = Names.empty;
      refers = Names.empty; implicit = []; reach = (if native then Some Names.empty else None);
      described = None } in
  let root = space namespace ~native:false in
  let spaces = Hashtbl.create 16 in
  Hashtbl.replace spaces namespace root;
  let provide (interface : interface) =
    let home = interface.namespace in
    if (not (simple_name budget home)) || Hashtbl.mem spaces home then
      invalid_arg ("Sexp_eval.create: " ^ home);
    let natives = space home ~native:true in
    let add (native : native_definition) =
      let name = native.name in
      if (not (native_name budget name)) || Hashtbl.mem natives.names name
         || not (valid native.arities)
      then invalid_arg (Printf.sprintf "Sexp_eval.create: %s/%s" home name);
      let call = V.Function.make ~name:(Some name) (Native (Some native.arities, native.call)) in
      Hashtbl.replace natives.names name
        { symbol = name; home; origin = None; settled = true; macro = false; hidden = false;
          content = Some (V.Function call); meta = None } in
    List.iter add interface.natives;
    Hashtbl.replace spaces home natives in
  List.iter provide host.interfaces;
  { budget; host = host.resolver; root; spaces; loaded = []; current = root; read = []; loading = false;
    stack = Bottom }

let error ~category ?(data = V.Map.empty) ?cause message =
  let n = String.length category in
  let category =
    match String.index_opt category '/' with
    | Some i when i > 0 && i < n - 1 ->
      { V.namespace = Some (String.sub category 0 i); name = String.sub category (i + 1) (n - i - 1) }
    | Some _ | None -> { V.namespace = None; name = category } in
  { V.message; data; category; location = None; trace = []; cause }

let native ~name f = V.Function (V.Function.make ~name:(Some name) (Native (None, f)))

let refer e ~namespace name value =
  let root = e.root in
  if (not (simple_name e.budget namespace)) || String.equal namespace root.ns then
    invalid_arg ("Sexp_eval.refer: " ^ namespace);
  if (not (symbol_name e.budget name)) || reserved name || pending name || Hashtbl.mem root.names name
  then invalid_arg ("Sexp_eval.refer: " ^ name);
  Hashtbl.replace root.names name
    { symbol = name; home = namespace; origin = None; settled = true; macro = false; hidden = false;
      content = Some value; meta = None }

let gensym e base =
  if not (simple_name e.budget base) then invalid_arg ("Sexp_eval.gensym: " ^ base);
  V.Symbol (fresh e base, V.no_annotation)

(* A native that calls back is one more evaluation in progress. *)
let apply e f args =
  let b = e.budget and saved = e.stack in
  B.enter b;
  match
    let n = length b args in
    finish e (ready e nowhere f n args)
  with
  | v -> B.leave b; v
  | exception x ->
    B.leave b;
    e.stack <- saved;
    raise x

(* A form analyzed outside any function. *)
let outside chain =
  let frame = { vars = Names.empty; next = 0; size = 0; itself = None; closure = None } in
  frame, { frame; tail = false; last = false; target = Nowhere; top = true; chain }

(* A top-level form is expanded until it is not an expansion. Each expansion in progress
   counts one level, given back before the form runs. *)
let rec settle e ctx at form =
  match form with
  | V.List (V.Symbol (name, sa) :: args, a)
    when not (Option.is_none name.V.namespace && reserved name.V.name) ->
    let here = place ctx a at in
    (match expander e ctx (place ctx sa here) name with
     | None -> ctx, at, form
     | Some macro ->
       nested e (fun () ->
         let ctx, result = expand e ctx here macro args in
         settle e ctx here result))
  | _ -> ctx, at, form

(* A top-level [do] is a sequence of top-level forms: each is expanded and analyzed once those
   before it have run. *)
let rec top e chain at form =
  B.tick e.budget;
  let frame, ctx = outside chain in
  let ctx, at, form = settle e ctx at form in
  match form with
  | V.List ((V.Symbol ({ V.namespace = None; name = "do" }, _) as head) :: forms, a) ->
    let at = place ctx a at in
    nested e (fun () ->
      let forms', value =
        List.fold_left
          (fun (forms', _) form ->
            let form', value = top e ctx.chain at form in
            form' :: forms', value)
          ([], V.Nil) forms in
      V.List (head :: List.rev forms', a), value)
  | _ ->
    let node, form' = analyze e ctx at form in
    let value = exec e (Array.make frame.size V.Nil) [||] node in
    form', value

let eval_expanded e (at, form) = top e [] at form
let eval e form = snd (eval_expanded e form)

(* One expansion of a macro call, which counts one level. A form without location is where the
   nearest call in progress is. *)
let macroexpand_1 e form =
  match form with
  | V.List (V.Symbol (name, sa) :: args, a)
    when not (Option.is_none name.V.namespace && reserved name.V.name) ->
    let b = e.budget and saved = e.stack in
    let _, ctx = outside [] in
    let here =
      match a.V.location, sa.V.location with
      | Some at, _ | None, Some at -> at
      | None, None ->
        match nearest b (frames b saved) with
        | Some at -> at
        | None -> { V.source = ""; line = 1; column = 1 } in
    (match expander e ctx (Option.value sa.V.location ~default:here) name with
     | None -> form
     | Some macro ->
       B.enter b;
       match expand e ctx here macro args with
       | _, result -> B.leave b; result
       | exception x ->
         B.leave b;
         e.stack <- saved;
         raise x)
  | _ -> form

type definition = {
  name : string;
  metadata : V.map option;
  value : V.t option;
  defined_at : V.location;
  macro : bool;
  private_ : bool;
}

let describe g =
  Option.map
    (fun defined_at ->
      { name = g.symbol; metadata = g.meta; value = g.content; defined_at; macro = g.macro;
        private_ = g.hidden })
    g.origin

let namespaces e = e.root.ns :: List.rev_map (fun space -> space.ns) e.loaded

(* A namespace that language code defines. *)
let defining e namespace =
  match Hashtbl.find_opt e.spaces namespace with
  | Some ({ native = false; _ } as space) -> space
  | Some _ | None -> invalid_arg ("Sexp_eval.definitions: " ^ namespace)

let definitions e ~namespace = List.rev (List.filter_map describe (defining e namespace).defined)

let definition e ~namespace name =
  Option.bind (Hashtbl.find_opt (defining e namespace).names name) describe

let sources e = List.rev e.read

type load_refusal = { location : V.location option; message : string }

type outcome =
  | Value of V.t
  | Error of V.error
  | Cancelled
  | Limit of B.kind
  | Reader_refusal of Sexp_reader.error
  | Analysis_refusal of refusal
  | Load_refusal of load_refusal

(* How what [f] does ends. *)
let ending f =
  match f () with
  | v -> Value v
  | exception Raised err -> Error err
  | exception B.Cancelled -> Cancelled
  | exception B.Exhausted kind -> Limit kind
  | exception Sexp_reader.Error refusal -> Reader_refusal refusal
  | exception Refused refusal -> Analysis_refusal refusal
  | exception M.Refused { M.location; message } -> Load_refusal { location; message }

let run e ~source bytes =
  ending (fun () ->
    let reader = Sexp_reader.start e.budget Sexp_reader.Code ~source bytes in
    let rec go last = match Sexp_reader.next reader with None -> last | Some form -> go (eval e form) in
    go V.Nil)

(* What the evaluation has under a name. *)
let known e name =
  match Hashtbl.find_opt e.spaces name with
  | Some { native = true; _ } -> Some M.Native
  | Some { described = Some (info, implicit_core); _ } -> Some (M.Loaded (info, implicit_core))
  | Some _ -> Some M.Root
  | None -> None

(* A module starts: its namespace exists from here on, with what it requires, which was
   evaluated before it or is native. The names it refers are checked now. *)
let start e (pending : M.pending) =
  let b = e.budget and declared = pending.declared in
  let required name = Hashtbl.find e.spaces name in
  let kernel = required M.kernel in
  let implicit = if declared.implicit_core then [ required M.core; kernel ] else [ kernel ] in
  (* What is within reach of a namespace is within reach of those that require it: the first one
     is taken whole. *)
  let within reach space =
    match space.reach with
    | Some more when Names.is_empty reach -> Names.add space.ns space more
    | Some more ->
      Names.fold (fun name space reach -> B.tick b; Names.add name space reach) more
        (Names.add space.ns space reach)
    | None -> Names.add space.ns space reach in
  let reach, aliases =
    List.fold_left
      (fun (reach, aliases) (spec : M.spec) ->
        B.tick b;
        let space = required spec.required in
        ( within reach space,
          match spec.alias with Some alias -> Names.add alias space aliases | None -> aliases ))
      (Names.empty, Names.empty) declared.specs in
  let reach = List.fold_left within reach implicit in
  let info =
    { M.name = declared.name; attributes = declared.attributes; exports = pending.found.exports } in
  let space =
    { ns = declared.name; native = false; names = Hashtbl.create 64; defined = []; generated = 0; aliases;
      refers = Names.empty; implicit; reach = Some reach;
      described = Some (info, declared.implicit_core) } in
  Hashtbl.replace e.spaces space.ns space;
  e.loaded <- space :: e.loaded;
  e.current <- space;
  let refer from (name, at) =
    B.tick b;
    let refuse fmt =
      Printf.ksprintf (fun message -> raise (Refused { location = at; message; expansions = [] })) fmt in
    match Hashtbl.find_opt from.names name with
    | None | Some { content = None; _ } -> refuse "%s does not define %s" from.ns name
    | Some { hidden = true; _ } -> refuse "%s is private to %s" name from.ns
    | Some g ->
      (match List.find_map (public name) implicit with
       | Some other -> refuse "%s is already referred from %s in this namespace" name other.home
       | None -> space.refers <- Names.add name g space.refers) in
  List.iter (fun (spec : M.spec) -> List.iter (refer (required spec.required)) spec.referred) declared.specs

let load e name =
  if e.loading then invalid_arg "Sexp_eval.load: a load is in progress";
  let current = e.current in
  e.loading <- true;
  Fun.protect
    ~finally:(fun () ->
      e.current <- current;
      e.loading <- false)
    (fun () ->
      ending (fun () ->
        let read found = e.read <- found :: e.read in
        let evaluate (pending : M.pending) =
          B.tick e.budget;
          start e pending;
          let rec forms () =
            match Sexp_reader.next pending.rest with
            | None -> ()
            | Some (at, form) ->
              ignore (top e [] at form);
              forms () in
          forms () in
        List.iter evaluate (M.plan e.budget e.host ~known:(known e) ~read name);
        V.Nil))

module Capability = struct
  type t = capability
  type nonrec resource = resource = ..

  let create ~name resource = { title = name; resource; revoked = false }
  let value capability = V.Opaque.make capabilities (Held capability)
  let revoke capability = capability.revoked <- true
  let revoked capability = capability.revoked
  let raise_error category fmt =
    Printf.ksprintf (fun message -> raise (Raised (error ~category message))) fmt

  let check _ v =
    match v with
    | V.Opaque o ->
      (match V.Opaque.payload o with
       | Held { revoked = true; title; _ } -> raise_error "capability" "capability %s is revoked" title
       | Held capability -> capability.resource
       | _ -> raise_error "type" "expected a capability, not a %s" (type_name v))
    | _ -> raise_error "type" "expected a capability, not a %s" (type_name v)
end
