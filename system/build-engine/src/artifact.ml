type kind = Executable | Static_archive | Log | Specific of string * string

let c_header = Specific ("c", "header")
let data = Specific ("files", "data")

type requirement =
  | Beside of string
  | Capability of { name : string; path : string }

let posix_shell = "posix-shell"
let capability_name = Lexical.name
let capability_path path =
  String.length path > 1 && path.[0] = '/' &&
  Lexical.relative (String.sub path 1 (String.length path - 1))

let compare_requirement a b =
  match a, b with
  | Beside a, Beside b -> String.compare a b
  | Beside _, Capability _ -> -1
  | Capability _, Beside _ -> 1
  | Capability a, Capability b ->
      match String.compare a.name b.name with
      | 0 -> String.compare a.path b.path
      | order -> order

type spec = {
  name : string;
  kind : kind;
  role : string;
  abi : string option;
  executable : bool;
  requirements : requirement list;
}

let requirement_text = function
  | Beside name -> Printf.sprintf "beside %S" name
  | Capability {name; path} -> Printf.sprintf "capability %s at %S" name path

let check_requirements ~outputs spec =
  let invalid = function
    | Beside name when name = spec.name -> Some (Printf.sprintf "beside %S is the artifact itself" name)
    | Beside name when not (List.mem name outputs) ->
        Some (Printf.sprintf "beside %S is not an export of the target" name)
    | Capability {name; _} when not (capability_name name) ->
        Some (Printf.sprintf "invalid capability name %S" name)
    | Capability {name; path} when not (capability_path path) ->
        Some (Printf.sprintf "invalid path %S of capability %s" path name)
    | Beside _ | Capability _ -> None in
  let rec repeated earlier = function
    | [] -> None
    | requirement :: _ when List.mem requirement earlier -> Some requirement
    | requirement :: rest -> repeated (requirement :: earlier) rest in
  let rec misplaced = function
    | previous :: (requirement :: _ as rest) ->
        if compare_requirement requirement previous < 0 then Some requirement else misplaced rest
    | [] | [_] -> None in
  let refused suffix = Option.map (fun requirement -> requirement_text requirement ^ suffix) in
  let reasons = [
    (fun () -> List.find_map invalid spec.requirements);
    (fun () -> refused " is repeated" (repeated [] spec.requirements));
    (fun () -> refused " is out of order" (misplaced spec.requirements));
  ] in
  match List.find_map (fun reason -> reason ()) reasons with
  | Some reason -> Error reason
  | None -> Ok ()

type origin = { producer : string; output : spec }

type t = { spec : spec; reference : Cas_ref.blob }

let bind spec reference = {spec; reference}
let bind_recorded spec ~executable reference = bind {spec with executable} reference
let spec artifact = artifact.spec
let reference artifact = artifact.reference
