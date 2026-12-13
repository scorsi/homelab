open Budget
open Reader
module Set = Common.Set

type params = { fixed : string list; rest : string option }
type expr =
  | Literal of datum | Var of string | Lambda of params * expr
  | App of expr * (string option * expr) list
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

let symbol = function Symbol s -> s | _ -> syntax "expected identifier"
let list budget datum =
  let rec loop acc = function
    | Nil -> List.rev acc
    | Pair (a, b) -> tick budget; loop (a :: acc) b
    | _ -> syntax "expected a proper list"
  in loop [] datum

let distinct names =
  let add seen name =
    if Set.mem name seen then syntax ("duplicate binding: " ^ name);
    Set.add name seen
  in
  List.fold_left add Set.empty names

let params budget datum =
  let rec walk rev = function
    | Nil -> List.rev rev, None
    | Symbol s -> List.rev rev, Some s
    | Pair (a, b) -> tick budget; walk (symbol a :: rev) b
    | _ -> syntax "malformed lambda parameters"
  in
  let fixed, rest = walk [] datum in
  ignore (distinct (fixed @ Option.to_list rest));
  {fixed; rest}

let definition budget datum =
  match list budget datum with
  | [Symbol "define"; Symbol name; rhs] -> name, rhs
  | Symbol "define" :: Pair (Symbol name, args) :: (first :: rest) ->
      let body = List.fold_right (fun a b -> Pair (a, b)) rest Nil in
      name, Pair (Symbol "lambda", Pair (args, Pair (first, body)))
  | _ -> syntax "malformed define"

let extend scope names = List.fold_left (fun s name -> Set.add name s) scope names
let key = function Pair (Symbol s, _) -> Some s | _ -> None

let rec compile budget scope datum =
  tick budget;
  let expr = compile budget scope in
  match datum with
  | Symbol s when Set.mem s scope -> Var s
  | Symbol s when Set.mem s syntax_bindings -> syntax ("misplaced " ^ s)
  | Symbol s -> prohibited s
  | Number _ | String _ | Boolean _ -> Literal datum
  | Keyword _ -> syntax "misplaced keyword"
  | Nil -> syntax "empty application"
  | Pair (Symbol name, args) when Set.mem name syntax_bindings && not (Set.mem name scope) ->
      let args = list budget args in
      begin match name, args with
      | "quote", [tree] -> Literal tree
      | "quasiquote", [tree] -> Quote (template budget scope 1 tree)
      | "lambda", args :: (_ :: _ as forms) -> lambda budget scope args forms
      | "if", [test; yes; no] -> If (expr test, expr yes, expr no)
      | "cond", clauses -> Cond (cond budget scope clauses)
      | "when", test :: (_ :: _ as forms) -> Guard (true, expr test, body budget scope forms)
      | "unless", test :: (_ :: _ as forms) -> Guard (false, expr test, body budget scope forms)
      | "and", forms -> And (List.map expr forms)
      | "or", forms -> Or (List.map expr forms)
      | "begin", (_ :: _ as forms) -> Begin (List.map expr forms)
      | "let", Symbol loop :: bindings :: (_ :: _ as forms) ->
          let vars = bindings_of budget bindings in
          let names = List.map fst vars in
          ignore (distinct names);
          let proc = Lambda ({fixed = names; rest = None}, body budget (extend scope (loop :: names)) forms) in
          let values = List.map (fun (_, rhs) -> None, expr rhs) vars in
          (* Only the body of the procedure sees the loop name, not the initializers. *)
          App (Let (true, [loop, proc], Var loop), values)
      | ("let" | "letrec"), bindings :: (_ :: _ as forms) ->
          let bindings = bindings_of budget bindings in
          let names = List.map fst bindings in
          ignore (distinct names);
          let inner = extend scope names in
          let recursive = name = "letrec" in
          let rhs = compile budget (if recursive then inner else scope) in
          Let (recursive, List.map (fun (n, d) -> n, rhs d) bindings, body budget inner forms)
      | "let*", bindings :: (_ :: _ as forms) ->
          let rec chain scope = function
            | [] -> body budget scope forms
            | (name, rhs) :: rest ->
                Let (false, [name, compile budget scope rhs], chain (Set.add name scope) rest)
          in chain scope (bindings_of budget bindings)
      | _ -> syntax ("malformed or misplaced " ^ name)
      end
  | Pair (proc, args) ->
      let fn = expr proc in
      let rec arguments seen rev = function
        | Keyword name :: arg :: rest ->
            if Set.mem name seen then invalid ("duplicate keyword: #:" ^ name);
            arguments (Set.add name seen) ((Some name, expr arg) :: rev) rest
        | [Keyword _] -> syntax "keyword has no argument"
        | x :: rest -> arguments seen ((None, expr x) :: rev) rest
        | [] -> List.rev rev
      in App (fn, arguments Set.empty [] (list budget args))

and lambda budget scope args forms =
  let p = params budget args in
  let inner = extend scope (p.fixed @ Option.to_list p.rest) in
  Lambda (p, body budget inner forms)

and bindings_of budget data =
  List.map (function
      | Pair (Symbol name, Pair (rhs, Nil)) -> name, rhs
      | _ -> syntax "malformed binding") (list budget data)

and body budget scope forms =
  let rec flatten acc = function
    | [] -> List.rev acc
    | Pair (Symbol "begin", args) :: rest when not (Set.mem "begin" scope) ->
        flatten acc (list budget args @ rest)
    | x :: rest -> tick budget; flatten (x :: acc) rest
  in
  let rec split defs = function
    | x :: rest when key x = Some "define" && not (Set.mem "define" scope) ->
        split (definition budget x :: defs) rest
    | [] -> syntax "body has no expression"
    | forms ->
        let defs = List.rev defs in
        let names = List.map fst defs in
        ignore (distinct names);
        let compile_inner = compile budget (extend scope names) in
        let seq = Begin (List.map compile_inner forms) in
        if defs = [] then seq
        else Let (true, List.map (fun (n, rhs) -> n, compile_inner rhs) defs, seq)
  in split [] (flatten [] forms)

and cond budget scope clauses =
  let expr = compile budget scope in
  List.mapi (fun i clause ->
      match list budget clause with
      | Symbol "else" :: forms when not (Set.mem "else" scope) ->
          if i <> List.length clauses - 1 || forms = [] then syntax "malformed cond else clause";
          Else (body budget scope forms)
      | [test; Symbol "=>"; fn] -> Test (expr test, Arrow (expr fn))
      | [test] -> Test (expr test, Return)
      | test :: forms -> Test (expr test, Body (body budget scope forms))
      | [] -> syntax "empty cond clause") clauses

and template budget scope depth = function
  | Pair (Symbol "unquote", Pair (x, Nil)) when not (Set.mem "unquote" scope) ->
      if depth = 1 then Splice (compile budget scope x)
      else Cell (Data (Symbol "unquote"), Cell (template budget scope (depth - 1) x, Data Nil))
  | Pair (Symbol "quasiquote", Pair (x, Nil)) when not (Set.mem "quasiquote" scope) ->
      Cell (Data (Symbol "quasiquote"), Cell (template budget scope (depth + 1) x, Data Nil))
  | Pair (a, b) ->
      tick budget;
      Cell (template budget scope depth a, template budget scope depth b)
  | x -> Data x
