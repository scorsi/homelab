module B = Sexp_budget
module D = Declaration
module E = Sexp_eval
module V = Sexp_value

(* [encoded] is the bytes of the normalized fields. They decide equality and order, which have no
   budget to walk the fields under. *)
type target = {
  fields : D.unnamed;
  rule : string;
  encoded : string;
  references : (string * target) list;
  named : D.t option;
}

let rule target = target.rule
let name target = Option.map D.name target.named
let declaration target = target.named
let references target = target.references

(* [Option.compare] puts [None] first, as the order of target values does. *)
let compare a b =
  match String.compare a.rule b.rule with
  | 0 ->
    (match Option.compare String.compare (name a) (name b) with
     | 0 -> String.compare a.encoded b.encoded
     | order -> order)
  | order -> order

let equal a b = compare a b = 0

type V.Opaque.payload += Target of target | Glob of string

(* The language gives the functions of a type the payloads of that type only. *)
let foreign () = invalid_arg "Build_native: payload of another type"
let target_of = function Target target -> target | _ -> foreign ()
let pattern_of = function Glob pattern -> pattern | _ -> foreign ()

let targets =
  V.Opaque.kind ~name:"build/target"
    ~print:(fun payload ->
        let target = target_of payload in
        match name target with None -> target.rule | Some name -> target.rule ^ " " ^ name)
    ~equal:(fun a b -> equal (target_of a) (target_of b))
    ~compare:(Some (fun a b -> compare (target_of a) (target_of b)))

let globs =
  V.Opaque.kind ~name:"build/glob" ~print:pattern_of
    ~equal:(fun a b -> String.equal (pattern_of a) (pattern_of b))
    ~compare:(Some (fun a b -> String.compare (pattern_of a) (pattern_of b)))

let target = function
  | V.Opaque value when V.Opaque.is targets value -> Some (target_of (V.Opaque.payload value))
  | _ -> None

let glob = function
  | V.Opaque value when V.Opaque.is globs value -> Some (pattern_of (V.Opaque.payload value))
  | _ -> None

(* Errors *)

let fail category fmt =
  Printf.ksprintf (fun message -> raise (E.Raised (E.error ~category message))) fmt

let invalid fmt = fail "build/invalid" fmt

(* The kernel's own [type], whose result names the kinds of values in its argument errors. *)
let type_of =
  let is_type (native : E.native_definition) = String.equal native.name "type" in
  (List.find is_type Sexp_kernel.interface.natives).call

let expected e native argument what value =
  let kind = match type_of e [value] with
    | V.Keyword {namespace = None; name} -> name
    | V.Keyword {namespace = Some namespace; name} -> namespace ^ "/" ^ name
    | _ -> invalid_arg "Build_native: the kernel's type is not a keyword"
  in
  fail "type" "%s: argument %d: expected %s, got %s" native argument what kind

(* The evaluator checks the count of arguments before the call. *)
let undeclared native = invalid_arg ("Build_native: undeclared arity of " ^ native)

(* Rule functions *)

let is_sequence (D.Field field) = match D.sort field with
  | D.Dependencies (Sequence _) | D.Texts (_, Sequence _) -> true
  | D.Dependencies Set | D.Texts (_, Set) | D.Sources | D.Text _ | D.Symbol _ -> false

let is_dependencies (D.Field field) = match D.sort field with
  | D.Dependencies _ -> true
  | D.Texts _ | D.Sources | D.Text _ | D.Symbol _ -> false

(* Checking a text splits it, a path into its components and a label into its names, and a
   component of no character takes 40 bytes: a string and a list cell. The budget is asked before
   the text is handled, so that the work of a native is within the limits of the evaluation. *)
let charge budget text = B.reserve budget (40. *. float_of_int (String.length text))

let scalar budget value =
  let text make s = charge budget s; make s in
  match value, glob value with
  | _, Some pattern -> text (fun s -> D.Pattern s) pattern
  | V.String s, None -> text (fun s -> D.Str s) s
  | V.Keyword {namespace = None; name}, None -> text (fun s -> D.Atom s) name
  | _ -> D.Other false

let items budget = function
  | V.List (items, _) -> Some items
  | V.Vector (items, _) -> Some (V.Vector.to_list budget items)
  | V.Set (items, _) -> Some (V.Set.elements budget items)
  | _ -> None

(* The bytes of checked fields. The buffer that they are written to doubles as it grows. *)
let encode budget fields =
  let scalar n = function
    | D.Str s | D.Atom s | D.Pattern s -> B.tick budget; n + 5 + String.length s
    | D.Other _ -> n
  in
  let field n = function
    | _, D.Scalar x -> scalar n x
    | _, D.Items xs -> List.fold_left scalar n xs
  in
  let fields = D.unnamed_fields fields in
  B.reserve budget (2. *. float_of_int (List.fold_left field 0 fields));
  match D.encode_fields fields with
  | Ok bytes -> bytes
  | Error error -> invalid_arg ("Build_native: " ^ error.message)

let rule_function registry rule =
  let schema = Common.Map.of_list (D.rule_fields registry rule) in
  let check e fields =
    let budget = E.budget e in
    let tick () = B.tick budget in
    (* What only a value of the language can be is checked here, the rest by [Declaration]. *)
    let field (given, references) (key, value) =
      tick ();
      let key = match key with
        | V.Keyword {namespace = None; name} -> name
        | key ->
          invalid "%s: a field name is a keyword without namespace, not %s" rule
            (Sexp_printer.to_string budget key)
      in
      let field = match Common.Map.find_opt key schema with
        | Some field -> field
        | None -> invalid "%s: unknown field :%s" rule key
      in
      (match value with
       | V.Set _ when is_sequence field ->
         invalid "%s: field :%s: a set has no order, write a vector" rule key
       | _ -> ());
      let dependency (raw, references) item =
        tick ();
        match target item with
        | Some ({named = Some declaration; _} as target) ->
          let name = D.name declaration in
          D.Str (":" ^ name) :: raw, (name, target) :: references
        | Some {named = None; _} ->
          invalid "%s: field :%s: a target value that deftarget has not named cannot be referenced"
            rule key
        | None ->
          (match item with
           | V.String s when String.starts_with ~prefix:":" s ->
             invalid "%s: field :%s: a target of this build file is referenced by value" rule key
           | _ -> scalar budget item :: raw, references)
      in
      match items budget value with
      | None -> (key, D.Scalar (scalar budget value)) :: given, references
      | Some items when is_dependencies field ->
        let raw, references = List.fold_left dependency ([], references) items in
        (key, D.Items (List.rev raw)) :: given, references
      | Some items ->
        (key, D.Items (List.map (fun item -> tick (); scalar budget item) items)) :: given, references
    in
    let given, references =
      List.fold_left field ([], []) (V.Map.bindings budget fields) in
    match D.validate_unnamed ~tick registry ~rule given with
    | Ok fields ->
      {fields; rule; encoded = encode budget fields; references = List.rev references; named = None}
    | Error {category; field = Some key; message} ->
      (match category with
       | D.Missing_field -> invalid "%s: missing field :%s" rule key
       | D.Misplaced_glob ->
         invalid "%s: field :%s: a glob is only valid in a list of sources" rule key
       | D.Wrong_type -> invalid "%s: field :%s: wrong type" rule key
       | D.Invalid_value -> invalid "%s: field :%s: invalid value" rule key
       | D.Duplicate_item -> invalid "%s: field :%s: duplicate item" rule key
       | D.Unknown_rule | D.Invalid_name | D.Unknown_field | D.Duplicate_field | D.Unknown_target
       | D.Malformed_wire | D.Non_canonical -> invalid_arg ("Build_native: " ^ message))
    | Error {field = None; message; _} -> invalid_arg ("Build_native: " ^ message)
  in
  let call e = function
    | [V.Map (fields, _)] -> V.Opaque.make targets (Target (check e fields))
    | [value] -> expected e rule 1 "a map" value
    | _ -> undeclared rule
  in
  {E.name = rule; arities = [E.Exactly 1]; call}

(* [glob] and [target] *)

let glob_function =
  let call e = function
    | [V.String pattern] ->
      charge (E.budget e) pattern;
      if not (Lexical.pattern pattern) then invalid "glob: invalid pattern %s" pattern;
      V.Opaque.make globs (Glob pattern)
    | [value] -> expected e "glob" 1 "a string" value
    | _ -> undeclared "glob"
  in
  {E.name = "glob"; arities = [E.Exactly 1]; call}

let target_function =
  let call e = function
    | [name; value] ->
      let name = match name with
        | V.String name -> name
        | value -> expected e "target" 1 "a string" value
      in
      let target = match target value with
        | Some target -> target
        | None -> expected e "target" 2 "a target value" value
      in
      (* The name is a text that is checked: the budget is asked first, as for a pattern. *)
      charge (E.budget e) name;
      let declaration = match D.with_name target.fields name with
        | Ok declaration -> declaration
        | Error _ -> invalid "target: invalid target name %s" name
      in
      (match target.named with
       | Some other -> invalid "target: the value is already named %s" (D.name other)
       | None -> V.Opaque.make targets (Target {target with named = Some declaration}))
    | _ -> undeclared "target"
  in
  {E.name = "target"; arities = [E.Exactly 2]; call}

let interface registry =
  {E.namespace = "build.native";
   natives = glob_function :: target_function :: List.map (rule_function registry) (D.rules registry)}
