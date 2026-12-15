let number () = Clock.value () + 0
external abi : unit -> int = "witness_abi"
external header_abi : unit -> int = "witness_header_abi"
