exception Error of int * string
let () = Callback.register_exception "build-engine.store" (Error (0, ""))

type store

(* Returns the complete digest, or raises Error. *)
external blake3 : string -> string = "be_store_blake3"
external hash_file_wire : string -> string = "be_store_hash_file"
external open_store : string -> store = "be_store_open"
external close_store : store -> unit = "be_store_close"
external put_file_wire : store -> string -> string = "be_store_put"
external contains_wire : store -> string -> bool = "be_store_contains"
external materialize_wire : store -> string -> string -> bool -> unit = "be_store_materialize"

let blob bytes =
  match Cas_ref.blob_of_wire bytes with
  | Some reference -> reference
  | None -> raise (Error (1, "invalid blob reference returned by store"))

let hash_file path = blob (hash_file_wire path)
let put_file store path = blob (put_file_wire store path)
let contains store reference = contains_wire store (Cas_ref.wire reference)
let materialize store reference path executable =
  materialize_wire store (Cas_ref.wire reference) path executable

let with_store path use =
  let store = open_store path in
  Fun.protect ~finally:(fun () -> close_store store) (fun () -> use store)

let call fn =
  try fn () with Error (status, msg) ->
    Common.fail (if status = 3 then "store-corrupt" else "execution") "%s" msg
