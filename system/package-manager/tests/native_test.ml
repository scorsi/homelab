open Test_support
module E = Sexp_eval
module V = Sexp_value
module B = Sexp_budget

let budget () = B.start ~now:Sys.time ~time_ms:60_000. ~memory_bytes:1_073_741_824. ~max_depth:10_000
let interface = Package_native.interface ~project:"case"
let source = "native-test"
let header = "(ns package (:require [package.native :as n]))\n"
let core = {|(ns sexp-lang.core {:sexp-lang/core false})
(def reverse (fn* reverse [coll] (reduce conj () coll)))
(def concat
  (fn* concat [& colls]
    (reverse (reduce (fn* [acc coll] (reduce conj acc coll)) () colls))))
|}

let evaluate input =
  let limits = budget () in
  let find = function
    | "package" -> Ok {E.source; bytes=header ^ input; exports=V.Map.empty}
    | "sexp-lang.core" -> Ok {E.source="core"; bytes=core; exports=V.Map.empty}
    | _ -> Error "not a module of the native test"
  in
  let host = {E.resolver={find; visible=(fun ~requirer:_ ~required:_ -> Ok ())};
              interfaces=[Sexp_kernel.interface; interface]} in
  let eval = E.create limits ~namespace:"hlab-package" host in
  match E.load eval "package" with
  | E.Value _ ->
    (match E.definition eval ~namespace:"package" "result" with
     | Some {E.value=Some value; _} -> "value " ^ Sexp_printer.to_string limits value, None
     | _ -> failwith "no definition of result")
  | E.Error e ->
    "error " ^ Sexp_printer.to_string limits (V.Keyword e.category) ^ " " ^ e.message, e.location
  | E.Analysis_refusal e -> "refused " ^ e.message, Some e.location
  | E.Reader_refusal e -> failwith ("unexpected reader refusal: " ^ e.message)
  | E.Load_refusal e -> failwith ("unexpected load refusal: " ^ e.message)
  | E.Cancelled | E.Limit _ -> failwith "unexpected evaluation limit"

let location text =
  let invalid () = failwith ("invalid corpus location " ^ text) in
  let positive part =
    let decimal = function '0' .. '9' -> true | _ -> false in
    if part = "" || not (String.for_all decimal part) then invalid ();
    match int_of_string_opt part with
    | Some n when n > 0 -> n
    | _ -> invalid ()
  in
  match String.split_on_char ':' text with
  | [line; column] -> Some {V.source; line=positive line; column=positive column}
  | _ -> invalid ()

let corpus path =
  let lines = String.split_on_char '\n' (read path)
    |> List.filter (fun line -> line <> "" && line.[0] <> '#') in
  let after prefix line = String.sub line (String.length prefix) (String.length line - String.length prefix) in
  let rec cases = function
    | [] -> ()
    | name :: input :: expectation :: rest
      when String.starts_with ~prefix:"case " name && String.starts_with ~prefix:"in " input ->
      let expected, site, rest =
        if String.starts_with ~prefix:"value " expectation then expectation, None, rest
        else if String.starts_with ~prefix:"error " expectation then
          (match rest with
           | at :: rest when String.starts_with ~prefix:"at " at -> expectation, location (after "at " at), rest
           | _ -> failwith "error without an at line")
        else if String.starts_with ~prefix:"refused " expectation then
          let text = after "refused " expectation in
          let separator =
            match String.index_opt text ' ' with
            | Some i when i + 1 < String.length text -> i
            | _ -> failwith "refused needs a location and a message"
          in
          let place = String.sub text 0 separator in
          let message = String.sub text (separator + 1) (String.length text - separator - 1) in
          "refused " ^ message, location place, rest
        else failwith "malformed expectation"
      in
      test (after "case " name) (fun () ->
        let input = after "in " input in
        let first = evaluate input and second = evaluate input in
        text expected (fst first);
        check "outcome location" (site = snd first);
        check "fresh evaluation has the same outcome" (first = second));
      cases rest
    | _ -> failwith "malformed native corpus case"
  in
  check "nonempty native corpus" (lines <> []);
  cases lines

let text_memory_limit () =
  let bytes = String.make 256_000 'a' in
  let generous = budget () in
  let fields =
    match Sexp_reader.all generous Sexp_reader.Code ~source "{:build [] :commands [] :requires []}" with
    | [_, map] -> map
    | _ -> assert false
  in
  let native = List.find (fun (n : E.native_definition) -> n.name = "package") interface.natives in
  let host = {
    E.resolver={find=(fun _ -> failwith "unexpected source read"); visible=(fun ~requirer:_ ~required:_ -> Ok ())};
    interfaces=[Sexp_kernel.interface; interface];
  } in
  let call ~memory_bytes name =
    let budget = B.start ~now:Sys.time ~time_ms:60_000. ~memory_bytes ~max_depth:10_000 in
    let evaluation = E.create budget ~namespace:"hlab-package" host in
    native.call evaluation [V.String name; fields]
  in
  (* The input already exists when each budget starts. Forty bytes per byte
     is 10,240,000 bytes for this name, well above the smaller heap limit.
     The generous case shows that the same text otherwise fails name syntax. *)
  (match call ~memory_bytes:32_000_000. bytes with
   | exception E.Raised error ->
      text ("package: invalid package name " ^ bytes) error.message
   | _ -> failwith "a long name should otherwise be refused as invalid syntax");
  match call ~memory_bytes:4_000_000. bytes with
  | exception B.Exhausted B.Memory -> ()
  | exception E.Raised _ -> failwith "name validation ran before reserving its text memory"
  | _ -> failwith "expected the memory limit before checking the long name"

let () =
  test "package.native describes one native of arity two" (fun () ->
    let b = budget () in
    let description = Sexp_describe.interface interface in
    let expected = {|{:namespace "package.native" :natives [{:arities [2] :name "package"}]}|} in
    text expected (Sexp_printer.to_string b description));
  corpus "tests/corpus/native/package.cases";
  test "package text memory limit precedes validation of a long name" text_memory_limit;
  finish ()
