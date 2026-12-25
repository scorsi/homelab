(* The vectors of the pass entry (test-engine/docs/reuse.md, "Pass entry"). As for the run key,
   nothing is validated or sorted here. *)

open Vectors_layout

let file name reference = bstr name ^ reference

(* The bytes followed by their checksum. *)
let seal digest bytes = bytes ^ digest bytes

let entry digest key files = seal digest ("HTST" ^ u8 2 ^ u8 1 ^ key ^ list files)

let publication_key = repeated 0x11

let stderr_file = file "stderr" Vectors_key.data
let stdout_file = file "stdout" Vectors_key.runner

let minimal_key digest = Vectors_key.(key digest (encode minimal))

let without_statement digest = entry digest (minimal_key digest) [stderr_file; stdout_file]

(* An entry whose references are those of real blobs, for a publication. *)
let publication digest result =
  let blob_file (name, content) =
    let size = Int64.of_int (String.length content) in
    file name (reference ~kind:blob ~size ~algorithm:blake3 (digest content))
  in
  entry digest publication_key
    (List.map blob_file
       [ "result", result; "statement", "test-statement 1\nclass pass\n"; "stderr", "";
         "stdout", "ok\n" ])

let accepted digest =
  let scenario_key = Vectors_key.(key digest (encode scenario)) in
  let with_statement =
    entry digest scenario_key
      [ file "log" Vectors_key.data; file "report" Vectors_key.changed;
        file "statement" Vectors_key.runner; stderr_file; stdout_file ]
  in
  List.map (fun (name, bytes, key, count) -> (name, [hex bytes; hex key; string_of_int count]))
    [ "publication", publication digest "\x00\xffpayload", publication_key, 4;
      "publication-before-replacement", publication digest "previous\n", publication_key, 4;
      "with-statement", with_statement, scenario_key, 5;
      "without-statement", without_statement digest, minimal_key digest, 2 ]

(* The messages are those of the table of "Pass entry", in the order of its checks. *)
let refused digest =
  let minimal_key = minimal_key digest in
  let plain = without_statement digest in
  let body = cut 32 plain in
  let sealed = seal digest in
  let entry = entry digest in
  let second name reference = entry minimal_key [stderr_file; file name reference] in
  let malformed_name = entry minimal_key [file "\x80" Vectors_key.data] in
  let last = Char.code plain.[String.length plain - 1] in
  List.map Vectors_layout.refused
    [ "short-magic", "HTS", "truncated";
      "wrong-magic-only", "XXXX", "not a pass entry";
      "short-header", take 5 plain, "truncated";
      "short-key", take 37 plain, "truncated";
      "short-reference", sealed (cut 1 body), "truncated";
      "short-checksum", cut 1 plain, "truncated";
      "wrong-magic", sealed (overwrite 0 "?" body), "not a pass entry";
      "wrong-kind", sealed (overwrite 4 (u8 1) body), "not a pass entry";
      "wrong-version", sealed (overwrite 5 (u8 255) body), "unknown pass entry version 255";
      "checksum", cut 1 plain ^ u8 (last lxor 1), "checksum mismatch";
      "file-kind", second "stdout" Vectors_key.node_a, "not a pass entry";
      "file-size-too-large",
      entry publication_key
        [stderr_file; file "stdout" (Vectors_key.blob_of too_large 0x12)],
      "not a pass entry";
      "file-algorithm",
      second "stdout" (Vectors_key.blob_of ~algorithm:2 Vectors_key.runner_size 0x12),
      "not a pass entry";
      "file-utf8", malformed_name, "not a pass entry";
      "file-order", entry minimal_key [stdout_file; stderr_file], "not a pass entry";
      "file-duplicate", entry minimal_key [stderr_file; stderr_file], "not a pass entry";
      "checksum-before-malformed-name", cut 32 malformed_name ^ repeated 0, "checksum mismatch";
      "trailing", plain ^ "\x00", "trailing bytes" ]
