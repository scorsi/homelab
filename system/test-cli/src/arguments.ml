(* The command line ([docs/cli.md]). *)

module Map = Map.Make (String)

type t = {
  config : string;
  request : Test_plan.request;
  places : Test_request.places;
  labels : string list;
}

exception Usage of string

let usage fmt = Printf.ksprintf (fun message -> raise (Usage message)) fmt

(* In the order of the synopsis. *)
let options =
  ["config"; "workspace"; "revision"; "hlab-build"; "build-config"; "hlab-package";
   "package-config"; "store"; "index"; "passes"; "scratch"; "trace"; "work"; "out"]

(* As the package manager has it ([system/package-manager/docs/candidates.md], "The source
   revision"). *)
let is_revision text =
  let length = String.length text in
  length >= 1 && length <= 255 && String.for_all (function '!' .. '~' -> true | _ -> false) text

let check option value =
  if option = "revision" then begin
    if not (is_revision value) then usage "invalid revision"
  end else if not (String.starts_with ~prefix:"/" value) || String.contains value '\000' then
    usage "expected absolute path for --%s" option

(* The first fault from left to right is reported; an absent option is found once every argument is
   read. *)
let read arguments =
  let rec go values labels = function
    | [] ->
        List.iter (fun option ->
            if not (Map.mem option values) then usage "missing --%s" option) options;
        values, List.rev labels
    | text :: rest when String.starts_with ~prefix:"--" text ->
        let option = String.sub text 2 (String.length text - 2) in
        if not (List.mem option options) || Map.mem option values then
          usage "unknown or duplicate option %s" text;
        (match rest with
         | value :: rest when not (String.starts_with ~prefix:"--" value) ->
             check option value;
             go (Map.add option value values) labels rest
         | _ -> usage "missing value for %s" text)
    | text :: rest when Test_file.is_label text -> go values (text :: labels) rest
    | text :: _ -> usage "unexpected argument %s" text in
  go Map.empty [] arguments

let parse = function
  | "run" :: rest ->
      (try
         let values, labels = read rest in
         if labels = [] then usage "expected a scenario label";
         let value option = Map.find option values in
         let request = {
           Test_plan.configuration = value "config";
           workspace = value "workspace"; revision = value "revision";
           hlab_build = value "hlab-build"; build_config = value "build-config";
           hlab_package = value "hlab-package"; package_config = value "package-config";
           store = value "store"; index = value "index"; scratch = value "scratch";
           trace = value "trace"; work = value "work";
         } in
         Ok {config = value "config"; request;
             places = {passes = value "passes"; out = value "out"}; labels}
       with Usage message -> Error message)
  | _ -> Error "expected run"

(* Where a path leads. One that does not exist is where it will be made: its last component in what
   its parent directory leads to. One whose parent does not resolve either is as given. *)
let resolved path =
  try Unix.realpath path with Unix.Unix_error _ ->
    try Filename.concat (Unix.realpath (Filename.dirname path)) (Filename.basename path)
    with Unix.Unix_error _ -> path

let components path = List.filter (fun name -> name <> "") (String.split_on_char '/' path)

(* Whether a path is a directory or lies inside it. *)
let inside directory path =
  let rec leads = function
    | [], _ -> true
    | name :: above, name' :: below -> String.equal name name' && leads (above, below)
    | _ :: _, [] -> false in
  leads (components directory, components path)

let check_places {request; places; _} =
  let place name path = name, path, resolved path in
  let own = [place "work" request.work; place "passes" places.passes; place "out" places.out] in
  let others = [place "workspace" request.workspace; place "store" request.store;
                place "index" request.index; place "scratch" request.scratch] in
  let fault (name, path, at) =
    List.find_map (fun (other, directory, directory_at) ->
        if other <> name && inside directory_at at then
          Some (Printf.sprintf "--%s %s is inside --%s %s" name path other directory)
        else None) (others @ own) in
  match List.find_map fault own with
  | Some message -> Error message
  | None -> Ok ()
