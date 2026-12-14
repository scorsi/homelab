exception Error of int * string
let () = Callback.register_exception "build-engine.store" (Error (0, ""))

type store

(* Returns the complete digest, or raises Error. *)
external blake3 : string -> string = "be_store_blake3"
external hash_file : string -> string = "be_store_hash_file"
external open_store : string -> store = "be_store_open"
external close_store : store -> unit = "be_store_close"
external put_file : store -> string -> string = "be_store_put"
external contains : store -> string -> bool = "be_store_contains"
external materialize : store -> string -> string -> bool -> unit = "be_store_materialize"

let with_store path use =
  let store = open_store path in
  Fun.protect ~finally:(fun () -> close_store store) (fun () -> use store)

let call fn =
  try fn () with Error (status, msg) ->
    Common.fail (if status = 3 then "store-corrupt" else "execution") "%s" msg
