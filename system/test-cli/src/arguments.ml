(* The command line ([docs/cli.md]). *)

type t = { config : string; labels : string list }

exception Usage of string

let usage fmt = Printf.ksprintf (fun message -> raise (Usage message)) fmt

let is_option = String.starts_with ~prefix:"--"

(* The first fault from left to right is reported; an absent option is found once every argument is
   read. *)
let read arguments =
  let rec go config labels = function
    | [] ->
        (match config with
         | Some config -> {config; labels = List.rev labels}
         | None -> usage "missing --config")
    | "--config" :: rest when config = None ->
        (match rest with
         | value :: rest when not (is_option value) ->
             if not (String.starts_with ~prefix:"/" value) || String.contains value '\000' then
               usage "expected absolute path for --config";
             go (Some value) labels rest
         | _ -> usage "missing value for --config")
    | text :: _ when is_option text -> usage "unknown or duplicate option %s" text
    | text :: rest when Test_file.is_label text -> go config (text :: labels) rest
    | text :: _ -> usage "unexpected argument %s" text in
  go None [] arguments

let parse = function
  | "run" :: rest -> (try Ok (read rest) with Usage message -> Error message)
  | _ -> Error "expected run"
