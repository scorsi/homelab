module B = Sexp_budget
module D = Declaration
module V = Sexp_value

(* As Sexp_describe does for an interface: what is described is what the binary registers, outside
   any evaluation, so the budget that values require never runs out. *)
let budget = B.start ~now:(fun () -> 0.) ~time_ms:infinity ~memory_bytes:infinity ~max_depth:max_int

let keyword name = V.Keyword {namespace = None; name}
let integer n = V.Number (Sexp_number.of_int n)
let vector items = V.Vector (V.Vector.of_list budget items, V.no_annotation)
let strings texts = vector (List.map (fun text -> V.String text) texts)
let map entries =
  V.Map (List.fold_left (fun map (key, value) -> V.Map.add budget (keyword key) value map)
           V.Map.empty entries, V.no_annotation)

let order : D.order -> V.t = function
  | Set -> keyword "set"
  | Sequence {unique = true} -> keyword "unique-sequence"
  | Sequence {unique = false} -> keyword "sequence"

let text (text : D.text) =
  let kind name entries = map (("kind", keyword name) :: entries) in
  let identifier ({first; rest; max_length} : D.identifier) =
    ["first", V.String first; "rest", V.String rest; "max", integer max_length] in
  match text with
  | Token -> kind "token" []
  | Relative -> kind "path" []
  | Leaf -> kind "leaf" []
  | Enum values -> kind "enum" ["values", strings values]
  | Identifier name -> kind "identifier" (identifier name)
  | Identifier_setting {name; reserved} ->
      kind "setting" (("reserved", strings reserved) :: identifier name)

let field (name, D.Field field) =
  let entry kind entries = map (("name", V.String name) :: ("type", keyword kind) :: entries) in
  match D.sort field with
  | D.Text valid -> entry "string" ["text", text valid]
  | D.Symbol valid -> entry "keyword" ["text", text valid]
  | D.Texts (valid, items) -> entry "strings" ["order", order items; "text", text valid]
  | D.Sources -> entry "sources" ["order", order Set]
  | D.Dependencies items -> entry "dependencies" ["order", order items]

let rule registry (backend : Rule.t) name =
  let toolchain = match backend.toolchain with
    | Some toolchain -> V.String toolchain
    | None -> V.Nil in
  map ["rule", V.String name; "implementation", V.String backend.implementation;
       "toolchain", toolchain; "fields", vector (List.map field (D.rule_fields registry name))]

let lines registry backends =
  Sexp_describe.interface (Build_native.interface registry) ::
  List.map (fun name -> rule registry (Common.Map.find name backends) name) (D.rules registry)
  |> List.map (Sexp_printer.to_string budget)
