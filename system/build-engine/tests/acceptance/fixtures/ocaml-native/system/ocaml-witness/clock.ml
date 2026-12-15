type t = Types.t
let value () = if Unix.getpid () > 0 then Types.answer else 0
