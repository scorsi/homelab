(* Single-threaded use only: a budget is mutable and unsynchronised, and the
   memory limit reads the counters of the whole OCaml heap. The allocation
   ceiling lets constant-space work run between collections without a full
   major collection: one is forced only once enough has been allocated for the
   limit to be reachable. *)
type kind = Time | Memory | Depth

exception Exhausted of kind

type t = {
  now : unit -> float;
  deadline : float;
  limit : float;
  baseline : float;
  max_depth : int;
  mutable allocation_ceiling : float;
  mutable ticks : int;
  mutable depth : int;
}

let live_bytes () = float ((Gc.stat ()).Gc.live_words * (Sys.word_size / 8))

(* The comparisons are written so that a NaN limit is rejected. *)
let start ~now ~time_ms ~memory_bytes ~max_depth =
  if not (time_ms > 0. && memory_bytes > 0. && max_depth > 0) then
    invalid_arg "Sexp_budget.start: every limit must be positive";
  Gc.full_major ();
  let baseline = live_bytes () in
  {now; deadline = now () +. time_ms /. 1000.; limit = memory_bytes; baseline; max_depth;
   allocation_ceiling = Gc.allocated_bytes () +. memory_bytes; ticks = 0; depth = 0}

let reserve budget bytes =
  if budget.now () >= budget.deadline then raise (Exhausted Time);
  if Gc.allocated_bytes () +. bytes >= budget.allocation_ceiling then begin
    Gc.full_major ();
    let used = Float.max 0. (live_bytes () -. budget.baseline) in
    if used +. bytes > budget.limit then raise (Exhausted Memory);
    budget.allocation_ceiling <- Gc.allocated_bytes () +. (budget.limit -. used)
  end

let check budget = reserve budget 0.

let tick budget =
  budget.ticks <- (budget.ticks + 1) land 255;
  if budget.ticks = 0 then check budget

let enter budget =
  if budget.depth >= budget.max_depth then raise (Exhausted Depth);
  budget.depth <- budget.depth + 1

let leave budget = if budget.depth > 0 then budget.depth <- budget.depth - 1
