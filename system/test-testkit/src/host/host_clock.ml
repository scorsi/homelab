type instant = int

external now : unit -> instant = "hlab_host_clock_now"
external sleep : instant -> bool = "hlab_host_clock_sleep_until"

let of_nanoseconds instant = instant
let after instant ms = instant + (ms * 1_000_000)
let rec sleep_until instant = if not (sleep instant) then sleep_until instant

type place = Too_soon | Within | Too_late

let place ~since ~from_ms ~to_ms instant =
  if from_ms > to_ms then invalid_arg "Host_clock.place: the bounds are in the wrong order";
  if instant < after since from_ms then Too_soon
  else if instant > after since to_ms then Too_late
  else Within

let elapsed ~since instant = Printf.sprintf "%.3f ms" (float_of_int (instant - since) /. 1e6)

type 'a seen = { value : 'a; absent : instant option; seen : instant }

let look ~every_ms ~until probe =
  if every_ms <= 0 then invalid_arg "Host_clock.look: the interval is not positive";
  let rec from absent =
    let began = now () in
    match probe () with
    | Some value -> Some { value; absent; seen = now () }
    | None when began >= until -> None
    | None ->
        sleep_until (min until (after began every_ms));
        from (Some began)
  in
  from None
