(* Reader corpus driver and programmatic reader checks (milestone M0004).

   The corpus under [tests/corpus/reader] states what the reader must return
   for each input; its format is described in the README of that directory.
   Every expected result comes from the specification, never from the output
   of an implementation.

   [run dir] runs every corpus file of [dir], then the programmatic checks
   that do not fit a text corpus (annotations, limits, UTF-8 refusal by
   [start], determinism). It prints one line per group and every failure, and
   never stops at the first failure. *)

let source_name = "reader-test"
let utf8_message = "the source is not valid UTF-8"
let gibibyte = 1024. *. 1024. *. 1024.

(* An ample budget: no limit of the corpus comes near it. *)
let ample () =
  Sexp_budget.start ~now:Sys.time ~time_ms:60_000. ~memory_bytes:gibibyte ~max_depth:10_000

(* ---- reporting *)

type group = { name : string; mutable cases : int; mutable failed : int }

(* A failed assertion of a check: what, expected, received. *)
exception Check of string * string * string

let problems = ref 0

let problem ~where ~id ~what ~expected ~received =
  incr problems;
  Printf.printf "FAIL %s: %s: %s\n  expected: %s\n  received: %s\n%!" where id what expected received

let show_location (l : Sexp_value.location) = Printf.sprintf "%d:%d" l.Sexp_value.line l.Sexp_value.column

let show_error (e : Sexp_reader.error) =
  Printf.sprintf "! %s %s" (show_location e.Sexp_reader.location) e.Sexp_reader.message

let describe_exception = function
  | Sexp_reader.Error e -> "Sexp_reader.Error (" ^ show_error e ^ ")"
  | Sexp_budget.Exhausted Sexp_budget.Time -> "Sexp_budget.Exhausted Time"
  | Sexp_budget.Exhausted Sexp_budget.Memory -> "Sexp_budget.Exhausted Memory"
  | Sexp_budget.Exhausted Sexp_budget.Depth -> "Sexp_budget.Exhausted Depth"
  | Sexp_value.Not_orderable _ -> "Sexp_value.Not_orderable"
  | Stack_overflow -> "Stack_overflow"
  | Out_of_memory -> "Out_of_memory"
  | e -> Printexc.to_string e

(* Run one step of a case: an exception is that step's failure. *)
let guard ~where ~id ~step f =
  try f () with
  | Check (what, expected, received) -> problem ~where ~id ~what:(step ^ ": " ^ what) ~expected ~received
  | e ->
    problem ~where ~id ~what:(step ^ ": unexpected exception") ~expected:"no exception"
      ~received:(describe_exception e)

let in_case group f =
  group.cases <- group.cases + 1;
  let before = !problems in
  f ();
  if !problems > before then group.failed <- group.failed + 1

let finish group =
  if group.failed = 0 then Printf.printf "PASS %s (%d cases)\n%!" group.name group.cases
  else Printf.printf "FAIL %s (%d of %d cases failed)\n%!" group.name group.failed group.cases;
  group.failed = 0

let fail what ~expected ~received = raise (Check (what, expected, received))
let require what condition = if not condition then fail what ~expected:"true" ~received:"false"

(* ---- the corpus format *)

type place = At of int * int
type item = Value of place * string | Refusal of place * string

type case = {
  where : string;  (** file:line of the [case] line *)
  id : string;
  input : string;
  code : item list option;  (** [None]: the case says nothing for this profile *)
  data : item list option;
}

exception Corpus of string * string

let corpus_error where message = raise (Corpus (where, message))

let hex_value c =
  match c with
  | '0' .. '9' -> Some (Char.code c - Char.code '0')
  | 'a' .. 'f' -> Some (Char.code c - Char.code 'a' + 10)
  | 'A' .. 'F' -> Some (Char.code c - Char.code 'A' + 10)
  | _ -> None

(* The escapes of an [in] line: \n \t \r \s \\ and \xHH. *)
let unescape ~where s =
  let n = String.length s in
  let b = Buffer.create n in
  let rec go i =
    if i < n then
      if s.[i] <> '\\' then begin
        Buffer.add_char b s.[i];
        go (i + 1)
      end
      else if i + 1 >= n then corpus_error where "a backslash ends the input line"
      else
        match s.[i + 1] with
        | 'n' -> Buffer.add_char b '\n'; go (i + 2)
        | 't' -> Buffer.add_char b '\t'; go (i + 2)
        | 'r' -> Buffer.add_char b '\r'; go (i + 2)
        | 's' -> Buffer.add_char b ' '; go (i + 2)
        | '\\' -> Buffer.add_char b '\\'; go (i + 2)
        | 'x' ->
          let digit k = if i + k < n then hex_value s.[i + k] else None in
          (match (digit 2, digit 3) with
           | Some h, Some l -> Buffer.add_char b (Char.chr ((h * 16) + l)); go (i + 4)
           | _ -> corpus_error where "\\x needs two hexadecimal digits")
        | c -> corpus_error where (Printf.sprintf "unknown input escape \\%c" c)
  in
  go 0;
  Buffer.contents b

let split_at_space s =
  match String.index_opt s ' ' with
  | None -> (s, "")
  | Some i -> (String.sub s 0 i, String.sub s (i + 1) (String.length s - i - 1))

let parse_place ~where s =
  match String.split_on_char ':' s with
  | [ l; c ] ->
    (match (int_of_string_opt l, int_of_string_opt c) with
     | Some l, Some c when l >= 1 && c >= 1 -> At (l, c)
     | _ -> corpus_error where ("invalid location " ^ s))
  | _ -> corpus_error where ("invalid location " ^ s)

(* One expectation line without its profile word: [-], [! LOC MESSAGE] or
   [LOC TEXT]. [None] stands for [-]. *)
let parse_expectation ~where rest =
  if rest = "-" then None
  else
    let located s =
      let place, text = split_at_space s in
      if text = "" then corpus_error where "an expectation needs a location and a text";
      (parse_place ~where place, text)
    in
    if String.length rest >= 2 && String.sub rest 0 2 = "! " then
      let place, text = located (String.sub rest 2 (String.length rest - 2)) in
      Some (Refusal (place, text))
    else
      let place, text = located rest in
      Some (Value (place, text))

type draft = {
  d_where : string;
  d_id : string;
  mutable d_input : string list option;  (* reversed *)
  mutable d_code : item option list;  (* reversed *)
  mutable d_data : item option list;
}

let valid_id id =
  id <> "" && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) id

(* Values first, then at most one refusal; [-] stands alone. *)
let close_profile ~where lines =
  match List.rev lines with
  | [] -> None
  | [ None ] -> Some []
  | items ->
    let items =
      List.map (function Some i -> i | None -> corpus_error where "- cannot be mixed with other expectations") items
    in
    let rec check = function
      | [] | [ _ ] -> ()
      | Refusal _ :: _ -> corpus_error where "a refusal must be the last expectation of its profile"
      | Value _ :: rest -> check rest
    in
    check items;
    Some items

let close_draft d =
  let input =
    match d.d_input with
    | None -> corpus_error d.d_where "a case needs an in line"
    | Some parts -> String.concat "" (List.rev parts)
  in
  let code = close_profile ~where:d.d_where d.d_code and data = close_profile ~where:d.d_where d.d_data in
  if code = None && data = None then corpus_error d.d_where "a case needs an expectation";
  { where = d.d_where; id = d.d_id; input; code; data }

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in ic) (fun () -> really_input_string ic (in_channel_length ic))

let parse_corpus_file path =
  let lines = String.split_on_char '\n' (read_file path) in
  let cases = ref [] and current = ref None in
  let close () =
    match !current with
    | None -> ()
    | Some d ->
      current := None;
      cases := close_draft d :: !cases
  in
  List.iteri
    (fun index line ->
       let where = Printf.sprintf "%s:%d" path (index + 1) in
       let n = String.length line in
       if n = 0 || line.[0] = '#' then ()
       else begin
         (match line.[n - 1] with
          | ' ' | '\t' | '\r' -> corpus_error where "trailing whitespace (write a final space of an input as \\s)"
          | _ -> ());
         let word, rest = split_at_space line in
         match word with
         | "case" ->
           close ();
           if not (valid_id rest) then corpus_error where "a case id is made of a-z, 0-9 and -";
           current := Some { d_where = where; d_id = rest; d_input = None; d_code = []; d_data = [] }
         | "in" | "code" | "data" | "both" ->
           let d = match !current with Some d -> d | None -> corpus_error where "line before the first case" in
           if word = "in" then begin
             if d.d_code <> [] || d.d_data <> [] then corpus_error where "in lines come before the expectations";
             let part = unescape ~where rest in
             d.d_input <- Some (part :: Option.value d.d_input ~default:[])
           end
           else begin
             let e = parse_expectation ~where rest in
             if word <> "data" then d.d_code <- e :: d.d_code;
             if word <> "code" then d.d_data <- e :: d.d_data
           end
         | _ -> corpus_error where ("unknown line kind: " ^ word)
       end)
    lines;
  close ();
  List.rev !cases

(* ---- running a corpus case *)

type outcome = {
  forms : (Sexp_value.location * Sexp_value.t) list;
  refusal : Sexp_reader.error option;
  by_start : bool;  (** the refusal was raised by [start] *)
}

let show_item = function
  | Value (At (l, c), t) -> Printf.sprintf "%d:%d %s" l c t
  | Refusal (At (l, c), m) -> Printf.sprintf "! %d:%d %s" l c m

let show_items = function [] -> "-" | items -> String.concat "\n            " (List.map show_item items)

let place_of (l : Sexp_value.location) = At (l.Sexp_value.line, l.Sexp_value.column)

let items_of_outcome b o =
  List.map (fun (l, v) -> Value (place_of l, Sexp_printer.to_string b v)) o.forms
  @ match o.refusal with
    | None -> []
    | Some e -> [ Refusal (place_of e.Sexp_reader.location, e.Sexp_reader.message) ]

let item_matches (expected : item) (received : item) = expected = received

let rec items_match expected received =
  match (expected, received) with
  | [], [] -> true
  | e :: es, r :: rs -> item_matches e r && items_match es rs
  | _ -> false

(* The received values may stop early, but the refusal must be the expected one. *)
let rec items_match_prefix expected received =
  match (expected, received) with
  | [ (Refusal _ as e) ], [ (Refusal _ as r) ] -> item_matches e r
  | _ :: es, [ (Refusal _ as r) ] -> items_match_prefix es [ r ]
  | e :: es, r :: rs -> item_matches e r && items_match_prefix es rs
  | _ -> false

let read_all profile input =
  match Sexp_reader.all (ample ()) profile ~source:source_name input with
  | forms -> { forms; refusal = None; by_start = false }
  | exception Sexp_reader.Error e -> { forms = []; refusal = Some e; by_start = false }

let read_incrementally profile input =
  match Sexp_reader.start (ample ()) profile ~source:source_name input with
  | exception Sexp_reader.Error e -> { forms = []; refusal = Some e; by_start = true }
  | reader ->
    let rec go acc =
      match Sexp_reader.next reader with
      | None -> { forms = List.rev acc; refusal = None; by_start = false }
      | Some form -> go (form :: acc)
      | exception Sexp_reader.Error e -> { forms = List.rev acc; refusal = Some e; by_start = false }
    in
    go []

let check_sources o =
  let check what (l : Sexp_value.location) =
    if l.Sexp_value.source <> source_name then
      fail ("source name of " ^ what) ~expected:source_name ~received:l.Sexp_value.source
  in
  List.iter (fun (l, _) -> check "a top-level location" l) o.forms;
  Option.iter (fun (e : Sexp_reader.error) -> check "a refusal" e.Sexp_reader.location) o.refusal

(* What the reader promises about annotations, on every symbol and collection
   at every depth, keys and items of maps and sets included: a location in both
   profiles; in the data profile no metadata and no literal forms; in the code
   profile literal forms on every map and set, and on nothing else. *)
let rec check_annotations b profile v =
  let shown () = Sexp_printer.to_string b v in
  let a = Sexp_value.annotation v in
  let annotated =
    match v with
    | Sexp_value.Symbol _ | Sexp_value.List _ | Sexp_value.Vector _ | Sexp_value.Map _ | Sexp_value.Set _ -> true
    | _ -> false
  in
  if annotated then begin
    (match a.Sexp_value.location with
     | Some l when l.Sexp_value.source = source_name && l.Sexp_value.line >= 1 && l.Sexp_value.column >= 1 -> ()
     | Some l -> fail ("annotation location of " ^ shown ()) ~expected:"a location in the source" ~received:(l.Sexp_value.source ^ ":" ^ show_location l)
     | None -> fail ("annotation location of " ^ shown ()) ~expected:"Some location" ~received:"None");
    match profile with
    | Sexp_reader.Data ->
      (match a.Sexp_value.metadata with
       | None -> ()
       | Some _ -> fail ("data profile metadata of " ^ shown ()) ~expected:"None" ~received:"Some map");
      (match a.Sexp_value.literal with
       | None -> ()
       | Some _ -> fail ("data profile literal forms of " ^ shown ()) ~expected:"None" ~received:"Some forms")
    | Sexp_reader.Code ->
      let literal count =
        match a.Sexp_value.literal with
        | None -> fail ("code profile literal forms of " ^ shown ()) ~expected:"Some forms" ~received:"None"
        | Some forms ->
          if List.length forms <> count then
            fail ("number of literal forms of " ^ shown ()) ~expected:(string_of_int count)
              ~received:(string_of_int (List.length forms));
          List.iter (check_annotations b profile) forms
      in
      (match v with
       | Sexp_value.Map (m, _) -> literal (2 * Sexp_value.Map.cardinal m)
       | Sexp_value.Set (s, _) -> literal (Sexp_value.Set.cardinal s)
       | _ ->
         (match a.Sexp_value.literal with
          | None -> ()
          | Some _ -> fail ("literal forms of " ^ shown () ^ ", which is not a map or set literal") ~expected:"None" ~received:"Some forms"))
  end;
  match v with
  | Sexp_value.List (items, _) -> List.iter (check_annotations b profile) items
  | Sexp_value.Vector (items, _) -> List.iter (check_annotations b profile) (Sexp_value.Vector.to_list b items)
  | Sexp_value.Map (m, _) ->
    List.iter
      (fun (k, x) -> check_annotations b profile k; check_annotations b profile x)
      (Sexp_value.Map.bindings b m)
  | Sexp_value.Set (s, _) -> List.iter (check_annotations b profile) (Sexp_value.Set.elements b s)
  | _ -> ()

let document_of_items items =
  String.concat "" (List.filter_map (function Value (_, t) -> Some (t ^ "\n") | Refusal _ -> None) items)

(* Two readings of the same source: same locations, same printing, and equal
   values wherever a value equals itself (a value that contains ##NaN does not). *)
let check_same_forms b what first second =
  let show forms = show_items (items_of_outcome b { forms; refusal = None; by_start = false }) in
  if List.length first <> List.length second then fail what ~expected:(show first) ~received:(show second);
  List.iter2
    (fun (l1, v1) (l2, v2) ->
       if l1 <> l2 || Sexp_printer.to_string b v1 <> Sexp_printer.to_string b v2 then
         fail what ~expected:(show first) ~received:(show second);
       if Sexp_value.equal b v1 v1 && not (Sexp_value.equal b v1 v2) then
         fail (what ^ ": Sexp_value.equal") ~expected:"true" ~received:("false for " ^ Sexp_printer.to_string b v1))
    first second

(* Criterion 13: print, read with the data profile, print: the same bytes,
   and again on a second round trip. *)
let round_trip b forms =
  let rec round n printed values =
    if n <= 2 then begin
      let again = Sexp_reader.all (ample ()) Sexp_reader.Data ~source:source_name printed in
      let reprinted = Sexp_printer.document b (List.map snd again) in
      let what = Printf.sprintf "round trip %d" n in
      if reprinted <> printed then fail (what ^ ": printing after reading the printed document") ~expected:printed ~received:reprinted;
      if List.length again <> List.length values then
        fail (what ^ ": number of values") ~expected:(string_of_int (List.length values))
          ~received:(string_of_int (List.length again));
      List.iteri
        (fun i ((l : Sexp_value.location), v) ->
           (* One value per line: value i starts at line i + 1, column 1. *)
           if l.Sexp_value.line <> i + 1 || l.Sexp_value.column <> 1 then
             fail (what ^ ": location of a printed value") ~expected:(Printf.sprintf "%d:1" (i + 1)) ~received:(show_location l);
           check_annotations b Sexp_reader.Data v;
           let original = List.nth values i in
           if Sexp_value.equal b original original then begin
             if not (Sexp_value.equal b original v) then
               fail (what ^ ": Sexp_value.equal with the value read back") ~expected:"true"
                 ~received:("false for " ^ Sexp_printer.to_string b original);
             if Sexp_value.compare b original v <> 0 then
               fail (what ^ ": Sexp_value.compare with the value read back") ~expected:"0"
                 ~received:("non-zero for " ^ Sexp_printer.to_string b original)
           end)
        again;
      round (n + 1) reprinted (List.map snd again)
    end
  in
  let values = List.map snd forms in
  round 1 (Sexp_printer.document b values) values

let run_profile c profile profile_name expected =
  let where = c.where and id = Printf.sprintf "%s [%s]" c.id profile_name in
  let refused = List.exists (function Refusal _ -> true | Value _ -> false) expected in
  let expected_refusal = List.filter (function Refusal _ -> true | Value _ -> false) expected in
  let whole = ref None in
  guard ~where ~id ~step:"Sexp_reader.all" (fun () ->
      let b = ample () in
      let o = read_all profile c.input in
      let received = items_of_outcome b o in
      (* [all] reports no value when it refuses. *)
      let wanted = if refused then expected_refusal else expected in
      if not (items_match wanted received) then fail "result" ~expected:(show_items wanted) ~received:(show_items received);
      check_sources o;
      if not refused then begin
        let printed = Sexp_printer.document b (List.map snd o.forms) in
        if printed <> document_of_items expected then
          fail "Sexp_printer.document" ~expected:(String.escaped (document_of_items expected)) ~received:(String.escaped printed);
        List.iter (fun (_, v) -> check_annotations b profile v) o.forms;
        whole := Some o.forms
      end);
  guard ~where ~id ~step:"Sexp_reader.start and next" (fun () ->
      let b = ample () in
      let o = read_incrementally profile c.input in
      let received = items_of_outcome b o in
      let matches =
        (* The code profile yields every valid leading form before it refuses a
           later one. In the data profile next may refuse as soon as it is
           called: it yields the leading values or only the first of them. *)
        if refused && profile = Sexp_reader.Data then items_match_prefix expected received
        else items_match expected received
      in
      if not matches then fail "result" ~expected:(show_items expected) ~received:(show_items received);
      check_sources o;
      (match o.refusal with
       | Some e ->
         let about_utf8 = e.Sexp_reader.message = utf8_message in
         if about_utf8 && not o.by_start then
           fail "invalid UTF-8 is refused by start" ~expected:"Error raised by start" ~received:"Error raised by next";
         if o.by_start && not about_utf8 then
           fail "start refuses only invalid UTF-8" ~expected:"Error raised by next" ~received:"Error raised by start"
       | None -> ());
      match !whole with
      | Some forms when not refused -> check_same_forms b "all and start/next agree" forms o.forms
      | _ -> ());
  if profile = Sexp_reader.Data && not refused then
    guard ~where ~id ~step:"canonical round trip" (fun () ->
        match !whole with
        | Some forms -> round_trip (ample ()) forms
        | None -> ())

let run_case group seen c =
  in_case group (fun () ->
      if Hashtbl.mem seen c.id then
        problem ~where:c.where ~id:c.id ~what:"corpus" ~expected:"a unique case id"
          ~received:("also defined at " ^ Hashtbl.find seen c.id)
      else Hashtbl.add seen c.id c.where;
      Option.iter (run_profile c Sexp_reader.Code "code") c.code;
      Option.iter (run_profile c Sexp_reader.Data "data") c.data)

let run_corpus_file seen dir file =
  let group = { name = "reader corpus " ^ Filename.remove_extension file; cases = 0; failed = 0 } in
  (match parse_corpus_file (Filename.concat dir file) with
   | cases -> List.iter (run_case group seen) cases
   | exception Corpus (where, message) ->
     in_case group (fun () -> problem ~where ~id:"corpus" ~what:"corpus format" ~expected:"a well-formed corpus file" ~received:message)
   | exception Sys_error message ->
     in_case group (fun () -> problem ~where:file ~id:"corpus" ~what:"corpus file" ~expected:"a readable file" ~received:message));
  finish group

(* ---- programmatic checks *)

let here = "reader_test.ml"

let check group name f = in_case group (fun () -> guard ~where:here ~id:name ~step:"check" f)

let read_forms ?(budget = ample ()) profile input = Sexp_reader.all budget profile ~source:source_name input

let read_one profile input =
  match read_forms profile input with
  | [ (_, v) ] -> v
  | forms -> fail ("reading " ^ input) ~expected:"one form" ~received:(Printf.sprintf "%d forms" (List.length forms))

let read_located profile input =
  match read_forms profile input with
  | [ form ] -> form
  | forms -> fail ("reading " ^ input) ~expected:"one form" ~received:(Printf.sprintf "%d forms" (List.length forms))

let show v = Sexp_printer.to_string (ample ()) v

let expect_place what (l : Sexp_value.location) (line, column) =
  if l.Sexp_value.source <> source_name || l.Sexp_value.line <> line || l.Sexp_value.column <> column then
    fail ("top-level location of " ^ what) ~expected:(Printf.sprintf "%d:%d" line column) ~received:(show_location l)

let expect_printed what v expected =
  let received = show v in
  if received <> expected then fail what ~expected ~received

let expect_at what v (line, column) =
  let expected = Printf.sprintf "%s:%d:%d" source_name line column in
  match (Sexp_value.annotation v).Sexp_value.location with
  | Some l when l.Sexp_value.source = source_name && l.Sexp_value.line = line && l.Sexp_value.column = column -> ()
  | Some l -> fail ("location of " ^ what) ~expected ~received:(l.Sexp_value.source ^ ":" ^ show_location l)
  | None -> fail ("location of " ^ what) ~expected ~received:"None"

let expect_no_metadata what v =
  match (Sexp_value.annotation v).Sexp_value.metadata with
  | None -> ()
  | Some m -> fail ("metadata of " ^ what) ~expected:"None" ~received:(show (Sexp_value.Map (m, Sexp_value.no_annotation)))

let expect_metadata what v expected =
  match (Sexp_value.annotation v).Sexp_value.metadata with
  | None -> fail ("metadata of " ^ what) ~expected ~received:"None"
  | Some m -> expect_printed ("metadata of " ^ what) (Sexp_value.Map (m, Sexp_value.no_annotation)) expected

let expect_no_literal what v =
  match (Sexp_value.annotation v).Sexp_value.literal with
  | None -> ()
  | Some _ -> fail ("literal forms of " ^ what) ~expected:"None" ~received:"Some forms"

(* The literal forms of a map or set, printed one per line. *)
let literal_forms what v =
  match (Sexp_value.annotation v).Sexp_value.literal with
  | Some forms -> forms
  | None -> fail ("literal forms of " ^ what) ~expected:"Some forms" ~received:"None"

let expect_literal what v expected =
  let received = String.concat " | " (List.map show (literal_forms what v)) in
  if received <> expected then fail ("literal forms of " ^ what ^ ", in source order") ~expected ~received

let expect_symbol what v name at =
  (match v with
   | Sexp_value.Symbol ({ Sexp_value.namespace = None; name = n }, _) when n = name -> ()
   | _ -> fail what ~expected:("the unqualified symbol " ^ name) ~received:(show v));
  expect_at what v at

let items_of what v =
  let b = ample () in
  match v with
  | Sexp_value.List (items, _) -> items
  | Sexp_value.Vector (items, _) -> Sexp_value.Vector.to_list b items
  | Sexp_value.Set (items, _) -> Sexp_value.Set.elements b items
  | _ -> fail what ~expected:"a list, vector or set" ~received:(show v)

let expect_list what v =
  match v with
  | Sexp_value.List (items, _) -> items
  | _ -> fail what ~expected:"a list" ~received:(show v)

let both_profiles = [ (Sexp_reader.Code, "code"); (Sexp_reader.Data, "data") ]

let annotation_checks () =
  let g = { name = "reader annotations"; cases = 0; failed = 0 } in
  List.iter
    (fun (profile, profile_name) ->
       check g ("locations of nested symbols and collections [" ^ profile_name ^ "]") (fun () ->
           (* Line 1: (a [b {:c d}]      Line 2:   #{e} "s" f/g) *)
           let v = read_one profile "(a [b {:c d}]\n  #{e} \"s\" f/g)" in
           expect_printed "the form" v "(a [b {:c d}] #{e} \"s\" f/g)";
           expect_at "the list" v (1, 1);
           match expect_list "the form" v with
           | [ a; vector; set; _; fg ] ->
             expect_symbol "a" a "a" (1, 2);
             expect_at "the vector" vector (1, 4);
             (match items_of "the vector" vector with
              | [ b; map ] ->
                expect_symbol "b" b "b" (1, 5);
                expect_at "the map" map (1, 7);
                (match map with
                 | Sexp_value.Map (m, _) ->
                   (match Sexp_value.Map.bindings (ample ()) m with
                    | [ (_, d) ] -> expect_symbol "d" d "d" (1, 11)
                    | _ -> fail "the map" ~expected:"one entry" ~received:(show map))
                 | _ -> fail "the map" ~expected:"a map" ~received:(show map))
              | _ -> fail "the vector" ~expected:"two items" ~received:(show vector));
             expect_at "the set" set (2, 3);
             (match items_of "the set" set with
              | [ e ] -> expect_symbol "e" e "e" (2, 5)
              | _ -> fail "the set" ~expected:"one item" ~received:(show set));
             (match fg with
              | Sexp_value.Symbol ({ Sexp_value.namespace = Some "f"; name = "g" }, _) -> expect_at "f/g" fg (2, 12)
              | _ -> fail "f/g" ~expected:"the symbol g in namespace f" ~received:(show fg))
           | _ -> fail "the form" ~expected:"five items" ~received:(show v)))
    both_profiles;
  check g "locations count Unicode scalar values inside a form [code]" (fun () ->
      let v = read_one Sexp_reader.Code "[\"\xc3\xa9\xf0\x9f\x98\x80\" a\n \"\xe6\x97\xa5\" (b)]" in
      match items_of "the vector" v with
      | [ _; a; _; list ] ->
        expect_symbol "a" a "a" (1, 7);
        expect_at "the list" list (2, 6);
        (match items_of "the list" list with
         | [ b ] -> expect_symbol "b" b "b" (2, 7)
         | _ -> fail "the list" ~expected:"one item" ~received:(show list))
      | _ -> fail "the vector" ~expected:"four items" ~received:(show v));
  check g "a symbol without metadata has none [code]" (fun () ->
      let v = read_one Sexp_reader.Code "[x]" in
      expect_no_metadata "the vector" v;
      List.iter (expect_no_metadata "x") (items_of "the vector" v));
  check g "metadata: ^:a ^{:b 1} x" (fun () ->
      let l, v = read_located Sexp_reader.Code "^:a ^{:b 1} x" in
      expect_printed "the form" v "x";
      expect_metadata "x" v "{:a true :b 1}";
      (* The form is located at its first ^; the target keeps its own location. *)
      expect_place "the form" l (1, 1);
      expect_symbol "x" v "x" (1, 13));
  check g "metadata: the form is at its first ^, the target keeps its own location" (fun () ->
      let l, v = read_located Sexp_reader.Code "\n  ^:k ^:j\n [a]" in
      expect_place "the form" l (2, 3);
      expect_at "the vector" v (3, 2);
      expect_metadata "the vector" v "{:j true :k true}";
      let l, v = read_located Sexp_reader.Code " ^:k 'x" in
      expect_place "the form" l (1, 2);
      expect_at "the list (quote x)" v (1, 6);
      match read_one Sexp_reader.Code "[b ^:k a]" |> items_of "the vector" with
      | [ _; a ] ->
        expect_symbol "a" a "a" (1, 8);
        expect_metadata "a" a "{:k true}"
      | _ -> fail "the vector" ~expected:"two items" ~received:"something else");
  check g "metadata: ^{} adds nothing" (fun () ->
      expect_no_metadata "x" (read_one Sexp_reader.Code "^{} x");
      expect_no_metadata "[x]" (read_one Sexp_reader.Code "^{} ^{} [x]");
      expect_metadata "x" (read_one Sexp_reader.Code "^{} ^:a x") "{:a true}";
      expect_metadata "x" (read_one Sexp_reader.Code "^:a ^{} x") "{:a true}");
  check g "metadata: keys and values are forms kept as read" (fun () ->
      (* ^{:doc 'x :f (g 1) s {:b 2 :a 1}} y *)
      let v = read_one Sexp_reader.Code "^{:doc 'x :f (g 1) s {:b 2 :a 1}} y" in
      expect_metadata "y" v "{:doc (quote x) :f (g 1) s {:a 1 :b 2}}";
      match (Sexp_value.annotation v).Sexp_value.metadata with
      | None -> fail "metadata of y" ~expected:"Some map" ~received:"None"
      | Some m ->
        (match Sexp_value.Map.bindings (ample ()) m with
         | [ (_, quoted); (_, call); (s, inner) ] ->
           expect_at "'x" quoted (1, 8);
           (match expect_list "'x" quoted with
            | [ h; x ] ->
              expect_symbol "quote" h "quote" (1, 8);
              expect_symbol "x" x "x" (1, 9)
            | _ -> fail "'x" ~expected:"two items" ~received:(show quoted));
           expect_at "(g 1)" call (1, 14);
           expect_symbol "the key s" s "s" (1, 20);
           expect_at "the inner map" inner (1, 22);
           expect_literal "the inner map" inner ":b | 2 | :a | 1"
         | _ -> fail "metadata of y" ~expected:"three entries" ~received:"another count"));
  check g "metadata: stacking order does not change the map" (fun () ->
      expect_metadata "x" (read_one Sexp_reader.Code "^{:b 1} ^:a x") "{:a true :b 1}";
      expect_metadata "x" (read_one Sexp_reader.Code "^:c ^:b ^:a x") "{:a true :b true :c true}";
      expect_metadata "x" (read_one Sexp_reader.Code "^{:z [1 2] :y \"s\"} x") "{:y \"s\" :z [1 2]}");
  check g "metadata on collections" (fun () ->
      List.iter
        (fun (input, printed) ->
           let v = read_one Sexp_reader.Code input in
           expect_printed input v printed;
           expect_metadata input v "{:k true}")
        [ ("^:k [1 2]", "[1 2]"); ("^:k (f x)", "(f x)"); ("^:k {:a 1}", "{:a 1}"); ("^:k #{1}", "#{1}"); ("^:k ()", "()") ]);
  check g "metadata on a prefix expansion goes to the wrapping list" (fun () ->
      let v = read_one Sexp_reader.Code "^:k 'x" in
      expect_printed "the form" v "(quote x)";
      expect_metadata "(quote x)" v "{:k true}";
      List.iter (expect_no_metadata "an item of (quote x)") (expect_list "the form" v));
  check g "metadata inside a collection stays on its target" (fun () ->
      let v = read_one Sexp_reader.Code "[^:k a b]" in
      expect_no_metadata "the vector" v;
      match items_of "the vector" v with
      | [ a; b ] ->
        expect_metadata "a" a "{:k true}";
        expect_no_metadata "b" b
      | _ -> fail "the vector" ~expected:"two items" ~received:(show v));
  check g "metadata takes no part in equality" (fun () ->
      let b = ample () in
      require "(= ^:a x x)" (Sexp_value.equal b (read_one Sexp_reader.Code "^:a x") (read_one Sexp_reader.Code "x"));
      require "(compare ^:a [1] [1]) = 0"
        (Sexp_value.compare b (read_one Sexp_reader.Code "^:a [1]") (read_one Sexp_reader.Code "[1]") = 0));
  check g "literal forms of {:b 1 :a 2} in source order [code]" (fun () ->
      let v = read_one Sexp_reader.Code "{:b 1 :a 2}" in
      expect_printed "the map" v "{:a 2 :b 1}";
      expect_literal "the map" v ":b | 1 | :a | 2");
  check g "literal forms of #{3 1 2} in source order [code]" (fun () ->
      let v = read_one Sexp_reader.Code "#{3 1 2}" in
      expect_printed "the set" v "#{1 2 3}";
      expect_literal "the set" v "3 | 1 | 2");
  check g "literal forms keep the forms as read [code]" (fun () ->
      let v = read_one Sexp_reader.Code "{z 'q\n b [y]}" in
      expect_literal "the map" v "z | (quote q) | b | [y]";
      match literal_forms "the map" v with
      | [ z; quoted; b; vector ] ->
        expect_symbol "z" z "z" (1, 2);
        expect_at "'q" quoted (1, 4);
        expect_symbol "b" b "b" (2, 2);
        expect_at "[y]" vector (2, 4)
      | _ -> fail "the map" ~expected:"four literal forms" ~received:(show v));
  check g "literal forms of nested maps and sets [code]" (fun () ->
      let v = read_one Sexp_reader.Code "[{:z #{2 1} :a 0}]" in
      match items_of "the vector" v with
      | [ map ] ->
        expect_literal "the map" map ":z | #{1 2} | :a | 0";
        (match literal_forms "the map" map with
         | [ _; set; _; _ ] -> expect_literal "the set" set "2 | 1"
         | _ -> fail "the map" ~expected:"four literal forms" ~received:(show map))
      | _ -> fail "the vector" ~expected:"one item" ~received:(show v));
  check g "literal forms are on every map and set literal, empty ones included, and on nothing else [code]" (fun () ->
      match items_of "the vector" (read_one Sexp_reader.Code "[{} #{} () [] x 'y #(z) {:a 1}]") with
      | [ map; set; list; vector; x; quoted; shorthand; full ] as items ->
        expect_literal "{}" map "";
        expect_literal "#{}" set "";
        expect_literal "{:a 1}" full ":a | 1";
        List.iter (fun v -> expect_no_literal (show v) v) [ list; vector; x; quoted; shorthand ];
        List.iter (fun v -> List.iter (fun i -> expect_no_literal (show i) i) (expect_list (show v) v)) [ quoted; shorthand ];
        ignore items
      | _ -> fail "the vector" ~expected:"eight items" ~received:"another count");
  check g "the outer vector of a literal has no literal forms [code]" (fun () ->
      expect_no_literal "the vector" (read_one Sexp_reader.Code "[{:a 1}]"));
  List.iter
    (fun (profile, profile_name) ->
       check g ("keys and items keep their annotations [" ^ profile_name ^ "]") (fun () ->
           (* {k [v]\n (l) 1} #{e [f]} *)
           match read_forms profile "{k [v]\n (l) 1} #{e [f]}" with
           | [ (_, Sexp_value.Map (m, _)); (_, Sexp_value.Set (s, _)) ] ->
             (match Sexp_value.Map.bindings (ample ()) m with
              | [ (k, _); (l, _) ] ->
                expect_symbol "the key k" k "k" (1, 2);
                expect_at "the key (l)" l (2, 2);
                (match expect_list "the key (l)" l with
                 | [ inner ] -> expect_symbol "l" inner "l" (2, 3)
                 | _ -> fail "the key (l)" ~expected:"one item" ~received:(show l))
              | _ -> fail "the map" ~expected:"two entries" ~received:"another count");
             (match Sexp_value.Set.elements (ample ()) s with
              | [ e; f ] ->
                expect_symbol "the item e" e "e" (2, 11);
                expect_at "the item [f]" f (2, 13)
              | _ -> fail "the set" ~expected:"two items" ~received:"another count")
           | _ -> fail "the input" ~expected:"a map and a set" ~received:"something else"))
    both_profiles;
  check g "keys and items keep their metadata [code]" (fun () ->
      (match read_one Sexp_reader.Code "{^:m k 1}" with
       | Sexp_value.Map (m, _) ->
         (match Sexp_value.Map.bindings (ample ()) m with
          | [ (k, _) ] ->
            expect_metadata "the key k" k "{:m true}";
            expect_symbol "the key k" k "k" (1, 6)
          | _ -> fail "the map" ~expected:"one entry" ~received:"another count")
       | v -> fail "the form" ~expected:"a map" ~received:(show v));
      match read_one Sexp_reader.Code "#{^{:n 1} [e]}" with
      | Sexp_value.Set (s, _) ->
        (match Sexp_value.Set.elements (ample ()) s with
         | [ e ] ->
           expect_metadata "the item [e]" e "{:n 1}";
           expect_at "the item [e]" e (1, 11)
         | _ -> fail "the set" ~expected:"one item" ~received:"another count")
      | v -> fail "the form" ~expected:"a set" ~received:(show v));
  check g "no metadata and no literal forms [data]" (fun () ->
      let rec walk v =
        expect_no_metadata (show v) v;
        expect_no_literal (show v) v;
        match v with
        | Sexp_value.List _ | Sexp_value.Vector _ | Sexp_value.Set _ -> List.iter walk (items_of "a collection" v)
        | Sexp_value.Map (m, _) -> List.iter (fun (k, x) -> walk k; walk x) (Sexp_value.Map.bindings (ample ()) m)
        | _ -> ()
      in
      let v = read_one Sexp_reader.Data "[a {:b 1 :a (2)} #{3 1 2} ()]" in
      expect_printed "the form" v "[a {:a (2) :b 1} #{1 2 3} ()]";
      walk v);
  List.iter
    (fun (input, head, width) ->
       check g ("shape of " ^ input ^ " [code]") (fun () ->
           (* Two lines and two spaces first: the prefix is at 3:3. *)
           let v = read_one Sexp_reader.Code ("\n\n  " ^ input) in
           expect_printed "the form" v ("(" ^ head ^ " x)");
           expect_at "the wrapping list" v (3, 3);
           expect_no_metadata "the wrapping list" v;
           match expect_list "the form" v with
           | [ h; x ] ->
             expect_symbol "the head" h head (3, 3);
             expect_no_metadata "the head" h;
             expect_symbol "x" x "x" (3, 3 + width)
           | _ -> fail "the form" ~expected:"two items" ~received:(show v)))
    [ ("'x", "quote", 1); ("`x", "syntax-quote", 1); ("~x", "unquote", 1); ("~@x", "unquote-splicing", 2) ];
  check g "shape of #(+ % %2 %&) [code]" (fun () ->
      let v = read_one Sexp_reader.Code "#(+ % %2 %&)" in
      expect_printed "the form" v "(fn-shorthand (+ % %2 %&))";
      expect_at "the wrapping list" v (1, 1);
      match expect_list "the form" v with
      | [ h; body ] ->
        expect_symbol "the head" h "fn-shorthand" (1, 1);
        (* The wrapping list and its head are at #, the body list at its (. *)
        expect_at "the body" body (1, 2);
        (match expect_list "the body" body with
         | [ plus; first; second; rest ] ->
           expect_symbol "+" plus "+" (1, 3);
           expect_symbol "%" first "%" (1, 5);
           expect_symbol "%2" second "%2" (1, 7);
           expect_symbol "%&" rest "%&" (1, 10)
         | _ -> fail "the body" ~expected:"four items" ~received:(show body))
      | _ -> fail "the form" ~expected:"two items" ~received:(show v));
  check g "nested prefixes: '`x [code]" (fun () ->
      let v = read_one Sexp_reader.Code "'`x" in
      expect_printed "the form" v "(quote (syntax-quote x))";
      expect_at "the outer list" v (1, 1);
      match expect_list "the form" v with
      | [ h; inner ] ->
        expect_symbol "quote" h "quote" (1, 1);
        expect_at "the inner list" inner (1, 2);
        (match expect_list "the inner form" inner with
         | [ h2; x ] ->
           expect_symbol "syntax-quote" h2 "syntax-quote" (1, 2);
           expect_symbol "x" x "x" (1, 3)
         | _ -> fail "the inner form" ~expected:"two items" ~received:(show inner))
      | _ -> fail "the form" ~expected:"two items" ~received:(show v));
  finish g

(* ---- limits *)

let repeat n s =
  let b = Buffer.create (n * String.length s) in
  for _ = 1 to n do
    Buffer.add_string b s
  done;
  Buffer.contents b

let budget ?(now = Sys.time) ?(time_ms = 60_000.) ?(memory_bytes = gibibyte) ~max_depth () =
  Sexp_budget.start ~now ~time_ms ~memory_bytes ~max_depth

let kind_name = function
  | Sexp_budget.Time -> "Time"
  | Sexp_budget.Memory -> "Memory"
  | Sexp_budget.Depth -> "Depth"
  | Sexp_budget.Grace -> "Grace"

let expect_exhausted kind f =
  let expected = "Sexp_budget.Exhausted " ^ kind_name kind in
  match f () with
  | () -> fail "limit" ~expected ~received:"no exception"
  | exception Sexp_budget.Exhausted k when k = kind -> ()
  | exception e -> fail "limit" ~expected ~received:(describe_exception e)

(* The integers 0 .. n - 1 between two delimiters, in canonical form. *)
let integers opening n closing =
  let b = Buffer.create (n * 8) in
  Buffer.add_string b opening;
  for i = 0 to n - 1 do
    if i > 0 then Buffer.add_char b ' ';
    Buffer.add_string b (string_of_int i)
  done;
  Buffer.add_string b closing;
  Buffer.contents b

let limit_checks () =
  let g = { name = "reader limits"; cases = 0; failed = 0 } in
  let code = [ (Sexp_reader.Code, "code") ] in
  (* The memory check comes first, while the heap is still small. *)
  check g "a small memory limit stops a huge input with Exhausted Memory" (fun () ->
      let input = "[" ^ repeat 2_000_000 "1234567 " ^ "]" in
      Gc.compact ();
      expect_exhausted Sexp_budget.Memory (fun () ->
          ignore (read_forms ~budget:(budget ~memory_bytes:(1024. *. 1024.) ~max_depth:10_000 ()) Sexp_reader.Data input)));
  (* One nesting level per collection and per prefix (' ` ~ ~@ ^ #_ #( ): a
     form nested N levels deep is read with max_depth = N and exhausts
     max_depth = N - 1. Each entry: name, levels N, input, expected printing of
     the forms read, profiles. *)
  let stacked_metadata k = String.concat "" (List.init k (fun i -> Printf.sprintf "^:k%d " i)) ^ "x" in
  let nest k opening inner closing = repeat k opening ^ inner ^ repeat k closing in
  let mixed_code = "'[`{:k ~#{~@(^:m [" and mixed_code_closing = "])}}]" in
  let mixed_code_printed = "(quote [(syntax-quote {:k (unquote #{(unquote-splicing ([" in
  let mixed_code_printed_closing = "]))})})])" in
  let depths k =
    [ ("lists", k, nest k "(" "x" ")", nest k "(" "x" ")", both_profiles);
      ("vectors", k, nest k "[" "x" "]", nest k "[" "x" "]", both_profiles);
      ("maps", k, nest k "{:k " "1" "}", nest k "{:k " "1" "}", both_profiles);
      ("sets", k, nest k "#{" "1" "}", nest k "#{" "1" "}", both_profiles);
      ("mixed collections", 4 * k, nest k "[({:k #{" "1" "}})]", nest k "[({:k #{" "1" "}})]", both_profiles);
      ("quotes", k, nest k "'" "x" "", nest k "(quote " "x" ")", code);
      ("syntax-quotes", k, nest k "`" "x" "", nest k "(syntax-quote " "x" ")", code);
      ("unquotes", k, nest k "~" "x" "", nest k "(unquote " "x" ")", code);
      ("unquote-splicings", k, nest k "~@" "x" "", nest k "(unquote-splicing " "x" ")", code);
      ("stacked metadata", k, stacked_metadata k, "x", code);
      ("metadata on nested vectors", 2 * k, nest k "^:m [" "x" "]", nest k "[" "x" "]", code);
      ("metadata maps on nested lists", 2 * k, nest k "^{:m 1} (" "x" ")", nest k "(" "x" ")", code);
      ("stacked discards", k, repeat k "#_ " ^ repeat k "a " ^ "z", "z", both_profiles);
      ("discarded nested vectors", 2 * k, nest k "#_[" "x" "]" ^ " y", "y", both_profiles);
      ("vectors inside a function shorthand", k + 1, "#(" ^ nest k "[" "%" "]" ^ ")", "(fn-shorthand (" ^ nest k "[" "%" "]" ^ "))", code);
      ("mixed prefixes and collections", 10 * k, nest k mixed_code "x" mixed_code_closing,
       nest k mixed_code_printed "x" mixed_code_printed_closing, code) ]
  in
  List.iter
    (fun k ->
       List.iter
         (fun (name, levels, input, printed, profiles) ->
            List.iter
              (fun (profile, profile_name) ->
                 check g (Printf.sprintf "%d levels of %s fit max_depth %d [%s]" levels name levels profile_name) (fun () ->
                     let forms = read_forms ~budget:(budget ~max_depth:levels ()) profile input in
                     let received = String.concat " " (List.map (fun (_, v) -> show v) forms) in
                     if received <> printed then fail "the forms read" ~expected:printed ~received);
                 if levels > 1 then
                   check g (Printf.sprintf "%d levels of %s exceed max_depth %d [%s]" levels name (levels - 1) profile_name) (fun () ->
                       expect_exhausted Sexp_budget.Depth (fun () ->
                           ignore (read_forms ~budget:(budget ~max_depth:(levels - 1) ()) profile input))))
              profiles)
         (depths k))
    [ 1; 2; 13 ];
  check g "#_ #_ a b reads the second #_ one level inside the first" (fun () ->
      List.iter
        (fun (profile, _) ->
           (match read_forms ~budget:(budget ~max_depth:2 ()) profile "#_ #_ a b c" with
            | [ (l, v) ] ->
              expect_printed "the form" v "c";
              expect_place "c" l (1, 11)
            | forms -> fail "the input" ~expected:"one form" ~received:(Printf.sprintf "%d forms" (List.length forms)));
           expect_exhausted Sexp_budget.Depth (fun () -> ignore (read_forms ~budget:(budget ~max_depth:1 ()) profile "#_ #_ a b c")))
        both_profiles);
  check g "a metadata map is one level below its ^ [code]" (fun () ->
      (match read_forms ~budget:(budget ~max_depth:2 ()) Sexp_reader.Code "^{:a 1} x" with
       | [ (_, v) ] -> expect_metadata "x" v "{:a 1}"
       | _ -> fail "the input" ~expected:"one form" ~received:"something else");
      expect_exhausted Sexp_budget.Depth (fun () -> ignore (read_forms ~budget:(budget ~max_depth:1 ()) Sexp_reader.Code "^{:a 1} x")));
  check g "an atom needs no level; siblings do not add up" (fun () ->
      List.iter
        (fun (profile, _) ->
           let forms = read_forms ~budget:(budget ~max_depth:1 ()) profile "x 1 \"s\" [a] [b] (c) {:k 1} #{2} [] [d e f]" in
           if List.length forms <> 10 then fail "number of forms" ~expected:"10" ~received:(string_of_int (List.length forms)))
        both_profiles;
      let forms = read_forms ~budget:(budget ~max_depth:2 ()) Sexp_reader.Code "[[a] [b] 'c #(d) ^:m e #_f] '[g] #_#{h} i" in
      if List.length forms <> 3 then fail "number of forms" ~expected:"3" ~received:(string_of_int (List.length forms)));
  List.iter
    (fun (profile, profile_name) ->
       check g (Printf.sprintf "the depth limit wins over a syntax error found deeper [%s]" profile_name) (fun () ->
           List.iter
             (fun input ->
                expect_exhausted Sexp_budget.Depth (fun () -> ignore (read_forms ~budget:(budget ~max_depth:100 ()) profile input)))
             [ repeat 1000 "("; repeat 200 "[" ^ "007" ^ repeat 200 "]"; repeat 150 "#{" ^ ")"; repeat 101 "{" ^ "\"unterminated" ]);
       check g (Printf.sprintf "a syntax error within the depth limit is a refusal [%s]" profile_name) (fun () ->
           match read_forms ~budget:(budget ~max_depth:100 ()) profile (repeat 100 "[" ^ "007" ^ repeat 100 "]") with
           | _ -> fail "the input" ~expected:"Sexp_reader.Error" ~received:"values"
           | exception Sexp_reader.Error e ->
             if show_error e <> "! 1:101 invalid number: 007: leading zeros and octal notation are not supported" then
               fail "the refusal" ~expected:"! 1:101 invalid number: 007: leading zeros and octal notation are not supported"
                 ~received:(show_error e)))
    both_profiles;
  List.iter
    (fun (name, opening, closing) ->
       check g (Printf.sprintf "100000 nested %s exceed max_depth 10000 without a stack overflow [code]" name) (fun () ->
           let input = repeat 100_000 opening ^ "x" ^ repeat 100_000 closing in
           expect_exhausted Sexp_budget.Depth (fun () -> ignore (read_forms ~budget:(budget ~max_depth:10_000 ()) Sexp_reader.Code input))))
    [ ("lists", "(", ")"); ("vectors", "[", "]"); ("sets", "#{", "}"); ("quotes", "'", "") ];
  check g "start and next also raise Exhausted Depth" (fun () ->
      let input = "a " ^ repeat 1000 "[" ^ repeat 1000 "]" in
      let reader = Sexp_reader.start (budget ~max_depth:100 ()) Sexp_reader.Code ~source:source_name input in
      (match Sexp_reader.next reader with
       | Some (_, v) -> expect_printed "the first form" v "a"
       | None -> fail "the first form" ~expected:"a" ~received:"end of input");
      expect_exhausted Sexp_budget.Depth (fun () -> ignore (Sexp_reader.next reader)));
  List.iter
    (fun (profile, profile_name) ->
       let input = integers "[" 200_000 "]" in
       check g (Printf.sprintf "a clock past the deadline raises Exhausted Time [%s]" profile_name) (fun () ->
           let clock = ref 0. in
           let b = budget ~now:(fun () -> !clock) ~time_ms:1000. ~max_depth:10_000 () in
           clock := 3600.;
           expect_exhausted Sexp_budget.Time (fun () -> ignore (read_forms ~budget:b profile input)));
       check g (Printf.sprintf "a clock that stands still raises nothing [%s]" profile_name) (fun () ->
           let b = budget ~now:(fun () -> 0.) ~time_ms:1000. ~max_depth:10_000 () in
           match read_forms ~budget:b profile input with
           | [ (_, Sexp_value.Vector (items, _)) ] ->
             if Sexp_value.Vector.length items <> 200_000 then
               fail "length" ~expected:"200000" ~received:(string_of_int (Sexp_value.Vector.length items))
           | _ -> fail "the input" ~expected:"one vector" ~received:"something else"))
    both_profiles;
  List.iter
    (fun (profile, profile_name) ->
       check g (Printf.sprintf "a flat vector of 1,000,000 integers [%s]" profile_name) (fun () ->
           let input = integers "[" 1_000_000 "]" in
           match read_forms profile input with
           | [ (_, (Sexp_value.Vector (items, _) as v)) ] ->
             if Sexp_value.Vector.length items <> 1_000_000 then
               fail "length" ~expected:"1000000" ~received:(string_of_int (Sexp_value.Vector.length items));
             expect_printed "the first item" (Sexp_value.Vector.get items 0) "0";
             expect_printed "the last item" (Sexp_value.Vector.get items 999_999) "999999";
             if Sexp_printer.to_string (ample ()) v <> input then
               fail "printing" ~expected:"the input, which is canonical" ~received:"other bytes"
           | _ -> fail "the input" ~expected:"one vector" ~received:"something else");
       check g (Printf.sprintf "a flat list of 1,000,000 integers [%s]" profile_name) (fun () ->
           match read_forms profile (integers "(" 1_000_000 ")") with
           | [ (_, Sexp_value.List (items, _)) ] ->
             if List.length items <> 1_000_000 then
               fail "length" ~expected:"1000000" ~received:(string_of_int (List.length items))
           | _ -> fail "the input" ~expected:"one list" ~received:"something else");
       check g (Printf.sprintf "200,000 top-level forms [%s]" profile_name) (fun () ->
           let forms = read_forms profile (integers "" 200_000 "") in
           if List.length forms <> 200_000 then
             fail "number of forms" ~expected:"200000" ~received:(string_of_int (List.length forms))))
    both_profiles;
  finish g

(* ---- start, next and determinism *)

let protocol_checks () =
  let g = { name = "reader start, next and determinism"; cases = 0; failed = 0 } in
  List.iter
    (fun (profile, profile_name) ->
       check g (Printf.sprintf "start refuses invalid UTF-8 before any next [%s]" profile_name) (fun () ->
           (* Line 2 is: "é" :b <FF>; seven scalar values come before the invalid byte. *)
           match Sexp_reader.start (ample ()) profile ~source:source_name ":a\n\"\xc3\xa9\" :b \xff\n:c" with
           | _ -> fail "start" ~expected:("Error ! 2:8 " ^ utf8_message) ~received:"a reader"
           | exception Sexp_reader.Error e ->
             let l = e.Sexp_reader.location in
             if
               e.Sexp_reader.message <> utf8_message || l.Sexp_value.line <> 2 || l.Sexp_value.column <> 8
               || l.Sexp_value.source <> source_name
             then fail "start" ~expected:("! 2:8 " ^ utf8_message) ~received:(show_error e));
       check g (Printf.sprintf "start accepts valid UTF-8 and next ends with None [%s]" profile_name) (fun () ->
           let reader = Sexp_reader.start (ample ()) profile ~source:source_name "a \"\xf0\x9f\x98\x80\"\n[b]" in
           let next expected place =
             match Sexp_reader.next reader with
             | Some (l, v) ->
               expect_printed "a form" v expected;
               if place_of l <> place then fail ("location of " ^ expected) ~expected:(show_item (Value (place, expected))) ~received:(show_location l)
             | None -> fail "next" ~expected ~received:"end of input"
           in
           next "a" (At (1, 1));
           next "\"\xf0\x9f\x98\x80\"" (At (1, 3));
           next "[b]" (At (2, 1));
           (match Sexp_reader.next reader with
            | None -> ()
            | Some (_, v) -> fail "next at the end of the input" ~expected:"None" ~received:(show v));
           match Sexp_reader.next reader with
           | None -> ()
           | Some (_, v) -> fail "next again at the end of the input" ~expected:"None" ~received:(show v));
       check g (Printf.sprintf "reading the same bytes twice gives equal values [%s]" profile_name) (fun () ->
           let input =
             "{:b [1 2.5 3/4 \"s\"] :a #{z y x}}\n(f 18446744073709551616 -0.0 1e21 nil true)\n; c\n#{[1 2] {:k (v)}} sym ns/sym :k \"\xc3\xa9\""
           in
           let b = ample () in
           let first = read_forms profile input and second = read_forms profile input in
           check_same_forms b "two readings" first second;
           if List.length first <> 7 then fail "number of forms" ~expected:"7" ~received:(string_of_int (List.length first));
           let d1 = Sexp_printer.document b (List.map snd first) and d2 = Sexp_printer.document b (List.map snd second) in
           if d1 <> d2 then fail "printing" ~expected:d1 ~received:d2;
           List.iter2
             (fun (_, v1) (_, v2) -> require "compare = 0" (Sexp_value.compare b v1 v2 = 0))
             first second))
    both_profiles;
  (* The escape character is shown as written, whatever it is: these messages
     hold a line feed, a space or a control character, which a corpus line
     cannot end with or hold. *)
  List.iter
    (fun (profile, profile_name) ->
       check g (Printf.sprintf "an unknown string escape shows its character as written [%s]" profile_name) (fun () ->
           List.iter
             (fun (input, expected) ->
                match read_forms profile input with
                | forms -> fail (String.escaped input) ~expected:(String.escaped expected) ~received:(Printf.sprintf "%d values" (List.length forms))
                | exception Sexp_reader.Error e ->
                  if show_error e <> expected then fail (String.escaped input) ~expected:(String.escaped expected) ~received:(String.escaped (show_error e)))
             [ ("\n \"a\\\nb\"", "! 2:4 unsupported string escape \\\n");
               ("\"\\ \"", "! 1:2 unsupported string escape \\ ");
               ("\"\\\t\"", "! 1:2 unsupported string escape \\\t");
               ("\"\\\001\"", "! 1:2 unsupported string escape \\\001") ]))
    both_profiles;
  check g "start does not refuse a later invalid form; next yields the valid forms first [code]" (fun () ->
      let reader = Sexp_reader.start (ample ()) Sexp_reader.Code ~source:source_name "a 'b\n  )" in
      (match Sexp_reader.next reader with
       | Some (_, v) -> expect_printed "the first form" v "a"
       | None -> fail "the first form" ~expected:"a" ~received:"end of input");
      (match Sexp_reader.next reader with
       | Some (_, v) -> expect_printed "the second form" v "(quote b)"
       | None -> fail "the second form" ~expected:"(quote b)" ~received:"end of input");
      match Sexp_reader.next reader with
      | exception Sexp_reader.Error e ->
        if show_error e <> "! 2:3 unexpected )" then fail "the third next" ~expected:"! 2:3 unexpected )" ~received:(show_error e)
      | Some (_, v) -> fail "the third next" ~expected:"! 2:3 unexpected )" ~received:(show v)
      | None -> fail "the third next" ~expected:"! 2:3 unexpected )" ~received:"end of input");
  check g "all reports no value when the last form is invalid [data]" (fun () ->
      match read_forms Sexp_reader.Data "{:a 1}\n[2 3]\n(4" with
      | forms -> fail "all" ~expected:"! 3:1 unexpected end of input: unclosed ( opened here" ~received:(Printf.sprintf "%d values" (List.length forms))
      | exception Sexp_reader.Error e ->
        if show_error e <> "! 3:1 unexpected end of input: unclosed ( opened here" then
          fail "all" ~expected:"! 3:1 unexpected end of input: unclosed ( opened here" ~received:(show_error e));
  check g "the source name is the one given [code]" (fun () ->
      (match Sexp_reader.all (ample ()) Sexp_reader.Code ~source:"dir/file.sexp" "\n x" with
       | [ (l, v) ] ->
         if l.Sexp_value.source <> "dir/file.sexp" then fail "top-level location" ~expected:"dir/file.sexp" ~received:l.Sexp_value.source;
         (match (Sexp_value.annotation v).Sexp_value.location with
          | Some a when a = l -> ()
          | _ -> fail "annotation location" ~expected:"dir/file.sexp:2:2" ~received:"another location or None")
       | _ -> fail "the input" ~expected:"one form" ~received:"something else");
      match Sexp_reader.all (ample ()) Sexp_reader.Code ~source:"dir/file.sexp" "\n )" with
      | _ -> fail "the input" ~expected:"a refusal" ~received:"values"
      | exception Sexp_reader.Error e ->
        if e.Sexp_reader.location.Sexp_value.source <> "dir/file.sexp" then
          fail "refusal location" ~expected:"dir/file.sexp" ~received:e.Sexp_reader.location.Sexp_value.source);
  finish g

(* ---- entry point *)

let run dir =
  let files =
    match Sys.readdir dir with
    | entries ->
      let files = List.filter (fun f -> Filename.check_suffix f ".cases") (Array.to_list entries) in
      List.sort compare files
    | exception Sys_error _ -> []
  in
  let seen = Hashtbl.create 1024 in
  let corpus =
    if files = [] then begin
      Printf.printf "FAIL reader corpus: no .cases file in %s\n%!" dir;
      false
    end
    else List.fold_left (fun ok file -> run_corpus_file seen dir file && ok) true files
  in
  let annotations = annotation_checks () in
  let limits = limit_checks () in
  let protocol = protocol_checks () in
  corpus && annotations && limits && protocol

let () = if not (run (if Array.length Sys.argv > 1 then Sys.argv.(1) else "tests/corpus/reader")) then exit 1
