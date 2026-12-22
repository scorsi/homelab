(** Explicit limits of one read or evaluation (SEXP-LANG-ADR-0001).

    No limit has a default: a caller states all of them. Exhausting one raises
    {!Exhausted}, which language code can never catch. *)

type kind = Time | Memory | Depth

exception Exhausted of kind

type t

(** [start ~now ~time_ms ~memory_bytes ~max_depth] opens a budget. [now] is the
    host's clock, in seconds; the core reads no clock of its own. The time
    limit runs from this call. The memory limit bounds the OCaml heap retained
    above its level at this call. Raises [Invalid_argument] unless every limit
    is positive. *)
val start :
  now:(unit -> float) -> time_ms:float -> memory_bytes:float -> max_depth:int -> t

(** Count one unit of work. Cheap; checks the limits every few hundred calls.
    Every loop whose length depends on its input calls it. *)
val tick : t -> unit

(** Check the time and memory limits now. *)
val check : t -> unit

(** [reserve b n] checks the limits before allocating about [n] bytes at once. *)
val reserve : t -> float -> unit

(** Enter and leave one level of nesting. [enter] raises [Exhausted Depth]
    beyond [max_depth]. *)
val enter : t -> unit
val leave : t -> unit
