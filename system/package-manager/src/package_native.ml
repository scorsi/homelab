module B = Sexp_budget
module D = Package_declaration
module E = Sexp_eval
module V = Sexp_value

type package = { declared : D.t; required : (string * package) list }

let declaration package = package.declared
let required package = package.required
let name package = package.declared.name
let equal a b = D.equal a.declared b.declared

(* Values *)

type V.Opaque.payload += Package of package

(* The language gives the functions of a type the payloads of that type only. *)
let package_of = function
  | Package package -> package
  | _ -> invalid_arg "Package_native: payload of another type"

let packages =
  V.Opaque.kind ~name:"package/package"
    ~print:(fun payload -> name (package_of payload))
    ~equal:(fun a b -> equal (package_of a) (package_of b))
    ~compare:None

let package = function
  | V.Opaque value when V.Opaque.is packages value -> Some (package_of (V.Opaque.payload value))
  | _ -> None

(* Errors *)

let fail category fmt =
  Printf.ksprintf (fun message -> raise (E.Raised (E.error ~category message))) fmt

let invalid fmt = fail "package/invalid" fmt

(* The kernel's own [type], whose result names the kinds of values in its argument errors. *)
let type_of =
  let is_type (native : E.native_definition) = String.equal native.name "type" in
  (List.find is_type Sexp_kernel.interface.natives).call

let expected e argument what value =
  let kind = match type_of e [value] with
    | V.Keyword {namespace = None; name} -> name
    | V.Keyword {namespace = Some namespace; name} -> namespace ^ "/" ^ name
    | _ -> invalid_arg "Package_native: the kernel's type is not a keyword" in
  fail "type" "package: argument %d: expected %s, got %s" argument what kind

(* Fields *)

let keyword name = V.Keyword {V.namespace = None; name}

let find budget fields key = V.Map.find budget (keyword key) fields

let items budget = function
  | V.List (items, _) -> Some items
  | V.Vector (items, _) -> Some (V.Vector.to_list budget items)
  | _ -> None

(* Checking a text splits it, and a component of no character takes 40 bytes: a string and a
   list cell. The budget is asked before the text is handled. *)
let charge budget text =
  B.reserve budget (40. *. float_of_int (String.length text));
  text

let check_keys budget name fields =
  List.iter (fun (key, _) ->
      B.tick budget;
      match key with
      | V.Keyword {namespace = None; name = "build" | "fetch" | "commands" | "requires"} -> ()
      | V.Keyword {namespace = None; name = key} -> invalid "%s: unknown field :%s" name key
      | key ->
          invalid "%s: a field name is a keyword without namespace, not %s" name
            (Sexp_printer.to_string budget key)) (V.Map.bindings budget fields)

let list budget name key value =
  match items budget value with
  | Some items -> items
  | None -> invalid "%s: field :%s: expected a list" name key

let build budget name fields =
  match find budget fields "build", find budget fields "fetch" with
  | Some _, Some _ -> invalid "%s: a package has one origin, :build or :fetch, not both" name
  | None, None -> invalid "%s: missing origin, :build or :fetch" name
  | None, Some _ -> invalid "%s: origin :fetch is not implemented" name
  | Some value, None -> list budget name "build" value

let placement budget name number value : D.unread_placement =
  B.tick budget;
  let refuse fmt =
    Printf.ksprintf (invalid "%s: field :build: placement %d: %s" name number) fmt in
  let fields = match value with
    | V.Map (fields, _) -> fields
    | _ -> refuse "expected a map" in
  List.iter (fun (key, _) ->
      B.tick budget;
      match key with
      | V.Keyword {namespace = None; name = "directory" | "outputs" | "target"} -> ()
      | key -> refuse "unknown key %s" (Sexp_printer.to_string budget key))
    (V.Map.bindings budget fields);
  let given key = match find budget fields key with
    | Some value -> value
    | None -> refuse "missing :%s" key in
  let directory = given "directory" in
  let outputs = given "outputs" in
  let target = given "target" in
  let text key value = B.tick budget; match value with
    | V.String text -> charge budget text
    | _ -> refuse ":%s: wrong type" key in
  {read_directory = (fun () -> text "directory" directory);
   read_outputs = (fun () -> match outputs with
       | V.Keyword {namespace = None; name = "all"} -> None
       | V.Keyword _ -> refuse ":outputs: invalid value"
       | value ->
           match items budget value with
           | Some items -> Some (List.map (text "outputs") items)
           | None -> refuse ":outputs: wrong type");
   read_target = (fun () -> text "target" target)}

(* The items of a required list, each given by [read] when it is asked for. *)
let required_list budget name fields key read () =
  let value = match find budget fields key with
    | Some value -> value
    | None -> invalid "%s: missing field :%s" name key in
  let read item =
    B.tick budget;
    match read item with
    | Some item -> item
    | None -> invalid "%s: field :%s: wrong type" name key in
  Seq.map read (List.to_seq (list budget name key value)) ()

(* The keys and the origin are checked when the first placement is asked for, which is after the
   name, as the reference orders them. *)
let make budget ~project name fields =
  let required = ref [] in
  let text = function V.String text -> Some (charge budget text) | _ -> None in
  let requirement value = match package value with
    | None -> Option.map (fun label -> label, false) (text value)
    | Some package ->
        let other = package.declared.name in
        required := (other, package) :: !required;
        Some (project ^ ":" ^ other, true) in
  let unread = {
    D.placements = (fun () ->
        check_keys budget name fields;
        Seq.mapi (fun i value -> placement budget name (i + 1) value)
          (List.to_seq (build budget name fields)) ());
    command_names = required_list budget name fields "commands" text;
    requirements = required_list budget name fields "requires" requirement;
  } in
  match D.check ~project ~name:(charge budget name) unread with
  | Ok declared -> {declared; required = List.rev !required}
  | Error message -> invalid "%s" message

let interface ~project =
  if not (D.name project) then invalid_arg "Package_native.interface: invalid project name";
  let call e = function
    | [V.String name; V.Map (fields, _)] ->
        V.Opaque.make packages (Package (make (E.budget e) ~project name fields))
    | [V.String _; value] -> expected e 2 "a map" value
    | [value; _] -> expected e 1 "a string" value
    (* The evaluator checks the count of arguments before the call. *)
    | _ -> invalid_arg "Package_native: undeclared arity of package" in
  {E.namespace = "package.native"; natives = [{E.name = "package"; arities = [E.Exactly 2]; call}]}
