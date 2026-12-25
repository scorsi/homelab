type record = {
  boot : string;
  holder : int;
  supervisor : int;
  start : int;
  pid_namespace : string;
  user_namespace : string;
  ipc_namespace : string;
}

type t = Record of record | Other_version of string | No_record

let ( let* ) = Option.bind
let require condition = if condition then Some () else None

let after word line =
  match Format_text.cut ' ' line with
  | Some (first, rest) when first = word -> Some rest
  | _ -> None

let is_boot text =
  String.length text = 36
  && String.for_all (function '0' .. '9' | 'a' .. 'f' | '-' -> true | _ -> false) text

let pid text =
  let* n = Format_text.number text in
  let* () = require (n >= 1 && n <= 4_194_304) in
  Some n

let digits text =
  let* () = require (String.length text <= 20 && Format_text.is_decimal text) in
  Some text

let record bytes =
  let* () = require (String.length bytes <= 512) in
  match Format_text.lines bytes with
  | Some [ version; boot; holder; supervisor; pid_ns; user_ns; ipc_ns ] ->
      let* () = require (version = "test-supervision 1") in
      let* boot = after "boot" boot in
      let* () = require (is_boot boot) in
      let* holder = Option.bind (after "holder" holder) pid in
      let* supervisor = after "supervisor" supervisor in
      let* number, start = Format_text.cut ' ' supervisor in
      let* supervisor = pid number in
      let* start = Option.bind (digits start) Format_text.number in
      let* pid_namespace = Option.bind (after "pid-namespace" pid_ns) digits in
      let* user_namespace = Option.bind (after "user-namespace" user_ns) digits in
      let* ipc_namespace = Option.bind (after "ipc-namespace" ipc_ns) digits in
      Some
        {
          boot; holder; supervisor; start; pid_namespace; user_namespace; ipc_namespace;
        }
  | _ -> None

let read bytes =
  let other =
    let* first, _ = Format_text.line bytes in
    let* version = after "test-supervision" first in
    let* () = require (Format_text.is_decimal version && version <> "1") in
    Some (Other_version version)
  in
  match other with
  | Some other -> other
  | None -> ( match record bytes with Some r -> Record r | None -> No_record)
