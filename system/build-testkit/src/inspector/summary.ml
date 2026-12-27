open Build_format

let valid_identity identity =
  match String.split_on_char ' ' identity with
  | [ name; version ] ->
      let length = String.length name in
      length > 0 && length <= 64
      && (match name.[0] with 'a' .. 'z' -> true | _ -> false)
      && String.for_all (function 'a' .. 'z' | '0' .. '9' | '-' -> true | _ -> false) name
      && version <> "" && version.[0] <> '0'
      && String.for_all (function '0' .. '9' -> true | _ -> false) version
  | _ -> false

let projects reader output =
  let labels = Hashtbl.create 32 in
  let label_count = ref 0 in
  let ordered = increasing "projects out of order" in
  for _ = 1 to count reader output "projects" do
    let name = text reader in
    ordered name;
    let product = text reader in
    let names = u32 reader in
    Printf.bprintf output "project %s product %s targets %d\n" (quoted name) (quoted product) names;
    let ordered_names = increasing "target names out of order" in
    for _ = 1 to names do
      let target = text reader in
      ordered_names target;
      Hashtbl.replace labels (name ^ ":" ^ target) ();
      incr label_count;
      Printf.bprintf output "name %s\n" (quoted target)
    done
  done;
  (labels, !label_count)

let dependencies reader output labels =
  let seen = Hashtbl.create 8 in
  for _ = 1 to count reader output "dependencies" do
    let label = text reader in
    if not (Hashtbl.mem labels label) then refuse "unknown dependency";
    if Hashtbl.mem seen label then refuse "duplicate dependency";
    Hashtbl.add seen label ();
    Printf.bprintf output "dependency %s\n" (quoted label)
  done

let inputs reader output =
  let ordered = increasing "inputs out of order" in
  for _ = 1 to count reader output "inputs" do
    let path = text reader in
    ordered path;
    let flag = executable reader in
    let reference = blob reader in
    Printf.bprintf output "input %s executable %d ref %s\n" (quoted path) flag reference
  done

let read reader output =
  header reader "HBLD\006\001" "expected graph summary v1";
  let labels, expected_count = projects reader output in
  let mismatch = "targets are not the labels of the projects" in
  let ordered = increasing "targets out of order" in
  let targets = count reader output "targets" in
  for _ = 1 to targets do
    let entry = position reader in
    let label = text reader in
    ordered label;
    if not (Hashtbl.mem labels label) then refuse mismatch;
    let identity_offset = position reader + 4 in
    let identity = text reader in
    if not (valid_identity identity) then refuse "invalid implementation identity";
    let rest = Buffer.create 256 in
    Printf.bprintf rest "implementation %s\n" (quoted identity);
    let rule = text reader in
    rule_and_fields reader rest rule;
    dependencies reader rest labels;
    inputs reader rest;
    Printf.bprintf output "target %s\nplaces %d %d %d\n"
      (quoted label) entry (position reader - entry) identity_offset;
    Buffer.add_buffer output rest
  done;
  if targets <> expected_count then refuse mismatch

let summary = lines read
