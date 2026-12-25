let ( let* ) = Result.bind
let require condition message = if condition then Ok () else Error message

let is_component c = c <> "" && String.length c <= 255 && c <> "." && c <> ".."

(* "/" alone has one empty component, and so has a final "/". *)
let is_path path =
  String.length path <= 4095
  &&
  match String.split_on_char '/' path with
  | "" :: (_ :: _ as components) -> List.for_all is_component components
  | _ -> false

let header = "test-host-paths "

let version bytes =
  match Format_text.line bytes with
  | Some (first, rest) when String.starts_with ~prefix:header first ->
      let n = String.length header in
      let v = String.sub first n (String.length first - n) in
      if Format_text.is_decimal v then Ok (v, rest) else Error "not a list of host paths"
  | _ -> Error "not a list of host paths"

(* Each check is made over the whole list before the next. *)
let read bytes =
  let* () = require (String.length bytes <= 1_048_576) "longer than 1048576 bytes" in
  let* v, rest = version bytes in
  let* () = require (v = "1") ("unknown host paths version " ^ v) in
  let n = String.length rest in
  let* () = require (n = 0 || rest.[n - 1] = '\000') "truncated" in
  let paths =
    if n = 0 then [] else String.split_on_char '\000' (String.sub rest 0 (n - 1))
  in
  let rec absolute i = function
    | [] -> Ok ()
    | path :: others ->
        if is_path path then absolute (i + 1) others
        else Error (Printf.sprintf "path %d is not an absolute path" i)
  in
  let rec ordered i = function
    | a :: (b :: _ as others) ->
        if String.compare a b < 0 then ordered (i + 1) others
        else Error (Printf.sprintf "path %d is out of order" i)
    | _ -> Ok ()
  in
  let* () = absolute 1 paths in
  let* () = ordered 2 paths in
  Ok paths
