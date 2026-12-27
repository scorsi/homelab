open Build_format

let declaration_set reader output path =
  header reader "HBLD\001\004" "expected declaration set v4";
  let project = text reader in
  let product = text reader in
  Printf.bprintf output "package %s project %s product %s\n"
    (quoted path) (quoted project) (quoted product);
  let ordered_targets = increasing "targets out of order" in
  for _ = 1 to count reader output "targets" do
    let rule = text reader in
    let name = text reader in
    ordered_targets name;
    Printf.bprintf output "target %s\n" (quoted name);
    rule_and_fields reader output rule
  done;
  let ordered_exports = increasing "exports out of order" in
  for _ = 1 to count reader output "exports" do
    let name = text reader in
    ordered_exports name;
    let visibility =
      match u8 reader with
      | 1 -> "product"
      | 2 -> "public"
      | _ -> refuse "unknown visibility"
    in
    Printf.bprintf output "export %s %s\n" (quoted name) visibility
  done;
  finish reader "trailing bytes in a set"

let read reader output =
  header reader "HBLD\002\004" "expected declaration bundle v4";
  let ordered = increasing "packages out of order" in
  for _ = 1 to count reader output "packages" do
    let path = text reader in
    ordered path;
    declaration_set (subreader reader) output path
  done

let bundle = lines read
