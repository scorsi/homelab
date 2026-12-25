(* The vectors of the host paths (test-runner/docs/formats.md, "Host paths"). *)

open Vectors_layout

let header = "test-host-paths 1\n"
let encode paths = header ^ String.concat "" (List.map (fun path -> path ^ "\x00") paths)

let bound = 1048576

(* A path of [length] bytes whose first component starts with [first], each component of at
   most 255 bytes. *)
let long_path first length =
  let buffer = Buffer.create length in
  Buffer.add_string buffer ("/" ^ first ^ String.make (255 - String.length first) 'x');
  while Buffer.length buffer + 256 < length do
    Buffer.add_string buffer ("/" ^ String.make 255 'x')
  done;
  Buffer.add_string buffer ("/" ^ String.make (length - Buffer.length buffer - 1) 'x');
  Buffer.contents buffer

(* 255 paths of the longest length, then one that brings the file to the bound less [short]. *)
let filling short =
  let paths = List.init 255 (fun i -> long_path (Printf.sprintf "%03d" i) 4095) in
  let last = bound - String.length (encode paths) - 1 - short in
  paths @ [long_path "255" last]

let accepted () =
  List.map (fun (name, paths) ->
    (name, [hex (encode paths); string_of_int (List.length paths)]))
    [ "none", [];
      "one", ["/a"];
      "several", ["/A"; "/a"; "/a\nb"; "/a/b"; "/\xff"];
      "component-255-bytes", ["/" ^ String.make 255 'x'];
      "path-4094-bytes", [long_path "a" 4094];
      "path-4095-bytes", [long_path "a" 4095];
      "1048575-bytes", filling 1;
      "1048576-bytes", filling 0 ]

(* The messages are those of the table of "Host paths", in the order of its checks. *)
let refused () =
  let one = encode ["/a"] in
  let version digits = "test-host-paths " ^ digits ^ "\n/a\x00" in
  let unknown digits = version digits, "unknown host paths version " ^ digits in
  let not_a_list = "not a list of host paths" in
  let not_absolute n = Printf.sprintf "path %d is not an absolute path" n in
  let out_of_order n = Printf.sprintf "path %d is out of order" n in
  let single (name, path) = name, encode [path], not_absolute 1 in
  let too_long = cut 1 (encode (filling 0)) ^ "x\x00" in
  List.map Vectors_layout.refused
    ([ "1048577-bytes", too_long, "longer than 1048576 bytes";
       "empty", "", not_a_list;
       "magic-byte", overwrite 0 "?" one, not_a_list;
       "magic-space", version "1" |> overwrite (String.length "test-host-paths") "\t", not_a_list;
       "magic-crlf", "test-host-paths 1\r\n/a\x00", not_a_list;
       "magic-leading-zero", version "01", not_a_list ]
     @ List.map (fun (name, digits) -> let bytes, message = unknown digits in name, bytes, message)
         [ "unknown-version", "2";
           "unknown-version-above-number-bound", Int64.to_string too_large;
           "unknown-version-many-digits", String.make 64 '9' ]
     @ [ "without-final-nul", cut 1 one, "truncated" ]
     @ List.map single
         [ "empty-path", "";
           "root", "/";
           "relative", "a";
           "final-slash", "/a/";
           "empty-component", "//a";
           "dot", "/.";
           "dot-dot", "/..";
           "component-256-bytes", "/" ^ String.make 256 'x';
           "path-4096-bytes", long_path "a" 4096 ]
     @ [ "empty-path-after-path", encode ["/a"; ""], not_absolute 2;
         (* Every path is judged as one before any order is. *)
         "invalid-later-path-before-order", encode ["/b"; "/a"; "c"], not_absolute 3;
         "repeated-path", encode ["/a"; "/a"], out_of_order 2;
         "descending-path", encode ["/b"; "/a"], out_of_order 2 ])
