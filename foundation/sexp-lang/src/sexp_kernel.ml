module B = Sexp_budget
module E = Sexp_eval
module N = Sexp_number
module V = Sexp_value

(* A native first checks its arguments, left to right, then works. [Not_orderable] and
   [Division_by_zero] are left to the evaluator, which makes ordinary errors of them. *)

let fail category fmt =
  Printf.ksprintf (fun message -> raise (E.Raised (E.error ~category message))) fmt

let type_name = function
  | V.Nil -> "nil"
  | V.Bool _ -> "boolean"
  | V.Number (N.Integer _) -> "integer"
  | V.Number (N.Ratio _) -> "ratio"
  | V.Number (N.Double _) -> "double"
  | V.String _ -> "string"
  | V.Keyword _ -> "keyword"
  | V.Symbol _ -> "symbol"
  | V.List _ -> "list"
  | V.Vector _ -> "vector"
  | V.Map _ -> "map"
  | V.Set _ -> "set"
  | V.Function _ -> "function"
  | V.Error _ -> "error"
  | V.Opaque x -> V.Opaque.name (V.Opaque.kind_of x)

let expected name n what x =
  fail "type" "%s: argument %d: expected %s, got %s" name n what (type_name x)

(* A count that the evaluator refuses before the call. *)
let undeclared name = invalid_arg ("Sexp_kernel: undeclared arity of " ^ name)

let number name n = function V.Number x -> x | x -> expected name n "a number" x
let integer name n = function V.Number (N.Integer i) -> i | x -> expected name n "an integer" x
let string name n = function V.String s -> s | x -> expected name n "a string" x
let error_of name n = function V.Error e -> e | x -> expected name n "an error" x

let func name n = function
  | V.Function _ as f -> f
  | x -> expected name n "a function" x

let map_or_nil name n = function
  | V.Nil -> V.Map.empty
  | V.Map (m, _) -> m
  | x -> expected name n "a map or nil" x

let list l = V.List (l, V.no_annotation)
let vector v = V.Vector (v, V.no_annotation)
let map m = V.Map (m, V.no_annotation)
let int i = V.Number (N.of_int i)
let or_nil f = function None -> V.Nil | Some x -> f x
let keyword name = V.Keyword { V.namespace = None; name }

(* What is built from a collection keeps its metadata, but neither its location nor the forms of
   its literal, which would no longer be its content. *)
let like x = { V.no_annotation with V.metadata = (V.annotation x).V.metadata }

(* Loops *)

(* The limits are checked before an allocation of [n] parts of [size] bytes, unless it is small. *)
let reserve b n size = if n > 32 then B.reserve b (float_of_int n *. float_of_int size)

let length b l = List.fold_left (fun n _ -> B.tick b; n + 1) 0 l

(* [f] receives the number of each argument, the first being [from]. *)
let numbered b from f args =
  let _, results =
    List.fold_left (fun (n, results) x -> B.tick b; n + 1, f n x :: results) (from, []) args in
  List.rev results

let rec adjacent b holds = function
  | x :: (y :: _ as rest) -> B.tick b; holds x y && adjacent b holds rest
  | _ -> true

(* Sequences *)

let entry k v = vector V.Vector.(push (push empty k) v)

let view ?(what = "a sequence") name b n x =
  match x with
  | V.Nil -> []
  | V.List (l, _) -> l
  | V.Vector (v, _) -> reserve b (V.Vector.length v) 24; V.Vector.to_list b v
  | V.Map (m, _) ->
    reserve b (V.Map.cardinal m) 160;
    List.rev (V.Map.fold b (fun items k v -> entry k v :: items) [] m)
  | V.Set (s, _) -> reserve b (V.Set.cardinal s) 24; V.Set.elements b s
  | _ -> expected name n what x

(* Strings: valid UTF-8, indexed by scalar value *)

(* Whether a character starts at the byte [p], or the string ends there. *)
let starts s p = p = String.length s || Char.code s.[p] land 0xC0 <> 0x80

let characters b s =
  let rec go p n =
    if p = String.length s then n else (B.tick b; go (p + 1) (if starts s p then n + 1 else n)) in
  go 0 0

(* The byte where the character [i] starts, looked for from the start [p] of another. *)
let rec offset b s p i =
  B.tick b;
  if not (starts s p) then offset b s (p + 1) i
  else if i = 0 then p
  else offset b s (p + 1) (i - 1)

(* Indices *)

let units kind = if String.equal kind "string" then "characters" else "items"

let out_of_bounds name b kind count i =
  fail "out-of-bounds" "%s: index %s is out of bounds for a %s of %d %s" name
    (N.Integer.to_decimal b i) kind count (units kind)

(* An index from 0 to [count] included. *)
let within name b kind count i =
  match N.Integer.to_int i with
  | Some n when 0 <= n && n <= count -> n
  | _ -> out_of_bounds name b kind count i

(* The start and end of a slice, the arguments 2 and 3. [count] is computed once both are known to
   be integers. *)
let slice name b kind count bounds =
  let bounds = numbered b 2 (integer name) bounds in
  let count = count () in
  let start, stop =
    match bounds with
    | start :: stop :: _ -> start, stop
    | [ start ] -> start, N.Integer.of_int count
    | [] -> undeclared name in
  match N.Integer.to_int start, N.Integer.to_int stop with
  | Some first, Some last when 0 <= first && first <= last && last <= count -> first, last
  | _ ->
    fail "out-of-bounds" "%s: range %s..%s is out of bounds for a %s of %d %s" name
      (N.Integer.to_decimal b start) (N.Integer.to_decimal b stop) kind count (units kind)

(* Declarations: a function receives the name of its native, for its messages. *)

let native name arities f = { E.name; arities; call = f name }
let several name arities f = native name arities (fun name e args -> f name (E.budget e) args)
let any name f = several name [ E.At_least 0 ] f
let some name f = several name [ E.At_least 1 ] f

let unary name f =
  several name [ E.Exactly 1 ] (fun name b args ->
    match args with [ x ] -> f name b x | _ -> undeclared name)

let binary name f =
  several name [ E.Exactly 2 ] (fun name b args ->
    match args with [ x; y ] -> f name b x y | _ -> undeclared name)

(* Types, equality, order *)

let type_of x =
  let name = type_name x in
  match x, String.index_opt name '/' with
  | V.Opaque _, Some i when i > 0 && i < String.length name - 1 ->
    V.Keyword
      { V.namespace = Some (String.sub name 0 i);
        name = String.sub name (i + 1) (String.length name - i - 1) }
  | _ -> keyword name

(* A function and an error are equal to themselves only; the equality of an opaque value is its
   host's. *)
let identical b x y =
  match x, y with
  | V.Opaque x, V.Opaque y -> x == y
  | _ -> V.equal b x y

let basics =
  [ unary "type" (fun _ _ x -> type_of x);
    some "=" (fun _ b args -> V.Bool (adjacent b (V.equal b) args));
    binary "compare" (fun _ b x y -> int (Int.compare (V.compare b x y) 0));
    binary "identical?" (fun _ b x y -> V.Bool (identical b x y)) ]

(* Numbers *)

let numbers name b args = numbered b 1 (number name) args

let total op = function
  | [] -> None
  | x :: rest -> Some (V.Number (List.fold_left op x rest))

let accumulate op neutral name b args =
  Option.value (total (op b) (numbers name b args)) ~default:(int neutral)

let reduce_from op alone name b args =
  match numbers name b args with
  | [ x ] -> V.Number (alone b x)
  | args -> (match total (op b) args with Some x -> x | None -> undeclared name)

let relation holds name b args =
  let holds x y = match N.compare b x y with Some c -> holds c | None -> false in
  V.Bool (adjacent b holds (numbers name b args))

let integers f name b x y =
  let x = integer name 1 x in
  let y = integer name 2 y in
  V.Number (N.integer (f b x y))

let modulus b x y =
  let r = snd (N.Integer.divmod b x y) in
  if N.Integer.sign r * N.Integer.sign y < 0 then N.Integer.add b r y else r

let exact_parts name = function
  | V.Number (N.Integer n) -> n, N.Integer.one
  | V.Number (N.Ratio (n, d)) -> n, d
  | x -> expected name 1 "an exact number" x

let floor name b x =
  match N.to_exact b (number name 1 x) with
  | Some (N.Ratio (n, d)) ->
    let q = fst (N.Integer.divmod b n d) in
    N.integer (if N.Integer.sign n < 0 then N.Integer.sub b q N.Integer.one else q)
  | Some x -> x
  | None -> fail "arithmetic" "floor: not a finite number"

let double_is test name _ x =
  match number name 1 x with
  | N.Double x -> V.Bool (test x)
  | N.Integer _ | N.Ratio _ -> V.Bool false

(* Text and the reader *)

(* The characters of numbers, symbols and keywords, without the colon. *)
let token_char = function
  | 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9'
  | '*' | '+' | '!' | '-' | '_' | '\'' | '?' | '<' | '>' | '=' | '.' | '&' | '%' | '$'
  | '/' | '#' -> true
  | _ -> false

(* The value that the reader gives for [prefix ^ s], when [s] is made of the characters of one
   token: no space, comment, discarded form or nesting is let through to it. *)
let read ?(prefix = "") b s =
  let n = String.length s in
  let rec plain i = i = n || (B.tick b; token_char s.[i] && plain (i + 1)) in
  if n = 0 || s.[0] = '#' || not (plain 0) then None
  else begin
    reserve b n 2;
    match Sexp_reader.all b Sexp_reader.Data ~source:"" (prefix ^ s) with
    | [ (_, x) ] -> Some x
    | _ -> None
    | exception Sexp_reader.Error _ -> None
  end

let parse_number b s =
  match read b s with Some (V.Number _ as x) -> x | _ -> V.Nil

let symbol_name b s = match read b s with Some (V.Symbol (name, _)) -> Some name | _ -> None

let keyword_name b s =
  match read ~prefix:":" b s with Some (V.Keyword name) -> Some name | _ -> None

let numeric =
  let is_equal c = c = 0 in
  [ any "+" (accumulate N.add 0);
    any "*" (accumulate N.mul 1);
    some "-" (reduce_from N.sub (fun _ x -> N.negate x));
    some "/" (reduce_from N.div (fun b x -> N.div b (N.of_int 1) x));
    binary "quot" (integers (fun b x y -> fst (N.Integer.divmod b x y)));
    binary "rem" (integers (fun b x y -> snd (N.Integer.divmod b x y)));
    binary "mod" (integers modulus);
    some "<" (relation (fun c -> c < 0));
    some "<=" (relation (fun c -> c <= 0));
    some ">" (relation (fun c -> c > 0));
    some ">=" (relation (fun c -> c >= 0));
    some "==" (relation is_equal);
    unary "double" (fun name b x -> V.Number (N.double (N.to_double b (number name 1 x))));
    unary "numerator" (fun name _ x -> V.Number (N.integer (fst (exact_parts name x))));
    unary "denominator" (fun name _ x -> V.Number (N.integer (snd (exact_parts name x))));
    unary "floor" (fun name b x -> V.Number (floor name b x));
    unary "nan?" (double_is Float.is_nan);
    unary "infinite?" (double_is (fun x -> Float.abs x = Float.infinity));
    unary "parse-number" (fun name b x -> parse_number b (string name 1 x)) ]

(* Strings and names *)

let contents b buf =
  reserve b (Buffer.length buf) 1;
  V.String (Buffer.contents buf)

(* A buffer that grows copies what it holds: twice the length is reserved. *)
let add_text b buf s =
  reserve b (String.length s) 2;
  Buffer.add_string buf s

let str _ b args =
  let buf = Buffer.create 64 in
  List.iter
    (fun x ->
      B.tick b;
      match x with
      | V.Nil -> ()
      | V.String s -> add_text b buf s
      | x -> Sexp_printer.print b buf x)
    args;
  contents b buf

let pr_str _ b args =
  let buf = Buffer.create 64 in
  List.iteri
    (fun i x ->
      B.tick b;
      if i > 0 then Buffer.add_char buf ' ';
      Sexp_printer.print b buf x)
    args;
  contents b buf

let subs name b args =
  match args with
  | x :: bounds ->
    let s = string name 1 x in
    let start, stop = slice name b "string" (fun () -> characters b s) bounds in
    let first = offset b s 0 start in
    let last = offset b s first (stop - start) in
    reserve b (last - first) 1;
    V.String (String.sub s first (last - first))
  | [] -> undeclared name

let index_of name b args =
  match args with
  | x :: y :: from ->
    let s = string name 1 x in
    let sub = string name 2 y in
    let from = numbered b 3 (integer name) from in
    let from =
      match from with
      | [] -> 0
      | from :: _ -> within name b "string" (characters b s) from in
    let n = String.length s and m = String.length sub in
    let rec same p i = i = m || (B.tick b; s.[p + i] = sub.[i] && same p (i + 1)) in
    (* [i] is the index of the character that starts at the byte [p]. *)
    let rec go p i =
      B.tick b;
      if p + m > n then V.Nil
      else if same p 0 then int i
      else if p = n then V.Nil
      else go (offset b s p 1) (i + 1) in
    go (offset b s 0 from) from
  | _ -> undeclared name

let codepoints name b x =
  let s = string name 1 x in
  reserve b (String.length s) 48;
  let rec go p items =
    if p < 0 then items
    else begin
      B.tick b;
      if starts s p then
        let u = Uchar.utf_decode_uchar (String.get_utf_8_uchar s p) in
        go (p - 1) (int (Uchar.to_int u) :: items)
      else go (p - 1) items
    end in
  vector (V.Vector.of_list b (go (String.length s - 1) []))

let from_codepoints name b x =
  let what = "a sequence of Unicode scalar values" in
  let buf = Buffer.create 64 in
  List.iter
    (fun item ->
      B.tick b;
      match item with
      | V.Number (N.Integer i) ->
        (match N.Integer.to_int i with
         | Some u when Uchar.is_valid u -> Buffer.add_utf_8_uchar buf (Uchar.of_int u)
         | _ -> expected name 1 what x)
      | _ -> expected name 1 what x)
    (view ~what name b 1 x);
  contents b buf

(* [symbol] and [keyword]: [parse] reads the text of one, [make] builds it from its name and [own]
   recognizes a value that is one already. *)
let naming what parse make own name b args =
  let checked n x wanted =
    let { V.namespace; name = local } = wanted in
    let text = match namespace with None -> local | Some ns -> String.concat "/" [ ns; local ] in
    match parse b text with
    | Some found when found = wanted -> make found
    | _ -> expected name n what x in
  match args with
  | [ x ] when own x -> x
  | [ (V.String s as x) ] ->
    (match parse b s with Some found -> make found | None -> expected name 1 what x)
  | [ (V.Symbol (wanted, _) | V.Keyword wanted) as x ] -> checked 1 x wanted
  | [ x ] -> expected name 1 "a name" x
  | [ ns; local ] ->
    let namespace =
      match ns with
      | V.Nil -> None
      | V.String s -> Some s
      | _ -> expected name 1 "a string or nil" ns in
    let text = string name 2 local in
    if Option.is_some namespace then ignore (checked 1 ns { V.namespace; name = "x" });
    checked 2 local { V.namespace; name = text }
  | _ -> undeclared name

let gensym name e args =
  match args with
  | [] -> E.gensym e "g"
  | x :: _ ->
    let base = string name 1 x in
    (match symbol_name (E.budget e) base with
     | Some { V.namespace = None; _ }
       when not (String.contains base '/' || String.contains base '#') ->
       E.gensym e base
     | _ -> expected name 1 "a valid symbol name" x)

let one_or_two = [ E.Exactly 1; E.Exactly 2 ]
let two_or_three = [ E.Exactly 2; E.Exactly 3 ]

let texts =
  [ any "str" str;
    any "pr-str" pr_str;
    several "subs" two_or_three subs;
    several "index-of" two_or_three index_of;
    unary "codepoints" codepoints;
    unary "from-codepoints" from_codepoints;
    several "symbol" one_or_two
      (naming "a valid symbol name" symbol_name
         (fun name -> V.Symbol (name, V.no_annotation))
         (function V.Symbol _ -> true | _ -> false));
    several "keyword" one_or_two
      (naming "a valid keyword name" keyword_name
         (fun name -> V.Keyword name)
         (function V.Keyword _ -> true | _ -> false));
    unary "name" (fun name _ x ->
      match x with
      | V.String _ -> x
      | V.Symbol (x, _) | V.Keyword x -> V.String x.V.name
      | _ -> expected name 1 "a name" x);
    unary "namespace" (fun name _ x ->
      match x with
      | V.Symbol (x, _) | V.Keyword x -> or_nil (fun ns -> V.String ns) x.V.namespace
      | _ -> expected name 1 "a symbol or a keyword" x);
    native "gensym" [ E.Exactly 0; E.Exactly 1 ] gensym ]

(* Collections *)

let hash_map name b args =
  let n = length b args in
  if n land 1 = 1 then fail "type" "%s: expected an even number of arguments, got %d" name n;
  let rec go m = function
    | k :: v :: rest -> B.tick b; go (V.Map.add b k v m) rest
    | _ -> m in
  map (go V.Map.empty args)

(* The first item of a map or set, without visiting the others. *)
let first name b x =
  let exception Found of V.t in
  match
    match x with
    | V.Vector (v, _) when V.Vector.length v > 0 -> V.Vector.get v 0
    | V.Map (m, _) -> V.Map.fold b (fun _ k v -> raise (Found (entry k v))) V.Nil m
    | V.Set (s, _) -> V.Set.fold b (fun _ x -> raise (Found x)) V.Nil s
    | _ -> match view name b 1 x with [] -> V.Nil | x :: _ -> x
  with
  | x -> x
  | exception Found x -> x

let count name b x =
  match x with
  | V.Nil -> 0
  | V.List (l, _) -> length b l
  | V.Vector (v, _) -> V.Vector.length v
  | V.Map (m, _) -> V.Map.cardinal m
  | V.Set (s, _) -> V.Set.cardinal s
  | V.String s -> characters b s
  | _ -> expected name 1 "a collection or a string" x

let vector_item v i =
  match N.Integer.to_int i with
  | Some i when 0 <= i && i < V.Vector.length v -> Some (V.Vector.get v i)
  | _ -> None

let list_item b l i =
  let rec go i = function
    | [] -> None
    | x :: rest -> B.tick b; if i = 0 then Some x else go (i - 1) rest in
  match N.Integer.to_int i with Some i when i >= 0 -> go i l | _ -> None

let nth name b args =
  match args with
  | x :: i :: default ->
    let kind, find, count =
      match x with
      | V.List (l, _) -> "list", list_item b l, fun () -> length b l
      | V.Vector (v, _) -> "vector", vector_item v, fun () -> V.Vector.length v
      | _ -> expected name 1 "a list or a vector" x in
    let i = integer name 2 i in
    (match find i, default with
     | Some x, _ | None, x :: _ -> x
     | None, [] -> out_of_bounds name b kind (count ()) i)
  | _ -> undeclared name

(* The item of a set equal to [x]. Sets only tell whether there is one: where two equal values can
   be told apart, by their kind or metadata, it is looked for. *)
let set_item b x s =
  let exception Found of V.t in
  if not (V.Set.mem b x s) then None
  else
    match x with
    | V.Nil | V.Bool _ | V.Number _ | V.String _ | V.Keyword _ -> Some x
    | _ ->
      match V.Set.fold b (fun () y -> if V.equal b x y then raise (Found y)) () s with
      | () -> None
      | exception Found y -> Some y

let lookup name b x k =
  match x, k with
  | V.Nil, _ -> None
  | V.Map (m, _), _ -> V.Map.find b k m
  | V.Set (s, _), _ -> set_item b k s
  | V.Vector (v, _), V.Number (N.Integer i) -> vector_item v i
  | V.Vector _, _ -> None
  | _ -> expected name 1 "a map, a set, a vector or nil" x

let get name b args =
  match args with
  | x :: k :: default ->
    (match lookup name b x k, default with
     | Some x, _ | None, x :: _ -> x
     | None, [] -> V.Nil)
  | _ -> undeclared name

let contains name b x k =
  match x with
  | V.Set (s, _) -> V.Bool (V.Set.mem b k s)
  | _ -> V.Bool (Option.is_some (lookup name b x k))

let assoc name b args =
  match args with
  | [] -> undeclared name
  | x :: pairs ->
    if length b pairs land 1 = 1 then fail "type" "%s: expected a value for each key" name;
    let check_key =
      match x with
      | V.Nil | V.Map _ -> fun _ _ -> ()
      | V.Vector _ -> fun n k -> ignore (integer name n k)
      | _ -> expected name 1 "a map, a vector or nil" x in
    let rec check n = function
      | k :: _ :: rest -> B.tick b; check_key n k; check (n + 2) rest
      | _ -> () in
    check 2 pairs;
    let rec fold add acc = function
      | k :: v :: rest -> B.tick b; fold add (add acc k v) rest
      | _ -> acc in
    match x with
    | V.Vector (v, _) ->
      let set v k x =
        let count = V.Vector.length v in
        let i = within name b "vector" count (integer name 2 k) in
        if i = count then V.Vector.push v x else V.Vector.set v i x in
      V.Vector (fold set v pairs, like x)
    | _ -> V.Map (fold (fun m k v -> V.Map.add b k v m) (map_or_nil name 1 x) pairs, like x)

let each b f acc items = List.fold_left (fun acc x -> B.tick b; f acc x) acc items

let dissoc name b args =
  match args with
  | V.Nil :: _ -> V.Nil
  | x :: keys ->
    V.Map (each b (fun m k -> V.Map.remove b k m) (map_or_nil name 1 x) keys, like x)
  | [] -> undeclared name

let disj name b args =
  match args with
  | V.Nil :: _ -> V.Nil
  | (V.Set (s, _) as x) :: items ->
    V.Set (each b (fun s x -> V.Set.remove b x s) s items, like x)
  | x :: _ -> expected name 1 "a set or nil" x
  | [] -> undeclared name

let conj name b args =
  match args with
  | [ (V.Nil | V.List _ | V.Vector _ | V.Map _ | V.Set _) as x ] -> x
  | V.Nil :: items -> list (each b (fun l x -> x :: l) [] items)
  | (V.List (l, _) as x) :: items -> V.List (each b (fun l x -> x :: l) l items, like x)
  | (V.Vector (v, _) as x) :: items -> V.Vector (each b V.Vector.push v items, like x)
  | (V.Set (s, _) as x) :: items -> V.Set (each b (fun s x -> V.Set.add b x s) s items, like x)
  | (V.Map (m, _) as x) :: items ->
    let addition n = function
      | V.Vector (v, _) when V.Vector.length v = 2 ->
        fun m -> V.Map.add b (V.Vector.get v 0) (V.Vector.get v 1) m
      | V.Map (more, _) -> fun m -> V.Map.fold b (fun m k v -> V.Map.add b k v m) m more
      | item -> expected name n "a map entry" item in
    V.Map (each b (fun m add -> add m) m (numbered b 2 addition items), like x)
  | x :: _ -> expected name 1 "a collection" x
  | [] -> undeclared name

(* The list of one side of the entries of a map. *)
let side pick name b x =
  let m = map_or_nil name 1 x in
  if V.Map.cardinal m = 0 then V.Nil
  else begin
    reserve b (V.Map.cardinal m) 24;
    list (List.rev (V.Map.fold b (fun items k v -> pick k v :: items) [] m))
  end

let peek name _ x =
  match x with
  | V.Nil | V.List ([], _) -> V.Nil
  | V.List (x :: _, _) -> x
  | V.Vector (v, _) ->
    let n = V.Vector.length v in
    if n = 0 then V.Nil else V.Vector.get v (n - 1)
  | _ -> expected name 1 "a list, a vector or nil" x

let pop name _ x =
  match x with
  | V.Nil -> V.Nil
  | V.List (_ :: rest, _) -> V.List (rest, like x)
  | V.Vector (v, _) when V.Vector.length v > 0 -> V.Vector (V.Vector.pop v, like x)
  | V.List _ | V.Vector _ -> fail "out-of-bounds" "%s: the %s is empty" name (type_name x)
  | _ -> expected name 1 "a list, a vector or nil" x

let subvec name b args =
  match args with
  | (V.Vector (v, _)) :: bounds ->
    let start, stop = slice name b "vector" (fun () -> V.Vector.length v) bounds in
    reserve b (stop - start) 24;
    let rec go i items =
      if i < start then items else (B.tick b; go (i - 1) (V.Vector.get v i :: items)) in
    vector (V.Vector.of_list b (go (stop - 1) []))
  | x :: _ -> expected name 1 "a vector" x
  | [] -> undeclared name

let reduce name e args =
  match args with
  | [ f; init; x ] ->
    let b = E.budget e in
    let f = func name 1 f in
    each b (fun acc x -> E.apply e f [ acc; x ]) init (view name b 3 x)
  | _ -> undeclared name

(* The order of two items by a comparator, as an integer. *)
let by_comparator name e f x y =
  let b = E.budget e in
  let refuse r =
    fail "type" "%s: the comparator's result: expected a number or a boolean, got %s" name
      (type_name r) in
  let sign r n = match N.compare b n (N.of_int 0) with Some c -> c | None -> refuse r in
  B.tick b;
  match E.apply e f [ x; y ] with
  | V.Bool true -> -1
  | V.Number n as r -> sign r n
  | V.Bool false ->
    (match E.apply e f [ y; x ] with
     | V.Bool after -> if after then 1 else 0
     | V.Number n as r -> if sign r n < 0 then 1 else 0
     | r -> refuse r)
  | r -> refuse r

(* [List.stable_sort] recurs to a depth logarithmic in the length. *)
let sort name e args =
  let b = E.budget e in
  let sorted order l =
    reserve b (length b l) 48;
    list (List.stable_sort order l) in
  match args with
  | [ x ] ->
    let l = view name b 1 x in
    (* One item alone is never compared. *)
    List.iter (V.check_orderable b) l;
    sorted (V.compare b) l
  | [ f; x ] ->
    let f = func name 1 f in
    sorted (by_comparator name e f) (view name b 2 x)
  | _ -> undeclared name

let apply name e args =
  let b = E.budget e in
  match args with
  | f :: args ->
    let f = func name 1 f in
    let rec spread n before = function
      | [ last ] -> each b (fun args x -> x :: args) (view name b n last) before
      | x :: rest -> B.tick b; spread (n + 1) (x :: before) rest
      | [] -> undeclared name in
    E.apply e f (spread 2 [] args)
  | [] -> undeclared name

let collections =
  [ any "list" (fun _ _ args -> list args);
    any "vector" (fun _ b args -> vector (V.Vector.of_list b args));
    any "hash-set" (fun _ b args ->
      V.Set (each b (fun s x -> V.Set.add b x s) V.Set.empty args, V.no_annotation));
    any "hash-map" hash_map;
    unary "seq" (fun name b x ->
      match x, view name b 1 x with
      | _, [] -> V.Nil
      | V.List _, _ -> x
      | _, l -> list l);
    unary "first" first;
    unary "rest" (fun name b x ->
      match view name b 1 x with [] -> list [] | _ :: rest -> list rest);
    binary "cons" (fun name b x rest -> list (x :: view name b 2 rest));
    unary "count" (fun name b x -> int (count name b x));
    several "nth" two_or_three nth;
    several "get" two_or_three get;
    binary "contains?" contains;
    several "assoc" [ E.At_least 3 ] assoc;
    some "dissoc" dissoc;
    some "conj" conj;
    some "disj" disj;
    unary "keys" (side (fun k _ -> k));
    unary "vals" (side (fun _ v -> v));
    unary "peek" peek;
    unary "pop" pop;
    several "subvec" two_or_three subvec;
    unary "vec" (fun name b x ->
      match x with
      | V.Vector (v, _) -> vector v
      | _ -> vector (V.Vector.of_list b (view name b 1 x)));
    native "reduce" [ E.Exactly 3 ] reduce;
    native "sort" one_or_two sort;
    native "apply" [ E.At_least 2 ] apply ]

(* Errors and metadata *)

(* An error value of the arguments from [n] on: a message, data and an optional cause. *)
let make_error name n category args =
  match args with
  | message :: data :: cause ->
    let message = string name n message in
    let data = map_or_nil name (n + 1) data in
    let cause =
      match cause with
      | [] | V.Nil :: _ -> None
      | V.Error cause :: _ -> Some cause
      | x :: _ -> expected name (n + 2) "an error or nil" x in
    V.Error { V.message; data; category; location = None; trace = []; cause }
  | _ -> undeclared name

let error name _ args =
  match args with
  | V.Keyword category :: args -> make_error name 2 category args
  | x :: _ -> expected name 1 "a keyword" x
  | [] -> undeclared name

let record b fields =
  map (List.fold_left (fun m (k, v) -> V.Map.add b (keyword k) v m) V.Map.empty fields)

let location b { V.source; line; column } =
  record b [ "source", V.String source; "line", int line; "column", int column ]

let frame b { V.kind; label; site } =
  let kind = match kind with V.Call -> "call" | V.Expansion -> "expansion" in
  record b
    [ "kind", keyword kind; "label", V.String label; "site", or_nil (location b) site ]

let part name f = unary name (fun name b x -> f b (error_of name 1 x))

let with_meta name _ x metadata =
  match x with
  | V.Symbol _ | V.List _ | V.Vector _ | V.Map _ | V.Set _ ->
    let metadata =
      match metadata with V.Nil -> None | m -> Some (map_or_nil name 2 m) in
    V.annotate { (V.annotation x) with V.metadata } x
  | _ -> expected name 1 "a symbol or a collection" x

(* The evaluator returns a form that it does not expand as it is; an expansion equal to its form
   would expand to itself for ever. *)
let rec macroexpand e form =
  let b = E.budget e in
  B.tick b;
  let expansion = E.macroexpand_1 e form in
  if expansion == form || V.equal b expansion form then expansion else macroexpand e expansion

let one_form f = fun name e args -> match args with [ form ] -> f e form | _ -> undeclared name

let errors =
  [ several "error" [ E.Exactly 3; E.Exactly 4 ] error;
    several "ex-info" two_or_three (fun name _ args ->
      make_error name 1 { V.namespace = None; name = "user" } args);
    part "ex-message" (fun _ e -> V.String e.V.message);
    part "ex-data" (fun _ e -> map e.V.data);
    part "ex-category" (fun _ e -> V.Keyword e.V.category);
    part "ex-cause" (fun _ e -> or_nil (fun cause -> V.Error cause) e.V.cause);
    part "ex-location" (fun b (e : V.error) -> or_nil (location b) e.location);
    part "ex-trace" (fun b e ->
      vector (V.Vector.of_list b (numbered b 0 (fun _ f -> frame b f) e.V.trace)));
    unary "meta" (fun _ _ x -> or_nil map (V.annotation x).V.metadata);
    binary "with-meta" with_meta;
    native "macroexpand-1" [ E.Exactly 1 ] (one_form E.macroexpand_1);
    native "macroexpand" [ E.Exactly 1 ] (one_form macroexpand) ]

let interface =
  { E.namespace = "sexp-lang.kernel";
    natives = List.concat [ basics; numeric; texts; collections; errors ] }
