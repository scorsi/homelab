(** Interpret one file with caller-supplied monotonic seconds and input.
    Limits are in milliseconds and bytes. Failures raise [Budget.Error]. *)
val interpret :
  Declaration.registry -> now:(unit -> float) -> read:(bytes -> int -> int -> int) ->
  float option -> float option -> Declaration.project

val evaluate :
  Declaration.registry -> now:(unit -> float) -> read:(bytes -> int -> int -> int) ->
  int64 -> int64 -> Declaration.project
