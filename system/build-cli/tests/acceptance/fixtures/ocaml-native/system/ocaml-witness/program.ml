external abi : unit -> int = "witness_abi"
external header_abi : unit -> int = "witness_header_abi"

let () = Printf.printf "ABI %d (header %d); clock %d\n" (abi ()) (header_abi ()) (Bridge.number ())
