type place = string

type argument =
  | Number of int64
  | Descriptor of int * string option
  | Text of string
  | Buffer of string * int
  | Open_how of { flags : int64; mode : int64; resolve : int64 }
  | Undecoded

type returned =
  | Value of int64
  | Opened of int * string option
  | Failed of string

type ending = Exited of int | Signaled of string

type action =
  | Error of string
  | Result of int
  | Kill
  | Send of string
  | Delay of int
  | Exit_with of int
  | Hold of string

type moment = At_entry | At_exit

type rule = {
  place : place;
  call : string;
  occurrence : int;
  action : action;
  moment : moment;
}

type event =
  | Process of { place : place; pid : int }
  | Enter of { place : place; index : int; name : string; arguments : argument list }
  | Again of { place : place; index : int; name : string; arguments : argument list }
  | Return of { place : place; index : int; returned : returned }
  | Exec of { place : place; path : string }
  | Signal of { place : place; name : string }
  | Applied of { place : place; index : int; rule : rule }
  | Held of { label : string; place : place; index : int }
  | End of { place : place; ending : ending }
  | Lost of place
  | Unused of rule

type call = {
  index : int;
  name : string;
  arguments : argument list;
  returned : returned option;
}

let refuse format = Printf.ksprintf failwith format

(* The words of the format. *)

let all accepted s = s <> "" && String.for_all accepted s
let is_digit c = c >= '0' && c <= '9'
let is_upper c = c >= 'A' && c <= 'Z'

(* A decimal without a sign. *)
let natural what s =
  match if all is_digit s then int_of_string_opt s else None with
  | Some n -> n
  | None -> refuse "%s is not a decimal number: %S" what s

let positive what s =
  let n = natural what s in
  if n = 0 then refuse "%s is counted from 1" what;
  n

let is_signed s =
  let digits =
    if String.starts_with ~prefix:"-" s then String.sub s 1 (String.length s - 1) else s
  in
  all is_digit digits

let integer what s =
  match if is_signed s then int_of_string_opt s else None with
  | Some n -> n
  | None -> refuse "%s is not a decimal number: %S" what s

(* The 64 bits of a register, written signed or unsigned. *)
let register what s =
  let text = if String.starts_with ~prefix:"-" s then s else "0u" ^ s in
  match if is_signed s then Int64.of_string_opt text else None with
  | Some n -> n
  | None -> refuse "%s is not a number of 64 bits: %S" what s

let place s =
  let parts = String.split_on_char '.' s in
  let child part = all is_digit part && part.[0] <> '0' in
  (match parts with
   | "0" :: children when List.for_all child children -> ()
   | _ -> refuse "not a place: %S" s);
  s

let call_name s =
  let plain c = (c >= 'a' && c <= 'z') || is_digit c || c = '_' in
  let numbered () =
    String.starts_with ~prefix:"call-" s
    && all is_digit (String.sub s 5 (String.length s - 5))
  in
  if not (all plain s || numbered ()) then refuse "not the name of a call: %S" s;
  s

let errno s =
  if not (String.length s > 1 && s.[0] = 'E' && all (fun c -> is_upper c || is_digit c || c = '_') s) then
    refuse "not the name of an error: %S" s;
  s

let signal_name s =
  let accepted c = is_upper c || is_digit c || c = '+' || c = '-' in
  if not (String.length s > 3 && String.starts_with ~prefix:"SIG" s && all accepted s) then
    refuse "not the name of a signal: %S" s;
  s

let label s =
  let accepted c = c > ' ' && c <= '~' && c <> ':' && c <> '@' in
  if not (all accepted s) then refuse "not a label: %S" s;
  s

(* Rules. An occurrence "N+" is kept as the opposite of N, so that the record of a rule, which
   its users build field by field, stays as it is. *)

let onward n =
  if n < 1 then refuse "an occurrence is counted from 1";
  -n

let is_onward rule = rule.occurrence < 0
let first_occurrence rule = abs rule.occurrence

let check_hold action occurrence =
  match action with
  | Hold _ when occurrence < 0 -> refuse "hold takes no N+"
  | _ -> ()

let occurrence_of_text s =
  if String.ends_with ~suffix:"+" s then
    onward (positive "an occurrence" (String.sub s 0 (String.length s - 1)))
  else positive "an occurrence" s

let occurrence_text n =
  if n = 0 then refuse "an occurrence is counted from 1";
  if n < 0 then string_of_int (-n) ^ "+" else string_of_int n

let check_action action moment =
  match action, moment with
  | (Error _ | Result _ | Exit_with _), At_exit ->
    refuse "error, result and exit are not allowed with @exit"
  | _ -> ()

let action_of_text s =
  if s = "kill" then Kill
  else
    match String.index_opt s '=' with
    | None -> refuse "not an action: %S" s
    | Some i ->
      let value = String.sub s (i + 1) (String.length s - i - 1) in
      (match String.sub s 0 i with
       | "error" -> Error (errno value)
       | "result" -> Result (integer "a result" value)
       | "signal" -> Send (signal_name value)
       | "delay" -> Delay (natural "a delay" value)
       | "exit" -> Exit_with (natural "a status" value)
       | "hold" -> Hold (label value)
       | _ -> refuse "not an action: %S" s)

let action_text = function
  | Error name -> "error=" ^ errno name
  | Result n -> "result=" ^ string_of_int n
  | Kill -> "kill"
  | Send name -> "signal=" ^ signal_name name
  | Delay ms -> "delay=" ^ string_of_int (natural "a delay" (string_of_int ms))
  | Exit_with status -> "exit=" ^ string_of_int (natural "a status" (string_of_int status))
  | Hold name -> "hold=" ^ label name

let rule_of_text s =
  match String.split_on_char ':' s with
  | [ at; call; occurrence; last ] ->
    let action, moment =
      if String.ends_with ~suffix:"@exit" last then
        String.sub last 0 (String.length last - 5), At_exit
      else last, At_entry
    in
    let action = action_of_text action in
    check_action action moment;
    let occurrence = occurrence_of_text occurrence in
    check_hold action occurrence;
    { place = place at; call = call_name call; occurrence; action; moment }
  | _ -> refuse "not a rule PLACE:CALL:OCCURRENCE:ACTION[@exit]: %S" s

let rule_text rule =
  check_action rule.action rule.moment;
  check_hold rule.action rule.occurrence;
  Printf.sprintf "%s:%s:%s:%s%s" (place rule.place) (call_name rule.call)
    (occurrence_text rule.occurrence) (action_text rule.action)
    (match rule.moment with At_entry -> "" | At_exit -> "@exit")

(* A line is read from the left by a cursor. *)

type cursor = { line : string; mutable at : int }

let ended c = c.at >= String.length c.line
let peek c = if ended c then None else Some c.line.[c.at]

let take c =
  if ended c then refuse "the line ends too early";
  let byte = c.line.[c.at] in
  c.at <- c.at + 1;
  byte

let expect c byte =
  if peek c <> Some byte then refuse "expected %C at column %d" byte (c.at + 1);
  c.at <- c.at + 1

(* Up to the next space or the end. *)
let word c =
  let start = c.at in
  while not (ended c) && c.line.[c.at] <> ' ' do c.at <- c.at + 1 done;
  if c.at = start then refuse "a field is missing or empty at column %d" (start + 1);
  String.sub c.line start (c.at - start)

let next c = expect c ' '; word c

let finish c = if not (ended c) then refuse "unexpected text at column %d" (c.at + 1)

let rest c =
  expect c ' ';
  let text = String.sub c.line c.at (String.length c.line - c.at) in
  c.at <- String.length c.line;
  text

let hex = function
  | '0' .. '9' as d -> Char.code d - Char.code '0'
  | 'a' .. 'f' as d -> Char.code d - Char.code 'a' + 10
  | 'A' .. 'F' as d -> Char.code d - Char.code 'A' + 10
  | d -> refuse "not a hexadecimal digit: %C" d

let quoted c =
  expect c '"';
  let buffer = Buffer.create 64 in
  let rec go () =
    match take c with
    | '"' -> Buffer.contents buffer
    | '\\' ->
      let byte =
        match take c with
        | '"' -> '"'
        | '\\' -> '\\'
        | 'n' -> '\n'
        | 't' -> '\t'
        | 'r' -> '\r'
        | 'x' ->
          let high = hex (take c) in
          let code = (high * 16) + hex (take c) in
          let byte = Char.chr code in
          if (code >= 0x20 && code <= 0x7e) || byte = '\n' || byte = '\t' || byte = '\r' then
            refuse "\\x%02x stands for a byte that is written otherwise" code;
          byte
        | other -> refuse "unknown escape \\%c" other
      in
      Buffer.add_char buffer byte;
      go ()
    | byte when byte < ' ' || byte > '~' -> refuse "a byte 0x%02x is not escaped" (Char.code byte)
    | byte -> Buffer.add_char buffer byte; go ()
  in
  go ()

(* N<TEXT> or N<>, the cursor being at N. *)
let descriptor c =
  let start = c.at in
  while not (ended c) && c.line.[c.at] <> '<' && c.line.[c.at] <> ' ' do c.at <- c.at + 1 done;
  let number = integer "a descriptor" (String.sub c.line start (c.at - start)) in
  expect c '<';
  let target = if peek c = Some '>' then None else Some (quoted c) in
  expect c '>';
  number, target

let is_descriptor c =
  let rec scan i =
    if i >= String.length c.line then false
    else match c.line.[i] with '<' -> true | ' ' -> false | _ -> scan (i + 1)
  in
  scan c.at

let argument c =
  match peek c with
  | Some '"' ->
    let text = quoted c in
    if peek c = Some '/' then begin
      c.at <- c.at + 1;
      let length = natural "the length of a buffer" (word c) in
      if String.length text > 65536 || String.length text > length then
        refuse "a buffer records more bytes than it may";
      Buffer (text, length)
    end else begin
      if String.length text > 4096 then refuse "a string of more than 4,096 bytes";
      Text text
    end
  | _ when is_descriptor c ->
    let number, target = descriptor c in
    Descriptor (number, target)
  | _ ->
    (match word c with
     | "-" -> Undecoded
     | text ->
       (match String.split_on_char '/' text with
        | [ number ] -> Number (register "an argument" number)
        | [ flags; mode; resolve ] ->
          Open_how
            { flags = register "flags" flags; mode = register "a mode" mode;
              resolve = register "resolve flags" resolve }
        | _ -> refuse "not a number nor FLAGS/MODE/RESOLVE: %S" text))

let returned c =
  expect c ' ';
  match word c with
  | "ok" ->
    expect c ' ';
    if is_descriptor c then
      let number, target = descriptor c in
      Opened (number, target)
    else Value (register "a value" (word c))
  | "error" -> Failed (errno (next c))
  | other -> refuse "expected ok or error, not %S" other

let event_of_cursor c =
  let kind = word c in
  let the_place () = place (next c) in
  let the_index () = positive "an index" (next c) in
  (* What an [enter] and an [again] line hold. *)
  let entry () =
    let at = the_place () in
    let index = the_index () in
    let name = call_name (next c) in
    let rec arguments read =
      if ended c then List.rev read
      else begin
        expect c ' ';
        let one = argument c in
        arguments (one :: read)
      end
    in
    let read = arguments [] in
    List.iteri
      (fun i -> function
         | Open_how _ when not (name = "openat2" && i = 2) ->
           refuse "FLAGS/MODE/RESOLVE is the third argument of openat2 alone"
         | _ -> ())
      read;
    at, index, name, read
  in
  let event =
    match kind with
    | "process" ->
      let at = the_place () in
      Process { place = at; pid = positive "a process number" (next c) }
    | "enter" ->
      let at, index, name, arguments = entry () in
      Enter { place = at; index; name; arguments }
    | "again" ->
      let at, index, name, arguments = entry () in
      Again { place = at; index; name; arguments }
    | "exit" ->
      let at = the_place () in
      let index = the_index () in
      Return { place = at; index; returned = returned c }
    | "exec" ->
      let at = the_place () in
      expect c ' ';
      Exec { place = at; path = quoted c }
    | "signal" ->
      let at = the_place () in
      Signal { place = at; name = signal_name (next c) }
    | "rule" ->
      let at = the_place () in
      let index = the_index () in
      let rule = rule_of_text (rest c) in
      if rule.place <> at then refuse "the rule names another place than the line";
      Applied { place = at; index; rule }
    | "held" ->
      let name = label (next c) in
      let at = the_place () in
      Held { label = name; place = at; index = the_index () }
    | "end" ->
      let at = the_place () in
      let ending =
        match next c with
        | "exited" -> Exited (natural "a status" (next c))
        | "signaled" -> Signaled (signal_name (next c))
        | other -> refuse "expected exited or signaled, not %S" other
      in
      End { place = at; ending }
    | "lost" -> Lost (the_place ())
    | "unused" -> Unused (rule_of_text (rest c))
    | other -> refuse "unknown kind of line %S" other
  in
  finish c;
  event

let event_of_line line =
  try event_of_cursor { line; at = 0 }
  with Failure message -> refuse "trace line %S: %s" line message

(* The codes of a call that a signal interrupted. *)
let interrupting = function
  | Failed ("ERESTARTSYS" | "ERESTARTNOINTR" | "ERESTARTNOHAND" | "ERESTART_RESTARTBLOCK") -> true
  | Value _ | Opened _ | Failed _ -> false

(* What a whole trace says of one process. *)
type state = {
  mutable last : int;  (* the index of the last [enter] or [again] *)
  mutable inside : int option;  (* the index of the entry that has not returned *)
  mutable again : bool;  (* that entry is an [again] *)
  mutable interrupted : bool;  (* a call is waiting to be entered again *)
  mutable over : bool;
}

let of_text ~file text =
  let lines =
    match List.rev (String.split_on_char '\n' text) with
    | "" :: whole -> List.rev whole
    | last :: before ->
      refuse "%s:%d: the last line has no line feed: %S" file (List.length before + 1) last
    | [] -> []
  in
  let processes = Hashtbl.create 16 in
  let unused = ref false in
  let living at =
    match Hashtbl.find_opt processes at with
    | None -> refuse "no process line came for place %s" at
    | Some state when state.over -> refuse "place %s is over" at
    | Some state -> state
  in
  let entered at index ~again =
    let state = living at in
    if index <= state.last then refuse "index %d does not exceed %d" index state.last;
    state.last <- index;
    state.inside <- Some index;
    state.again <- again
  in
  let follow event =
    (match event with
     | Unused _ -> unused := true
     | _ -> if !unused then refuse "only unused lines may follow an unused line");
    match event with
    | Process { place; _ } ->
      if Hashtbl.mem processes place then refuse "a second process line for place %s" place;
      Hashtbl.add processes place { last = 0; inside = None; again = false; interrupted = false; over = false }
    | Enter { place; index; _ } -> entered place index ~again:false
    | Again { place; index; _ } ->
      if not (living place).interrupted then
        refuse "place %s has no interrupted call to enter again" place;
      entered place index ~again:true
    | Return { place; index; returned } ->
      let state = living place in
      if state.inside <> Some index then refuse "place %s is not in call %d" place index;
      state.inside <- None;
      if interrupting returned then state.interrupted <- true
      else if state.again then state.interrupted <- false
    | Exec { place; _ } | Signal { place; _ } | Applied { place; _ } | Held { place; _ } ->
      ignore (living place)
    | End { place; _ } | Lost place -> (living place).over <- true
    | Unused _ -> ()
  in
  match lines with
  | "tracer 1" :: events ->
    List.mapi
      (fun i line ->
        try
          let event = event_of_cursor { line; at = 0 } in
          follow event;
          event
        with Failure message -> refuse "%s:%d: %s: %S" file (i + 2) message line)
      events
  | _ -> refuse "%s:1: the first line is not \"tracer 1\"" file

let read path = of_text ~file:path (In_channel.with_open_bin path In_channel.input_all)

(* The call that a process is in, or was interrupted in. *)
type open_call = { mutable call : call }

let calls events at =
  let made = ref [] in
  let entry = ref None  (* the index of the last entry, its call, whether it is an [again] *)
  and interrupted = ref None in
  List.iter
    (function
      | Enter { place; index; name; arguments } when place = at ->
        let one = { call = { index; name; arguments; returned = None } } in
        made := one :: !made;
        entry := Some (index, one, false)
      | Again { place; index; _ } when place = at ->
        (match !interrupted with
         | Some one ->
           one.call <- { one.call with returned = None };
           entry := Some (index, one, true)
         | None -> refuse "place %s has no interrupted call to enter again at %d" at index)
      | Return { place; index; returned } when place = at ->
        (match !entry with
         | Some (entered, one, again) when entered = index ->
           one.call <- { one.call with returned = Some returned };
           if interrupting returned then interrupted := Some one
           else if again then interrupted := None
         | _ -> ())
      | _ -> ())
    events;
  List.rev_map (fun one -> one.call) !made
