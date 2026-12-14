type t = Library | Staticlib | Binary | Test

let tag = function Library -> 1 | Staticlib -> 2 | Binary -> 3 | Test -> 4
let command = function Library -> "rlib" | Staticlib -> "staticlib" | Binary -> "bin" | Test -> "test"

let links consumer producer =
  match consumer, producer with
  | (Staticlib | Binary | Test), Library
  | (Binary | Test), Staticlib -> true
  | _ -> false

let outputs rule ~crate ~binary =
  match rule, binary with
  | Library, None -> ["lib" ^ crate ^ ".rlib"]
  | Staticlib, None -> ["lib" ^ crate ^ ".a"]
  | Binary, Some file -> [file]
  | Test, None -> ["stderr"; "stdout"]
  | _ -> invalid_arg "only rust-binary declares an output name"
