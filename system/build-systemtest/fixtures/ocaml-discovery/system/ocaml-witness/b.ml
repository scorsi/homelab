module Local = Peer
module Lift (M : sig val x : int end) = struct
  let y = M.x
end
module Applied = Lift (Local)
let x = let open A in adjust x + Applied.y
