(* The suite [labels] (docs/checks.md): every scenario of the workspace is in one of the two
   lists of the gate. The test files are read as text: nothing is evaluated, and nothing of the
   product is linked. *)

let ( // ) = Filename.concat

let read path = In_channel.with_open_bin path In_channel.input_all

(* A name of the product: a lowercase letter, then lowercase letters, digits and '-', 1 to 64
   bytes (test-engine/docs/test-files.md, "Names"). *)
let in_name = function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false

let is_name text =
  let length = String.length text in
  length >= 1 && length <= 64 && text.[0] >= 'a' && text.[0] <= 'z'
  && String.for_all in_name text

let is_label text =
  match String.split_on_char ':' text with
  | [ project; name ] -> is_name project && is_name name
  | _ -> false

(* What ends a word of the language. A comma is a space to it. *)
let delimiter = function
  | ' ' | '\t' | '\r' | '\n' | ',' | '(' | ')' | '[' | ']' | '{' | '}' | ';' | '"' -> true
  | _ -> false

(* The string that follows the first [:project] of a build file. Comments and other strings are
   passed over, so that neither a comment nor a docstring can give it. *)
let project path =
  let text = read path in
  let length = String.length text in
  let rec comment i = if i >= length || text.[i] = '\n' then i else comment (i + 1) in
  let rec closing i =
    if i >= length then length
    else
      match text.[i] with
      | '"' -> i
      | '\\' -> closing (i + 2)
      | _ -> closing (i + 1)
  in
  let rec word i = if i >= length || delimiter text.[i] then i else word (i + 1) in
  let rec scan after_key i =
    let none () =
      Suite.fail ~expected:"a build file whose :project is a string holding a name"
        ~seen:"no such :project" ~evidence:path
    in
    if i >= length then none ()
    else
      match text.[i] with
      | ' ' | '\t' | '\r' | '\n' | ',' -> scan after_key (i + 1)
      | ';' -> scan after_key (comment i)
      | '"' ->
          let stop = closing (i + 1) in
          if not after_key then scan false (stop + 1)
          else
            let value = String.sub text (i + 1) (min stop length - i - 1) in
            if stop < length && is_name value then value else none ()
      | _ when after_key -> none ()
      | c when delimiter c -> scan false (i + 1)
      | _ ->
          let stop = word i in
          scan (String.sub text i (stop - i) = ":project") stop
  in
  scan false 0

(* The kind of an entry, without following a link; [None] when nothing has the name. *)
let kind path =
  match Unix.lstat path with
  | status -> Some status.st_kind
  | exception Unix.Unix_error (ENOENT, _, _) -> None

let opening = "(defscenario "

(* The name that a line declares, when the line starts with [opening] and a name. *)
let declared line =
  if not (String.starts_with ~prefix:opening line) then None
  else
    let start = String.length opening and length = String.length line in
    let rec stop i = if i < length && in_name line.[i] then stop (i + 1) else i in
    let finish = stop start in
    let name = String.sub line start (finish - start) in
    if is_name name && (finish = length || delimiter line.[finish]) then Some name else None

let layers = [ "foundation"; "system"; "infrastructure"; "applications" ]

(* The scenarios of the workspace: the label of each, with its test file. *)
let scenarios workspace =
  let of_project directory =
    let test = directory // "test.sexp" and build = directory // "build.sexp" in
    match kind test, kind build with
    | None, _ | _, None -> []
    | Some S_REG, Some S_REG ->
        let project = project build in
        List.filter_map
          (fun line -> Option.map (fun name -> project ^ ":" ^ name, test) (declared line))
          (String.split_on_char '\n' (read test))
    | Some _, Some _ ->
        Suite.fail ~expected:"a test file and a build file that are regular files"
          ~seen:"an entry of another kind" ~evidence:directory
  in
  let of_layer layer =
    let directory = workspace // layer in
    List.concat_map
      (fun name ->
        let project = directory // name in
        if kind project = Some S_DIR then of_project project else [])
      (List.sort String.compare (Suite.entries directory))
  in
  (* The workspace is listed: one that cannot be read is no workspace without scenarios. *)
  let present = Suite.entries workspace in
  List.concat_map of_layer
    (List.filter
       (fun layer -> List.mem layer present && kind (workspace // layer) = Some S_DIR)
       layers)

(* The lines of a list, and whether the last one is ended. *)
let lines path =
  match List.rev (String.split_on_char '\n' (read path)) with
  | "" :: reversed -> List.rev reversed, true
  | reversed -> List.rev reversed, false

(* What is wrong with one list by itself. *)
let faults path =
  let lines, ended = lines path in
  let line number text = Printf.sprintf "%s:%d: %S" path number text in
  let rec walk number previous = function
    | [] -> []
    | text :: rest when not (is_label text) ->
        (line number text ^ " is not a line PROJECT:SCENARIO")
        :: walk (number + 1) previous rest
    | text :: rest ->
        let fault =
          match previous with
          | Some before when before = text -> [ line number text ^ " is written twice" ]
          | Some before when String.compare before text > 0 ->
              [ line number text ^ " is out of order" ]
          | _ -> []
        in
        fault @ walk (number + 1) (Some text) rest
  in
  walk 1 None lines
  @ (if ended then [] else [ path ^ ": the last line has no line feed" ])

let verdict ~expected ~evidence = function
  | [] -> ()
  | found -> Suite.fail ~expected ~seen:("\n  " ^ String.concat "\n  " found ^ "\n") ~evidence

let order gate on_demand =
  verdict ~expected:"lines PROJECT:SCENARIO in bytewise order, each once"
    ~evidence:(gate ^ " and " ^ on_demand)
    (faults gate @ faults on_demand)

let listed workspace gate on_demand =
  let in_gate = fst (lines gate) and in_on_demand = fst (lines on_demand) in
  verdict ~expected:"each scenario in one of the two lists"
    ~evidence:(gate ^ " and " ^ on_demand)
    (List.filter_map
       (fun (label, test) ->
         match List.mem label in_gate, List.mem label in_on_demand with
         | true, false | false, true -> None
         | false, false -> Some (Printf.sprintf "%s of %s is in neither list" label test)
         | true, true -> Some (Printf.sprintf "%s of %s is in both lists" label test))
       (scenarios workspace))

(* A line that is no label is the first case's to refuse. *)
let known workspace gate on_demand =
  let labels = List.map fst (scenarios workspace) in
  let unknown path =
    List.filter_map
      (fun text ->
        if is_label text && not (List.mem text labels) then
          Some (Printf.sprintf "%s, of %s, which no test file declares" text path)
        else None)
      (fst (lines path))
  in
  verdict ~expected:"labels of scenarios of the workspace" ~evidence:workspace
    (unknown gate @ unknown on_demand)

let cases = function
  | [ workspace; gate; on_demand ] ->
      let case name check : Suite.case = { name; run = fun ~shared:_ _ -> check () } in
      [ case "the lists are in order and without repetition" (fun () -> order gate on_demand);
        case "every scenario of the workspace is in one list"
          (fun () -> listed workspace gate on_demand);
        case "every label of a list is a scenario of the workspace"
          (fun () -> known workspace gate on_demand) ]
  | _ -> invalid_arg "labels: three arguments"

let suite : Suite.t =
  { name = "labels"; arguments = [ "WORKSPACE"; "GATE"; "ON-DEMAND" ]; cases }
