(* The native interpreter is single-threaded. Only the current file's retained
   OCaml allocations count against its memory limit. Allocation counters let
   constant-space computation take the inexpensive path between collections. *)
type position = {line : int; column : int}
exception Error of string * string * position option
let fail ?position code msg = raise (Error (code, msg, position))

let missing msg = fail "limit-missing" msg
let time_limit () = fail "time-limit" "evaluation exceeded its time limit"
let memory_limit () = fail "memory-limit" "evaluation exceeded its memory limit"
let syntax ?position msg = fail ?position "syntax" msg
let prohibited ~position name = fail ~position "prohibited" ("unbound build identifier: " ^ name)
let invalid ?position msg = fail ?position "invalid" msg
let runtime ?position msg = fail ?position "runtime" msg

(* Attribute a failing operation without replacing a more specific position or
   attributing a resource exhaustion to an arbitrary datum. *)
let at position fn =
  try fn () with
  | Error (("syntax" | "prohibited" | "invalid" | "runtime" | "graph") as code, msg, None) ->
      fail ~position code msg

type t = {
  now : unit -> float;
  deadline : float;
  limit : float;
  baseline : float;
  mutable allocation_ceiling : float;
  mutable ticks : int;
}

let live_bytes () = float ((Gc.stat ()).live_words * (Sys.word_size / 8))

let start ~now time memory =
  let time, memory = match time, memory with
    | Some time, Some memory -> time, memory
    | _ -> missing "explicit time and memory limits are required"
  in
  if time <= 0. || memory <= 0. then invalid "limits must be positive integers";
  Gc.full_major ();
  let baseline = live_bytes () in
  {now; deadline = now () +. time /. 1000.; limit = memory; baseline;
   allocation_ceiling = Gc.allocated_bytes () +. memory; ticks = 0}

let check_time budget =
  if budget.now () >= budget.deadline then time_limit ()

let reserve budget bytes =
  check_time budget;
  if Gc.allocated_bytes () +. bytes >= budget.allocation_ceiling then begin
    Gc.full_major ();
    let used = max 0. (live_bytes () -. budget.baseline) in
    if used +. bytes > budget.limit then memory_limit ();
    budget.allocation_ceiling <- Gc.allocated_bytes () +. (budget.limit -. used)
  end

let check budget = reserve budget 0.

let tick budget =
  budget.ticks <- (budget.ticks + 1) land 255;
  if budget.ticks = 0 then check budget
