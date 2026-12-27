open Build_format

let artifact_name reader =
  let name = text reader in
  if name = "" || name = "." || name = ".."
     || String.contains name '/' || String.contains name '\000'
  then refuse "invalid artifact name";
  name

let capability_path reader =
  let path = text reader in
  match String.split_on_char '/' path with
  | "" :: components when components <> []
      && List.for_all (function "" | "." | ".." -> false | _ -> true) components -> path
  | _ -> refuse "invalid capability path"

let producer reader =
  match u8 reader with
  | 0 -> "none"
  | 1 ->
      let toolchain = text reader in
      let platform = text reader in
      quoted toolchain ^ " " ^ quoted platform
  | _ -> refuse "unknown producer tag"

let kind reader =
  match u8 reader with
  | 1 -> "executable"
  | 2 -> "static-archive"
  | 3 -> "log"
  | 4 ->
      let owner = text reader in
      let name = text reader in
      "opaque " ^ quoted owner ^ " " ^ quoted name
  | _ -> refuse "unknown kind tag"

let abi reader =
  match u8 reader with
  | 0 -> "absent"
  | 1 -> quoted (text reader)
  | _ -> refuse "unknown ABI tag"

type requirement = Beside of string | Capability of string * string

let requirements reader output name beside =
  let ordered = increasing "requirements out of order" in
  for _ = 1 to count reader output "requirements" do
    match u8 reader with
    | 1 ->
        let other = artifact_name reader in
        ordered (Beside other);
        if other = name then refuse "beside names the artifact itself";
        Hashtbl.replace beside other ();
        Printf.bprintf output "beside %s\n" (quoted other)
    | 2 ->
        let capability = text reader in
        let path = capability_path reader in
        ordered (Capability (capability, path));
        Printf.bprintf output "capability %s %s\n" (quoted capability) (quoted path)
    | _ -> refuse "unknown requirement tag"
  done

let artifacts reader output =
  let names = Hashtbl.create 8 and beside = Hashtbl.create 8 in
  let ordered = increasing "artifacts out of order" in
  for _ = 1 to count reader output "artifacts" do
    let name = artifact_name reader in
    ordered name;
    Hashtbl.add names name ();
    let kind = kind reader in
    let role = text reader in
    let abi = abi reader in
    let flag = executable reader in
    let reference = blob reader in
    Printf.bprintf output "artifact %s kind %s role %s abi %s executable %d ref %s\n"
      (quoted name) kind (quoted role) abi flag reference;
    requirements reader output name beside
  done;
  Hashtbl.iter
    (fun name () ->
      if not (Hashtbl.mem names name) then refuse "beside names no artifact of the target")
    beside

let read reader output =
  header reader "HBLD\007\001" "expected artifact report v1";
  Printf.bprintf output "consumer %s\n" (quoted (text reader));
  let targets = count reader output "targets" in
  if targets = 0 then refuse "no target";
  let ordered = increasing "targets out of order" in
  for _ = 1 to targets do
    let label = text reader in
    ordered label;
    let producer = producer reader in
    Printf.bprintf output "target %s producer %s\n" (quoted label) producer;
    artifacts reader output
  done

let report = lines read
