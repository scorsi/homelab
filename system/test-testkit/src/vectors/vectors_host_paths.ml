(* The vectors of the host paths (test-runner/docs/formats.md, "Host paths"): first what each
   one is made of, then the code that encodes it. *)

open Vectors_layout

(* The fixtures. *)

type path =
  | Path of string
  | Long of string * int
      (* a path of that many bytes, its first component starting with the string and each
         component of at most 255 bytes *)

type file =
  | Paths of path list
  | Of_length of int
      (* a file of that many bytes: 255 paths of 4,095 bytes, "000" to "254", then "255" *)
  | Bytes of string

type vector =
  | Accepted of file
  | Refused of file * string  (* the message of the table of "Host paths" *)

let paths names = Paths (List.map (fun name -> Path name) names)
let header_and_path digits = Bytes ("test-host-paths " ^ digits ^ "\n/a\x00")
let not_a_list = "not a list of host paths"
let not_absolute_1 = "path 1 is not an absolute path"
let unknown digits = Refused (header_and_path digits, "unknown host paths version " ^ digits)

let vectors =
  [ "none", Accepted (paths []);
    "one", Accepted (paths ["/a"]);
    "several", Accepted (paths ["/A"; "/a"; "/a\nb"; "/a/b"; "/\xff"]);
    "component-255-bytes", Accepted (paths ["/" ^ String.make 255 'x']);
    "path-4094-bytes", Accepted (Paths [Long ("a", 4094)]);
    "path-4095-bytes", Accepted (Paths [Long ("a", 4095)]);
    "1048575-bytes", Accepted (Of_length 1048575);
    "1048576-bytes", Accepted (Of_length 1048576);

    "1048577-bytes", Refused (Of_length 1048577, "longer than 1048576 bytes");
    "empty", Refused (Bytes "", not_a_list);
    "magic-byte", Refused (Bytes "?est-host-paths 1\n/a\x00", not_a_list);
    "magic-space", Refused (Bytes "test-host-paths\t1\n/a\x00", not_a_list);
    "magic-crlf", Refused (Bytes "test-host-paths 1\r\n/a\x00", not_a_list);
    "magic-leading-zero", Refused (header_and_path "01", not_a_list);
    "unknown-version", unknown "2";
    "unknown-version-above-number-bound", unknown "4611686018427387904";
    "unknown-version-many-digits", unknown (String.make 64 '9');
    "without-final-nul", Refused (Bytes "test-host-paths 1\n/a", "truncated");
    "empty-path", Refused (paths [""], not_absolute_1);
    "root", Refused (paths ["/"], not_absolute_1);
    "relative", Refused (paths ["a"], not_absolute_1);
    "final-slash", Refused (paths ["/a/"], not_absolute_1);
    "empty-component", Refused (paths ["//a"], not_absolute_1);
    "dot", Refused (paths ["/."], not_absolute_1);
    "dot-dot", Refused (paths ["/.."], not_absolute_1);
    "component-256-bytes", Refused (paths ["/" ^ String.make 256 'x'], not_absolute_1);
    "path-4096-bytes", Refused (Paths [Long ("a", 4096)], not_absolute_1);
    "empty-path-after-path", Refused (paths ["/a"; ""], "path 2 is not an absolute path");
    (* Every path is judged as one before any order is. *)
    "invalid-later-path-before-order",
    Refused (paths ["/b"; "/a"; "c"], "path 3 is not an absolute path");
    "repeated-path", Refused (paths ["/a"; "/a"], "path 2 is out of order");
    "descending-path", Refused (paths ["/b"; "/a"], "path 2 is out of order") ]

(* The encoding. *)

let header = "test-host-paths 1\n"
let encode paths = header ^ String.concat "" (List.map (fun path -> path ^ "\x00") paths)

let long_path first length =
  let buffer = Buffer.create length in
  Buffer.add_string buffer ("/" ^ first ^ String.make (255 - String.length first) 'x');
  while Buffer.length buffer + 256 < length do
    Buffer.add_string buffer ("/" ^ String.make 255 'x')
  done;
  Buffer.add_string buffer ("/" ^ String.make (length - Buffer.length buffer - 1) 'x');
  Buffer.contents buffer

let expand = function
  | Path path -> path
  | Long (first, length) -> long_path first length

(* The paths of a file that is a list of them, and its bytes. *)
let contents = function
  | Paths paths ->
      let paths = List.map expand paths in
      paths, encode paths
  | Of_length length ->
      let full = List.init 255 (fun i -> long_path (Printf.sprintf "%03d" i) 4095) in
      let last = long_path "255" (length - String.length (encode full) - 1) in
      let paths = full @ [last] in
      paths, encode paths
  | Bytes bytes -> [], bytes

let accepted () =
  List.filter_map (function
    | name, Accepted file ->
        let paths, bytes = contents file in
        Some (name, [hex bytes; string_of_int (List.length paths)])
    | _, Refused _ -> None) vectors

let refused () =
  List.filter_map (function
    | name, Refused (file, message) ->
        Some (Vectors_layout.refused (name, snd (contents file), message))
    | _, Accepted _ -> None) vectors
