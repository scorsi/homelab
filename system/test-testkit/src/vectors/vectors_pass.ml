(* The vectors of the pass entry (test-engine/docs/reuse.md, "Pass entry"): first what each one
   is made of, then the code that encodes it. The references and the runs are those of the
   table of Vectors_key. *)

open Vectors_layout

(* The fixtures. *)

type content =
  | Reference of Vectors_key.reference
  | Blob of string  (* the reference of a real blob of these bytes, for a publication *)

type key =
  | Of_run of Vectors_key.run
  | Repeated of int  (* 32 times this byte *)

type entry = { key : key; files : (string * content) list }

type source =
  | Entry of entry
  | Changed of change * entry  (* the entry changed, its checksum included *)
  | Resealed of change * entry  (* what precedes the checksum changed, then summed again *)
  | Last_flipped of entry  (* the last bit of the checksum *)
  | Checksum_zeroed of entry
  | Bytes of string

type vector =
  | Accepted of entry
  | Refused of source * string  (* the message of the table of "Pass entry" *)

let stderr_file = "stderr", Reference Vectors_key.data
let stdout_file = "stdout", Reference Vectors_key.runner

let without_statement = { key = Of_run Vectors_key.minimal; files = [stderr_file; stdout_file] }

let publication result =
  { key = Repeated 0x11;
    files =
      [ "result", Blob result; "statement", Blob "test-statement 1\nclass pass\n";
        "stderr", Blob ""; "stdout", Blob "ok\n" ] }

(* The entry without a statement, with its standard output replaced, or with other files. *)
let second name content = { without_statement with files = [stderr_file; name, content] }
let files files = { without_statement with files }

let malformed_name = files ["\x80", Reference Vectors_key.data]
let not_an_entry = "not a pass entry"

let vectors =
  [ "publication", Accepted (publication "\x00\xffpayload");
    "publication-before-replacement", Accepted (publication "previous\n");
    "with-statement",
    Accepted
      { key = Of_run Vectors_key.scenario;
        files =
          [ "log", Reference Vectors_key.data; "report", Reference Vectors_key.changed;
            "statement", Reference Vectors_key.runner; stderr_file; stdout_file ] };
    "without-statement", Accepted without_statement;

    "short-magic", Refused (Bytes "HTS", "truncated");
    "wrong-magic-only", Refused (Bytes "XXXX", not_an_entry);
    "short-header", Refused (Changed (Take 5, without_statement), "truncated");
    "short-key", Refused (Changed (Take 37, without_statement), "truncated");
    "short-reference", Refused (Resealed (Cut 1, without_statement), "truncated");
    "short-checksum", Refused (Changed (Cut 1, without_statement), "truncated");
    "wrong-magic", Refused (Resealed (Overwrite (0, "?"), without_statement), not_an_entry);
    "wrong-kind", Refused (Resealed (Overwrite (4, "\x01"), without_statement), not_an_entry);
    "wrong-version",
    Refused
      (Resealed (Overwrite (5, "\xff"), without_statement), "unknown pass entry version 255");
    "checksum", Refused (Last_flipped without_statement, "checksum mismatch");
    "file-kind",
    Refused (Entry (second "stdout" (Reference Vectors_key.node_a)), not_an_entry);
    "file-size-too-large",
    Refused
      (Entry
         { key = Repeated 0x11;
           files =
             [stderr_file; "stdout", Reference (Vectors_key.blob_of too_large 0x12)] },
       not_an_entry);
    "file-algorithm",
    Refused
      (Entry (second "stdout" (Reference { Vectors_key.runner with algorithm = 2 })),
       not_an_entry);
    "file-utf8", Refused (Entry malformed_name, not_an_entry);
    "file-order", Refused (Entry (files [stdout_file; stderr_file]), not_an_entry);
    "file-duplicate", Refused (Entry (files [stderr_file; stderr_file]), not_an_entry);
    "checksum-before-malformed-name",
    Refused (Checksum_zeroed malformed_name, "checksum mismatch");
    "trailing", Refused (Changed (Append "\x00", without_statement), "trailing bytes") ]

(* The encoding. As for the run key, nothing is validated or sorted. [digest] is BLAKE3. *)

let key_of digest = function
  | Of_run run -> Vectors_key.(key digest (encode run))
  | Repeated byte -> repeated byte

let encode_file digest (name, content) =
  bstr name
  ^ match content with
    | Reference reference -> Vectors_key.encode_reference reference
    | Blob bytes ->
        let size = Int64.of_int (String.length bytes) in
        reference ~kind:blob ~size ~algorithm:blake3 (digest bytes)

(* All of an entry but its checksum. *)
let body digest { key; files } =
  "HTST" ^ u8 2 ^ u8 1 ^ key_of digest key ^ list (List.map (encode_file digest) files)

let seal digest bytes = bytes ^ digest bytes
let encode digest entry = seal digest (body digest entry)

let bytes_of digest = function
  | Entry entry -> encode digest entry
  | Changed (edit, entry) -> change edit (encode digest entry)
  | Resealed (edit, entry) -> seal digest (change edit (body digest entry))
  | Last_flipped entry ->
      let bytes = encode digest entry in
      let at = String.length bytes - 1 in
      change (Overwrite (at, u8 (Char.code bytes.[at] lxor 1))) bytes
  | Checksum_zeroed entry -> body digest entry ^ repeated 0
  | Bytes bytes -> bytes

let accepted digest =
  List.filter_map (function
    | name, Accepted entry ->
        Some
          (name,
           [ hex (encode digest entry); hex (key_of digest entry.key);
             string_of_int (List.length entry.files) ])
    | _, Refused _ -> None) vectors

let refused digest =
  List.filter_map (function
    | name, Refused (source, message) ->
        Some (Vectors_layout.refused (name, bytes_of digest source, message))
    | _, Accepted _ -> None) vectors
