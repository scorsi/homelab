module N = Package_node
module Set = Set.Make (String)
open Wire_reader

type kind = Executable | Static_archive | Log | Specific of string * string
type producer = No_toolchain | Toolchain of { toolchain : string; platform : string }

type artifact = {
  name : string;
  kind : kind;
  role : string;
  abi : string option;
  executable : bool;
  reference : Cas_ref.blob;
  requirements : N.requirement list;
}

type target = { label : string; producer : producer; artifacts : artifact list }
type t = { consumer : string; targets : target list }

let read_producer r = match u8 r with
  | 0 -> No_toolchain
  | 1 ->
      let toolchain = str r in
      require (Package_declaration.name toolchain) "invalid toolchain name";
      let platform = str r in
      (* The engine's token, not the platform of a candidate, whose length is bounded. *)
      require (Package_declaration.platform_token platform) "invalid platform";
      Toolchain {toolchain; platform}
  | tag -> refuse "unknown producer tag %d" tag

(* An output name of the engine: a single path component, of any length. *)
let output_name name =
  name <> "" && name <> "." && name <> ".." &&
  not (String.contains name '/') && not (String.contains name '\000')

let read_kind r = match u8 r with
  | 1 -> Executable
  | 2 -> Static_archive
  | 3 -> Log
  | 4 ->
      let owner = str r in
      Specific (owner, str r)
  | tag -> refuse "unknown kind tag %d" tag

let read_abi r = match u8 r with
  | 0 -> None
  | 1 -> Some (str r)
  | tag -> refuse "unknown abi tag %d" tag

let read_requirement ~name ~invalid ascend r =
  let requirement = match u8 r with
    | 1 -> N.Beside (str r)
    | 2 ->
        let name = str r in
        let path = str r in
        N.Capability {name; path}
    | tag -> refuse "unknown requirement tag %d" tag in
  let valid = match requirement with
    | N.Beside other -> not (String.equal other name)
    | N.Capability {name; path} -> Package_declaration.name name && N.capability_path path in
  require valid invalid;
  ascend requirement;
  requirement

let read_target ascend r =
  let label = str r in
  require (Option.is_some (Package_declaration.label label)) "invalid label";
  ascend label;
  let producer = read_producer r in
  let ascend = ascending String.compare
      (Printf.sprintf "artifacts of %s are not in canonical order" label) in
  let invalid_requirements name = Printf.sprintf "invalid requirements of %s of %s" name label in
  let artifacts = list r (fun r ->
      let name = str r in
      require (output_name name) "invalid output name";
      ascend name;
      let kind = read_kind r in
      let role = str r in
      let abi = read_abi r in
      let executable = match u8 r with
        | 0 -> false
        | 1 -> true
        | _ -> refuse "invalid executable flag" in
      let reference = match Cas_ref.blob_of_wire (bytes r Cas_ref.wire_size) with
        | Some reference -> reference
        | None -> refuse "invalid reference" in
      let invalid = invalid_requirements name in
      let ascend = ascending N.compare_requirement invalid in
      let requirements = list r (read_requirement ~name ~invalid ascend) in
      {name; kind; role; abi; executable; reference; requirements}) in
  let names = Set.of_list (List.map (fun artifact -> artifact.name) artifacts) in
  List.iter (fun artifact ->
      let exported = function N.Beside name -> Set.mem name names | N.Capability _ -> true in
      require (List.for_all exported artifact.requirements) (invalid_requirements artifact.name))
    artifacts;
  {label; producer; artifacts}

let decode = decode (fun data ->
    require (String.length data >= 6 && String.starts_with ~prefix:"HBLD\007" data)
      "not an artifact report";
    let version = Char.code data.[5] in
    if version <> 1 then refuse "unknown artifact report version %d" version;
    let r = start data ~pos:6 ~truncated:"truncated" ~invalid_text:"invalid UTF-8" in
    let consumer = str r in
    require (Package_declaration.name consumer) "invalid consumer";
    let targets = list r (read_target (ascending String.compare "targets are not in canonical order")) in
    require (targets <> []) "no target";
    finish r;
    {consumer; targets})

let find report label = List.find_opt (fun target -> String.equal target.label label) report.targets
