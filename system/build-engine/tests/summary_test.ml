module S = Summary
module D = Declaration

(* The wire oracle follows docs/formats.md. It preserves the supplied order so
   it can also produce noncanonical inputs for the reader. *)
let u8 n = String.make 1 (Char.chr n)
let u32 n =
  let bytes = Bytes.create 4 in
  Bytes.set_int32_le bytes 0 (Int32.of_int n);
  Bytes.to_string bytes

let u64 n =
  let bytes = Bytes.create 8 in
  Bytes.set_int64_le bytes 0 n;
  Bytes.to_string bytes

let str text = u32 (String.length text) ^ text
let list encode items = u32 (List.length items) ^ String.concat "" (List.map encode items)
let header version = "HBLD" ^ u8 6 ^ u8 version
let project (p : S.project) = str p.name ^ str p.product ^ list str p.targets

let scalar = function
  | D.Str text -> u8 1 ^ str text
  | D.Atom text -> u8 2 ^ str text
  | D.Pattern text -> u8 3 ^ str text
  | D.Other _ -> invalid_arg "not a declaration field value"

let field (name, value) =
  str name ^ (match value with
  | D.Scalar item -> scalar item
  | D.Items items -> u8 4 ^ list scalar items)

let fixture_blob size digest =
  let hex = String.concat "" (List.init 32 (fun i -> Printf.sprintf "%02x" (digest i))) in
  let bytes = String.init 32 (fun i -> Char.chr (digest i)) in
  let blob = Option.get (Cas_ref.of_text (Printf.sprintf "blob,%Lu,b3:%s" size hex)) in
  (blob, u8 1 ^ u64 size ^ u8 1 ^ bytes)

let plain_blob, plain_ref = fixture_blob 0x0102_0304_0506_0708L Fun.id
let exec_blob, exec_ref = fixture_blob 0L (fun i -> 255 - i)

let input (path, executable, blob) =
  let reference =
    if blob = plain_blob then plain_ref
    else if blob = exec_blob then exec_ref
    else invalid_arg "no oracle bytes for this fixture reference"
  in
  str path ^ u8 (Bool.to_int executable) ^ reference

let target (t : S.target) =
  str t.label ^ str t.implementation ^ str t.rule ^ list field t.fields ^
  list str t.dependencies ^ list input t.inputs

let encode (s : S.t) = header 1 ^ list project s.projects ^ list target s.targets

let project_entry name product targets : S.project = {name; product; targets}
let target_entry label implementation rule : S.target =
  {label; implementation; rule; fields = []; dependencies = []; inputs = []}

let empty : S.t = {projects = []; targets = []}
let no_targets = {empty with projects = [project_entry "empty" "empty-product" []]}
let files = { (target_entry "a-extra:lib" "files 1" "files") with
  fields = ["kind", D.Scalar (D.Atom "c-header"); "srcs", D.Items [D.Str "lib.h"]];
}
let rust = { (target_entry "a:bin" "rust 1" "rust-binary") with
  fields = [
    "flags", D.Items [];
    "links", D.Items [D.Str "z:check"; D.Str "a-extra:lib"; D.Str ":lib"];
    "root", D.Scalar (D.Str "src/main.rs");
    "srcs", D.Items [D.Str "src/main.rs"; D.Pattern "src/*.rs"];
  ];
  dependencies = ["z:check"; "a-extra:lib"; "a:lib"];
  inputs = ["src/main.rs", false, plain_blob; "src/é.rs", true, exec_blob];
}
let ocaml = target_entry "a:lib" "ocaml 1" "ocaml-library"
let c = target_entry "z:check" "c 1" "c-test"

let several : S.t = {
  projects = [
    project_entry "a" "shared-product" ["bin"; "lib"];
    project_entry "a-extra" "shared-product" ["lib"];
    project_entry "empty" "empty-product" [];
    project_entry "z" "other-product" ["check"];
  ];
  targets = [files; rust; ocaml; c];
}

let one t : S.t = {projects = [project_entry "a" "shared-product" ["bin"]]; targets = [t]}
let unknown_rule = one {rust with
  implementation = "another-backend 123456789012345678901234567890";
  rule = "another-rule";
  (* Repeated and descending values may be valid in a sequence. *)
  fields = ["options", D.Items [D.Str "z"; D.Str "a"; D.Str "z"]];
  dependencies = [];
}

let passed = ref 0
let failed = ref 0
let require message condition = if not condition then failwith message
let check name test =
  match test () with
  | () -> incr passed; Printf.printf "PASS %s\n%!" name
  | exception exn -> incr failed; Printf.printf "FAIL %s: %s\n%!" name (Printexc.to_string exn)

let same_bytes expected actual =
  let common_length = min (String.length expected) (String.length actual) in
  let rec compare offset =
    if offset = common_length then
      require (Printf.sprintf "expected %d bytes, got %d" (String.length expected) (String.length actual))
        (String.length expected = String.length actual)
    else if expected.[offset] <> actual.[offset] then
      failwith (Printf.sprintf "byte %d: expected %02x, got %02x" offset
        (Char.code expected.[offset]) (Char.code actual.[offset]))
    else compare (offset + 1)
  in
  compare 0

let current expected bytes =
  match S.decode bytes with
  | Ok (S.Current actual) -> require "decoded summary differs from fixture" (actual = expected)
  | Ok (S.Foreign _) -> failwith "reader returned a foreign version"
  | Error message -> failwith message

let refusal bytes =
  match S.decode bytes with
  | Error _ -> ()
  | Ok _ -> failwith "reader accepted invalid bytes"

let replace bytes before after =
  let length = String.length before in
  let rec find offset =
    if offset + length > String.length bytes then failwith "mutation source not found"
    else if String.sub bytes offset length = before then offset
    else find (offset + 1)
  in
  let start = find 0 in
  let stop = start + length in
  String.sub bytes 0 start ^ after ^ String.sub bytes stop (String.length bytes - stop)

let fixtures () =
  check "current version is 1" (fun () -> require "unexpected version" (S.version = 1));
  List.iter (fun (name, summary) ->
    check (name ^ ": canonical bytes") (fun () -> same_bytes (encode summary) (S.encode summary));
    check (name ^ ": independent bytes decode") (fun () -> current summary (encode summary));
    check (name ^ ": round trip") (fun () -> current summary (S.encode summary))
  ) ["empty summary", empty; "project without targets", no_targets;
     "multiple projects and targets", several; "unregistered rule and implementation", unknown_rule];
  check "labels in byte order with products" (fun () ->
    require "unexpected labels or products" (S.labels several.projects = [
      "a-extra:lib", "shared-product"; "a:bin", "shared-product";
      "a:lib", "shared-product"; "z:check", "other-product";
    ]));
  check "no labels for a project without targets" (fun () ->
    require "unexpected labels" (S.labels no_targets.projects = []))

let refusals () =
  check "field encoder refuses a non-UTF-8 name" (fun () ->
    match D.encode_fields ["\xff", D.Items []] with
    | Error _ -> ()
    | Ok _ -> failwith "encoded an invalid UTF-8 field name");
  let bytes = encode several in
  List.iter (fun (name, invalid) -> check name (fun () -> refusal invalid)) [
    "bad magic", replace bytes "HBLD" "XBLD";
    "wrong kind", replace bytes (header 1) "HBLD\x05\x01";
    "trailing byte", bytes ^ "\x00";
    "invalid UTF-8 string", replace bytes (str "src/é.rs") (str "src/\xff.rs");
    "unknown field value tag", replace bytes (field ("kind", D.Scalar (D.Atom "c-header")))
      (str "kind" ^ u8 5 ^ str "c-header");
    "nested field list", replace bytes (field ("flags", D.Items []))
      (str "flags" ^ u8 4 ^ u32 1 ^ u8 4 ^ u32 0);
    "glob outside a list", replace bytes (field ("root", D.Scalar (D.Str "src/main.rs")))
      (str "root" ^ scalar (D.Pattern "src/*.rs"));
    "invalid executable flag", replace bytes (input ("src/main.rs", false, plain_blob))
      (str "src/main.rs" ^ u8 2 ^ plain_ref);
    "tree reference in input", replace bytes plain_ref (u8 2 ^ String.sub plain_ref 1 41);
    "unknown reference kind", replace bytes plain_ref (u8 0 ^ String.sub plain_ref 1 41);
    "unknown reference algorithm", replace bytes plain_ref
      (String.sub plain_ref 0 9 ^ u8 2 ^ String.sub plain_ref 10 32);
  ];
  (* Include every cut inside the header, counts, strings, fields and references. *)
  let length = String.length bytes in
  check (Printf.sprintf "all %d proper byte prefixes refused" length) (fun () ->
    for stop = 0 to length - 1 do
      match S.decode (String.sub bytes 0 stop) with
      | Error _ -> ()
      | Ok _ -> failwith (Printf.sprintf "accepted a prefix of %d bytes" stop)
    done);
  let p = List.hd several.projects in
  let with_project project = {several with projects = project :: List.tl several.projects} in
  let with_rust t = {several with targets = [files; t; ocaml; c]} in
  List.iter (fun (name, summary) -> check name (fun () -> refusal (encode summary))) [
    "unsorted projects", {several with projects = List.rev several.projects};
    "duplicate project", {several with projects = p :: several.projects};
    "unsorted target names in project", with_project {p with targets = ["lib"; "bin"]};
    "duplicate target name in project", with_project {p with targets = ["bin"; "bin"; "lib"]};
    "unsorted target entries", {several with targets = List.rev several.targets};
    "duplicate target entry", {several with targets = files :: several.targets};
    "target entry absent from projects", {several with projects = List.tl several.projects};
    "project label absent from targets", {several with targets = [files; rust; ocaml]};
    "invalid project name", {no_targets with projects = [project_entry "Bad" "ok" []]};
    "invalid product name", {no_targets with projects = [project_entry "ok" "bad/product" []]};
    "invalid target name in project and label",
      {projects = [project_entry "a" "shared-product" ["Bad"]];
       targets = [{rust with label = "a:Bad"; dependencies = []}]};
    "malformed target label", with_rust {rust with label = "a::bin"};
    "unsorted fields", with_rust {rust with fields = List.rev rust.fields};
    "duplicate field", with_rust {rust with fields = List.hd rust.fields :: rust.fields};
    "dependency outside summary", with_rust {rust with dependencies = ["a:missing"]};
    "duplicate resolved dependency", with_rust {rust with dependencies = ["a:lib"; "a:lib"]};
    "unsorted inputs", with_rust {rust with inputs = List.rev rust.inputs};
    "duplicate input path", with_rust {rust with inputs = List.hd rust.inputs :: rust.inputs};
    "absolute input path", with_rust {rust with inputs = ["/main.rs", false, plain_blob]};
    "parent component in input path", with_rust {rust with inputs = ["../main.rs", false, plain_blob]};
    "empty component in input path", with_rust {rust with inputs = ["src//main.rs", false, plain_blob]};
    "dot component in input path", with_rust {rust with inputs = ["./main.rs", false, plain_blob]};
    "NUL in input path", with_rust {rust with inputs = ["src/\x00.rs", false, plain_blob]};
  ];
  List.iter (fun identity ->
    check (Printf.sprintf "invalid implementation identity %S" identity) (fun () ->
      refusal (encode (with_rust {rust with implementation = identity})))
  ) ["rust 0"; "rust 01"; "Rust 1"; "rust1"; "rust  1"; "rust\t1"; "rust -1"; "rust 1 "]

let foreign () =
  let prefix = header 2 ^ list project several.projects in
  List.iter (fun (name, bytes) -> check name (fun () ->
    match S.decode bytes with
    | Ok (S.Foreign {version = 2; projects}) ->
        require "unexpected projects" (projects = several.projects)
    | Ok _ -> failwith "expected foreign version 2"
    | Error message -> failwith message
  )) ["foreign version: header and projects only", prefix;
      "foreign version: ignore bytes after projects", prefix ^ "\xff\x00"];
  let first = List.hd several.projects in
  List.iter (fun (name, bytes) -> check ("foreign version: " ^ name) (fun () -> refusal bytes)) [
    "truncated projects", String.sub prefix 0 (String.length prefix - 1);
    "unsorted projects", header 2 ^ list project (List.rev several.projects);
    "duplicate project", header 2 ^ list project [first; first];
    "unsorted target names", header 2 ^ list project [{first with targets = ["lib"; "bin"]}];
    "duplicate target name", header 2 ^ list project [{first with targets = ["bin"; "bin"]}];
    "invalid project name", header 2 ^ list project [{first with name = "Bad"}];
    "invalid product name", header 2 ^ list project [{first with product = "Bad"}];
    "invalid target name", header 2 ^ list project [{first with targets = ["Bad"]}];
  ]

let first_refusal_cases () =
  let project_prefix = header 1 ^ u32 1 ^ str "p" ^ str "p" in
  let targets = list str ["a"; "b"] in
  let entries = project_prefix ^ targets ^ u32 2 in
  let a = target_entry "p:a" "files 1" "files" in
  let b = target_entry "p:b" "files 1" "files" in
  let start_b = project_prefix ^ targets ^ u32 2 ^ target a ^ str b.label ^
    str b.implementation ^ str b.rule in
  let stream bytes =
    let path = Filename.temp_file ~temp_dir:(Sys.getcwd ()) "summary-" ".bin" in
    Fun.protect ~finally:(fun () -> Sys.remove path) (fun () ->
      Out_channel.with_open_bin path (fun output -> Out_channel.output_string output bytes);
      S.read path)
  in
  let message = function
    | Error text -> text
    | Ok _ -> failwith "reader accepted the first invalid element"
  in
  (* Replace the start of the later element by a length larger than the
     file, keeping the total length and every byte of the first error. *)
  List.iter (fun (name, prefix, later, suffix) ->
    check ("first refusal: " ^ name) (fun () ->
      let normal = prefix ^ later ^ suffix in
      let corrupt = prefix ^ u32 0xffffffff ^ String.sub later 4 (String.length later - 4) ^ suffix in
      let expected = message (S.decode normal) in
      require "a later malformed element changed the in-memory refusal" (message (S.decode corrupt) = expected);
      require "file reader differs on the early error" (message (stream normal) = expected);
      require "a later malformed element changed the file refusal" (message (stream corrupt) = expected)))
  [
    "project name", header 1 ^ u32 2 ^ project (project_entry "" "p" []),
      project (project_entry "p" "p" []), u32 0;
    "project target name", project_prefix ^ u32 2 ^ str "", str "b", u32 0;
    "target label", entries ^ target {a with label = "p:unknown"}, target b, "";
    "implementation identity", entries ^ target {a with implementation = "files 0"}, target b, "";
    "field name", start_b ^ u32 2 ^ field ("\xff", D.Scalar (D.Str "v")),
      field ("x", D.Scalar (D.Str "v")), u32 0 ^ u32 0;
    "field encoding", start_b ^ u32 2 ^ str "first" ^ u8 5,
      field ("next", D.Scalar (D.Str "v")), u32 0 ^ u32 0;
    "dependency label", start_b ^ u32 0 ^ u32 2 ^ str "p:unknown", str "p:a", u32 0;
    "input path", start_b ^ u32 0 ^ u32 0 ^ u32 2 ^ input ("/bad", false, plain_blob),
      input ("ok", false, plain_blob), "";
  ]

let comparison_cases () =
  let base = S.Current several in
  let changed = {ocaml with implementation = "ocaml 2"} in
  let consumer = {c with dependencies = [rust.label]} in
  let base_with_consumer = S.Current {several with targets = [files; rust; ocaml; consumer]} in
  let head = S.Current {several with targets = [files; rust; changed; consumer]} in
  let verify name base head product formats expected =
    check name (fun () ->
      let actual = S.affected ~product base head in
      require "unexpected format reason" (actual.formats = formats);
      require "unexpected affected labels" (Common.Set.elements actual.affected = expected))
  in
  verify "comparison: identical summaries" base base None None [];
  verify "comparison: implementation change reaches transitive dependents" base_with_consumer head None None
    ["a:bin"; "a:lib"; "z:check"];
  verify "comparison: filter follows edges before filtering" base_with_consumer head
    (Some "other-product") None ["z:check"];
  verify "comparison: product present without targets" base head (Some "empty-product") None [];
  let foreign = S.Foreign {version = 37; projects = [project_entry "retired" "other-product" ["old"]]} in
  verify "comparison: foreign base and current head" foreign head None (Some (37, 1))
    ["a-extra:lib"; "a:bin"; "a:lib"; "retired:old"; "z:check"];
  verify "comparison: filter foreign head and current base" base foreign (Some "other-product")
    (Some (1, 37)) ["retired:old"; "z:check"]

let () =
  fixtures ();
  refusals ();
  foreign ();
  first_refusal_cases ();
  comparison_cases ();
  Printf.printf "%d passed, %d failed (%d checks)\n" !passed !failed (!passed + !failed);
  if !failed <> 0 then exit 1
