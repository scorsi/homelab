type location = { source : string; line : int; column : int }
type name = { namespace : string option; name : string }

type implementation = ..
type payload = ..

(* A type of opaque values. [mark] is a mutable block, never shared: it alone tells two types
   apart. *)
type kind = {
  title : string;
  print : payload -> string;
  same : payload -> payload -> bool;
  order : (payload -> payload -> int) option;
  mark : unit ref;
}

(* The interface gives [annotation] and [error] a label of the same name in one definition:
   the warning about it is off for that definition only. *)
[@@@ocaml.warning "-30"]

type t =
  | Nil
  | Bool of bool
  | Number of Sexp_number.t
  | String of string
  | Keyword of name
  | Symbol of name * annotation
  | List of t list * annotation
  | Vector of vector * annotation
  | Map of map * annotation
  | Set of set * annotation
  | Function of func
  | Error of error
  | Opaque of opaque

and annotation = { location : location option; metadata : map option; literal : t list option }

(* A trie of width 32, dense on the left: every node is full except on the
   rightmost path, and only the root may be empty. A leaf is at shift 0. *)
and vector = { count : int; shift : int; root : node }
and node = Leaf of t array | Branch of node array

(* An AVL tree: left, key, value, right, height, cardinal. A set binds [Nil]. *)
and map = E | N of map * t * t * map * int * int
and set = map

(* [identity] is a mutable block, never shared: it alone tells two functions apart. *)
and func = { called : string option; made_of : implementation; identity : unit ref }

and error = {
  message : string;
  data : map;
  category : name;
  location : location option;
  trace : frame list;
  cause : error option;
}

and frame = { kind : frame_kind; label : string; site : location option }
and frame_kind = Call | Expansion
and opaque = { of_kind : kind; holds : payload }

[@@@ocaml.warning "+30"]

exception Not_orderable of t

let no_annotation = { location = None; metadata = None; literal = None }

let annotation = function
  | Symbol (_, a) | List (_, a) | Vector (_, a) | Map (_, a) | Set (_, a) -> a
  | Nil | Bool _ | Number _ | String _ | Keyword _ | Function _ | Error _ | Opaque _ -> no_annotation

let annotate a = function
  | Symbol (x, _) -> Symbol (x, a)
  | List (x, _) -> List (x, a)
  | Vector (x, _) -> Vector (x, a)
  | Map (x, _) -> Map (x, a)
  | Set (x, _) -> Set (x, a)
  | (Nil | Bool _ | Number _ | String _ | Keyword _ | Function _ | Error _ | Opaque _) as x -> x

let tick = Sexp_budget.tick

(* One level of nesting, left again when [f] raises. *)
let nested b f =
  Sexp_budget.enter b;
  match f () with
  | r -> Sexp_budget.leave b; r
  | exception e -> Sexp_budget.leave b; raise e

(* Vectors *)

let bits = 5
let width = 1 lsl bits
let mask = width - 1
let vempty = { count = 0; shift = 0; root = Leaf [||] }

let vget v i =
  if i < 0 || i >= v.count then invalid_arg "Sexp_value.Vector.get";
  let rec go node shift =
    match node with
    | Leaf a -> a.(i land mask)
    | Branch a -> go a.((i lsr shift) land mask) (shift - bits) in
  go v.root v.shift

let rec path shift x = if shift = 0 then Leaf [| x |] else Branch [| path (shift - bits) x |]

let vpush v x =
  let i = v.count in
  let rec go node shift =
    match node with
    | Leaf a -> Leaf (Array.append a [| x |])
    | Branch a ->
      let j = (i lsr shift) land mask in
      if j = Array.length a then Branch (Array.append a [| path (shift - bits) x |])
      else begin
        let a = Array.copy a in
        a.(j) <- go a.(j) (shift - bits);
        Branch a
      end in
  if i > 0 && i = 1 lsl (v.shift + bits) then
    { count = i + 1; shift = v.shift + bits; root = Branch [| v.root; path v.shift x |] }
  else { v with count = i + 1; root = go v.root v.shift }

let vset v i x =
  if i < 0 || i >= v.count then invalid_arg "Sexp_value.Vector.set";
  let rec go node shift =
    match node with
    | Leaf a ->
      let a = Array.copy a in
      a.(i land mask) <- x;
      Leaf a
    | Branch a ->
      let a = Array.copy a and j = (i lsr shift) land mask in
      a.(j) <- go a.(j) (shift - bits);
      Branch a in
  { v with root = go v.root v.shift }

let vpop v =
  if v.count = 0 then invalid_arg "Sexp_value.Vector.pop";
  let rec go = function
    | Leaf a ->
      let n = Array.length a in
      if n = 1 then None else Some (Leaf (Array.sub a 0 (n - 1)))
    | Branch a ->
      let n = Array.length a in
      (match go a.(n - 1) with
       | Some c ->
         let a = Array.copy a in
         a.(n - 1) <- c;
         Some (Branch a)
       | None -> if n = 1 then None else Some (Branch (Array.sub a 0 (n - 1)))) in
  let rec lower shift = function
    | Branch [| c |] when shift > 0 -> lower (shift - bits) c
    | root -> { count = v.count - 1; shift; root } in
  match go v.root with None -> vempty | Some root -> lower v.shift root

let vof_list b l =
  let n = List.fold_left (fun n _ -> tick b; n + 1) 0 l in
  Sexp_budget.reserve b (float_of_int (9 * n));
  let group make a =
    let n = Array.length a in
    Array.init ((n + mask) / width) (fun i ->
      tick b;
      make (Array.sub a (i * width) (min width (n - (i * width))))) in
  let rec up nodes shift =
    if Array.length nodes = 1 then { count = n; shift; root = nodes.(0) }
    else up (group (fun a -> Branch a) nodes) (shift + bits) in
  if n = 0 then vempty else up (group (fun a -> Leaf a) (Array.of_list l)) 0

let vfold b f acc v =
  let rec go acc = function
    | Leaf a -> Array.fold_left (fun acc x -> tick b; f acc x) acc a
    | Branch a -> Array.fold_left go acc a in
  go acc v.root

let vto_list b v =
  let rec go node acc =
    match node with
    | Leaf a -> Array.fold_right (fun x acc -> tick b; x :: acc) a acc
    | Branch a -> Array.fold_right go a acc in
  go v.root []

(* Equality and order *)

type cursor = Items of t list | From of vector * int

let cursor = function List (l, _) -> Items l | Vector (v, _) -> From (v, 0) | _ -> Items []

let next = function
  | Items [] -> None
  | Items (x :: rest) -> Some (x, Items rest)
  | From (v, i) -> if i >= v.count then None else Some (vget v i, From (v, i + 1))

type entries = End | More of t * t * map * entries

let rec entries m rest =
  match m with E -> rest | N (l, k, v, r, _, _) -> entries l (More (k, v, r, rest))

let cardinal = function E -> 0 | N (_, _, _, _, _, n) -> n
let is_nan = function Sexp_number.Double x -> Float.is_nan x | _ -> false

let number_equal (x : Sexp_number.t) (y : Sexp_number.t) =
  match x, y with
  | Integer x, Integer y -> Sexp_number.Integer.equal x y
  | Ratio (n, d), Ratio (n', d') -> Sexp_number.Integer.(equal n n' && equal d d')
  | Double x, Double y ->
    (not (Float.is_nan x)) && Int64.equal (Int64.bits_of_float x) (Int64.bits_of_float y)
  | _ -> false

let name_equal x y = Option.equal String.equal x.namespace y.namespace && String.equal x.name y.name

let rec equal b x y =
  tick b;
  match x, y with
  | Nil, Nil -> true
  | Bool x, Bool y -> Bool.equal x y
  | Number x, Number y -> number_equal x y
  | String x, String y -> String.equal x y
  | Keyword x, Keyword y | Symbol (x, _), Symbol (y, _) -> name_equal x y
  | (List _ | Vector _), (List _ | Vector _) ->
    nested b (fun () -> equal_items b (cursor x) (cursor y))
  | Map (x, _), Map (y, _) | Set (x, _), Set (y, _) ->
    cardinal x = cardinal y && nested b (fun () -> equal_entries b (entries x End) (entries y End))
  | Function x, Function y -> x.identity == y.identity
  | Error x, Error y -> x == y
  | Opaque x, Opaque y -> x.of_kind.mark == y.of_kind.mark && x.of_kind.same x.holds y.holds
  | _ -> false

and equal_items b x y =
  match next x, next y with
  | None, None -> true
  | Some (x, xs), Some (y, ys) -> equal b x y && equal_items b xs ys
  | _ -> false

and equal_entries b x y =
  match x, y with
  | End, End -> true
  | More (k, v, r, xs), More (k', v', r', ys) ->
    equal b k k' && equal b v v' && equal_entries b (entries r xs) (entries r' ys)
  | _ -> false

(* Map keys and set items are orderable by construction: only the values of a
   map are visited. *)
let rec check_orderable b x =
  tick b;
  match x with
  | Number n when is_nan n -> raise (Not_orderable x)
  | Function _ | Error _ | Opaque { of_kind = { order = None; _ }; _ } -> raise (Not_orderable x)
  | List (l, _) -> nested b (fun () -> List.iter (check_orderable b) l)
  | Vector (v, _) -> nested b (fun () -> vfold b (fun () x -> check_orderable b x) () v)
  | Map (m, _) -> nested b (fun () -> check_values b m)
  | _ -> ()

and check_values b = function
  | E -> ()
  | N (l, _, v, r, _, _) -> check_values b l; check_orderable b v; check_values b r

let rank = function
  | Nil -> 0
  | Bool _ -> 1
  | Number _ -> 2
  | String _ -> 3
  | Keyword _ -> 4
  | Symbol _ -> 5
  | List _ | Vector _ -> 6
  | Map _ -> 7
  | Set _ -> 8
  | Opaque { of_kind = { order = Some _; _ }; _ } -> 9
  | (Function _ | Error _ | Opaque _) as x -> raise (Not_orderable x)

let name_compare x y =
  let c =
    match x.namespace, y.namespace with
    | None, None -> 0
    | None, Some _ -> -1
    | Some _, None -> 1
    | Some x, Some y -> String.compare x y in
  if c <> 0 then c else String.compare x.name y.name

(* The order of two values known to be orderable. *)
let rec cmp b x y =
  tick b;
  match x, y with
  | Bool x, Bool y -> Bool.compare x y
  | Number nx, Number ny ->
    (match Sexp_number.compare b nx ny with
     | None -> raise (Not_orderable (if is_nan nx then x else y))
     | Some 0 ->
       (match nx, ny with
        | Double x, Double y -> Bool.compare (Float.sign_bit y) (Float.sign_bit x)
        | Double _, _ -> 1
        | _, Double _ -> -1
        | _ -> 0)
     | Some c -> if c < 0 then -1 else 1)
  | String x, String y -> String.compare x y
  | Keyword x, Keyword y | Symbol (x, _), Symbol (y, _) -> name_compare x y
  | (List _ | Vector _), (List _ | Vector _) ->
    nested b (fun () -> cmp_items b (cursor x) (cursor y))
  | Map (x, _), Map (y, _) | Set (x, _), Set (y, _) ->
    nested b (fun () -> cmp_entries b (entries x End) (entries y End))
  | ( Opaque ({ of_kind = { order = Some order; _ }; _ } as x),
      Opaque ({ of_kind = { order = Some _; _ }; _ } as y) ) ->
    let c = String.compare x.of_kind.title y.of_kind.title in
    if c <> 0 then c
    else if x.of_kind.mark == y.of_kind.mark then order x.holds y.holds
    else invalid_arg ("Sexp_value.compare: two ordered opaque types are named " ^ x.of_kind.title)
  | _ -> Int.compare (rank x) (rank y)

and cmp_items b x y =
  match next x, next y with
  | None, None -> 0
  | None, Some _ -> -1
  | Some _, None -> 1
  | Some (x, xs), Some (y, ys) ->
    let c = cmp b x y in
    if c <> 0 then c else cmp_items b xs ys

and cmp_entries b x y =
  match x, y with
  | End, End -> 0
  | End, More _ -> -1
  | More _, End -> 1
  | More (k, v, r, xs), More (k', v', r', ys) ->
    let c = cmp b k k' in
    if c <> 0 then c
    else
      let c = cmp b v v' in
      if c <> 0 then c else cmp_entries b (entries r xs) (entries r' ys)

let compare b x y =
  check_orderable b x;
  check_orderable b y;
  cmp b x y

(* Balanced trees *)

let height = function E -> 0 | N (_, _, _, _, h, _) -> h

let node l k v r =
  N (l, k, v, r, 1 + Int.max (height l) (height r), 1 + cardinal l + cardinal r)

let balance l k v r =
  let hl = height l and hr = height r in
  if hl > hr + 2 then
    match l with
    | N (ll, lk, lv, lr, _, _) when height ll >= height lr -> node ll lk lv (node lr k v r)
    | N (ll, lk, lv, N (lrl, lrk, lrv, lrr, _, _), _, _) ->
      node (node ll lk lv lrl) lrk lrv (node lrr k v r)
    | _ -> invalid_arg "Sexp_value.balance"
  else if hr > hl + 2 then
    match r with
    | N (rl, rk, rv, rr, _, _) when height rr >= height rl -> node (node l k v rl) rk rv rr
    | N (N (rll, rlk, rlv, rlr, _, _), rk, rv, rr, _, _) ->
      node (node l k v rll) rlk rlv (node rlr rk rv rr)
    | _ -> invalid_arg "Sexp_value.balance"
  else node l k v r

let rec tree_add b k v = function
  | E -> N (E, k, v, E, 1, 1)
  | N (l, k', v', r, h, n) ->
    let c = cmp b k k' in
    if c = 0 then N (l, k', v, r, h, n)
    else if c < 0 then balance (tree_add b k v l) k' v' r
    else balance l k' v' (tree_add b k v r)

let rec tree_find b k = function
  | E -> None
  | N (l, k', v, r, _, _) ->
    let c = cmp b k k' in
    if c = 0 then Some v else tree_find b k (if c < 0 then l else r)

(* The key of [m] equal to [k], as it is stored. *)
let rec tree_key b k = function
  | E -> None
  | N (l, k', _, r, _, _) ->
    let c = cmp b k k' in
    if c = 0 then Some k' else tree_key b k (if c < 0 then l else r)

let rec remove_first = function
  | E -> invalid_arg "Sexp_value.remove_first"
  | N (E, k, v, r, _, _) -> k, v, r
  | N (l, k, v, r, _, _) ->
    let k', v', l = remove_first l in
    k', v', balance l k v r

let rec tree_remove b k = function
  | E -> E
  | N (l, k', v, r, _, _) ->
    let c = cmp b k k' in
    if c < 0 then balance (tree_remove b k l) k' v r
    else if c > 0 then balance l k' v (tree_remove b k r)
    else
      match r with
      | E -> l
      | N _ ->
        let k, v, r = remove_first r in
        balance l k v r

let rec tree_fold b f acc = function
  | E -> acc
  | N (l, k, v, r, _, _) ->
    tick b;
    tree_fold b f (f (tree_fold b f acc l) k v) r

(* From the last entry to the first, to build lists in canonical order. *)
let rec tree_fold_back b f m acc =
  match m with
  | E -> acc
  | N (l, k, v, r, _, _) ->
    tick b;
    tree_fold_back b f l (f k v (tree_fold_back b f r acc))

module Vector = struct
  type t = vector

  let empty = vempty
  let length v = v.count
  let get = vget
  let push = vpush
  let set = vset
  let pop = vpop
  let of_list = vof_list
  let to_list = vto_list
  let fold = vfold
end

module Map = struct
  type t = map

  let empty = E
  let cardinal = cardinal
  let add b k v m = check_orderable b k; tree_add b k v m
  let find b k m = check_orderable b k; tree_find b k m
  let mem b k m = Option.is_some (find b k m)
  let remove b k m = check_orderable b k; tree_remove b k m
  let bindings b m = tree_fold_back b (fun k v acc -> (k, v) :: acc) m []
  let fold = tree_fold
end

module Set = struct
  type t = set

  let empty = E
  let cardinal = cardinal
  let find b x s = check_orderable b x; tree_key b x s
  let mem b x s = Option.is_some (find b x s)
  let add b x s = if mem b x s then s else tree_add b x Nil s
  let remove b x s = check_orderable b x; tree_remove b x s
  let elements b s = tree_fold_back b (fun x _ acc -> x :: acc) s []
  let fold b f acc s = tree_fold b (fun acc x _ -> f acc x) acc s
end

module Function = struct
  type t = func
  type nonrec implementation = implementation = ..

  let make ~name made_of = { called = name; made_of; identity = ref () }
  let name f = f.called
  let implementation f = f.made_of
  let same f g = f.identity == g.identity
end

module Opaque = struct
  type t = opaque
  type nonrec payload = payload = ..
  type nonrec kind = kind

  let kind ~name ~print ~equal ~compare =
    { title = name; print; same = equal; order = compare; mark = ref () }

  let make of_kind holds = Opaque { of_kind; holds }
  let kind_of o = o.of_kind
  let name kind = kind.title
  let payload o = o.holds
  let text o = o.of_kind.print o.holds
  let is kind o = kind.mark == o.of_kind.mark
end
