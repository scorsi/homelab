type t = Library | Staticlib | Binary | Test

let tag = function Library -> 1 | Staticlib -> 2 | Binary -> 3 | Test -> 4
let of_tag = function 1 -> Library | 2 -> Staticlib | 3 -> Binary | 4 -> Test | _ -> invalid_arg "Rust rule tag"

let bindings = ["rust-library", Library; "rust-staticlib", Staticlib; "rust-binary", Binary; "rust-test", Test]
let command = function Library -> "rlib" | Staticlib -> "staticlib" | Binary -> "bin" | Test -> "test"

let links consumer producer =
  match consumer, producer with
  | (Staticlib | Binary | Test), Library
  | (Binary | Test), Staticlib -> true
  | _ -> false

let crate_name s =
  let first = function 'a' .. 'z' | '_' -> true | _ -> false in
  s <> "" && String.length s <= 64 && first s.[0] &&
  String.for_all (function '0' .. '9' -> true | c -> first c) s

let edition s = List.mem s ["2015"; "2018"; "2021"; "2024"]
let optimize s = List.mem s ["0"; "1"; "2"; "3"; "s"; "z"]

let flag s = List.mem s [
    "-Cdebuginfo=0"; "-Cdebuginfo=1"; "-Cdebuginfo=2";
    "-Cpanic=abort"; "-Cpanic=unwind";
    "-Cdebug-assertions=on"; "-Cdebug-assertions=off";
    "-Coverflow-checks=on"; "-Coverflow-checks=off";
    "-Crelocation-model=pic"; "-Ccodegen-units=1";
  ]

let outputs rule ~crate ~binary =
  match rule, binary with
  | Library, None -> ["lib" ^ crate ^ ".rlib"]
  | Staticlib, None -> ["lib" ^ crate ^ ".a"]
  | Binary, Some file -> [file]
  | Test, None -> ["stderr"; "stdout"]
  | _ -> invalid_arg "only rust-binary declares an output name"
