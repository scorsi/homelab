open Budget
open Value
module S = Syntax
module R = Reader
module N = Number
module Set = S.Set

let primitives =
  ["not"; "list"; "cons"; "car"; "cdr"; "null?"; "pair?"; "append"; "reverse"; "length";
   "map"; "filter"; "foldl"; "string-append"; "string=?"; "symbol->string"; "number->string";
   "+"; "-"; "*"; "<"; ">"; "="; "equal?"]

let bad ?position name = runtime ?position (name ^ ": wrong number or type of arguments")
let proper budget name value =
  match to_list budget value with Some xs -> xs | None -> bad name
let number primitive v = match observable v with Number n -> n | _ -> bad primitive
let string primitive v = match observable v with String s -> s | _ -> bad primitive

let compare_chain f = function
  | [] -> false
  | a :: rest ->
      let rec loop a = function [] -> true | b :: rest -> f a b && loop b rest in
      loop a rest

let test_truth (test : S.expr) value = at test.position (fun () -> truth value)

let rec eval budget declarations env (expression : S.expr) =
  tick budget;
  let eval_here = eval budget declarations env in
  let position = expression.position in
  match expression.form with
  | S.Literal d -> literal budget d
  | S.Var name ->
      (match !(Map.find name env) with
       | Some value -> value
       | None -> runtime ~position ("binding used before initialization: " ^ name))
  | S.Lambda (params, body) -> Closure (params, body, env)
  | S.App (callee, args) ->
      let callee = eval_here callee in
      let rev_args, rev_keywords = List.fold_left (fun (args, keywords) (key, expr) ->
          let v = eval_here expr in
          match key with None -> v :: args, keywords | Some k -> args, (k, v) :: keywords)
          ([], []) args in
      apply budget declarations position callee (List.rev rev_keywords) (List.rev rev_args)
  | S.If (test, yes, no) -> if test_truth test (eval_here test) then eval_here yes else eval_here no
  | S.Guard (sense, test, body) ->
      if test_truth test (eval_here test) = sense then eval_here body else Void
  | S.Begin forms ->
      let rec loop = function
        | [] -> Void
        | [last] -> eval_here last
        | form :: rest -> ignore (eval_here form); loop rest
      in loop forms
  | S.And forms ->
      let rec loop = function
        | [] -> Boolean true
        | [last] -> eval_here last
        | form :: rest -> if test_truth form (eval_here form) then loop rest else Boolean false
      in loop forms
  | S.Or forms ->
      let rec loop = function
        | [] -> Boolean false
        | [last] -> eval_here last
        | form :: rest ->
            let value = eval_here form in
            if test_truth form value then value else loop rest
      in loop forms
  | S.Cond clauses ->
      let rec loop = function
        | [] -> Void
        | S.Else expr :: _ -> eval_here expr
        | S.Test (test, next) :: rest ->
            let result = eval_here test in
            if not (test_truth test result) then loop rest else
              match next with
              | S.Return -> result
              | S.Body expr -> eval_here expr
              | S.Arrow proc -> apply budget declarations proc.position (eval_here proc) [] [result]
      in loop clauses
  | S.Let (recursive, bindings, body) ->
      let inner =
        if recursive then begin
          let env = List.fold_left (fun env (name, _) -> Map.add name (ref None) env) env bindings in
          List.iter (fun (name, rhs) ->
              let value = eval budget declarations env rhs in
              Map.find name env := Some value) bindings;
          env
        end else List.fold_left (fun inner (name, rhs) ->
            let value = eval_here rhs in Map.add name (ref (Some value)) inner) env bindings
      in
      eval budget declarations inner body
  | S.Quote tree ->
      let rec materialize = function
        | S.Data d -> literal budget d
        | S.Splice expr -> eval_here expr
        | S.Cell (a, b) ->
            tick budget;
            let a = materialize a in
            Pair (a, materialize b)
      in materialize tree

and apply budget declarations position callee keywords args =
  tick budget;
  (* Do not put an exception handler around evaluation of a closure's body:
     an application in tail position must still be a tail call. *)
  match at position (fun () -> observable callee) with
  | Declaration name ->
      at position (fun () -> Declarations.apply budget declarations name keywords args)
  | Primitive name when keywords = [] ->
      at position (fun () -> primitive budget declarations position name args)
  | Closure (params, body, captured) when keywords = [] ->
      let rec bind env names args =
        match names, args with
        | name :: names, value :: args ->
            bind (Map.add name (ref (Some value)) env) names args
        | [], args ->
            (match params.S.rest, args with
             | None, [] -> env
             | Some name, args -> Map.add name (ref (Some (make_list budget args))) env
             | None, _ :: _ -> bad ~position "lambda")
        | _ -> bad ~position "lambda"
      in
      eval budget declarations (bind captured params.fixed args) body
  | _ -> runtime ~position "application: expected a procedure accepting these arguments"

and primitive budget declarations position name args =
  let proper = proper budget name in
  let number = number name and string = string name in
  let call proc args = apply budget declarations position proc [] args in
  let rec append = function
    | [] -> Nil
    | [last] -> last
    | first :: rest ->
        let reversed = List.rev (proper first) in
        List.fold_left (fun tail head -> tick budget; Pair (head, tail)) (append rest) reversed
  in
  let transpose lists step initial =
    let lists = List.map proper lists in
    let length = List.length (List.hd lists) in
    if not (List.for_all (fun l -> List.length l = length) lists) then bad name;
    let rec loop acc lists n =
      if n = 0 then acc else begin
        tick budget;
        let heads = List.map List.hd lists in
        let acc = step acc heads in
        loop acc (List.map List.tl lists) (n - 1)
      end
    in loop initial lists length
  in
  match name, args with
  | "list", args -> make_list budget args
  | "cons", [a; b] -> Pair (a, b)
  | "car", [v] -> (match observable v with Pair (a, _) -> a | _ -> bad name)
  | "cdr", [v] -> (match observable v with Pair (_, b) -> b | _ -> bad name)
  | "not", [v] -> Boolean (not (truth v))
  | "null?", [v] -> Boolean (observable v = Nil)
  | "pair?", [v] -> Boolean (match observable v with Pair _ -> true | _ -> false)
  | "append", args -> append args
  | "reverse", [v] -> make_list budget (List.rev (proper v))
  | "length", [v] ->
      let n = string_of_int (List.length (proper v)) in Number (N.integer (N.Integer.of_decimal budget n))
  | "map", proc :: (_ :: _ as lists) ->
      let result = transpose lists (fun acc values -> call proc values :: acc) [] in
      make_list budget (List.rev result)
  | "filter", [proc; list] ->
      make_list budget (List.filter (fun v -> truth (call proc [v])) (proper list))
  | "foldl", proc :: init :: (_ :: _ as lists) ->
      transpose lists (fun acc values -> call proc (values @ [acc])) init
  | "string-append", args ->
      let strings = List.map string args in
      let length = List.fold_left (fun n s -> n +. float (String.length s)) 0. strings in
      if length > 4096. then reserve budget (length +. 16.);
      String (String.concat "" strings)
  | "string=?", (_ :: _ as args) ->
      Boolean (compare_chain String.equal (List.map string args))
  | "symbol->string", [v] -> (match observable v with Symbol s -> String s | _ -> bad name)
  | "number->string", [v] -> String (N.text budget 10 (number v))
  | "number->string", [v; radix] ->
      let radix = match number radix with
        | N.Exact (n, d) when d = N.Integer.one ->
            (match int_of_string_opt (N.Integer.text budget n) with
             | Some (2 | 8 | 10 | 16 as radix) -> radix | _ -> bad name)
        | _ -> bad name
      in String (N.text budget radix (number v))
  | "+", args -> Number (List.fold_left (fun n v -> N.add budget n (number v)) N.zero args)
  | "*", args -> Number (List.fold_left (fun n v -> N.mul budget n (number v)) N.one args)
  | "-", [v] -> Number (N.negate (number v))
  | "-", first :: rest ->
      Number (List.fold_left (fun n v -> N.add budget n (N.negate (number v))) (number first) rest)
  | ("<" | ">" | "="), (_ :: _ as args) ->
      let wanted = match name with "<" -> -1 | ">" -> 1 | _ -> 0 in
      let compare a b = N.compare budget a b = Some wanted in
      Boolean (compare_chain compare (List.map number args))
  | "equal?", [a; b] -> Boolean (equal budget a b)
  | _ -> bad name

let interpret registry ~now ~read time memory =
  let budget = Budget.start ~now time memory in
  try
    let declarations = Declarations.create registry in
    let reader = R.start ~subject:"build file" ~header:"(build-language 2)" budget (R.load budget read) in
    let env = List.fold_left (fun env name -> Map.add name (ref (Some (Primitive name))) env)
        (Map.singleton "null" (ref (Some Nil))) primitives in
    let env = List.fold_left (fun env name ->
        tick budget;
        if Map.mem name env || Set.mem name S.syntax_bindings then
          invalid ("declaration form conflicts with a language binding: " ^ name);
        Map.add name (ref (Some (Declaration name))) env) env (Declarations.names registry) in
    let scope = Set.of_list (List.map fst (Map.bindings env)) in
    let rec top (scope, env as state) (form : R.datum) =
      match form.node with
      | R.Pair ({node = R.Symbol "define"; _}, _) when not (Set.mem "define" scope) ->
          let (name, _), rhs = S.definition budget form in
          let scope = Set.add name scope in
          let cell = ref None in
          let env = Map.add name cell env in
          let value = eval budget declarations env (S.compile budget scope rhs) in
          cell := Some value;
          scope, env
      | R.Pair ({node = R.Symbol "begin"; _}, forms) when not (Set.mem "begin" scope) ->
          List.fold_left top state (S.list budget forms)
      | _ ->
          let result = eval budget declarations env (S.compile budget scope form) in
          at form.position (fun () -> no_globs budget result);
          state
    in
    let rec forms state =
      match R.next reader with
      | Some form -> forms (top state form)
      | None ->
          let result = at (R.position reader) (fun () -> Declarations.finish budget declarations) in
          Budget.check budget;
          result
    in forms (scope, env)
  with Stack_overflow | Out_of_memory -> memory_limit ()

let unsigned_limit n =
  Some (Int64.to_float n +. (if n < 0L then 2. ** 64. else 0.))

let evaluate registry ~now ~read milliseconds bytes =
  interpret registry ~now ~read (unsigned_limit milliseconds) (unsigned_limit bytes)
