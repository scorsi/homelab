open Test_support
open Artifact_report

(* HBLD 7/1. This fixture encoder writes exactly the fields it receives, including bad tags. *)
let header = "HBLD\007\001"
let digest = String.make 32 '\165'
let ref_bytes = "\001\002\000\000\000\000\000\000\128\001" ^ digest
let reference = Option.get (Cas_ref.of_text
  ("blob,9223372036854775810,b3:" ^ String.concat "" (List.init 32 (fun _ -> "a5"))))
let no_abi = "\000"
let abi name = "\001" ^ str name
let specific owner name = "\004" ^ str owner ^ str name
let beside name = "\001" ^ str name
let capability name path = "\002" ^ str name ^ str path
let toolchain name platform = "\001" ^ str name ^ str platform
let producer = toolchain "ocaml" "x86_64-unknown-linux-gnu"
let artifact ?(kind = "\001") ?(role = "role") ?(abi = no_abi) ?(flag = 0)
    ?(reference = ref_bytes) ?(requirements = []) name =
  str name ^ kind ^ str role ^ abi ^ u8 flag ^ reference ^ list Fun.id requirements
let target ?(producer = producer) label artifacts = str label ^ producer ^ list Fun.id artifacts
let report ?(header = header) ?(consumer = "kit") targets =
  header ^ str consumer ^ list Fun.id targets
let single artifacts = report [target "kit:app" artifacts]
let simple = single [artifact "a"]

let () =
  test "decode each kind, producer, ABI, flag and requirement without changing bytes" (fun () ->
    let consumer = "kit" in
    let label = "kit:app" in
    let path = "/bin/\"sh\t" in
    let name = "zé\"\\\n" in
    let reqs = [beside "b"; capability "posix-shell" "/bin/sh"; capability "posix-shell" "/usr/bin/sh";
                capability "x" path] in
    let bytes = report [
      target label [artifact "a" ~flag:1 ~requirements:reqs; artifact "b" ~kind:"\002" ~abi:(abi "c");
                    artifact "c" ~kind:"\003"; artifact name ~kind:(specific "owner" "opaque") ~role:"ré\t"];
      target "kit:empty" [];
      target "source:header" ~producer:"\000" [artifact "x.h" ~kind:(specific "c" "header")]]
    in
    let make name ?(kind = Executable) ?(role = "role") ?abi ?(executable = false) ?(requirements = []) () =
      {name; kind; role; abi; executable; reference; requirements}
    in
    let producer = Toolchain {toolchain = "ocaml"; platform = "x86_64-unknown-linux-gnu"} in
    let app = {label; producer; artifacts = [
      make "a" ~executable:true ~requirements:Package_node.[
        Beside "b"; Capability {name="posix-shell"; path="/bin/sh"};
        Capability {name="posix-shell"; path="/usr/bin/sh"}; Capability {name="x"; path}] ();
      make "b" ~kind:Static_archive ~abi:"c" (); make "c" ~kind:Log ();
      make name ~kind:(Specific ("owner", "opaque")) ~role:"ré\t" ()]}
    in
    let expected = {consumer; targets = [app; {label="kit:empty"; producer; artifacts=[]};
      {label="source:header"; producer=No_toolchain; artifacts=[make "x.h" ~kind:(Specific ("c", "header")) ()]}]} in
    let actual = ok (decode bytes) in
    check "decoded report" (actual = expected);
    check "find requested label" (find actual label = Some app);
    check "find absent label" (find actual "kit:absent" = None));
  List.iter (fun (name, bytes, message) -> test name (fun () -> refuses message (decode bytes))) [
    "short header", "HBLD\007", "not an artifact report";
    "wrong magic", report ~header:"XBLD\007\001" [], "not an artifact report";
    "wrong kind", report ~header:"HBLD\006\001" [], "not an artifact report";
    "wrong version", report ~header:"HBLD\007\002" [], "unknown artifact report version 2";
    "truncated consumer", header ^ u32 3 ^ "ab", "truncated";
    "truncated target count", header ^ str "kit" ^ "\001\000", "truncated";
    "impossible count", header ^ str "kit" ^ "\255\255\255\255", "truncated";
    "partial reference", String.sub simple 0 (String.length simple - 5), "truncated";
    "consumer UTF-8 before name", report ~consumer:"\255" [], "invalid UTF-8";
    "invalid consumer", report ~consumer:"Bad" [], "invalid consumer";
    "no requested target", report [], "no target";
    "invalid label", report [target "kit:a:x" []], "invalid label";
    "duplicate target", report [target "kit:a" []; target "kit:a" []], "targets are not in canonical order";
    "swapped targets", report [target "kit:z" []; target "kit:a" []], "targets are not in canonical order";
    "producer tag", report [target ~producer:"\003" "kit:a" []], "unknown producer tag 3";
    "toolchain name", report [target ~producer:(toolchain "Ocaml" "x") "kit:a" []], "invalid toolchain name";
    "platform token", report [target ~producer:(toolchain "ocaml" "a b") "kit:a" []], "invalid platform";
    "empty output name", single [artifact ""], "invalid output name";
    "dot output name", single [artifact "."], "invalid output name";
    "parent output name", single [artifact ".."], "invalid output name";
    "NUL in output name", single [artifact "a\000b"], "invalid output name";
    "slash in output name", single [artifact "a/b"], "invalid output name";
    "duplicate output", single [artifact "a"; artifact "a"], "artifacts of kit:app are not in canonical order";
    "swapped outputs", single [artifact "z"; artifact "a"], "artifacts of kit:app are not in canonical order";
    "kind tag", single [artifact "a" ~kind:"\005"], "unknown kind tag 5";
    "kind owner UTF-8", single [artifact "a" ~kind:(specific "\237\160\128" "x")], "invalid UTF-8";
    "role UTF-8", single [artifact "a" ~role:"\192\128"], "invalid UTF-8";
    "ABI tag", single [artifact "a" ~abi:"\002"], "unknown abi tag 2";
    "ABI UTF-8", single [artifact "a" ~abi:(abi "\255")], "invalid UTF-8";
    "flag", single [artifact "a" ~flag:2], "invalid executable flag";
    "reference kind", single [artifact "a" ~reference:("\002" ^ String.sub ref_bytes 1 41)], "invalid reference";
    "reference algorithm", single [artifact "a" ~reference:(String.sub ref_bytes 0 9 ^ "\002" ^ digest)], "invalid reference";
    "requirement tag", single [artifact "a" ~requirements:["\003"]], "unknown requirement tag 3";
    "requirement UTF-8", single [artifact "a" ~requirements:[beside "\255"]], "invalid UTF-8";
    "beside itself", single [artifact "a" ~requirements:[beside "a"]], "invalid requirements of a of kit:app";
    "beside output missing", single [artifact "a" ~requirements:[beside "x"]], "invalid requirements of a of kit:app";
    "capability name", single [artifact "a" ~requirements:[capability "Foo" "/a"]], "invalid requirements of a of kit:app";
    "relative capability path", single [artifact "a" ~requirements:[capability "foo" "a"]], "invalid requirements of a of kit:app";
    "trailing slash in capability path", single [artifact "a" ~requirements:[capability "foo" "/a/"]], "invalid requirements of a of kit:app";
    "requirement order", single [artifact "a" ~requirements:[capability "foo" "/a"; beside "b"]; artifact "b"],
      "invalid requirements of a of kit:app";
    "requirement duplicate", single [artifact "a" ~requirements:[beside "b"; beside "b"]; artifact "b"],
      "invalid requirements of a of kit:app";
    "capability paths decrease", single [artifact "a" ~requirements:[capability "foo" "/b"; capability "foo" "/a"]],
      "invalid requirements of a of kit:app";
    "first unresolved beside in output order",
      single [artifact "a" ~requirements:[beside "x"]; artifact "b" ~requirements:[beside "y"]],
      "invalid requirements of a of kit:app";
    "trailing data", simple ^ "\000", "trailing bytes";
  ];
  test "producer platform accepts the engine catalog token beyond 64 bytes" (fun () ->
    (* The producer comes from the engine catalog, not from a candidate's requested platform.
       The catalog limits its alphabet but does not state the package platform's byte limit. *)
    let platform = String.make 65 'x' in
    let bytes = report [target "kit:app" ~producer:(toolchain "ocaml" platform) [artifact "a"]] in
    let decoded = ok (decode bytes) in
    match decoded.targets with
    | [{producer=Toolchain {toolchain="ocaml"; platform=produced}; _}] -> text platform produced
    | _ -> failwith "producer platform missing");
  finish ()
