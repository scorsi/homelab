open Test_support
module D = Package_declaration
module R = Artifact_report
module P = Candidate_plan
module N = Package_node

let platform = "x86_64-unknown-linux-gnu"
let producer = R.Toolchain {toolchain = "ocaml"; platform}
let blob = Option.get (Cas_ref.of_blake3 ~size:1L (String.make 32 '\001'))
let output ?(executable = false) ?(requirements = []) name : R.artifact =
  {name; kind = R.Executable; role = "fixture"; abi = None; executable; reference = blob; requirements}
let target ?(producer = producer) label artifacts : R.target = {label; producer; artifacts}
let placement ?outputs ?(directory = ".") written_target : D.written =
  {written_target; written_outputs=outputs; written_directory=directory}
let declaration ?(project = "kit") ?(requires = []) ?(commands = []) name build =
  ok (D.make ~project ~name ~build ~commands ~requires)
let package ?(requires = []) ?(commands = []) ?(name = "app") build : P.resolved =
  {label="kit:" ^ name; declaration=declaration name build ~requires ~commands}
let plan packages targets =
  P.plan ~platform packages ~reports:["kit", {R.consumer="kit"; targets}]

let companion = output "runtime"
let launcher = output "hlab-app" ~executable:true ~requirements:[N.Beside "runtime"]
let capability = [N.Capability {name="x"; path="/x"}]

let spread_layout ~requirements =
  let directory i = Printf.sprintf "part-%04d" i in
  let build = List.init 1024 (fun i -> placement "app" ~directory:(directory i)) in
  let files = List.init 1023 (fun i ->
    let requirements = if i < 5 then requirements else [] in
    output ~requirements (Printf.sprintf "%04d" i)) in
  build, target "kit:app" files, directory 0

let checks () =
  let long_path = String.concat "/" (List.init 16 (fun _ -> String.make 255 'a')) in
  let placement_with_bad_selection = package [placement "app" ~outputs:["absent"] ~directory:long_path] in
  test "no producer before outputs and placement path" (fun () ->
    refuses "kit:app: target kit:app has no platform: no toolchain produced its artifacts"
      (plan [placement_with_bad_selection] [target ~producer:R.No_toolchain "kit:app" [launcher; companion]]));
  test "wrong platform names toolchain and both platforms" (fun () ->
    let producer = R.Toolchain {toolchain="ocaml"; platform="aarch64-unknown-linux-gnu"} in
    refuses "kit:app: target kit:app was produced by toolchain ocaml for platform aarch64-unknown-linux-gnu, not x86_64-unknown-linux-gnu"
      (plan [placement_with_bad_selection] [target ~producer "kit:app" [launcher; companion]]));
  test "missing output before validating paths" (fun () ->
    refuses "kit:app: target kit:app has no output absent"
      (plan [placement_with_bad_selection] [target "kit:app" [launcher; companion]]));
  test "joined path must fit tree even when both components fit" (fun () ->
    refuses ("kit:app: " ^ long_path ^ "/runtime is not a path of a package tree")
      (plan [package [placement "app" ~directory:long_path]] [target "kit:app" [companion]]));
  test "duplicate paths before beside and commands" (fun () ->
    refuses "kit:app: hlab-app is placed twice"
      (plan [package ~commands:["hlab-absent"] [placement "app" ~outputs:["hlab-app"]; placement "other"]]
        [target "kit:app" [launcher; companion]; target "kit:other" [output "hlab-app"]]));
  test "a file cannot serve as a directory" (fun () ->
    refuses "kit:app: runtime is both a file and a directory"
      (plan [package [placement "app"; placement "other" ~directory:"runtime/sub"]]
        [target "kit:app" [companion]; target "kit:other" [output "x"]]));
  test "first duplicate path is reported before any file-directory conflict" (fun () ->
    let build = [placement "app"; placement "second" ~directory:"aa"; placement "third"; placement "fourth"] in
    refuses "kit:app: b is placed twice" (plan [package build] [
      target "kit:app" [output "aa"; output "b"; output "z"];
      target "kit:fourth" [output "z"]; target "kit:second" [output "child"];
      target "kit:third" [output "b"]]));
  test "file-directory conflict names the bytewise first file" (fun () ->
    let build = [placement "app"; placement "child" ~directory:"b"; placement "child" ~directory:"z"] in
    refuses "kit:app: b is both a file and a directory" (plan [package build] [
      target "kit:app" [output "b"; output "z"]; target "kit:child" [output "x"]]));
  test "beside names the package, artifact, required export and sibling path" (fun () ->
    let build = [placement "app" ~directory:"bin" ~outputs:["hlab-app"];
                 placement "app" ~directory:"lib" ~outputs:["runtime"]] in
    refuses {|kit:app: artifact bin/hlab-app requires beside "runtime": the package places no output runtime of kit:app at bin/runtime|}
      (plan [package ~commands:["hlab-missing"] build] [target "kit:app" [launcher; companion]]));
  test "the same bytes from another target do not satisfy beside" (fun () ->
    let build = [placement "app" ~outputs:["hlab-app"]; placement "other"] in
    refuses {|kit:app: artifact hlab-app requires beside "runtime": the package places no output runtime of kit:app at runtime|}
      (plan [package build] [target "kit:app" [launcher; companion]; target "kit:other" [companion]]));
  test "command needs owner execute bit" (fun () ->
    refuses "kit:app: command hlab-app is no executable file of the package tree"
      (plan [package ~commands:["hlab-app"] [placement "app"]] [target "kit:app" [output "hlab-app"]]));
  test "ambiguous command names the first two paths" (fun () ->
    let build = List.map (fun directory -> placement "app" ~directory) ["z"; "b"; "a"] in
    refuses "kit:app: command hlab-app is ambiguous: a/hlab-app and b/hlab-app"
      (plan [package ~commands:["hlab-app"] build] [target "kit:app" [launcher; companion]]));
  test "valid beside and unprovided capabilities are recorded unchanged" (fun () ->
    let requirements = [N.Beside "runtime"; N.Capability {name="unprovided"; path="/never-present"}] in
    let launcher = {launcher with requirements} in
    let packages = [package ~commands:["hlab-app"] [placement "app" ~directory:"bin"]] in
    let result = ok (plan packages [target "kit:app" [launcher; companion]]) in
    match result with
    | [{ P.label = "kit:app"; node; files }] ->
      check "package node fields"
        (node = {N.name="kit:app"; origin=N.Built; platform; requires=[];
                 commands=["bin/hlab-app"]; artifacts=[{N.path="bin/hlab-app"; requirements}]});
      check "placed paths and refs" (files = [
        {P.path="bin/hlab-app"; executable=true; reference=blob};
        {P.path="bin/runtime"; executable=false; reference=blob}])
    | _ -> failwith "expected the one requested package");
  test "every planned package records its own artifact requirements" (fun () ->
    let shell = [N.Capability {name="posix-shell"; path="/bin/sh"}] in
    let packages = [package [placement "app" ~directory:"bin"];
                    package ~name:"helper" [placement "helper" ~directory:"lib"]] in
    let result = ok (plan packages [
      target "kit:app" [launcher; companion];
      target "kit:helper" [output "helper" ~requirements:shell; output "data"];
    ]) in
    match result with
    | [{ P.label = "kit:app"; node = app; _ };
       { P.label = "kit:helper"; node = helper; _ }] ->
      check "kit:app artifact requirements"
        (app.artifacts = [{N.path="bin/hlab-app"; requirements=[N.Beside "runtime"]}]);
      check "kit:helper artifact requirements"
        (helper.artifacts = [{N.path="lib/helper"; requirements=shell}])
    | _ -> failwith "expected kit:app followed by kit:helper");
  test "oversized package diagnostic gives encoded byte count before collisions" (fun () ->
    let files = List.init 256 (fun i -> output ~requirements:capability (Printf.sprintf "%0255d" i)) in
    refuses "kit:app: package node payload of 70458 bytes exceeds 65536 bytes"
      (plan [package ~name:"other" [placement "other"]; package [placement "app"]]
        [target "kit:app" files; target "kit:other" [List.hd files]]));
  test "size check allows exactly 65536 bytes" (fun () ->
    (* 58 fixed bytes; each artifact adds its path length and 20 bytes (including its capability). *)
    let files = List.init 238 (fun i -> output ~requirements:capability (Printf.sprintf "%0255d" i))
      @ [output ~requirements:capability "zzzzzzzz"] in
    let planned = ok (plan [package [placement "app"]] [target "kit:app" files]) in
    match planned with
    | [{ P.node; _ }] -> check "encoded payload size" (String.length (ok (N.encode_package node)) = 65_536)
    | _ -> failwith "expected the one requested package");
  test "check 5.1 counts files and directories and precedes both 5.2 and 5.3" (fun () ->
    let files = List.init 1_048_576 (fun i ->
      let requirements = if i < 4096 then capability else [] in
      output ~requirements (Printf.sprintf "%07d" i)) in
     (* The files alone fit the directory; the child directory is the extra entry.
        Both the whole tree and the payload are over their own bounds too. *)
    let build = [placement "app" ~directory:"data"; placement "child" ~directory:"data/child"] in
     refuses "kit:app: directory data holds 1048577 entries, more than 1048576"
       (plan [package build] [target "kit:app" files; target "kit:child" [companion]]));
  test "check 5.2 accepts exactly 1048576 tree entries" (fun () ->
    let build, report, _ = spread_layout ~requirements:[] in
    (* 1024 directories + 1024 * 1023 files; no entry for the root. *)
    match ok (plan [package build] [report]) with
    | [{ P.files; _ }] -> check "all files were placed" (List.length files = 1_047_552)
    | _ -> failwith "expected the one requested package");
  test "check 5.2 refuses one extra file before check 5.3 refuses the payload" (fun () ->
    let build, report, first_directory = spread_layout ~requirements:capability in
    (* No directory exceeds the directory bound. Five outputs per directory carry a
       capability, so just the paths of those artifacts use 5 * 1024 * 14 bytes. *)
    let build = placement "extra" ~directory:first_directory :: build in
    refuses "kit:app: the tree holds more than 1048576 entries"
      (plan [package build] [report; target "kit:extra" [companion]]));
  test "collisions use first file path, even with identical bytes and reversed package order" (fun () ->
    let packages = [package ~name:"z" [placement "app"]; package ~name:"a" [placement "app"]] in
    refuses "packages kit:a and kit:z both provide a"
      (plan packages [target "kit:app" [output "a"; output "z"]]));
  test "collision between one package's file and another package's directory" (fun () ->
    let packages = [package ~name:"b" [placement "app" ~directory:"runtime"];
                    package [placement "app"]] in
    refuses "packages kit:app and kit:b both provide runtime"
      (plan packages [target "kit:app" [companion]]));
  test "three colliding packages name only the bytewise first pair" (fun () ->
    let packages = List.map (fun name -> package ~name [placement "app"]) ["z"; "b"; "a"] in
    refuses "packages kit:a and kit:b both provide runtime"
      (plan packages [target "kit:app" [companion]]));
  test "two packages collide also when the first package has no part in it" (fun () ->
    let packages = [package ~name:"a" [placement "app" ~outputs:["x"]];
                    package ~name:"b" [placement "app" ~outputs:["runtime"]];
                    package ~name:"c" [placement "app" ~outputs:["runtime"]]] in
    refuses "packages kit:b and kit:c both provide runtime"
      (plan packages [target "kit:app" [companion; output "x"]]));
  test "shared directories alone do not collide" (fun () ->
    let packages = [package ~name:"b" [placement "app" ~directory:"bin" ~outputs:["runtime"]];
                    package [placement "app" ~directory:"bin" ~outputs:["x"]]] in
    let built = ok (plan packages [target "kit:app" [companion; output "x"]]) in
    check "plan preserves resolved order" (List.map (fun (p : P.planned) -> p.label) built = ["kit:b"; "kit:app"]));
  test "candidate size diagnostic gives encoded byte count" (fun () ->
    let named = List.init 1000 (fun i -> Printf.sprintf "kit:x%063d" i) in
    refuses "candidate node payload of 72044 bytes exceeds 65536 bytes"
      (P.candidate ~platform ~revision:"r1" named));
  test "named labels sorted and deduplicated" (fun () ->
    let node = ok (P.candidate ~platform ~revision:"r1" ["kit:z"; "kit:a"; "kit:z"]) in
    check "named candidate payload" (node = {N.platform; revision="r1"; packages=["kit:a"; "kit:z"]}))

let graph () =
  let declarations project product layer definitions exports =
    ok (D.project ~project ~product ~layer ~exports definitions)
  in
  let kit ?(requires = []) () =
    declarations "kit" "kit" "system" [
      declaration ~requires "root" [placement "one"; placement "two"; placement "vendor:three"];
      declaration "extra" [placement "one"]; declaration "leaf" []] []
  in
  let vendor ?(layer = "foundation") ?export () =
    declarations "vendor" "vendor" layer [declaration ~project:"vendor" "lib" []]
      (match export with None -> [] | Some visibility -> ["lib", visibility])
  in
  let graph ?(named = ["kit:root"]) ?(required = "vendor:lib") vendor =
    let pool = ["kit", kit ~requires:[required, false] (); "vendor", vendor] in
    let project p : P.project option =
      if p = "empty" then Some {product="empty"; layer="system"; where="system/empty"; has_package_file=false}
      else Option.map (fun (d : D.project) ->
        {P.product=d.product; layer=d.layer; where=d.layer ^ "/" ^ p; has_package_file=true})
        (List.assoc_opt p pool)
    in
    let seen = ref [] in
    let evaluate p = seen := p :: !seen; Ok (List.assoc p pool) in
    let found = P.graph ~project ~evaluate named in
    found, List.rev !seen
  in
  List.iter (fun (name, required, vendor, message) -> test name (fun () ->
    match fst (graph ~required vendor) with
    | Error (P.Refused actual) -> text message actual
    | _ -> failwith "expected graph refusal")) [
    "unknown required project", "missing:lib", vendor (), "kit:root: unknown project missing in missing:lib";
    "project with no package file", "empty:lib", vendor (), "kit:root: project empty has no package file";
    "unknown package", "vendor:absent", vendor (), "kit:root: unknown package vendor:absent";
    "higher layer before unexported", "vendor:lib", vendor ~layer:"applications" (),
      "kit:root: required package vendor:lib is in a higher layer (applications/vendor)";
    "unexported package", "vendor:lib", vendor (), "kit:root: required package vendor:lib is not exported";
    "product-only package", "vendor:lib", vendor ~export:D.Product (),
      "kit:root: required package vendor:lib has product visibility (vendor, not kit)";
  ];
  test "named packages need no export, files are evaluated once, requests sorted" (fun () ->
    let found, seen = graph ~named:["kit:root"; "kit:extra"; "kit:root"] (vendor ~export:D.Public ()) in
    check "evaluation visits each reached project once" (seen = ["kit"; "vendor"]);
    match found with
    | Ok resolved ->
      check "dependency before requiring package"
        (List.map (fun (p : P.resolved) -> p.label) resolved = ["kit:extra"; "vendor:lib"; "kit:root"]);
      check "request once per project with placements"
        (P.requests resolved = ["kit", ["kit:one"; "kit:two"; "vendor:three"]])
    | Error _ -> failwith "valid graph refused");
  test "cross-project requirement cycle has the cycle path" (fun () ->
    let evaluate = function
      | "kit" -> Ok (declarations "kit" "kit" "system"
          [declaration "root" [] ~requires:["vendor:lib", false]] ["root", D.Public])
      | "vendor" -> Ok (declarations "vendor" "vendor" "system"
          [declaration ~project:"vendor" "lib" [] ~requires:["kit:root", false]] ["lib", D.Public])
      | _ -> assert false
    in
    let project name = Some {P.product=name; layer="system"; where="system/" ^ name; has_package_file=true} in
    match P.graph ~project ~evaluate ["kit:root"] with
    | Error (P.Refused message) -> text "cycle in package requirements: kit:root -> vendor:lib -> kit:root" message
    | _ -> failwith "expected graph cycle")

let () = checks (); graph (); finish ()
