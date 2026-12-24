type context = {
  run : string;
  directory : string;
  contents : string -> string option;
  hidden : string list;
}

type command = {
  arguments : string list;
  directory : string;
  environment : (string * string) list;
  input : string;
}

type ending = Exited of int | Signaled of int

type refusal =
  | Exists of string
  | No_directory
  | Not_copied of string
  | Not_started of string
  | No_file
  | Not_a_file
  | Too_large of int

type failure = Refused of refusal | Expired | Lost of string

type environment = {
  run :
    command ->
    stdout:Unix.file_descr ->
    stderr:Unix.file_descr ->
    until:float ->
    (ending, failure) result;
  read : string -> max:int -> until:float -> (string, failure) result;
  export : string -> into:string -> until:float -> (unit, failure) result;
  stop : until:float -> (unit, failure) result;
}

type opened = {
  start :
    name:string ->
    directories:(string * string) list ->
    until:float ->
    (environment, failure) result;
}

type t = { name : string; capability : string; open_ : context -> (opened, string) result }

let is_name text =
  let is_letter c = c >= 'a' && c <= 'z' in
  text <> "" && String.length text <= 64 && is_letter text.[0]
  && String.for_all (fun c -> is_letter c || (c >= '0' && c <= '9') || c = '-') text

let check backends =
  let fault earlier {name; capability; _} =
    if not (is_name name) then Some (Printf.sprintf "invalid backend name %S" name)
    else if not (is_name capability) then
      Some (Printf.sprintf "invalid capability name %S of backend %s" capability name)
    else if List.mem name earlier then Some (Printf.sprintf "backend %s is given twice" name)
    else None in
  let rec go earlier = function
    | [] -> Ok ()
    | backend :: more ->
        match fault earlier backend with
        | Some text -> Error text
        | None -> go (backend.name :: earlier) more in
  go [] backends
