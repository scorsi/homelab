type t = string

let of_canonical ~blake3 bytes =
  Blake3_digest.wire (blake3 ("homelab-build-engine-action-key\000" ^ bytes))

let wire_size = Blake3_digest.wire_size
let wire key = key
let hex = Common.hex
