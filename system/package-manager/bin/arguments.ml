(* The command line (docs/cli.md). *)

module Map = Map.Make (String)

type t =
  | Candidate of { value : string -> string; labels : string list }
  | Install of { store : string; candidate : Cas_ref.node; root : string }

let usage fmt = Failure.fail "usage" fmt

(* The options of each command, in the order of the synopsis. *)
let candidate_options =
  ["config"; "workspace"; "revision"; "platform"; "hlab-build"; "build-config"; "store"; "index";
   "scratch"; "trace"; "work"]
let install_options = ["store"; "candidate"; "root"]

let candidate_reference text = match Cas_ref.any_of_text text with
  | Some (Cas_ref.Node node) -> node
  | Some (Cas_ref.Blob _ | Cas_ref.Tree _) | None -> usage "invalid candidate reference"

let check option value = match option with
  | "revision" -> if not (Package_declaration.revision value) then usage "invalid revision"
  | "platform" -> if not (Package_declaration.platform value) then usage "invalid platform"
  | "candidate" -> ignore (candidate_reference value)
  | _ ->
      if not (String.starts_with ~prefix:"/" value) || String.contains value '\000' then
        usage "expected absolute path for --%s" option

(* [argument] tells whether a command takes the text as an argument. The first fault from left to
   right is reported; an absent option is found once every argument is read. *)
let read options ~argument arguments =
  let rec go values taken = function
    | [] ->
        List.iter (fun option -> if not (Map.mem option values) then usage "missing --%s" option) options;
        values, List.rev taken
    | text :: rest when String.starts_with ~prefix:"--" text ->
        let option = String.sub text 2 (String.length text - 2) in
        if not (List.mem option options) || Map.mem option values then
          usage "unknown or duplicate option %s" text;
        (match rest with
         | value :: rest when not (String.starts_with ~prefix:"--" value) ->
             check option value;
             go (Map.add option value values) taken rest
         | _ -> usage "missing value for %s" text)
    | text :: rest when argument text -> go values (text :: taken) rest
    | text :: _ -> usage "unexpected argument %s" text in
  go Map.empty [] arguments

let parse = function
  | "candidate" :: rest ->
      let argument text = Option.is_some (Package_declaration.label text) in
      let values, labels = read candidate_options ~argument rest in
      if labels = [] then usage "expected a package label";
      Candidate {value = (fun option -> Map.find option values); labels}
  | "install" :: rest ->
      let values, _ = read install_options ~argument:(fun _ -> false) rest in
      Install {store = Map.find "store" values; root = Map.find "root" values;
               candidate = candidate_reference (Map.find "candidate" values)}
  | _ -> usage "expected candidate or install"
