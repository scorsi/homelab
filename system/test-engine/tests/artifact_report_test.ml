open Test_support
open Test_artifact_report

(* The helpers concatenate fields of the HBLD 7/1 format. They intentionally accept
   invalid values so a refusal fixture can change just one field. *)
let header = "HBLD\007\001"
let u8 n = String.make 1 (Char.chr n)
let u32 n = String.init 4 (fun i -> Char.chr ((n lsr (8 * i)) land 255))
let str bytes = u32 (String.length bytes) ^ bytes
let list fields = u32 (List.length fields) ^ String.concat "" fields
let digest = String.make 32 '\xab'
let size = "\001\002\003\004\005\006\007\063"
let blob = "\001" ^ size ^ "\001" ^ digest
let empty_blob = "\001" ^ String.make 8 '\000' ^ "\001" ^ String.make 32 '\032'
let specific owner name = "\004" ^ str owner ^ str name
let abi name = "\001" ^ str name
let beside name = "\001" ^ str name
let capability name path = "\002" ^ str name ^ str path
let toolchain name platform = "\001" ^ str name ^ str platform

let artifact ?(kind = "\003") ?(role = "build-log") ?(abi = "\000")
    ?(executable = 0) ?(reference = blob) ?(requirements = []) name =
  str name ^ kind ^ str role ^ abi ^ u8 executable ^ reference ^ list requirements

let target ?(producer = "\000") label artifacts = str label ^ producer ^ list artifacts
let report ?(magic = header) ?(consumer = "consumer") targets = magic ^ str consumer ^ list targets
let one artifacts = report [target "producer:app" artifacts]
let simple = one [artifact "log"]

let repeat_hex byte = String.concat "" (List.init 32 (fun _ -> byte))
let expected_blob = Option.get (Cas_ref.of_text ("blob,4541605367838343681,b3:" ^ repeat_hex "ab"))
let expected_empty_blob = Option.get (Cas_ref.of_text ("blob,0,b3:" ^ repeat_hex "20"))

let accepts_report () =
  let producer = toolchain "ocaml" (String.make 65 'x' ^ ".A_64-linux") in
  let requirements = [
    beside "lib.a"; beside "trace"; capability "posix-shell" "/bin/sh";
    capability "posix-shell" "/usr/bin/sh"; capability "runtime" "/opt/é/run"
  ] in
  let bytes = report [
    target ~producer "producer:app" [
      artifact "app" ~kind:"\001" ~role:"app" ~executable:1 ~requirements;
      artifact "lib.a" ~kind:"\002" ~role:"fixture" ~abi:(abi "c");
      artifact "trace" ~reference:empty_blob;
      artifact "é" ~kind:(specific "demo" "datum") ~role:"donnée";
    ];
    target ~producer "producer:empty" [];
    target "source:files" [artifact "readme" ~kind:(specific "files" "document")];
  ] in
  let app = { label = "producer:app"; artifacts = [
    { name = "app"; kind = Executable; executable = true; reference = expected_blob };
    { name = "lib.a"; kind = Static_archive; executable = false; reference = expected_blob };
    { name = "trace"; kind = Log; executable = false; reference = expected_empty_blob };
    { name = "é"; kind = Specific ("demo", "datum"); executable = false; reference = expected_blob };
  ] } in
  let source = { label = "source:files"; artifacts = [
    { name = "readme"; kind = Specific ("files", "document"); executable = false; reference = expected_blob };
  ] } in
  let expected = { consumer = "consumer"; targets = [app; { label = "producer:empty"; artifacts = [] }; source] } in
  let actual = ok (decode bytes) in
  check "decoded consumer, labels, artifact fields or order differ" (actual = expected);
  check "first target not found" (find actual "producer:app" = Some app);
  check "last target not found" (find actual "source:files" = Some source);
  check "absent target was found" (find actual "producer:ap" = None)

let () =
  test "read canonical report with both producers, all kinds, both ABIs and mixed requirements" accepts_report;
  List.iter (fun (name, bytes, expected) ->
    test name (fun () -> refuses expected (decode bytes)))
    [
      "short header", "HBLD\007", "not an artifact report";
      "wrong magic", report ~magic:"HTST\007\001" [], "not an artifact report";
      "wrong structure kind", report ~magic:"HBLD\006\001" [], "not an artifact report";
      "unknown version", report ~magic:"HBLD\007\255" [], "unknown artifact report version 255";
      "truncated string", header ^ u32 3 ^ "ab", "truncated";
      "truncated list count", header ^ str "consumer" ^ "\001\000\000", "truncated";
      "impossible list count", header ^ str "consumer" ^ "\255\255\255\255", "truncated";
      "impossible target count precedes invalid label",
      (let invalid_target = target "!" [] in
       header ^ str "consumer" ^ u32 (String.length invalid_target + 1) ^ invalid_target),
      "truncated";
      "truncated reference", String.sub simple 0 (String.length simple - 5), "truncated";
      "truncated requirement path", one [artifact "log" ~requirements:["\002" ^ str "x" ^ u32 3 ^ "/"]],
      "truncated";
      "invalid consumer UTF-8 before invalid name", report ~consumer:"\xff" [], "invalid UTF-8";
      "invalid consumer name", report ~consumer:"9kit" [], "invalid consumer";
      "empty target list", report [], "no target";
      "invalid label without separator", report [target "kit" []], "invalid label";
      "invalid label with extra separator", report [target "kit:a:x" []], "invalid label";
      "invalid target part", report [target "kit:A" []], "invalid label";
      "target order", report [target "kit:z" []; target "kit:a" []], "targets are not in canonical order";
      "duplicate target", report [target "kit:a" []; target "kit:a" []], "targets are not in canonical order";
      "unknown producer tag", report [target ~producer:"\254" "kit:a" []], "unknown producer tag 254";
      "invalid toolchain", report [target ~producer:(toolchain "not.a.name" "x") "kit:a" []],
      "invalid toolchain name";
      "empty platform", report [target ~producer:(toolchain "ocaml" "") "kit:a" []], "invalid platform";
      "invalid platform byte", report [target ~producer:(toolchain "ocaml" "x/64") "kit:a" []], "invalid platform";
      "empty output name", one [artifact ""], "invalid output name";
      "dot output name", one [artifact "."], "invalid output name";
      "parent output name", one [artifact ".."], "invalid output name";
      "slash in output name", one [artifact "a/b"], "invalid output name";
      "NUL in output name", one [artifact "a\000b"], "invalid output name";
      "invalid output name UTF-8", one [artifact "\xf4\x90\x80\x80"], "invalid UTF-8";
      "output order", one [artifact "é"; artifact "z"], "artifacts of producer:app are not in canonical order";
      "duplicate output", one [artifact "log"; artifact "log"], "artifacts of producer:app are not in canonical order";
      "unknown kind tag", one [artifact "log" ~kind:"\000"], "unknown kind tag 0";
      "invalid kind owner UTF-8", one [artifact "log" ~kind:(specific "\xed\xa0\x80" "data")], "invalid UTF-8";
      "invalid kind name UTF-8", one [artifact "log" ~kind:(specific "owner" "\xc2")], "invalid UTF-8";
      "invalid role UTF-8", one [artifact "log" ~role:"\xff"], "invalid UTF-8";
      "unknown ABI tag", one [artifact "log" ~abi:"\003"], "unknown abi tag 3";
      "invalid ABI UTF-8", one [artifact "log" ~abi:(abi "\xc0\x80")], "invalid UTF-8";
      "invalid executable flag", one [artifact "log" ~executable:2], "invalid executable flag";
      "invalid reference kind", one [artifact "log" ~reference:("\003" ^ size ^ "\001" ^ digest)],
      "invalid reference";
      "invalid reference algorithm", one [artifact "log" ~reference:("\001" ^ size ^ "\000" ^ digest)],
      "invalid reference";
      "oversized reference",
      one [artifact "log" ~reference:("\001\000\000\000\000\000\000\000\064\001" ^ digest)],
      "number too large";
      "unknown requirement tag", one [artifact "log" ~requirements:["\000"]], "unknown requirement tag 0";
      "invalid beside name UTF-8", one [artifact "log" ~requirements:[beside "\xff"]], "invalid UTF-8";
      "invalid capability path UTF-8", one [artifact "log" ~requirements:[capability "x" "/\x80"]], "invalid UTF-8";
      "beside itself", one [artifact "log" ~requirements:[beside "log"]], "invalid requirements of log of producer:app";
      "beside missing despite other target", report [
        target "producer:app" [artifact "log" ~requirements:[beside "sibling"]];
        target "producer:other" [artifact "sibling"]
      ], "invalid requirements of log of producer:app";
      "first missing beside", one [
        artifact "a" ~requirements:[beside "x"]; artifact "b" ~requirements:[beside "y"]
      ], "invalid requirements of a of producer:app";
      "capability name", one [artifact "log" ~requirements:[capability "x_y" "/a"]],
      "invalid requirements of log of producer:app";
      "beside must precede capability", one [
        artifact "log" ~requirements:[capability "x" "/a"; beside "sibling"]; artifact "sibling"
      ], "invalid requirements of log of producer:app";
      "beside names decrease", one [
        artifact "log" ~requirements:[beside "z"; beside "y"]; artifact "y"; artifact "z"
      ], "invalid requirements of log of producer:app";
      "duplicate beside", one [
        artifact "log" ~requirements:[beside "sibling"; beside "sibling"]; artifact "sibling"
      ], "invalid requirements of log of producer:app";
      "capability names decrease", one [artifact "log" ~requirements:[capability "y" "/a"; capability "x" "/b"]],
      "invalid requirements of log of producer:app";
      "capability paths decrease", one [artifact "log" ~requirements:[capability "x" "/b"; capability "x" "/a"]],
      "invalid requirements of log of producer:app";
      "duplicate capability", one [artifact "log" ~requirements:[capability "x" "/a"; capability "x" "/a"]],
      "invalid requirements of log of producer:app";
      "trailing bytes", simple ^ "\000", "trailing bytes";
    ];
  List.iter (fun path ->
    test (Printf.sprintf "invalid capability path %S" path) (fun () ->
      refuses "invalid requirements of log of producer:app"
        (decode (one [artifact "log" ~requirements:[capability "x" path]]))))
    ["a"; "/"; "/a/"; "/a//b"; "/./a"; "/a/../b"; "/a\000b"];
  finish ()
