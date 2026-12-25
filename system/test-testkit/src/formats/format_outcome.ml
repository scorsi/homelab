type t =
  | Exited of int
  | Signaled of int
  | Deadline
  | Not_started of string
  | Failed of string

let ( let* ) = Option.bind

let within low high text =
  match Format_text.number text with
  | Some n when n >= low && n <= high -> Some n
  | _ -> None

let outcome text =
  if text = "deadline" then Some Deadline
  else
    let* word, rest = Format_text.cut ' ' text in
    match word with
    | "exited" -> Option.map (fun n -> Exited n) (within 0 255 rest)
    | "signaled" -> Option.map (fun n -> Signaled n) (within 1 64 rest)
    | "not-started" when rest <> "" -> Some (Not_started rest)
    | "failed" when rest <> "" -> Some (Failed rest)
    | _ -> None

(* A diagnostic may hold line feeds: the outcome is everything up to the last one. *)
let read bytes =
  let length = String.length bytes in
  if length > 8192 then None
  else
    let* first, rest = Format_text.line bytes in
    let n = String.length rest in
    if first <> "test-outcome 1" || n = 0 || rest.[n - 1] <> '\n' then None
    else outcome (String.sub rest 0 (n - 1))
