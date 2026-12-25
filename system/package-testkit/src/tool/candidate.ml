(* The verb [candidate]: a candidate, its packages and, for one case, their tree, written
   straight into a store. *)

open Layout

let platform = "x86_64-unknown-linux-gnu"
let revision = "r1"

(* One package of a candidate. *)
type described = {
  label : string;
  version : int;
  commands : string list;
  artifacts : (string * requirement list) list;
  tree : reference;
}

let engine = "build-cli:hlab-build"
let plain label tree = { label; version = 1; commands = []; artifacts = []; tree }

(* 1,024 directories that are one tree of 1,023 files, and a link: 1,048,577 entries. The link
   is last, where a walk that does not count would meet it. *)
let tree_above_the_bound put blob =
  let files = List.init 1023 (fun i -> (Printf.sprintf "f%04d" (i + 1), File blob)) in
  let branch = put Tree (tree files) in
  let directories = List.init 1024 (fun i -> (Printf.sprintf "d%04d" (i + 1), Directory branch)) in
  put Tree (tree (directories @ [ ("z-link", Link "target") ]))

(* The packages of a case, given what puts an object in the store; none when the case is
   unknown or does not take these references. *)
let find case references =
  match (case, references) with
  | "valid", [ ({ kind = Tree; _ } as tree) ] -> Some (fun _ -> [ plain engine tree ])
  | "version", [ ({ kind = Tree; _ } as tree) ] ->
      Some (fun _ -> [ { (plain engine tree) with version = 2 } ])
  | "prefix", [ ({ kind = Tree; _ } as tree) ] ->
      Some (fun _ -> [ { (plain engine tree) with commands = [ "build" ] } ])
  | "beside", [ ({ kind = Tree; _ } as tree) ] ->
      let path = "bin/hlab-build" in
      Some
        (fun _ ->
          [ { (plain engine tree) with
              commands = [ path ]; artifacts = [ (path, [ Beside "runtime" ]) ] } ])
  | "collision", [ ({ kind = Tree; _ } as tree) ] ->
      Some (fun _ -> [ plain engine tree; plain "build-cli:other" tree ])
  | "tree-entry-bound", [ ({ kind = Blob; _ } as blob) ] ->
      Some (fun put -> [ plain engine (tree_above_the_bound put blob) ])
  | "shared-directory", [ ({ kind = Tree; _ } as one); ({ kind = Tree; _ } as two) ] ->
      Some
        (fun _ ->
          [ { (plain "kit:one" one) with commands = [ "bin/hlab-one" ] }; plain "kit:two" two ])
  | _ -> None

(* The object at the path of the store's layout, with the mode that the store gives its own. One
   that is there with these bytes is left. *)
let put tool store kind bytes =
  let reference = Store_tool.reference_of tool kind bytes in
  let shard =
    String.concat "/" [ store; "objects"; kind_name kind; String.sub reference.digest 0 2 ]
  in
  (match Unix.mkdir shard 0o700 with
  | () -> Unix.chmod shard 0o755
  | exception Unix.Unix_error (EEXIST, _, _) -> ());
  let path = shard ^ "/b3:" ^ reference.digest in
  let stored = "HOBJ\x00" ^ bytes in
  (match Store_tool.create_file path 0o600 stored with
  | () -> ()
  | exception Unix.Unix_error (EEXIST, _, _) ->
      if In_channel.with_open_bin path In_channel.input_all <> stored then
        Store_tool.failed "%s exists with other bytes" path);
  reference

let package put { label; version; commands; artifacts; tree } =
  let before, commands, artifacts =
    package_pieces ~version
      { name = label; origin = 1; platform; requires = []; commands; artifacts }
  in
  put Node (node [ tree ] (before ^ commands ^ artifacts))

let write tool store packages =
  let put = put tool store in
  let packages = packages put in
  let nodes = List.map (package put) packages in
  let labels = List.map (fun package -> package.label) packages in
  let candidate =
    put Node (node nodes (candidate_payload { platform; revision; packages = labels }))
  in
  print_endline (reference_text candidate);
  print_endline (reference_text (List.hd nodes))
