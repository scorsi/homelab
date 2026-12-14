open Common
open Discovery

type t = { rel : string; executable : bool; full : string }

let rec locate tree = function
  | [] -> tree
  | part :: rest ->
      match tree with
      | Dir nodes -> locate (Map.find part nodes) rest
      | _ -> raise Not_found

let resolver ~root ~tree ~package ~is_package =
  let directory = path root package in
  let subtree =
    match locate tree (if package = "" then [] else components package) with
    | Dir _ as dir -> dir
    | _ | exception Not_found -> fail "graph" "%s: invalid package directory" directory
  in
  let nested rel = is_package (path package rel) in
  let rec files relative parts subtree acc =
    match subtree with
    | Dir nodes when relative = "" || not (nested relative) ->
        Map.fold (fun name obj acc -> files (path relative name) (name :: parts) obj acc) nodes acc
    | Dir _ -> acc
    | node -> Map.add relative (List.rev parts, node) acc
  in
  let entries = lazy (files "" [] subtree Map.empty) in
  let as_input rel = function
    | File executable when relative rel && List.hd (components rel) <> "_outputs" ->
        {rel; executable; full = directory / rel}
    | _ -> fail "graph" "%s: invalid input %s" directory rel
  in
  let literal text =
    let parts = components text in
    let rec check_boundary rel = function
      | [] -> ()
      | item :: rest ->
          let rel = path rel item in
          if item = ".git" || nested rel then
            fail "graph" "%s: input crosses a package boundary: %s" directory text;
          check_boundary rel rest
    in
    check_boundary "" parts;
    let node =
      try locate subtree parts with Not_found ->
        fail "graph" "%s: missing or non-regular input %s" directory text
    in
    [as_input text node]
  in
  let glob text =
    let pattern = components text in
    Map.fold (fun rel (parts, node) acc ->
        if Glob.glob_matches pattern parts then as_input rel node :: acc else acc)
      (Lazy.force entries) []
  in
  let cache = Hashtbl.create 32 in
  let source spec =
    match Hashtbl.find_opt cache spec with
    | Some inputs -> inputs
    | None ->
        let inputs = match spec with Declaration.Path text -> literal text | Glob text -> glob text in
        Hashtbl.add cache spec inputs;
        inputs
  in
  fun specs ->
    List.fold_left (fun inputs spec ->
        List.fold_left (fun inputs input -> Map.add input.rel input inputs) inputs (source spec))
      Map.empty specs

let references (reference : string -> Cas_ref.blob) inputs =
  List.map (fun f -> f.rel, f.executable, reference f.full) inputs
