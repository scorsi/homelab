open Budget
open Reader
module Set = Common.Set

type params = { fixed : string list; rest : string option }
type keyword = {name : string; position : position}
type expr = {position : position; form : form}
and form =
  | Literal of datum | Var of string | Lambda of params * expr
  | App of expr * (keyword option * expr) list
  | If of expr * expr * expr | Begin of expr list
  | And of expr list | Or of expr list | Guard of bool * expr * expr
  | Cond of clause list | Let of bool * (string * expr) list * expr
  | Quote of template
and clause = Else of expr | Test of expr * continuation
and continuation = Return | Body of expr | Arrow of expr
and template = Data of datum | Splice of expr | Cell of template * template

let syntax_bindings =
  Set.of_list ["define"; "lambda"; "let"; "let*"; "letrec"; "if"; "cond"; "else";
               "when"; "unless"; "and"; "or"; "begin"; "quote"; "quasiquote"; "unquote"]

let symbol (datum : datum) =
  match datum.node with
  | Symbol s -> s, datum.position
  | _ -> syntax ~position:datum.position "expected identifier"

let list budget datum =
  let rec loop acc (datum : datum) = match datum.node with
    | Nil -> List.rev acc
    | Pair (a, b) -> tick budget; loop (a :: acc) b
    | _ -> syntax ~position:datum.position "expected a proper list"
  in loop [] datum

let distinct names =
  let add seen (name, position) =
    if Set.mem name seen then syntax ~position ("duplicate binding: " ^ name);
    Set.add name seen
  in
  List.fold_left add Set.empty names

let params budget datum =
  let rec walk rev (datum : datum) = match datum.node with
    | Nil -> List.rev rev, None
    | Symbol s -> List.rev rev, Some (s, datum.position)
    | Pair (a, b) -> tick budget; walk (symbol a :: rev) b
    | _ -> syntax ~position:datum.position "malformed lambda parameters"
  in
  let fixed, rest = walk [] datum in
  ignore (distinct (fixed @ Option.to_list rest));
  {fixed = List.map fst fixed; rest = Option.map fst rest}

let definition budget (datum : datum) =
  match list budget datum with
  | [{node = Symbol "define"; _}; ({node = Symbol _; _} as name); rhs] -> symbol name, rhs
  | {node = Symbol "define"; _} ::
    {node = Pair (({node = Symbol _; _} as name), args); _} :: (first :: rest) ->
      let data = located datum.position in
      let prepend (a : datum) b = located a.position (Pair (a, b)) in
      let body = List.fold_right prepend (first :: rest) (data Nil) in
      symbol name, data (Pair (data (Symbol "lambda"), data (Pair (args, body))))
  | _ -> syntax ~position:datum.position "malformed define"

let extend scope names = List.fold_left (fun s name -> Set.add name s) scope names
let key = function {node = Pair ({node = Symbol s; _}, _); _} -> Some s | _ -> None
let expression position form = {position; form}

let rec compile budget scope (datum : datum) =
  tick budget;
  let expr = compile budget scope in
  let position = datum.position in
  let here = expression position in
  let form = match datum.node with
  | Symbol s when Set.mem s scope -> Var s
  | Symbol s when Set.mem s syntax_bindings -> syntax ~position ("misplaced " ^ s)
  | Symbol s -> prohibited ~position s
  | Number _ | String _ | Boolean _ -> Literal datum
  | Keyword _ -> syntax ~position "misplaced keyword"
  | Nil -> syntax ~position "empty application"
  | Pair ({node = Symbol name; _}, args) when Set.mem name syntax_bindings && not (Set.mem name scope) ->
      let args = list budget args in
      begin match name, args with
      | "quote", [tree] -> Literal tree
      | "quasiquote", [tree] -> Quote (template budget scope 1 tree)
      | "lambda", args :: (_ :: _ as forms) ->
          let p = params budget args in
          let inner = extend scope (p.fixed @ Option.to_list p.rest) in
          Lambda (p, body budget inner position forms)
      | "if", [test; yes; no] -> If (expr test, expr yes, expr no)
      | "cond", clauses -> Cond (cond budget scope clauses)
      | "when", test :: (_ :: _ as forms) -> Guard (true, expr test, body budget scope position forms)
      | "unless", test :: (_ :: _ as forms) -> Guard (false, expr test, body budget scope position forms)
      | "and", forms -> And (List.map expr forms)
      | "or", forms -> Or (List.map expr forms)
      | "begin", (_ :: _ as forms) -> Begin (List.map expr forms)
      | "let", {node = Symbol loop; _} :: bindings :: (_ :: _ as forms) ->
          let vars = bindings_of budget bindings in
          let bindings = List.map fst vars in
          ignore (distinct bindings);
          let names = List.map fst bindings in
          let proc = here (Lambda ({fixed = names; rest = None},
                                   body budget (extend scope (loop :: names)) position forms)) in
          let values = List.map (fun (_, rhs) -> None, expr rhs) vars in
          (* Only the body of the procedure sees the loop name, not the initializers. *)
          App (here (Let (true, [loop, proc], here (Var loop))), values)
      | ("let" | "letrec"), bindings :: (_ :: _ as forms) ->
          let bindings = bindings_of budget bindings in
          let names = List.map fst bindings in
          ignore (distinct names);
          let names = List.map fst names in
          let inner = extend scope names in
          let recursive = name = "letrec" in
          let rhs = compile budget (if recursive then inner else scope) in
          Let (recursive, List.map (fun ((n, _), d) -> n, rhs d) bindings, body budget inner position forms)
      | "let*", bindings :: (_ :: _ as forms) ->
          let rec chain scope = function
            | [] -> (body budget scope position forms).form
            | ((name, _), rhs) :: rest ->
                Let (false, [name, compile budget scope rhs], here (chain (Set.add name scope) rest))
          in chain scope (bindings_of budget bindings)
      | _ -> syntax ~position ("malformed or misplaced " ^ name)
      end
  | Pair (proc, args) ->
      let fn = expr proc in
      let rec arguments seen rev = function
        | {node = Keyword name; position} :: arg :: rest ->
            if Set.mem name seen then invalid ~position ("duplicate keyword: #:" ^ name);
            arguments (Set.add name seen) ((Some {name; position}, expr arg) :: rev) rest
        | [{node = Keyword _; position}] -> syntax ~position "keyword has no argument"
        | x :: rest -> arguments seen ((None, expr x) :: rev) rest
        | [] -> List.rev rev
      in App (fn, arguments Set.empty [] (list budget args))
  in here form

and bindings_of budget data =
  List.map (function
      | {node = Pair (({node = Symbol _; _} as name),
                      {node = Pair (rhs, {node = Nil; _}); _}); _} -> symbol name, rhs
      | datum -> syntax ~position:datum.position "malformed binding") (list budget data)

and body budget scope position forms =
  let rec flatten acc = function
    | [] -> List.rev acc
    | {node = Pair ({node = Symbol "begin"; _}, args); _} :: rest when not (Set.mem "begin" scope) ->
        flatten acc (list budget args @ rest)
    | x :: rest -> tick budget; flatten (x :: acc) rest
  in
  let rec split defs = function
    | x :: rest when key x = Some "define" && not (Set.mem "define" scope) ->
        split (definition budget x :: defs) rest
    | [] -> syntax ~position "body has no expression"
    | forms ->
        let defs = List.rev defs in
        let names = List.map fst defs in
        ignore (distinct names);
        let compile_inner = compile budget (extend scope (List.map fst names)) in
        let seq = expression position (Begin (List.map compile_inner forms)) in
        if defs = [] then seq
        else expression position (Let (true, List.map (fun ((n, _), rhs) -> n, compile_inner rhs) defs, seq))
  in split [] (flatten [] forms)

and cond budget scope clauses =
  let expr = compile budget scope in
  List.mapi (fun i clause ->
      match list budget clause with
      | {node = Symbol "else"; position} :: forms when not (Set.mem "else" scope) ->
          if i <> List.length clauses - 1 || forms = [] then syntax ~position "malformed cond else clause";
          Else (body budget scope clause.position forms)
      | [test; {node = Symbol "=>"; _}; fn] -> Test (expr test, Arrow (expr fn))
      | [test] -> Test (expr test, Return)
      | test :: forms -> Test (expr test, Body (body budget scope clause.position forms))
      | [] -> syntax ~position:clause.position "empty cond clause") clauses

and template budget scope depth (datum : datum) = match datum.node with
  | Pair (({node = Symbol "unquote"; _} as head), {node = Pair (x, ({node = Nil; _} as tail)); _})
      when not (Set.mem "unquote" scope) ->
      if depth = 1 then Splice (compile budget scope x)
      else Cell (Data head, Cell (template budget scope (depth - 1) x, Data tail))
  | Pair (({node = Symbol "quasiquote"; _} as head), {node = Pair (x, ({node = Nil; _} as tail)); _})
      when not (Set.mem "quasiquote" scope) ->
      Cell (Data head, Cell (template budget scope (depth + 1) x, Data tail))
  | Pair (a, b) ->
      tick budget;
      Cell (template budget scope depth a, template budget scope depth b)
  | _ -> Data datum
