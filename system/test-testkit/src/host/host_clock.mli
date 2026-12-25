(* The clock of the harness, CLOCK_MONOTONIC (system/test-cli/docs/verification.md, "Time"). *)

type instant = private int  (* nanoseconds; compared with the operators of integers *)

val now : unit -> instant

(* An instant that another reader of the same clock took. *)
val of_nanoseconds : int -> instant

(* [after instant ms] is [ms] milliseconds after [instant]; [ms] may be negative. *)
val after : instant -> int -> instant

(* Return at the instant or later, never before, whatever signals arrive. *)
val sleep_until : instant -> unit

type place = Too_soon | Within | Too_late

(* Where [instant] lies between [since] + [from_ms] and [since] + [to_ms], both included. *)
val place : since:instant -> from_ms:int -> to_ms:int -> instant -> place

(* The time from [since] to the instant, for a diagnostic: "2500.125 ms". *)
val elapsed : since:instant -> instant -> string

(* What a repeated look found, and when. The thing looked for happened before [seen] and, when
   the look before had found nothing, after the instant [absent] at which that look began.
   [absent] is [None] when the first look found it: nothing then bounds it from below. *)
type 'a seen = { value : 'a; absent : instant option; seen : instant }

(* Look at once, then every [every_ms], until a look gives [Some]. [None] when the look that began
   at [until] or later, the last one, found nothing. *)
val look : every_ms:int -> until:instant -> (unit -> 'a option) -> 'a seen option
