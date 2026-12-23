open Test_support
open Package_node

let platform = "x86_64-unknown-linux-gnu"
let artifact path requirements = { path; requirements }
let package ?(requires = []) ?(commands = []) ?(artifacts = []) ?(platform = platform) name =
  { name; origin = Built; platform; requires; commands; artifacts }
let candidate revision packages = { platform; revision; packages }
let shell path = Capability { name = "posix-shell"; path }

(* Values in docs/formats.md, separate from the decoder and from the vector bytes. *)
let one = package ~commands:["hlab-one"] "kit:one"
let distribution =
  let requirements =
    [Beside "hlab-build-real"; Beside "ld-linux-x86-64.so.2";
     Beside "libc.so.6"; Beside "libm.so.6"; shell "/bin/sh"]
  in
  package "build-cli:hlab-build" ~commands:["hlab-build"]
    ~artifacts:[artifact "hlab-build" requirements]

let packages =
  [ "package-empty", package "kit:empty";
    "package-one", one;
    "package-directory", package "kit:nested" ~commands:["bin/hlab-one"];
    "package-commands", package "kit:pair" ~commands:["hlab-one"; "hlab-two"];
    "package-command-case-order", package "kit:cased-commands" ~commands:["A/hlab-z"; "a/hlab-a"];
    "package-artifact-case-order", package "kit:cased-artifacts" ~artifacts:[
      artifact "A" [Beside "a"]; artifact "a" [shell "/bin/sh"]];
    "package-distribution", distribution;
    "package-artifacts",
      package "kit:several" ~commands:["hlab-build"] ~artifacts:[
        artifact "hlab-build" [Beside "libc.so.6"];
        artifact "hlab-build-real" [Beside "libm.so.6"; Capability {name = "tls-roots"; path = "/etc/ssl/certs"}]];
    "package-requires", package "kit:top" ~requires:["kit:empty"; "kit:nested"];
    "package-platform", { one with platform = "aarch64-unknown-linux-gnu" };
    "package-capabilities",
      package "kit:caps" ~commands:["hlab-one"]
        ~artifacts:[artifact "hlab-one"
          [shell "/bin/sh"; shell "/usr/bin/sh"; Capability {name = "tls-roots"; path = "/etc/ssl/certs"}]];
    "package-utf8",
      package "kit:data" ~commands:["données/hlab-one"]
        ~artifacts:[artifact "données/hlab-one" [shell "/bin/sh"]] ]

let candidates =
  [ "candidate-one", candidate "0123456789abcdef0123456789abcdef01234567" ["build-cli:hlab-build"];
    "candidate-two", candidate "r1" ["kit:one"; "kit:top"];
    "candidate-revision", candidate "!~" ["build-cli:hlab-build"] ]

let unhex = function
  | "-" -> ""
  | hex ->
    check "even hex size" (String.length hex mod 2 = 0);
    String.init Stdlib.(String.length hex / 2)
      (fun i -> Char.chr (int_of_string ("0x" ^ String.sub hex (2 * i) 2)))

let read_vectors name convert =
  let path = "tests/vectors" / name in
  In_channel.with_open_bin path (fun input ->
    In_channel.fold_lines (fun rows line -> convert (String.split_on_char '\t' line) :: rows) [] input
    |> List.rev)

let reference s = Option.get (Cas_ref.any_of_text s)
let references = function "-" -> [] | refs -> List.map reference (String.split_on_char ' ' refs)

let accepted = read_vectors "accepted.tsv" (function
  | [id; kind; refs; hex; node] -> (id, kind, references refs, unhex hex, node)
  | _ -> failwith "accepted.tsv: expected five fields")

let refused = read_vectors "refused.tsv" (function
  | [id; kind; hex; message] -> (id, kind, unhex hex, message)
  | _ -> failwith "refused.tsv: expected four fields")

let check_payload decode encode value payload =
  let written = ok (encode value) in
  text payload written;
  let read_back = ok (decode payload) in
  check "decoded fields differ" (read_back = value);
  text payload (ok (encode read_back))

let revised_format () =
  test "candidate labels must be distinct even when already sorted" (fun () ->
    let labels = ["kit:one"; "kit:one"] in
    let bytes = "HPKG\002\001" ^ str platform ^ str "r1" ^ list str labels in
    refuses "packages are not in canonical order" (decode_candidate bytes);
    refuses "packages are not in canonical order" (encode_candidate (candidate "r1" labels)));
  let package_with req =
    let artifacts = list (fun requirements -> str "hlab-one" ^ list Fun.id requirements) [[req]] in
    "HPKG\001\001" ^ str "kit:one" ^ u8 1 ^ str platform ^ list str [] ^ list str [] ^ artifacts
  in
  let cap name path = u8 2 ^ str name ^ str path in
  test "read complete capability before validating its name" (fun () ->
    refuses "invalid UTF-8 in artifacts" (decode_package (package_with (cap "Wrong" "\255")));
    refuses "invalid capability name" (decode_package (package_with (cap "Wrong" "relative")));
    refuses "truncated artifacts" (decode_package (package_with (u8 2 ^ str "Wrong" ^ u32 100))));
  test "list count is compared only with remaining bytes, before item validity" (fun () ->
    let prefix = "HPKG\002\001" ^ str platform ^ str "r1" in
    refuses "invalid package name" (decode_candidate (prefix ^ u32 2 ^ str ""));
    refuses "truncated packages" (decode_candidate (prefix ^ u32 5 ^ str "")));
  test "a package without commands or artifacts can require a package" (fun () ->
    let requires = ["kit:one"] in
    let expected = "HPKG\001\001" ^ str "kit:empty" ^ u8 1 ^ str platform ^ list str requires
      ^ list str [] ^ list str [] in
    check_payload decode_package encode_package (package "kit:empty" ~requires) expected);
  test "payload paths and siblings are not checked against a tree or each other" (fun () ->
    let commands = ["hlab-one"] and path = "hlab-one/deeper" in
    let value = package "kit:one" ~commands ~artifacts:[artifact path [Beside "sibling"]] in
    let bytes = "HPKG\001\001" ^ str "kit:one" ^ u8 1 ^ str platform ^ list str []
      ^ list str commands ^ list Fun.id [str path ^ list Fun.id [u8 1 ^ str "sibling"]] in
    check_payload decode_package encode_package value bytes);
  test "capability path is absolute UTF-8 with nonempty ordinary components" (fun () ->
    List.iter (fun path -> check ("invalidated " ^ path) (capability_path path))
      ["/bin/sh"; "/nonexistent/é space"; "/internal\""];
    List.iter (fun path -> check ("accepted " ^ path) (not (capability_path path)))
      [""; "/"; "/a/"; "/a//b"; "/a/./b"; "/../a"; "a/b"; "/a\000"; "/a\255"]);
  test "size counts invalid values without applying validation" (fun () ->
    check "65,536-byte node payload ceiling" (max_payload = 65_536);
    check "invalid package bytes still counted"
      (package_size (package "bad" ~commands:["none"]) = 62);
    check "invalid candidate bytes still counted" (candidate_size (candidate "" []) = 42))

let check_reference_order kind refs =
  match kind with
  | `Package value ->
    let tree, nodes = ok (package_references value refs) in
    check "package refs round-trip in order" (references_of_package value tree nodes = refs)
  | `Candidate value ->
    let nodes = ok (candidate_references value refs) in
    check "candidate refs preserve order" (List.map node_ref nodes = refs)

let publish_vectors () =
  temporary "package-vectors" (fun work ->
    let path = work / "store" in
    create_store path;
    Store.with_store path (fun store ->
      let blob contents =
        let path = work / "blob" in
        write path contents;
        Store.put_file store path
      in
      let a = blob "a" and b = blob "b" in
      let one = Store.put_tree store ["hlab-one", Store.Executable a] in
      let _ = Store.put_tree store [] in
      let _ = Store.put_tree store ["bin", Store.Directory one] in
      let _ = Store.put_tree store ["données", Store.Directory one] in
      let _ = Store.put_tree store ["hlab-one", Store.Executable a; "hlab-two", Store.Executable a] in
      let upper = Store.put_tree store ["hlab-z", Store.Executable a] in
      let lower = Store.put_tree store ["hlab-a", Store.Executable b] in
      let _ = Store.put_tree store ["A", Store.Directory upper; "a", Store.Directory lower] in
      let _ = Store.put_tree store ["A", Store.File a; "a", Store.File b] in
      let _ = Store.put_tree store [
        "hlab-build", Store.Executable a; "hlab-build-real", Store.File b;
        "ld-linux-x86-64.so.2", Store.Executable a; "libc.so.6", Store.File b;
        "libm.so.6", Store.File b] in
      (* Publish dependencies before referrers, regardless of vector name order. *)
      let order =
        ["package-empty"; "package-directory"; "package-one"; "package-requires";
         "package-commands"; "package-distribution"; "package-artifacts"; "package-platform";
         "package-capabilities"; "package-utf8"; "package-command-case-order"; "package-artifact-case-order";
         "candidate-one"; "candidate-two"; "candidate-revision"]
      in
      check "every accepted vector is published"
        (List.sort String.compare order = List.sort String.compare (List.map (fun (id, _, _, _, _) -> id) accepted));
      List.iter (fun id ->
        test (id ^ " store node") (fun () ->
          let _, _, refs, payload, expected = List.find (fun (n, _, _, _, _) -> n = id) accepted in
          let node = Store.put_node store ~refs ~payload in
          text expected (node_text node);
          check "stored payload and reference order" (Store.read_node store node = (refs, payload))))
        order))

let reference_errors () =
  let _, _, refs, _, _ = List.find (fun (name, _, _, _, _) -> name = "package-requires") accepted in
  let tree, first, second = match refs with [a; b; c] -> a, b, c | _ -> assert false in
  let p = List.assoc "package-requires" packages and c = List.assoc "candidate-two" candidates in
  test "package reference count before kind" (fun () ->
    refuses "1 references, expected 3" (package_references p [first]));
  test "package first reference is a tree" (fun () ->
    refuses "reference 0 is not a tree" (package_references p [first; first; second]));
  test "package required reference kind and position" (fun () ->
    refuses "reference 2 is not a node" (package_references p [tree; first; tree]));
  test "candidate reference count before kind" (fun () ->
    refuses "1 references, expected 2" (candidate_references c [tree]));
  test "candidate reference kind and position" (fun () ->
    refuses "reference 1 is not a node" (candidate_references c [first; tree]));
  test "package reference constructor checks count" (fun () ->
    let tree = match tree with Cas_ref.Tree r -> r | _ -> assert false in
    match references_of_package p tree [] with
    | exception Invalid_argument _ -> ()
    | _ -> failwith "accepted missing references")

let () =
  test "accepted vectors have independent expected values" (fun () ->
    let names = List.map (fun (id, _, _, _, _) -> id) accepted |> List.sort String.compare in
    let expected = List.map fst packages @ List.map fst candidates |> List.sort String.compare in
    check "vector names" (names = expected));
  test "refused corpus contains 53 distinct vectors" (fun () ->
    let names = List.map (fun (id, _, _, _) -> id) refused in
    check "refused vector count" (List.length names = 53);
    check "unique refused vector names" (List.length (List.sort_uniq String.compare names) = 53));
  List.iter (fun (id, kind, refs, payload, _) -> test id (fun () ->
    match kind with
    | "package" ->
      let value = List.assoc id packages in
      check "package size matches the independent bytes" (package_size value = String.length payload);
      check_payload decode_package encode_package value payload;
      check_reference_order (`Package value) refs
    | "candidate" ->
      let value = List.assoc id candidates in
      check "candidate size matches the independent bytes" (candidate_size value = String.length payload);
      check_payload decode_candidate encode_candidate value payload;
      check_reference_order (`Candidate value) refs
    | _ -> failwith "unknown vector kind")) accepted;
  List.iter (fun (id, kind, payload, message) -> test id (fun () ->
    match kind with
    | "package" -> refuses message (decode_package payload)
    | "candidate" -> refuses message (decode_candidate payload)
    | _ -> failwith "unknown vector kind")) refused;
  test "encoder does not reorder candidate labels" (fun () ->
    refuses "packages are not in canonical order" (encode_candidate (candidate "r1" ["kit:z"; "kit:a"])));
  test "encoder does not reorder requirements" (fun () ->
    let reqs = [shell "/usr/bin/sh"; shell "/bin/sh"] in
    refuses "requirements of hlab-one are not in canonical order"
      (encode_package { one with artifacts = [artifact "hlab-one" reqs] }));
  test "encoder refuses artifacts that state no requirement" (fun () ->
    refuses "hlab-one states no requirement"
      (encode_package { one with artifacts = [artifact "hlab-one" []] }));
  test "oversized payload check precedes magic" (fun () ->
    refuses "payload exceeds 65536 bytes" (decode_candidate (String.make 65_537 '\000'));
    refuses "payload exceeds 65536 bytes" (decode_package (String.make 65_537 '\000')));
  reference_errors ();
  revised_format ();
  publish_vectors ();
  finish ()
