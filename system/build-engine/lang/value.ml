open Budget
module Map = Map.Make (String)

type t =
  | Symbol of string | Keyword of string | String of string
  | Number of Number.t | Boolean of bool | Nil | Pair of t * t
  | Void | Glob of string
  | Closure of Syntax.params * Syntax.expr * env
  | Primitive of string | Declaration of string
and env = t option ref Map.t

let rec literal budget (datum : Reader.datum) : t = match datum.node with
  | Symbol s -> Symbol s | Keyword s -> Keyword s | String s -> String s
  | Number n -> Number n | Boolean b -> Boolean b | Nil -> Nil
  | Pair (a, b) ->
      tick budget;
      Pair (literal budget a, literal budget b)

let make_list budget values =
  List.fold_left (fun tail head -> tick budget; Pair (head, tail)) Nil (List.rev values)

let glob_outside_sources () = runtime "a glob may only be used as a sources list item"

let observable = function
  | Glob _ -> glob_outside_sources ()
  | value -> value

let truth value = observable value <> Boolean false

let to_list budget value =
  let rec loop acc = function
    | Nil -> Some (List.rev acc)
    | Pair (a, b) -> tick budget; loop (a :: acc) b
    | _ -> None
  in loop [] (observable value)

module Seen = Hashtbl.Make (struct
  type nonrec t = t
  let equal = (==)
  let hash v = Hashtbl.hash_param 8 16 v
end)

let contains_glob budget value =
  let rec walk seen = function
    | [] -> false
    | value :: rest ->
        tick budget;
        match value with
        | Glob _ -> true
        | Pair (a, b) ->
            if Seen.mem seen value then walk seen rest
            else (Seen.add seen value (); walk seen (a :: b :: rest))
        | _ -> walk seen rest
  in
  match value with Glob _ -> true | Pair _ -> walk (Seen.create 16) [value] | _ -> false

let no_globs budget value =
  if contains_glob budget value then glob_outside_sources ()

let equal budget a b =
  no_globs budget a;
  no_globs budget b;
  let rec compare pairs =
    match pairs with
    | [] -> true
    | (a, b) :: rest ->
        tick budget;
        if a == b then compare rest else
          match a, b with
          | Pair (a, aa), Pair (b, bb) -> compare ((a, b) :: (aa, bb) :: rest)
          | Symbol a, Symbol b | Keyword a, Keyword b | String a, String b -> a = b && compare rest
          | Boolean a, Boolean b -> a = b && compare rest
          | Number (Number.Exact _ as a), Number (Number.Exact _ as b) ->
              Number.compare budget a b = Some 0 && compare rest
          | Number (Number.Real a), Number (Number.Real b) ->
              Int64.bits_of_float a = Int64.bits_of_float b && compare rest
          | _ -> false
  in compare [a, b]
