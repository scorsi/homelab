(* The corpus states the contract of build.native independently of the OCaml adapter. *)
module B = Sexp_budget
module E = Sexp_eval
module V = Sexp_value

module Names = Set.Make (String)

let source = "native-test"
let namespace = "build"
let ns_form = "(ns build {:project \"case\" :product \"case\"} (:require [build.native :as n]))\n"

(* The fixed ns form implicitly requires sexp-lang.core. Supply the two definitions
   needed by the corpus from foundation/sexp-lang/modules/core.sexp, in memory. *)
let core = {|(ns sexp-lang.core {:sexp-lang/core false})
(def reverse (fn* reverse [coll] (reduce conj () coll)))
(def concat
  (fn* concat [& colls]
    (reverse (reduce (fn* [acc coll] (reduce conj acc coll)) () colls))))
|}

let budget () =
  B.start ~now:Sys.time ~time_ms:60_000. ~memory_bytes:1_073_741_824. ~max_depth:10_000

let resolver input : E.resolver =
  let found source bytes = Ok { E.source; bytes; exports = V.Map.empty } in
  { E.find =
      (function
       | "build" -> found source (ns_form ^ input)
       | "sexp-lang.core" -> found "native-test-core" core
       | _ -> Error "no such module in this test");
    visible = (fun ~requirer:_ ~required:_ -> Ok ()) }

type outcome = {
  headline : string;
  location : V.location option;
  trace : V.frame list;
}

let ending ?location ?(trace = []) headline = { headline; location; trace }

let evaluate interface input =
  let limits = budget () in
  let host = { E.resolver = resolver input; interfaces = [ Sexp_kernel.interface; interface ] } in
  let e = E.create limits ~namespace:"hlab-build" host in
  match E.load e namespace with
  | E.Value _ ->
    (match E.definition e ~namespace "result" with
     | Some { E.value = Some value; _ } -> ending ("value " ^ Sexp_printer.to_string limits value)
     | _ -> ending "no value for the definition result")
  | E.Error error ->
    let category = Sexp_printer.to_string limits (V.Keyword error.V.category) in
    ending ?location:error.V.location ~trace:error.V.trace ("error " ^ category ^ " " ^ error.V.message)
  | E.Analysis_refusal refusal ->
    ending ~location:refusal.E.location ~trace:refusal.E.expansions ("refused " ^ refusal.E.message)
  | E.Load_refusal refusal -> ending ?location:refusal.E.location ("load refused " ^ refusal.E.message)
  | E.Reader_refusal refusal -> ending ~location:refusal.Sexp_reader.location ("reader " ^ refusal.Sexp_reader.message)
  | E.Cancelled -> ending "cancelled"
  | E.Limit kind ->
    let name = match kind with B.Time -> "time" | B.Memory -> "memory" | B.Depth -> "depth" | B.Grace -> "grace" in
    ending ("limit " ^ name)

let show_place (place : V.location) =
  Printf.sprintf "%s:%d:%d" place.source place.line place.column

let show_outcome result =
  let place = Option.fold ~none:"" ~some:(fun p -> " at " ^ show_place p) result.location in
  let frame (f : V.frame) =
    let kind = match f.kind with V.Call -> "" | V.Expansion -> "^" in
    kind ^ f.label ^ "@" ^ Option.fold ~none:"-" ~some:show_place f.site
  in
  let trace = match result.trace with [] -> "" | frames -> " trace " ^ String.concat " " (List.map frame frames) in
  result.headline ^ place ^ trace

(* The native corpus uses the kernel corpus's input escapes and three expectation kinds. *)
type case = {
  where : string;
  id : string;
  subject : string;
  input : string;
  expected : string;
  place : V.location option;
}

exception Corpus of string * string

let invalid where message = raise (Corpus (where, message))

let split word text =
  match String.index_opt text word with
  | None -> (text, "")
  | Some i -> (String.sub text 0 i, String.sub text (i + 1) (String.length text - i - 1))

let decimal = function '0' .. '9' -> true | _ -> false

let location where text : V.location =
  let l, c = split ':' text in
  let positive s =
    if s = "" || not (String.for_all decimal s) then invalid where ("invalid location " ^ text);
    match int_of_string_opt s with
    | Some n when n > 0 -> n
    | _ -> invalid where ("invalid location " ^ text)
  in
  { source; line = positive l; column = positive c }

let subject where id =
  let valid name =
    name <> "" && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) name
  in
  let name, scenario = split '.' id in
  let valid_name =
    match String.split_on_char '/' name with
    | [ native ] -> valid native
    | [ rule; field ] -> valid rule && valid field
    | _ -> false
  in
  if valid_name && (name = id || valid scenario) then name
  else invalid where "expected NATIVE or RULE/FIELD, optionally followed by .SCENARIO"

let unescape where text =
  let len = String.length text and out = Buffer.create (String.length text) in
  let digit = function
    | '0' .. '9' as c -> Char.code c - Char.code '0'
    | 'a' .. 'f' as c -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' as c -> Char.code c - Char.code 'A' + 10
    | _ -> invalid where "\\x needs two hexadecimal digits"
  in
  let rec loop i =
    if i < len then begin
      let c, next =
        if text.[i] <> '\\' then (text.[i], i + 1)
        else if i + 1 = len then invalid where "a backslash ends the input line"
        else
          match text.[i + 1] with
          | 'n' -> ('\n', i + 2)
          | 't' -> ('\t', i + 2)
          | 'r' -> ('\r', i + 2)
          | 's' -> (' ', i + 2)
          | '\\' -> ('\\', i + 2)
          | 'x' when i + 3 < len -> (Char.chr (16 * digit text.[i + 2] + digit text.[i + 3]), i + 4)
          | 'x' -> invalid where "\\x needs two hexadecimal digits"
          | c -> invalid where (Printf.sprintf "unknown input escape \\%c" c)
      in
      Buffer.add_char out c;
      loop next
    end
  in
  loop 0;
  Buffer.contents out

let parse path =
  let directives =
    In_channel.with_open_bin path In_channel.input_all
    |> String.split_on_char '\n'
    |> List.mapi (fun i text -> (Printf.sprintf "%s:%d" path (i + 1), text))
    |> List.filter_map (fun (where, text) ->
        if text = "" || text.[0] = '#' then None
        else begin
          (match text.[String.length text - 1] with
           | ' ' | '\t' | '\r' -> invalid where "trailing whitespace (write a final input space as \\s)"
           | _ -> ());
          let word, rest = split ' ' text in
          Some (where, word, rest)
        end)
  in
  let rec read_input acc = function
    | (where, "in", text) :: rest -> read_input (unescape where text :: acc) rest
    | rest -> (List.rev acc, rest)
  in
  let expectation start = function
    | (_, "value", text) :: rest when text <> "" -> ("value " ^ text, None, rest)
    | (where, "error", text) :: rest ->
      let category, message = split ' ' text in
      if String.length category < 2 || category.[0] <> ':' || message = "" then
        invalid where "error needs a :category and a message";
      (match rest with
       | (site, "at", text_at) :: rest -> ("error " ^ text, Some (location site text_at), rest)
       | _ -> invalid where "error needs an at LINE:COLUMN line")
    | (where, "refused", text) :: rest ->
      let place, message = split ' ' text in
      if message = "" then invalid where "refused needs a location and a message";
      ("refused " ^ message, Some (location where place), rest)
    | (where, _, _) :: _ -> invalid where "expected value, error or refused"
    | [] -> invalid start "a case needs an expectation"
  in
  let rec cases acc = function
    | [] -> List.rev acc
    | (where, "case", id) :: rest ->
      let subject = subject where id in
      let inputs, rest = read_input [] rest in
      if inputs = [] then invalid where "a case needs an in line";
      let expected, place, rest = expectation where rest in
      let case = { where; id; subject; input = String.concat "" inputs; expected; place } in
      cases (case :: acc) rest
    | (where, _, _) :: _ -> invalid where "expected case ID"
  in
  match cases [] directives with
  | [] -> invalid path "no case in this file"
  | found -> found

let failures = ref 0

let fail id message =
  incr failures;
  Printf.printf "FAIL %s: %s\n%!" id message

let run_case interface case =
  (* Even if the first outcome is wrong, run a second fresh evaluation and
     check purity independently of the fixture's expectation. *)
  let observe () =
    try evaluate interface case.input with
    | exn -> ending ("unexpected exception: " ^ Printexc.to_string exn)
  in
  let first = observe () in
  let second = observe () in
  let where = case.where ^ " " ^ case.id in
  let expected = ending ?location:case.place case.expected in
  let disagreement =
    if first.headline = expected.headline && first.location = expected.location then []
    else [ Printf.sprintf "expected %s\n  received %s" (show_outcome expected) (show_outcome first) ]
  in
  let nondeterminism =
    if first = second then []
    else [ Printf.sprintf "fresh evaluations differ\n  first: %s\n  second: %s"
             (show_outcome first) (show_outcome second) ]
  in
  match disagreement @ nondeterminism with
  | [] -> ()
  | problems -> fail where (String.concat "\n  " problems)

let read_corpus dir =
  let files =
    Sys.readdir dir |> Array.to_list |> List.filter (fun file -> Filename.check_suffix file ".cases")
    |> List.sort String.compare
  in
  if files = [] then fail dir "no .cases files";
  List.filter_map
    (fun file ->
       let path = Filename.concat dir file in
       match parse path with
       | cases -> Some (path, cases)
       | exception Corpus (where, message) -> fail where message; None
       | exception Sys_error message -> fail path message; None)
    files

let backends =
  [ Files_rules.backend; Rust_rules.backend; Ocaml_rules.backend; C_rules.backend ]

let expected_natives =
  [ ("c-test", 1); ("files", 1); ("glob", 1); ("ocaml-binary", 1); ("ocaml-library", 1);
    ("ocaml-test", 1); ("rust-binary", 1); ("rust-library", 1); ("rust-staticlib", 1);
    ("rust-test", 1); ("target", 2) ]

let inspect interface =
  let b = budget () in
  let description = Sexp_describe.interface interface in
  let natives =
    List.map (fun (name, count) -> Printf.sprintf "{:arities [%d] :name %S}" count name) expected_natives
  in
  let expected = "{:namespace \"build.native\" :natives [" ^ String.concat " " natives ^ "]}" in
  let actual = Sexp_printer.to_string b description in
  if actual = expected then Printf.printf "PASS build.native interface (%d natives)\n%!" (List.length natives)
  else fail "build.native interface" (Printf.sprintf "expected %s\n  received %s" expected actual);
  let entry key = function
    | V.Map (map, _) -> V.Map.find b (V.Keyword { namespace = None; name = key }) map
    | _ -> None
  in
  match entry "natives" description with
  | Some (V.Vector (entries, _)) ->
    List.map
      (fun definition ->
         match entry "name" definition with
         | Some (V.String name) -> name
         | _ -> failwith "native description entry has no name")
      (V.Vector.to_list b entries)
  | _ -> failwith "native description has no list of natives"

let check_coverage native_names corpus =
  let fields =
    List.concat_map
      (fun (backend : Rule.t) ->
         List.concat_map
           (fun schema ->
              let rule = Declaration.schema_rule schema in
              List.map (fun field -> rule ^ "/" ^ field) (Declaration.schema_fields schema))
           backend.schemas)
      backends
  in
  let expected = Names.of_list (native_names @ fields) in
  let seen = Hashtbl.create 128 in
  let before = !failures in
  let covered =
    List.fold_left
      (fun covered case ->
         (match Hashtbl.find_opt seen case.id with
          | Some where -> fail case.where (case.id ^ " already defined at " ^ where)
          | None -> Hashtbl.add seen case.id case.where);
         Names.add case.subject covered)
      Names.empty corpus
  in
  Names.iter (fun missing -> fail "coverage" ("no case for " ^ missing)) (Names.diff expected covered);
  Names.iter (fun unknown -> fail "coverage" ("no native or registered field matches " ^ unknown))
    (Names.diff covered expected);
  if !failures = before then
    Printf.printf "PASS coverage (%d natives, %d fields)\n%!" (List.length native_names) (List.length fields)

let run dir =
  let registry =
    match Rule.register backends with
    | Ok (registry, _) -> registry
    | Error message -> failwith message
  in
  let interface = Build_native.interface registry in
  let native_names = inspect interface in
  let files = read_corpus dir in
  let corpus = List.concat_map snd files in
  check_coverage native_names corpus;
  List.iter
    (fun (path, cases) ->
       let before = !failures in
       List.iter (run_case interface) cases;
       let failed = !failures - before and count = List.length cases in
       if failed = 0 then Printf.printf "PASS %s (%d cases)\n%!" path count
       else Printf.printf "FAIL %s (%d of %d cases failed)\n%!" path failed count)
    files;
  List.length corpus

let () =
  let dir = if Array.length Sys.argv > 1 then Sys.argv.(1) else "tests/corpus/native" in
  let count =
    try run dir with
    | exn -> fail "native corpus" (Printexc.to_string exn); 0
  in
  Printf.printf "%d cases, %d failures\n%!" count !failures;
  if !failures > 0 then exit 1
