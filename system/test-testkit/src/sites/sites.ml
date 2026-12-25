type expectation = Fails | Ignored | Outside
type count = Times of int | Optional | Some_ | Any

type line = {
  number : int;
  phase : string;
  step : string;
  role : string;
  call : string;
  count : count;
  expectation : expectation;
}

type table = {
  file : string;
  roles : (string * Reader.place) list;
  lines : line list;
}

type span = Whole | Between of { first : int; last : int }

type site = {
  phase : string;
  step : string;
  role : string;
  call : string;
  occurrence : int;
  expectation : expectation;
  place : Reader.place;
  rank : int;
  index : int;
  line : int;
}

type case = Baseline | Occurrence of line * int | Each of line

type difference = { expected : string; seen : string }

let refuse format = Printf.ksprintf failwith format

(* The lines that say something, with their numbers. *)
let meaningful ~file text =
  let lines =
    match List.rev (String.split_on_char '\n' text) with
    | "" :: whole -> List.rev whole
    | _ :: before -> refuse "%s:%d: the last line has no line feed" file (List.length before + 1)
    | [] -> []
  in
  List.filter
    (fun (_, line) -> line <> "" && line.[0] <> '#')
    (List.mapi (fun i line -> i + 1, line) lines)

let fields ~file number line =
  let fields = String.split_on_char ' ' line in
  let plain c = c > ' ' && c <= '~' in
  if not (List.for_all (fun f -> f <> "" && String.for_all plain f) fields) then
    refuse "%s:%d: fields are separated by one space: %S" file number line;
  fields

(* The forms of a place and of a call are those of the tracer's rules. *)
let checked ~file number place call =
  try
    ignore (Reader.rule_text
              { place; call; occurrence = 1; action = Reader.Kill; moment = Reader.At_entry })
  with Failure message -> refuse "%s:%d: %s" file number message

let of_text ~file text =
  let body =
    match meaningful ~file text with
    | (_, "sites 1") :: body -> body
    | (number, _) :: _ -> refuse "%s:%d: the table does not begin with \"sites 1\"" file number
    | [] -> refuse "%s:1: the table does not begin with \"sites 1\"" file
  in
  let take (roles, lines) (number, text) =
    let fail format = Printf.ksprintf (refuse "%s:%d: %s" file number) format in
    match fields ~file number text with
    | [ "role"; name; place ] ->
      checked ~file number place "close";
      if List.mem_assoc name roles then fail "the role %s is declared twice" name;
      if List.exists (fun (_, other) -> other = place) roles then
        fail "two roles have the place %s" place;
      (name, place) :: roles, lines
    | [ phase; step; role; call; count; word ] ->
      let place =
        match List.assoc_opt role roles with
        | Some place -> place
        | None -> fail "the role %s is not declared above" role
      in
      checked ~file number place call;
      let count =
        let digit c = c >= '0' && c <= '9' in
        match count with
        | "?" -> Optional
        | "+" -> Some_
        | "*" -> Any
        | _ ->
          (match if String.for_all digit count then int_of_string_opt count else None with
           | Some n when n > 0 -> Times n
           | _ -> fail "a count is a number from 1, ?, + or *, not %S" count)
      in
      let expectation =
        match word with
        | "fails" -> Fails
        | "ignored" -> Ignored
        | "outside" -> Outside
        | _ -> fail "an effect is fails, ignored or outside, not %S" word
      in
      roles, { number; phase; step; role; call; count; expectation } :: lines
    | _ -> fail "neither \"role NAME PLACE\" nor \"PHASE STEP ROLE CALL COUNT EFFECT\": %S" text
  in
  let roles, lines = List.fold_left take ([], []) body in
  { file; roles = List.rev roles; lines = List.rev lines }

let contents path = In_channel.with_open_bin path In_channel.input_all
let read ~tables ~name =
  let path = Filename.concat tables (name ^ ".sites") in
  of_text ~file:path (contents path)

let outside_of_text ~file text =
  let take names (number, line) =
    match fields ~file number line with
    | [ name ] ->
      checked ~file number "0" name;
      if List.mem name names then refuse "%s:%d: %s is listed twice" file number name;
      name :: names
    | _ -> refuse "%s:%d: one name of a call on each line: %S" file number line
  in
  List.rev (List.fold_left take [] (meaningful ~file text))

let read_outside ~tables =
  let path = Filename.concat tables "outside" in
  outside_of_text ~file:path (contents path)

let phases table =
  List.fold_left
    (fun seen (line : line) -> if List.mem line.phase seen then seen else line.phase :: seen)
    [] table.lines
  |> List.rev

let roles table ~phase =
  List.filter
    (fun (name, _) ->
      List.exists (fun (line : line) -> line.phase = phase && line.role = name) table.lines)
    table.roles

(* What the lines ask for, in order: one call of one line, one that may be absent, or the calls
   of a loop. *)
type part =
  | One of line
  | Maybe of line
  | Loop of line list

let looping (line : line) =
  match line.count with
  | Some_ | Any -> true
  | Times _ | Optional -> false

let rec parts = function
  | [] -> []
  | ({ count = Times n; _ } as line) :: rest -> List.init n (fun _ -> One line) @ parts rest
  | ({ count = Optional; _ } as line) :: rest -> Maybe line :: parts rest
  | ({ count = Some_ | Any; step; _ } as line) :: rest ->
    let rec loop taken = function
      | (next : line) :: rest when looping next && next.step = step -> loop (next :: taken) rest
      | rest -> List.rev taken, rest
    in
    let lines, rest = loop [ line ] rest in
    Loop lines :: parts rest

let said (line : line) = line.step ^ " " ^ line.call

(* The lines of [lines] that name [call], the [n]th of them or the last. *)
let nth_line lines call n =
  let named = List.filter (fun (line : line) -> line.call = call) lines in
  List.nth named (min n (List.length named) - 1)

(* The line that each call of [calls] answers, or how far the two agreed and what was expected
   there. Earlier loops take as many calls as they can. *)
let matching (parts : part array) (calls : Reader.call array) =
  let total = Array.length calls in
  let failed = Hashtbl.create 64 in
  let furthest = ref 0 and wanted = ref [] in
  let miss at what =
    if at > !furthest then (furthest := at; wanted := []);
    if at = !furthest && not (List.mem what !wanted) then wanted := what :: !wanted
  in
  let rec from part at =
    if part = Array.length parts then
      if at = total then Some [] else (miss at "no further call"; None)
    else if Hashtbl.mem failed (part, at) then None
    else begin
      let found =
        match parts.(part) with
        | One line ->
          if at < total && calls.(at).name = line.call then
            Option.map (fun after -> line :: after) (from (part + 1) (at + 1))
          else (miss at (said line); None)
        | Maybe line ->
          let taken =
            if at < total && calls.(at).name = line.call then
              Option.map (fun after -> line :: after) (from (part + 1) (at + 1))
            else (miss at (said line); None)
          in
          if taken = None then from (part + 1) at else taken
        | Loop lines ->
          let inside name = List.exists (fun (line : line) -> line.call = name) lines in
          let stop = ref at in
          while !stop < total && inside calls.(!stop).name do incr stop done;
          let taken upto =
            let seen = Hashtbl.create 4 in
            Array.to_list (Array.init (upto - at) (fun i ->
                let name = calls.(at + i).name in
                let n = 1 + Option.value ~default:0 (Hashtbl.find_opt seen name) in
                Hashtbl.replace seen name n;
                nth_line lines name n))
          in
          let enough upto =
            let made name =
              let n = ref 0 in
              for i = at to upto - 1 do if calls.(i).name = name then incr n done;
              !n
            in
            let asked name =
              List.length
                (List.filter (fun (line : line) -> line.call = name && line.count = Some_) lines)
            in
            List.for_all (fun (line : line) -> made line.call >= asked line.call) lines
          in
          List.iter (fun line -> miss !stop (said line)) lines;
          let rec try_upto upto =
            if upto < at then None
            else if not (enough upto) then try_upto (upto - 1)
            else
              match from (part + 1) upto with
              | Some after -> Some (taken upto @ after)
              | None -> try_upto (upto - 1)
          in
          try_upto !stop
      in
      if found = None then Hashtbl.add failed (part, at) ();
      found
    end
  in
  match from 0 0 with
  | Some answered -> Ok answered
  | None -> Error (!furthest, List.rev !wanted)

let restart_codes =
  [ "ERESTARTSYS"; "ERESTARTNOINTR"; "ERESTARTNOHAND"; "ERESTART_RESTARTBLOCK" ]

let align table ~outside ~phase ~role ~span ~calls =
  let place =
    match List.assoc_opt role table.roles with
    | Some place -> place
    | None -> refuse "%s:1: no role %s is declared" table.file role
  in
  let lines =
    List.filter (fun (line : line) -> line.phase = phase && line.role = role) table.lines
  in
  if lines = [] then refuse "%s:1: no line of phase %s for role %s" table.file phase role;
  let lines =
    List.filter
      (fun (line : line) ->
        if not (List.mem line.call outside) then true
        else if line.expectation = Outside then false
        else
          refuse "%s:%d: %s is listed as outside every table" table.file line.number line.call)
      lines
  in
  (* Each call with its rank, counted before any is left out. A call that the kernel starts
     again is one: the entry that follows an exit with a restart code is dropped. *)
  let counts = Hashtbl.create 32 in
  let restarting = Hashtbl.create 8 in
  let again (call : Reader.call) =
    let restarted = Hashtbl.mem restarting call.name in
    (match call.returned with
     | Some (Reader.Failed code) when List.mem code restart_codes ->
       Hashtbl.replace restarting call.name ()
     | Some _ -> Hashtbl.remove restarting call.name
     | None -> ());
    restarted
  in
  let count table key =
    let n = 1 + Option.value ~default:0 (Hashtbl.find_opt table key) in
    Hashtbl.replace table key n;
    n
  in
  let ranked =
    List.rev
      (List.fold_left
         (fun ranked (call : Reader.call) ->
           if again call then ranked else (call, count counts call.name) :: ranked)
         [] calls)
  in
  let within (call : Reader.call) =
    match span with
    | Whole -> true
    | Between { first; last } -> call.index >= first && call.index <= last
  in
  let kept =
    Array.of_list
      (List.filter
         (fun ((call : Reader.call), _) -> within call && not (List.mem call.name outside))
         ranked)
  in
  match matching (Array.of_list (parts lines)) (Array.map fst kept) with
  | Ok answered ->
    let occurrences = Hashtbl.create 32 in
    Ok
      (List.mapi
         (fun i (line : line) ->
           let (call : Reader.call), rank = kept.(i) in
           { phase; step = line.step; role; call = call.name;
             occurrence = count occurrences (line.step, call.name);
             expectation = line.expectation;
             place; rank; index = call.index; line = line.number })
         answered)
  | Error (at, wanted) ->
    let seen =
      if at < Array.length kept then
        let (call : Reader.call), rank = kept.(at) in
        Printf.sprintf "%s (index %d, the %s number %d of %s at %s)" call.name call.index
          call.name rank role place
      else Printf.sprintf "no further call of %s at %s" role place
    in
    Error { expected = String.concat " or " wanted; seen }

let name (site : site) =
  Printf.sprintf "%s %s %s %s occurrence %d" site.phase site.step site.role site.call
    site.occurrence

let same_place (a : line) (b : line) =
  a.phase = b.phase && a.role = b.role && a.step = b.step && a.call = b.call

(* The occurrences that the numbered lines above [line] give its call in its step. *)
let numbered_above table (line : line) =
  List.fold_left
    (fun sum (other : line) ->
      match other.count with
      | Times n when other.number < line.number && same_place other line -> sum + n
      | _ -> sum)
    0 table.lines

let cases table ~phase =
  let lines = List.filter (fun (line : line) -> line.phase = phase) table.lines in
  if lines = [] then refuse "%s:1: no line of phase %s" table.file phase;
  let given = Hashtbl.create 16 in
  let of_line (line : line) =
    let site = Printf.sprintf "%s %s %s %s" phase line.step line.role line.call in
    if line.expectation = Outside then []
    else
      match line.count with
      | Times n ->
        let above = numbered_above table line in
        List.init n (fun i ->
            let k = above + i + 1 in
            Occurrence (line, k), Printf.sprintf "%s occurrence %d" site k)
      | Optional | Some_ | Any ->
        let key = line.role, line.step, line.call, line.expectation in
        if Hashtbl.mem given key then []
        else begin
          Hashtbl.add given key ();
          [ Each line, site ^ " each occurrence" ]
        end
  in
  (Baseline, phase ^ " trace agrees call by call") :: List.concat_map of_line lines

let sites_of table case sites =
  match case with
  | Baseline -> []
  | Occurrence (line, k) ->
    let turn = k - numbered_above table line in
    Option.to_list
      (List.nth_opt (List.filter (fun (site : site) -> site.line = line.number) sites)
         (turn - 1))
  | Each line ->
    let numbers =
      List.filter_map
        (fun (other : line) ->
          match other.count with
          | Times _ -> None
          | _ when same_place other line && other.expectation = line.expectation ->
            Some other.number
          | _ -> None)
        table.lines
    in
    List.filter (fun (site : site) -> List.mem site.line numbers) sites

let rule (site : site) action moment : Reader.rule =
  { place = site.place; call = site.call; occurrence = site.rank; action; moment }
