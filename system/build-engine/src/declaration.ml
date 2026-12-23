module Names = Map.Make (String)

type visibility = Public | Product
type source = Path of string | Glob of string
type target_ref = Local of string | Qualified of string * string
type order = Set | Sequence of { unique : bool }
type identifier = { first : string; rest : string; max_length : int }
type text =
  | Token | Relative | Leaf | Enum of string list
  | Identifier of identifier
  | Identifier_setting of { name : identifier; reserved : string list }

type _ sort =
  | Text : text -> string sort
  | Symbol : text -> string sort
  | Sources : source list sort
  | Dependencies : order -> target_ref list sort
  | Texts : text * order -> string list sort

type scalar = Str of string | Atom of string | Pattern of string | Other of bool
type raw = Scalar of scalar | Items of scalar list

type 'a field = { key : string; sort : 'a sort }
type packed = Field : 'a field -> packed
type schema = { rule : string; required : packed list }
type registry = packed Names.t Names.t
type binding = Binding : 'a field * 'a -> binding
type unnamed = { rule : string; fields : binding Names.t }
type t = { rule : string; name : string; fields : binding Names.t }
type project = { name : string; product : string; targets : t list; exports : (string * visibility) list }

type category =
  | Unknown_rule | Invalid_name | Missing_field | Unknown_field | Duplicate_field
  | Wrong_type | Invalid_value | Duplicate_item | Misplaced_glob
  | Unknown_target | Malformed_wire | Non_canonical
type error = { category : category; field : string option; message : string }
exception Invalid of error
let reject ?field category message = raise (Invalid {category; field; message})
let checked f = try Ok (f ()) with Invalid error -> Error error

let field key sort = {key; sort}
let schema ~rule required = {rule; required}
let schema_rule (schema : schema) = schema.rule
let schema_fields (schema : schema) =
  List.sort String.compare (List.map (fun (Field f) -> f.key) schema.required)

(* The native interface of build files has these functions beside one for each rule. *)
let reserved_rules = ["glob"; "target"]

let registry schemas =
  let add kind key value map =
    if not (Lexical.name key) || Names.mem key map then
      reject Invalid_name ("invalid or duplicate " ^ kind ^ " " ^ key);
    Names.add key value map
  in
  match checked (fun () ->
      List.fold_left (fun registry (schema : schema) ->
          if List.mem schema.rule reserved_rules then
            reject Invalid_name ("reserved rule name " ^ schema.rule ^ ": build.native has a function of that name");
          let fields = List.fold_left (fun fields (Field f as packed) ->
              add "field" f.key packed fields) Names.empty schema.required in
          add "rule" schema.rule fields registry) Names.empty schemas) with
  | Ok registry -> Ok registry
  | Error error -> Error error.message

let rules registry = List.map fst (Names.bindings registry)
let rule_fields registry rule = match Names.find_opt rule registry with
  | Some fields -> Names.bindings fields
  | None -> invalid_arg ("Declaration.rule_fields: unknown rule " ^ rule)
let sort field = field.sort

let token s =
  let rec loop i =
    i = String.length s ||
    (s.[i] <> '\000' && Lexical.whitespace s i = 0 && loop (i + 1))
  in
  s <> "" && String.is_valid_utf_8 s && loop 0

let identifier {first; rest; max_length} s =
  let n = String.length s in
  let rec loop i = i = n || (String.contains rest s.[i] && loop (i + 1)) in
  n > 0 && n <= max_length && String.is_valid_utf_8 s && String.contains first s.[0] && loop 1

let text sort s =
  match sort with
  | Token -> token s
  | Relative -> Lexical.relative s
  | Leaf -> Lexical.leaf s
  | Enum choices -> String.is_valid_utf_8 s && List.mem s choices
  | Identifier name -> identifier name s
  | Identifier_setting {name; reserved} ->
      let valid_name s = identifier name s && not (List.mem s reserved) in
      match String.index_opt s '=' with
      | None -> valid_name s
      | Some i ->
          let n = String.length s in
          let rec valid_value j =
            j = n - 1 ||
            (match s.[j] with '\000' | '\r' | '\n' | '"' -> false | _ -> valid_value (j + 1))
          in
          n - i >= 3 && s.[i + 1] = '"' && s.[n - 1] = '"' &&
          valid_name (String.sub s 0 i) && String.is_valid_utf_8 s && valid_value (i + 2)

let label s = match String.split_on_char ':' s with
  | [""; target] when Lexical.name target -> Some (Local target)
  | [project; target] when Lexical.name project && Lexical.name target -> Some (Qualified (project, target))
  | _ -> None

let has_glob = function Pattern _ | Other true -> true | _ -> false
let charge_text tick s =
  (* Even one value can be much larger than the reader's input chunks. *)
  for _ = 1 to 1 + String.length s / 256 do tick () done

let normalize tick invalid order xs =
  match order with
  | Sequence {unique = false} -> xs
  | Set | Sequence {unique = true} ->
      let sorted = List.sort (fun a b -> tick (); compare a b) xs in
      let rec unique = function
        | a :: (b :: _ as rest) ->
            tick ();
            if a = b then invalid Duplicate_item "duplicate item";
            unique rest
        | _ -> ()
      in
      unique sorted;
      if order = Set then sorted else xs

let invalid field category description =
  reject ~field:field.key category (description ^ " in #:" ^ field.key)
let wrong field ~glob =
  if glob then invalid field Misplaced_glob "glob outside a sources list"
  else invalid field Wrong_type "wrong type"
let wrong_scalar field x = wrong field ~glob:(has_glob x)

let checked_text tick field pred s =
  charge_text tick s;
  if not (pred s) then invalid field Invalid_value "invalid value";
  s

(* An item of each sort of list. *)
let source tick field = function
  | Str s -> Path (checked_text tick field Lexical.relative s)
  | Pattern s -> Glob (checked_text tick field Lexical.pattern s)
  | x -> wrong_scalar field x
let dependency tick field = function
  | Str s ->
      charge_text tick s;
      (match label s with Some label -> s, label | None -> invalid field Invalid_value "invalid label")
  | x -> wrong_scalar field x
let text_item tick field sort = function
  | Str s -> checked_text tick field (text sort) s
  | x -> wrong_scalar field x

let decode_field : type a. (unit -> unit) -> a field -> raw -> a = fun tick f raw ->
  let wrong_shape () =
    match raw with
    | Scalar x -> wrong_scalar f x
    | Items xs -> wrong f ~glob:(List.exists (fun x -> tick (); has_glob x) xs)
  in
  let items decode = function
    | Items xs -> List.map (fun x -> tick (); decode x) xs
    | _ -> wrong_shape ()
  in
  let normalize order xs = normalize tick (invalid f) order xs in
  match f.sort with
  | Text sort -> (match raw with Scalar (Str s) -> checked_text tick f (text sort) s | _ -> wrong_shape ())
  | Symbol sort -> (match raw with Scalar (Atom s) -> checked_text tick f (text sort) s | _ -> wrong_shape ())
  | Sources -> items (source tick f) raw |> normalize Set
  | Dependencies order -> items (dependency tick f) raw |> normalize order |> List.map snd
  | Texts (sort, order) -> items (text_item tick f sort) raw |> normalize order

(* The check of the items of a list as they are read, each against the schema and, in a set, against
   the one before it; none for a field that takes no list. The faults are those of [decode_field],
   and a set that is not in order. *)
let item_check (Field f) =
  let each order decode =
    let previous = ref None in
    Some (fun x ->
        let item = decode x in
        (match order, !previous with
         | Set, Some before ->
             let order = compare before item in
             if order = 0 then invalid f Duplicate_item "duplicate item";
             if order > 0 then reject Non_canonical "unordered fields or set items"
         | Set, None | Sequence _, _ -> ());
        previous := Some item) in
  match f.sort with
  | Text _ | Symbol _ -> None
  | Sources -> each Set (source ignore f)
  | Dependencies order -> each order (dependency ignore f)
  | Texts (sort, order) -> each order (text_item ignore f sort)

let find_rule registry rule = match Names.find_opt rule registry with
  | Some required -> required
  | None -> reject Unknown_rule ("unknown rule " ^ rule)

let check_name name =
  if not (Lexical.name name) then reject Invalid_name "invalid target name"

let check_key required seen key =
  if not (Names.mem key required) then reject ~field:key Unknown_field ("unknown keyword: #:" ^ key);
  if Names.mem key seen then reject ~field:key Duplicate_field ("duplicate keyword: #:" ^ key)

let check_fields tick required fields =
  let raw = List.fold_left (fun seen (key, value) ->
      tick ();
      check_key required seen key;
      Names.add key value seen) Names.empty fields in
  Names.mapi (fun key (Field f) ->
      tick ();
      match Names.find_opt key raw with
      | None -> reject ~field:key Missing_field ("missing keyword: #:" ^ key)
      | Some raw -> Binding (f, decode_field tick f raw)) required

let validate ~tick registry ~rule ~name fields = checked (fun () ->
    tick ();
    let required = find_rule registry rule in
    check_name name;
    {rule; name; fields = check_fields tick required fields})

let validate_unnamed ~tick registry ~rule fields = checked (fun () ->
    tick ();
    let required = find_rule registry rule in
    ({rule; fields = check_fields tick required fields} : unnamed))

let with_name (unnamed : unnamed) name = checked (fun () ->
    check_name name;
    {rule = unnamed.rule; name; fields = unnamed.fields})

let rule (t : t) = t.rule
let name (t : t) = t.name

type (_, _) equality = Equal : ('a, 'a) equality
let same_sort : type a b. a sort -> b sort -> (a, b) equality option = fun a b ->
  match a, b with
  | Text a, Text b when a = b -> Some Equal
  | Symbol a, Symbol b when a = b -> Some Equal
  | Sources, Sources -> Some Equal
  | Dependencies a, Dependencies b when a = b -> Some Equal
  | Texts (a, order_a), Texts (b, order_b) when a = b && order_a = order_b -> Some Equal
  | _ -> None

let get : type a. t -> a field -> a option = fun t field ->
  match Names.find_opt field.key t.fields with
  | None -> None
  | Some (Binding (stored, value)) ->
      match same_sort field.sort stored.sort with Some Equal -> Some value | None -> None

let equal (a : t) (b : t) =
  a.rule = b.rule && a.name = b.name && Names.equal (=) a.fields b.fields

let sorted ?(tick = ignore) compare describe xs =
  let rec check = function
    | a :: (b :: _ as rest) ->
        tick ();
        if compare a b >= 0 then reject Non_canonical ("unordered or duplicate " ^ describe);
        check rest
    | _ -> ()
  in
  check xs;
  xs

(* The same check on the elements of a list as they are read. *)
let ascending describe =
  let previous = ref None in
  fun key ->
    (match !previous with
     | Some before when String.compare before key >= 0 ->
         reject Non_canonical ("unordered or duplicate " ^ describe)
     | Some _ | None -> ());
    previous := Some key

let by_name a b = String.compare (name a) (name b)
let by_export (a, _) (b, _) = String.compare a b
let check_project name product =
  if not (Lexical.name name) then reject Invalid_name "invalid project name";
  if not (Lexical.name product) then reject Invalid_name "invalid product name"

let check_export names target =
  if not (Lexical.name target) then reject Invalid_name "invalid export target";
  if not (Names.mem target names) then reject Unknown_target ("export of unknown target :" ^ target)

let target_names tick targets =
  List.fold_left (fun names (target : t) -> tick (); Names.add target.name () names) Names.empty targets

let make_project ~tick ~name ~product targets exports =
  let names = target_names tick targets in
  List.iter (fun (target, _) -> tick (); check_export names target) exports;
  {name; product; targets; exports}

let project ~tick ~name ~product ~exports targets = checked (fun () ->
    check_project name product;
    let targets = List.sort (fun a b -> tick (); by_name a b) targets in
    let exports = List.sort (fun a b -> tick (); by_export a b) exports in
    make_project ~tick ~name ~product (sorted ~tick by_name "targets" targets)
      (sorted ~tick by_export "exports" exports))

let label_text = function Local name -> ":" ^ name | Qualified (project, name) -> project ^ ":" ^ name
let raw_value (Binding (f, value)) = match f.sort with
  | Text _ -> Scalar (Str value)
  | Symbol _ -> Scalar (Atom value)
  | Sources -> Items (List.map (function Path s -> Str s | Glob s -> Pattern s) value)
  | Dependencies _ -> Items (List.map (fun label -> Str (label_text label)) value)
  | Texts _ -> Items (List.map (fun s -> Str s) value)

module Wire = struct
  (* The next bytes of the input, taken from it, and how many it still has. *)
  type reader = { bytes : int -> string; remaining : unit -> int }
  let read data =
    let pos = ref 0 in
    let remaining () = String.length data - !pos in
    let bytes n =
      if n < 0 || n > remaining () then reject Malformed_wire "truncated field";
      let taken = String.sub data !pos n in
      pos := !pos + n;
      taken in
    {bytes; remaining}

  let bytes r n = r.bytes n
  let u8 r = String.get_uint8 (bytes r 1) 0
  let u32 r = Int32.to_int (String.get_int32_le (bytes r 4) 0) land 0xffffffff
  let sized r = bytes r (u32 r)
  let str r =
    let s = sized r in
    if not (String.is_valid_utf_8 s) then reject Malformed_wire "invalid UTF-8";
    s
  let list r read =
    let n = u32 r in
    if n > r.remaining () then reject Malformed_wire "truncated list";
    List.init n (fun _ -> read r)
  let header kind = "HBLD" ^ String.make 1 (Char.chr kind) ^ "\004"
  let start r kind =
    if bytes r 6 <> header kind then reject Malformed_wire "wrong header"
  let finish r =
    if r.remaining () <> 0 then reject Malformed_wire "trailing bytes"

  let put_u8 b = Buffer.add_uint8 b
  let put_u32 b n =
    if n > 0xffffffff then reject Malformed_wire "field exceeds u32";
    Buffer.add_int32_le b (Int32.of_int n)
  let put_str b s = put_u32 b (String.length s); Buffer.add_string b s
  let put_list b put xs = put_u32 b (List.length xs); List.iter (put b) xs

  let scalar r = function
    | 1 -> Str (str r)
    | 2 -> Atom (str r)
    | 3 -> Pattern (str r)
    | _ -> reject Malformed_wire "unknown scalar tag"
  (* [item] is given each item of a list when it is read, and may refuse it. *)
  let raw ~item r = match u8 r with
    | 4 -> Items (list r (fun r -> let x = scalar r (u8 r) in item x; x))
    | tag -> Scalar (scalar r tag)
  (* The value of a field that takes no list: the items of a list are read to say what is wrong
     with it, and not kept. *)
  let single field r = match u8 r with
    | 4 ->
        let n = u32 r and glob = ref false in
        if n > r.remaining () then reject Malformed_wire "truncated list";
        for _ = 1 to n do if has_glob (scalar r (u8 r)) then glob := true done;
        wrong field ~glob:!glob
    | tag -> Scalar (scalar r tag)
  let put_scalar b = function
    | Str s -> put_u8 b 1; put_str b s
    | Atom s -> put_u8 b 2; put_str b s
    | Pattern s -> put_u8 b 3; put_str b s
    | Other _ -> assert false
  let put_raw b = function
    | Scalar x -> put_scalar b x
    | Items xs -> put_u8 b 4; put_list b put_scalar xs

  let put_fields b = put_list b (fun b (key, value) -> put_str b key; put_raw b value)
end

let get_ok = function Ok x -> x | Error error -> raise (Invalid error)

let raw_fields fields = List.map (fun (key, value) -> key, raw_value value) (Names.bindings fields)
let declared_fields (t : t) = raw_fields t.fields
let unnamed_fields (unnamed : unnamed) = raw_fields unnamed.fields

let encode_fields fields = checked (fun () ->
    let text s = if not (String.is_valid_utf_8 s) then reject Malformed_wire "invalid UTF-8" in
    let scalar = function
      | Str s | Atom s | Pattern s -> text s
      | Other _ -> reject Wrong_type "value outside the declaration vocabulary" in
    List.iter (fun (name, value) ->
        text name;
        match value with
        | Scalar x -> scalar x
        | Items xs -> List.iter scalar xs) fields;
    let b = Buffer.create 256 in
    Wire.put_fields b fields;
    Buffer.contents b)

let decode_value ~bytes ~remaining = checked (fun () ->
    Wire.raw ~item:ignore {bytes; remaining})

(* Each element is checked when it is read, so that an invalid one ends the reading before what
   follows it is built. [validate] then finds what only the whole declaration tells: an absent
   field, a repeated item of a sequence. *)
let read_target registry ascend r =
  let open Wire in
  let rule = str r in
  let required = find_rule registry rule in
  let name = str r in
  check_name name;
  ascend name;
  let seen = ref Names.empty in
  let raw = list r (fun r ->
      let key = str r in
      check_key required !seen key;
      seen := Names.add key () !seen;
      let (Field field as packed) = Names.find key required in
      key, match item_check packed with
      | Some item -> raw ~item r
      | None -> single field r) in
  let target = get_ok (validate ~tick:ignore registry ~rule ~name raw) in
  if raw <> declared_fields target then reject Non_canonical "unordered fields or set items";
  target

let encode_declaration project =
  let open Wire in
  let b = Buffer.create 256 in
  Buffer.add_string b (header 1);
  put_str b project.name;
  put_str b project.product;
  put_list b (fun b t ->
      put_str b (rule t);
      put_str b (name t);
      put_fields b (declared_fields t)) project.targets;
  put_list b (fun b (target, visibility) ->
      put_str b target;
      put_u8 b (match visibility with Product -> 1 | Public -> 2)) project.exports;
  Buffer.contents b

let decode_declaration registry data = checked (fun () ->
    let open Wire in
    let r = read data in
    start r 1;
    let name = str r in
    let product = str r in
    check_project name product;
    let targets = list r (read_target registry (ascending "targets")) in
    let names = target_names ignore targets and ascend = ascending "exports" in
    let exports = list r (fun r ->
        let target = str r in
        check_export names target;
        ascend target;
        let visibility = match u8 r with
          | 1 -> Product | 2 -> Public | _ -> reject Malformed_wire "unknown export visibility" in
        target, visibility) in
    finish r;
    make_project ~tick:ignore ~name ~product targets exports)

let package_path path =
  if path <> "" && (not (Lexical.relative path) || List.mem ".git" (Lexical.components path)) then
    reject Invalid_value "invalid package path"

let by_path (a, _) (b, _) = String.compare a b
let encode_bundle packages = checked (fun () ->
    let open Wire in
    let b = Buffer.create 512 in
    Buffer.add_string b (header 2);
    let packages = List.sort by_path packages |> sorted by_path "package paths" in
    put_list b (fun b (path, project) ->
        package_path path;
        put_str b path;
        put_str b (encode_declaration project)) packages;
    Buffer.contents b)

let decode_bundle registry data = checked (fun () ->
    let open Wire in
    let r = read data in
    start r 2;
    let ascend = ascending "package paths" in
    let packages = list r (fun r ->
        let path = str r in
        package_path path;
        ascend path;
        let data = sized r in
        match decode_declaration registry data with
        | Ok project -> path, project
        | Error error ->
            let file = if path = "" then "build.sexp" else path ^ "/build.sexp" in
            raise (Invalid {error with message = file ^ ": " ^ error.message})) in
    finish r;
    packages)
