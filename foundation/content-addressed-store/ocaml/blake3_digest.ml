type t = string

let wire_size = 32
let of_wire bytes = if String.length bytes = wire_size then Some bytes else None
let wire digest = digest
