module B = Sexp_budget
module E = Sexp_eval
module N = Sexp_number
module V = Sexp_value

let keyword name = V.Keyword { V.namespace = None; name }
let integer n = V.Number (N.of_int n)

let map b entries =
  let add m (key, value) = V.Map.add b (keyword key) value m in
  V.Map (List.fold_left add V.Map.empty entries, V.no_annotation)

(* The vector of the descriptions of [items], in their order. *)
let vector b describe items =
  let push v item =
    B.tick b;
    V.Vector.push v (describe item) in
  V.Vector (List.fold_left push V.Vector.empty items, V.no_annotation)

let arity b = function
  | E.Exactly n -> integer n
  | E.At_least n -> vector b Fun.id [ integer n; keyword "more" ]

(* An interface is described outside any evaluation, so there is no budget to account it on. Its
   size is that of a list the host wrote: the budget that values require never runs out. *)
let unlimited () =
  B.start ~now:(fun () -> 0.) ~time_ms:infinity ~memory_bytes:infinity ~max_depth:max_int

let interface { E.namespace; natives } =
  let b = unlimited () in
  let native { E.name; arities; _ } =
    map b [ "name", V.String name; "arities", vector b (arity b) arities ] in
  let by_name (x : E.native_definition) (y : E.native_definition) =
    String.compare x.E.name y.E.name in
  map b
    [ "namespace", V.String namespace;
      "natives", vector b native (List.stable_sort by_name natives) ]

let namespace e name =
  let b = E.budget e in
  (* What the metadata of a definition states under [key], as an entry of its description. *)
  let stated metadata key =
    match Option.bind metadata (V.Map.find b (keyword key)) with
    | Some value -> [ key, value ]
    | None -> [] in
  let definition { E.name; metadata; defined_at = { V.source; line; column }; macro; _ } =
    map b
      ([ "name", V.String name; "macro", V.Bool macro; "source", V.String source;
         "line", integer line; "column", integer column ]
       @ stated metadata "doc" @ stated metadata "arglists") in
  let visible (d : E.definition) =
    B.tick b;
    Option.is_some d.E.value && not d.E.private_ in
  let definitions = List.filter visible (E.definitions e ~namespace:name) in
  map b [ "namespace", V.String name; "definitions", vector b definition definitions ]
