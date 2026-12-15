external abi : unit -> int = "witness_abi"
external header_abi : unit -> int = "witness_header_abi"

let () =
  let expected = In_channel.with_open_text "expected.txt" (fun input -> int_of_string (input_line input)) in
  assert (abi () = expected + 1 && header_abi () = expected && Bridge.number () = 42);
  print_endline "OCaml and C ABI agree";
  prerr_endline "checked the declared runtime input"
