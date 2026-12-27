(* The constructors are read by [hlab_trace_stop]. *)
type stop =
  | Other
  | Entry of int * int64 array  (* the number of the call, its six arguments *)
  | Return of int64

external begin_trace : unit -> unit = "hlab_trace_begin"
external finish_trace : unit -> unit = "hlab_trace_finish"
external start : string -> string array -> bool -> int = "hlab_trace_start"
external wait : unit -> int * int * int = "hlab_trace_wait"
external poll : int -> int -> bool = "hlab_trace_poll"
external clock : unit -> int = "hlab_trace_clock"
external resume : int -> int -> unit = "hlab_trace_resume"
external listen : int -> unit = "hlab_trace_listen"
external message : int -> int = "hlab_trace_message"
external send : int -> int -> unit = "hlab_trace_signal"
external stop : int -> stop = "hlab_trace_stop"
external replace : int -> int -> int -> unit = "hlab_trace_replace"
external set_return : int -> int64 -> unit = "hlab_trace_return"
external memory : int -> int64 -> int -> bool -> string option = "hlab_trace_memory"
external write_line : Unix.file_descr -> string -> unit = "hlab_trace_write"

external descriptor_number : Unix.file_descr -> int = "%identity"

let sigkill = 9
let failf format = Printf.ksprintf failwith format

(* What a rule does, its names resolved. *)
type deed =
  | Fail of int64  (* the call returns this error, negative; it is not made, but for [close] *)
  | Give of int64  (* the call is not made and returns this *)
  | Leave of int  (* the call is replaced by exit_group *)
  | Send of int
  | Delay of int
  | Hold of hold

and hold = {
  label : string;
  mutable command : command option;  (* given and not done *)
  mutable held : (process * (unit -> unit)) option;  (* who is held, and how it goes on *)
}

and command =
  | Go
  | Die
  | When of condition

and condition = { at : string; number : int; occurrence : int; moment : Reader.moment }

and rule = {
  text : string;
  on : condition;
  onward : bool;  (* N+: every later occurrence too *)
  deed : deed;
  mutable used : bool;
}

and process = {
  place : string;
  mutable pid : int;
  rules : rule list;  (* those of this place *)
  made : (int, int) Hashtbl.t;  (* the occurrences of each call, one that is in progress too *)
  mutable interrupted : ((int * int64 list) * bool) option;
  (* the call of the last exit that had a restart code, its arguments, and whether it was recorded *)
  mutable alive : bool;
  mutable executed : bool;  (* a program was executed; before it, the root is the tracer's *)
  mutable children : int;
  mutable index : int;
  mutable call : call option;  (* the one that it is in *)
  mutable creating : bool;  (* in a call that may create a process not yet told *)
}

and call = {
  of_number : int;
  counted : int * int64 list;  (* the call that this entry is an occurrence of: for one entered
    again through [restart_syscall], the interrupted one *)
  again : bool;  (* no new occurrence *)
  recorded : bool;
  opens : bool;
  program : string option;  (* what it executes *)
  mutable instead : deed option;  (* [Fail], [Give] or [Leave] *)
}

type t = {
  file : Unix.file_descr;
  records : int -> bool;
  writing_opens : bool;
  bytes : int;
  all_rules : rule list;
  holds : hold list;
  control : Unix.file_descr option;
  live : (int, process) Hashtbl.t;  (* by the number on the host *)
  places : (string, process) Hashtbl.t;  (* the ended ones too *)
  mutable unplaced : (int * (int * int) option) list;
  (* seen before their creator told them: stopped at their start, or ended, with the code and the
     status of the end *)
  mutable creators : process list;  (* ended in a call that may have created one *)
  mutable delayed : (int * process * (unit -> unit)) list;  (* until when, and what then *)
  mutable root_pid : int;
  mutable root_status : int option;
  mutable stopping : string option;  (* everything is being killed, and why *)
  mutable input_ended : bool;
  mutable pending : string;  (* the start of a line of [control] *)
}

(* The words of the output. *)

let quote text =
  let buffer = Buffer.create (String.length text + 2) in
  Buffer.add_char buffer '"';
  String.iter (function
    | '"' -> Buffer.add_string buffer "\\\""
    | '\\' -> Buffer.add_string buffer "\\\\"
    | '\n' -> Buffer.add_string buffer "\\n"
    | '\t' -> Buffer.add_string buffer "\\t"
    | '\r' -> Buffer.add_string buffer "\\r"
    | ' ' .. '~' as c -> Buffer.add_char buffer c
    | c -> Buffer.add_string buffer (Printf.sprintf "\\x%02x" (Char.code c))) text;
  Buffer.add_char buffer '"';
  Buffer.contents buffer

let line t format = Printf.ksprintf (fun text -> write_line t.file (text ^ "\n")) format

(* AT_FDCWD, which stands for the working directory. *)
let working_directory = -100l

let target pid descriptor =
  let name =
    if descriptor = working_directory then Printf.sprintf "/proc/%d/cwd" pid
    else Printf.sprintf "/proc/%d/fd/%ld" pid descriptor
  in
  try Some (Unix.readlink name)
  with Unix.Unix_error _ -> None

let descriptor pid register =
  let number = Int64.to_int32 register in
  Printf.sprintf "%ld<%s>" number (Option.fold ~none:"" ~some:quote (target pid number))

let string_at pid address = memory pid address 4096 true

let buffer_at t pid address length =
  let recorded =
    if Int64.unsigned_compare length (Int64.of_int t.bytes) < 0 then Int64.to_int length
    else t.bytes
  in
  let bytes = if recorded = 0 then Some "" else memory pid address recorded false in
  match bytes with
  | Some bytes -> Printf.sprintf "%s/%Lu" (quote bytes) length
  | None -> "-"

let argument t pid registers i (kind : Calls.kind) =
  let register = registers.(i) in
  match kind with
  | Descriptor -> descriptor pid register
  | Text -> Option.fold ~none:"-" ~some:quote (string_at pid register)
  | Buffer -> buffer_at t pid register registers.(i + 1)
  | Signed_32 -> Int32.to_string (Int64.to_int32 register)
  | Unsigned_32 -> Printf.sprintf "%Lu" (Int64.logand register 0xffff_ffffL)
  | Signed_64 -> Int64.to_string register
  | Unsigned_64 -> Printf.sprintf "%Lu" register
  | Undecoded -> "-"

let open_ = Option.get (Calls.number "open")
let openat = Option.get (Calls.number "openat")
let openat2 = Option.get (Calls.number "openat2")

(* The third argument of [openat2], an address, by the three numbers of 64 bits that are there. The
   fourth is the size of what the program gives: a longer one starts with the same three. *)
let open_how pid registers =
  let size = 24 in
  if Int64.unsigned_compare registers.(3) (Int64.of_int size) < 0 then None
  else
    match memory pid registers.(2) size false with
    | Some bytes when String.length bytes = size -> Some bytes
    | _ -> None

let show_open_how = function
  | None -> "-"
  | Some bytes ->
    let number i = String.get_int64_le bytes (8 * i) in
    Printf.sprintf "%Lu/%Lu/%Lu" (number 0) (number 1) (number 2)

let write_flags flags =
  (* x86-64 Linux: O_ACCMODE | O_CREAT | O_TRUNC | O_APPEND, and the full O_TMPFILE
     (which includes O_DIRECTORY, insufficient on its own). *)
  let changes = 0o3103L and tmpfile = 0o20200000L in
  Int64.logand flags changes <> 0L || Int64.logand flags tmpfile = tmpfile

let writing_open_or_other number registers how =
  match how with
  | Some how ->
    (match Lazy.force how with
     | None -> true
     | Some bytes -> write_flags (String.get_int64_le bytes 0))
  | None when number = open_ -> write_flags registers.(1)
  | None when number = openat -> write_flags registers.(2)
  | None -> true

let enter_line t p call registers how =
  let known = Calls.find call.of_number in
  let word i kind =
    match how with
    | Some how when i = 2 -> show_open_how (Lazy.force how)
    | _ -> argument t p.pid registers i kind
  in
  let words = List.mapi word known.arguments in
  line t "%s %s %d %s" (if call.again then "again" else "enter") p.place p.index
    (String.concat " " (known.name :: words))

let is_error value = Int64.compare value 0L < 0 && Int64.compare value (-4096L) > 0

let exit_line t p call value =
  let returned =
    if is_error value then "error " ^ Calls.error_name (- (Int64.to_int value))
    else "ok " ^ (if call.opens then descriptor p.pid value else Int64.to_string value)
  in
  line t "exit %s %d %s" p.place p.index returned

(* Processes. *)

let add t place pid =
  let p =
    { place; pid; rules = List.filter (fun rule -> rule.on.at = place) t.all_rules;
      made = Hashtbl.create 16; interrupted = None; alive = true; executed = place <> "0";
      children = 0; index = 0; call = None; creating = false }
  in
  Hashtbl.replace t.live pid p;
  Hashtbl.replace t.places place p;
  line t "process %s %d" place pid;
  p

let forget t p =
  p.alive <- false;
  Hashtbl.remove t.live p.pid;
  t.delayed <- List.filter (fun (_, q, _) -> q != p) t.delayed;
  List.iter (fun hold ->
    match hold.held with
    | Some (q, _) when q == p -> hold.held <- None
    | _ -> ()) t.holds;
  if p.creating then begin
    p.creating <- false;
    t.creators <- p :: t.creators
  end

let cld_exited = 1
let cld_killed = 2
let cld_dumped = 3
let cld_trapped = 4

let finish t p code status =
  let exited = code = cld_exited in
  if p.pid = t.root_pid then t.root_status <- Some (if exited then status else 128 + status);
  forget t p;
  if exited then line t "end %s exited %d" p.place status
  else line t "end %s signaled %s" p.place (Calls.signal_name status)

(* The process is stopped at its start already, or will be: then its first stop resumes it. Or it
   has ended, killed there before its creator could tell it. *)
let add_child t creator pid =
  creator.creating <- false;
  creator.children <- creator.children + 1;
  let p = add t (Printf.sprintf "%s.%d" creator.place creator.children) pid in
  let seen = List.assoc_opt pid t.unplaced in
  t.unplaced <- List.remove_assoc pid t.unplaced;
  match seen with
  | Some (Some (code, status)) -> finish t p code status
  | _ when t.stopping <> None -> send pid sigkill
  | Some None -> resume pid 0
  | None -> ()

(* A new process may be seen before its creator is stopped to tell it. When no live process can
   still tell it, its creator was killed in the call that created it. *)
let settle t =
  let telling = Hashtbl.fold (fun _ p found -> found || p.creating) t.live false in
  if not telling then
    List.iter (fun (pid, _) ->
      match t.creators with
      | creator :: rest ->
        t.creators <- rest;
        add_child t creator pid
      | [] -> failf "process %d was created by none of the traced processes" pid) t.unplaced

(* The number of one that ended is no longer its own. *)
let unplaced_stopped t =
  List.filter_map (fun (pid, ending) -> if ending = None then Some pid else None) t.unplaced

let kill_all t reason =
  if t.stopping = None then begin
    t.stopping <- Some reason;
    Hashtbl.iter (fun pid _ -> send pid sigkill) t.live;
    List.iter (fun pid -> send pid sigkill) (unplaced_stopped t);
    t.delayed <- [];
    List.iter (fun hold -> hold.held <- None) t.holds
  end

(* Conditions, holds and rules. *)

let times p number = Option.value ~default:0 (Hashtbl.find_opt p.made number)

(* An interrupted call has not returned: it may be entered again. *)
let returned p number =
  let same = function Some (counted, _) -> counted = number | None -> false in
  if same (Option.map (fun call -> call.counted) p.call)
     || same (Option.map fst p.interrupted) then
    times p number - 1
  else times p number

let reached t condition =
  match Hashtbl.find_opt t.places condition.at with
  | None -> false
  | Some p ->
    let count = match condition.moment with Reader.At_entry -> times | At_exit -> returned in
    count p condition.number >= condition.occurrence

(* Does what was asked of a held process, when it can be done. *)
let obey t hold =
  match hold.held, hold.command with
  | Some (p, _), Some Die ->
    hold.held <- None;
    send p.pid sigkill
  | Some (_, go_on), Some command ->
    let now = match command with When condition -> reached t condition | Go | Die -> true in
    if now then begin
      hold.held <- None;
      go_on ()
    end
  | _ -> ()

let obey_all t = List.iter (obey t) t.holds

(* Applies the rules in turn, then goes on; a kill, or a process killed meanwhile, ends it. *)
let rec apply t p call rules go_on =
  match rules with
  | [] -> go_on ()
  | rule :: rest ->
    let next () = apply t p call rest go_on in
    rule.used <- true;
    line t "rule %s %d %s" p.place p.index rule.text;
    (match rule.deed with
     | Fail _ | Give _ | Leave _ -> call.instead <- Some rule.deed; next ()
     | Send signal -> send p.pid signal; if signal <> sigkill then next ()
     | Delay milliseconds -> t.delayed <- (clock () + milliseconds, p, next) :: t.delayed
     | Hold hold ->
       line t "held %s %s %d" hold.label p.place p.index;
       hold.held <- Some (p, next);
       obey t hold)

let rules_at p number moment =
  let count = times p number in
  let meets { on; onward; _ } =
    on.number = number && on.moment = moment
    && (on.occurrence = count || (onward && count > on.occurrence))
  in
  List.filter meets p.rules

let make_call p call () =
  (match call.instead with
   | None -> ()
   | Some (Leave status) -> replace p.pid Calls.exit_group status
   | Some _ -> replace p.pid (-1) 0);
  p.creating <- call.instead = None && Calls.creates call.of_number;
  resume p.pid 0

(* A failed [close] closes: the call is made and its result is changed at its return. A [close]
   that is given a result, an error or not, is not made. *)
let close_that_fails call =
  match call.instead with
  | Some (Fail _) -> call.of_number = Calls.close
  | _ -> false

(* What the kernel reads of the six registers: the arguments that the call takes, and the low half
   of those of 32 bits. The rest is what the program left there, and may differ in a retry. All
   six for a call that the table lacks. *)
let taken number registers =
  match Hashtbl.find_opt Calls.by_number number with
  | None -> Array.to_list registers
  | Some call ->
    List.mapi (fun i (kind : Calls.kind) ->
      match kind with
      | Descriptor | Signed_32 | Unsigned_32 -> Int64.logand registers.(i) 0xffff_ffffL
      | Text | Buffer | Signed_64 | Unsigned_64 | Undecoded -> registers.(i)) call.arguments

(* What an entry is an occurrence of, and whether it is the interrupted call entered again: by the
   kernel, or by the program after EINTR. With other arguments it is a new call, and the
   interrupted one is forgotten; a call of another name may be a handler's. *)
let occurrence p number registers =
  let entry = number, taken number registers in
  match p.interrupted with
  | Some (interrupted, recorded) when number = Calls.restart_syscall || interrupted = entry ->
    interrupted, Some recorded
  | Some ((other, _), _) ->
    if other = number then p.interrupted <- None;
    entry, None
  | None -> entry, None

let entered t p number registers =
  if p.executed || number = Calls.execve then begin
    p.index <- p.index + 1;
    let counted, interrupted_recorded = occurrence p number registers in
    let again = Option.is_some interrupted_recorded in
    if not again then Hashtbl.replace p.made number (times p number + 1);
    let program =
      if number = Calls.execve then string_at p.pid registers.(0)
      else if number = Calls.execveat then
        (* An empty path executes what the descriptor names. *)
        match string_at p.pid registers.(1) with
        | Some "" -> target p.pid (Int64.to_int32 registers.(0))
        | path -> path
      else None
    in
    let how = if number = openat2 then Some (lazy (open_how p.pid registers)) else None in
    let recorded =
      (* What enters an interrupted call again is recorded as that call is, whatever its name. *)
      match interrupted_recorded with
      | Some recorded -> recorded
      | None -> t.records number && (not t.writing_opens || writing_open_or_other number registers how)
    in
    let call =
      { of_number = number; counted; again; recorded;
        opens = Calls.opens number registers; program; instead = None }
    in
    p.call <- Some call;
    if call.recorded then enter_line t p call registers how;
    obey_all t;
    let rules = if again then [] else rules_at p number Reader.At_entry in
    apply t p call rules (fun () ->
      if close_that_fails call then resume p.pid 0 else make_call p call ())
  end else resume p.pid 0

let returned_from t p call value =
  let value =
    match call.instead with
    | Some (Fail value | Give value) -> set_return p.pid value; value
    | _ -> value
  in
  p.call <- None;
  p.creating <- false;
  let restarts = Calls.restarts value in
  if restarts then p.interrupted <- Some (call.counted, call.recorded)
  else if call.again then p.interrupted <- None;
  if call.recorded then exit_line t p call value;
  if p.executed then begin
    obey_all t;
    let rules = if restarts then [] else rules_at p (fst call.counted) Reader.At_exit in
    apply t p call rules (fun () -> resume p.pid 0)
  end else
    kill_all t
      (Printf.sprintf "cannot start %s: %s" (Option.value ~default:"" call.program)
         (if is_error value then Calls.error_name (- (Int64.to_int value))
          else "its execve was not made"));
  settle t

(* A thread that executes a program takes the number of the first thread of its process, which
   ends without a word; the other threads tell their end. *)
let executed t p =
  let former = message p.pid in
  let p =
    match Hashtbl.find_opt t.live former with
    | Some thread when former <> p.pid ->
      let pid = p.pid in
      line t "lost %s" p.place;
      forget t p;
      Hashtbl.remove t.live former;
      thread.pid <- pid;
      Hashtbl.replace t.live pid thread;
      thread
    | _ -> p
  in
  p.executed <- true;
  let program = Option.bind p.call (fun call -> call.program) in
  line t "exec %s %s" p.place (quote (Option.value ~default:"" program));
  resume p.pid 0

(* The stops of ptrace, by the number of their event. *)
let event_exec = 4
let event_stop = 128
let sigtrap = 5
let stopping_signals = [ 19; 20; 21; 22 ]

let stopped t pid status =
  let signal = status land 0xff and event = status lsr 8 in
  match Hashtbl.find_opt t.live pid with
  | None ->
    if not (List.mem_assoc pid t.unplaced) then t.unplaced <- (pid, None) :: t.unplaced;
    if t.stopping <> None then send pid sigkill;
    settle t
  | Some p when event >= 1 && event <= 3 ->
    let child = message pid in
    if child <> 0 then add_child t p child;
    settle t;
    if t.stopping = None then resume pid 0
  | Some _ when t.stopping <> None -> send pid sigkill
  | Some p ->
    if event = event_exec then executed t p
    else if event = event_stop && List.mem signal stopping_signals then listen pid
    else if event <> 0 then resume pid 0
    else if signal <> sigtrap lor 0x80 then begin
      line t "signal %s %s" p.place (Calls.signal_name signal);
      resume pid signal
    end else
      match stop pid, p.call with
      | Entry (number, registers), _ -> entered t p number registers
      | Return value, Some call -> returned_from t p call value
      | Return _, None | Other, _ -> resume pid 0

(* An unplaced process that ends is remembered: its creator may need its end to be told before its
   own can be, as the first process of a namespace that is killed while it creates another. *)
let ended t pid code status =
  (match Hashtbl.find_opt t.live pid with
   | Some p -> finish t p code status
   | None ->
     t.unplaced <- (pid, Some (code, status)) :: List.remove_assoc pid t.unplaced);
  settle t

(* The changes that the kernel has to tell, each process once: what is stopped stays so until it
   is resumed, so a busy process does not keep the others from being heard. *)
let changes () =
  let rec gather told =
    match wait () with
    | 0, _, _ -> List.rev told
    | pid, code, _ as change when code = cld_trapped ->
      (* A thread that executed took the number of one that was told stopped. *)
      let stale (other, code, _) = other = pid && code = cld_trapped in
      gather (change :: List.filter (fun change -> not (stale change)) told)
    | change -> gather (change :: told)
  in
  gather []

let handle t (pid, code, status) =
  if code = cld_trapped then stopped t pid status
  else if List.mem code [ cld_exited; cld_killed; cld_dumped ] then ended t pid code status

(* The commands. *)

(* Whether a process may still come to a place: it is there, or one that could create it is. *)
let rec may_come t place =
  match Hashtbl.find_opt t.places place with
  | Some p -> p.alive
  | None ->
    match String.rindex_opt place '.' with
    | None -> false
    | Some dot ->
      let parent = String.sub place 0 dot in
      let rank = int_of_string (String.sub place (dot + 1) (String.length place - dot - 1)) in
      match Hashtbl.find_opt t.places parent with
      | Some p -> p.alive && rank > p.children
      | None -> may_come t parent

let may_be_held t hold =
  hold.held <> None
  || List.exists (fun rule ->
       match rule.deed with
       | Hold other -> other == hold && not rule.used && may_come t rule.on.at
           && (match Hashtbl.find_opt t.places rule.on.at with
               | None -> true
               | Some p ->
                 let count =
                   match rule.on.moment with Reader.At_entry -> times | At_exit -> returned
                 in
                 count p rule.on.number < rule.on.occurrence)
       | _ -> false) t.all_rules

let call_number name =
  match Calls.number name with
  | Some number -> number
  | None -> failf "unknown call: %s" name

let condition (rule : Reader.rule) =
  { at = rule.place; number = call_number rule.call; occurrence = Reader.first_occurrence rule;
    moment = rule.moment }

(* PLACE:CALL:N[@exit] is a rule without its action. One call is waited for: N+ is refused. *)
let condition_of_text text =
  let call, suffix =
    if String.ends_with ~suffix:"@exit" text then
      String.sub text 0 (String.length text - 5), "@exit"
    else text, ""
  in
  match Reader.rule_of_text (call ^ ":kill" ^ suffix) with
  | rule when not (Reader.is_onward rule) -> condition rule
  | _ | exception Failure _ -> failf "not a call PLACE:CALL:N[@exit]: %S" text

let ask t label command =
  match List.find_opt (fun hold -> hold.label = label) t.holds with
  | Some hold when may_be_held t hold ->
    hold.command <- Some command;
    obey t hold
  | Some _ -> failf "%s is not held and will not be" label
  | None -> failf "no rule holds under the label %s" label

let command t text =
  try
    match String.split_on_char ' ' text with
    | [ "release"; label ] -> ask t label Go
    | [ "release"; label; "when"; call ] -> ask t label (When (condition_of_text call))
    | [ "kill"; label ] -> ask t label Die
    | [ "detach" ] -> kill_all t "detached"
    | _ -> failf "unknown command: %S" text
  with Failure reason -> Printf.eprintf "control: %s\n%!" reason

let read_commands t control =
  let bytes = Bytes.create 4096 in
  match Unix.read control bytes 0 4096 with
  | exception Unix.Unix_error (EINTR, _, _) -> ()
  | 0 ->
    t.input_ended <- true;
    if t.pending <> "" then command t t.pending
  | count ->
    let rec each = function
      | [] -> ()
      | [ rest ] -> t.pending <- rest
      | text :: rest -> if t.stopping = None then command t text; each rest
    in
    each (String.split_on_char '\n' (t.pending ^ Bytes.sub_string bytes 0 count))

(* Once no command can come: a held process that no command is given for, or whose release waits
   for a call while every live process is held, would stay for ever. *)
let detach_when_abandoned t =
  if t.input_ended && t.stopping = None then begin
    let held = List.filter (fun hold -> hold.held <> None) t.holds in
    if held <> []
       && (List.exists (fun hold -> hold.command = None) held
           || List.length held = Hashtbl.length t.live)
    then kill_all t "detached: the control ended with a process held"
  end

(* The loop. *)

let wake t =
  if t.delayed <> [] then begin
    let now = clock () in
    let due, later = List.partition (fun (until, _, _) -> until <= now) t.delayed in
    t.delayed <- later;
    List.iter (fun (_, p, go_on) -> if p.alive then go_on ()) (List.rev due)
  end

(* How long a process that its killed creator could not tell is looked for, once no other is
   left, in milliseconds. *)
let last_look_time = 100

let rec last_look until =
  match changes () with
  | [] when clock () < until -> ignore (poll (-1) (until - clock ())); last_look until
  | changes -> changes

let rec loop t =
  wake t;
  detach_when_abandoned t;
  let control =
    match t.control with
    | Some control when not t.input_ended && t.stopping = None -> Some control
    | _ -> None
  in
  let number = Option.fold ~none:(-1) ~some:descriptor_number control in
  let none_left = Hashtbl.length t.live = 0 && t.unplaced = [] in
  match changes () with
  | [] when none_left && t.creators = [] -> ()
  | [] when none_left ->
    let changes = last_look (clock () + last_look_time) in
    if changes = [] then t.creators <- [] else List.iter (handle t) changes;
    loop t
  | [] ->
    let bound =
      if t.delayed = [] then -1
      else
        let now = clock () in
        List.fold_left (fun least (until, _, _) -> min least (max 0 (until - now)))
          max_int t.delayed
    in
    let readable = poll number bound in
    if readable then Option.iter (read_commands t) control;
    loop t
  | changes ->
    List.iter (handle t) changes;
    if control <> None && poll number 0 then Option.iter (read_commands t) control;
    loop t

(* After a failure: kills what is traced and waits for its end, writing nothing. *)
let abandon t =
  let left = Hashtbl.create 16 in
  let kill pid =
    Hashtbl.replace left pid ();
    send pid sigkill
  in
  Hashtbl.iter (fun pid _ -> kill pid) t.live;
  List.iter kill (unplaced_stopped t);
  while Hashtbl.length left > 0 do
    let changes = changes () in
    List.iter (fun (pid, code, _) ->
      if code = cld_trapped then kill pid else Hashtbl.remove left pid) changes;
    if changes = [] then ignore (poll (-1) 1000)
  done

let reason = function
  | Failure text -> text
  | Unix.Unix_error (error, call, argument) ->
    Printf.sprintf "%s %s: %s" call argument (Unix.error_message error)
  | other -> Printexc.to_string other

let trace t program arguments =
  try
    line t "tracer 1";
    t.root_pid <- start program (Array.of_list (program :: arguments)) (t.control <> None);
    (* The child is stopped, untold: it is in the table before a line can fail. *)
    t.unplaced <- [ t.root_pid, None ];
    ignore (add t "0" t.root_pid);
    t.unplaced <- [];
    resume t.root_pid 0;
    loop t;
    List.iter (fun rule -> if not rule.used then line t "unused %s" rule.text) t.all_rules;
    match t.stopping, t.root_status with
    | Some reason, _ -> Error reason
    | None, Some status -> Ok status
    | None, None -> Error "the end of the root was not told"
  with failure ->
    abandon t;
    Error (reason failure)

(* The request, checked before anything is made. *)

let resolve_rule holds (rule : Reader.rule) =
  let known what name = function
    | Some number -> number
    | None -> failf "unknown %s: %s" what name
  in
  let text = Reader.rule_text rule in
  let deed =
    match rule.action with
    | Error name -> Fail (Int64.of_int (- (known "error" name (Calls.error_number name))))
    | Result n -> Give (Int64.of_int n)
    | Kill -> Send sigkill
    | Send name -> Send (known "signal" name (Calls.signal_number name))
    | Delay milliseconds -> Delay milliseconds
    | Exit_with status when status <= 255 -> Leave status
    | Exit_with status -> failf "a status is at most 255: %d" status
    | Hold label -> Hold (List.find (fun hold -> hold.label = label) holds)
  in
  { text; on = condition rule; onward = Reader.is_onward rule; deed; used = false }

let labels rules =
  List.filter_map (fun (rule : Reader.rule) ->
    match rule.action with Hold label -> Some label | _ -> None) rules

let run_with ~writing_opens ~output ~calls ~bytes ~rules ~control ~program ~arguments =
  let holds, all_rules, records =
    try
      if output = "" then failwith "the output has no path";
      if program = "" then failwith "the program has no path";
      if List.exists (fun text -> String.contains text '\000') (program :: arguments) then
        failwith "an argument of the program has a byte 0";
      if bytes < 0 || bytes > 65536 then failf "not from 0 to 65536 bytes: %d" bytes;
      let labels = labels rules in
      if labels <> [] && control = None then failwith "a rule holds and there is no control";
      List.iter (fun label ->
        if List.length (List.filter (( = ) label) labels) > 1 then
          failf "two rules hold under the label %s" label) labels;
      let holds = List.map (fun label -> { label; command = None; held = None }) labels in
      let records =
        match calls with
        | None -> fun _ -> true
        | Some names ->
          let numbers = List.map call_number names in
          fun number -> List.mem number numbers
      in
      holds, List.map (resolve_rule holds) rules, records
    with Failure reason -> invalid_arg reason
  in
  let failed reason = Printf.eprintf "tracer: %s\n%!" reason; 125 in
  match Unix.openfile output [ O_WRONLY; O_CREAT; O_EXCL; O_CLOEXEC ] 0o666 with
  | exception (Unix.Unix_error _ as failure) -> failed (reason failure)
  | file ->
    let t =
      { file; records; writing_opens; bytes; all_rules; holds; control; live = Hashtbl.create 64;
        places = Hashtbl.create 64; unplaced = []; creators = []; delayed = []; root_pid = 0;
        root_status = None; stopping = None; input_ended = false; pending = "" }
    in
    let traced () =
      begin_trace ();
      Fun.protect ~finally:finish_trace (fun () -> trace t program arguments)
    in
    let result = try traced () with failure -> Error (reason failure) in
    Unix.close file;
    match result with
    | Ok status -> status
    | Error reason -> failed reason

let run = run_with ~writing_opens:false
let run_writing_opens = run_with ~writing_opens:true
