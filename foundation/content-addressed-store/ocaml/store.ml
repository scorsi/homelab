exception Error of int * string
let () = Callback.register_exception "build-engine.store" (Error (0, ""))

(* Raised by a stub after it has put the store's error object in the slot of the call: see
   [guard]. It never leaves this module. *)
exception Failure_in_slot
let () = Callback.register_exception "build-engine.store-failure" Failure_in_slot

let err_invalid = 1
let err_io = 2
let err_corrupt = 3
let err_exists = 4
let err_memory = 5
let err_missing = 6

type store

(* Slots for what the store allocates: an error object, a byte buffer, a tree. A slot starts
   empty, only a stub fills it, and its release empties it: see [guard], [with_buffers] and
   [read_tree]. *)
type failure
type buffer
type listing

type entry =
  | File of Cas_ref.blob
  | Executable of Cas_ref.blob
  | Directory of Cas_ref.tree
  | Symlink of string

external failure_empty : unit -> failure = "be_store_slot"
external failure_code : failure -> int = "be_store_error_code"
external failure_message : failure -> string = "be_store_error_message"
external failure_release : failure -> unit = "be_store_error_free"
external buffer_empty : unit -> buffer = "be_store_slot"
external buffer_contents : buffer -> string = "be_store_bytes_contents"
external buffer_release : buffer -> unit = "be_store_bytes_free"

external listing_empty : unit -> listing = "be_store_slot"
(* The entries as [put_tree_wire] takes them, or with the type tag -1 when the store's entry has
   not the fields of its type. *)
external listing_entries : listing -> (string * int * string) array = "be_store_tree_entries"
external listing_release : listing -> unit = "be_store_tree_free"

external blake3_wire : string -> failure -> string = "be_store_blake3"
external hash_file_wire : string -> failure -> string = "be_store_hash_file"
external create_wire : string -> int32 -> string -> string -> failure -> unit = "be_store_create"
external open_store : string -> failure -> store = "be_store_open"
external close_store : store -> unit = "be_store_close"
external put_file_wire : store -> string -> failure -> string = "be_store_put"
external contains_wire : store -> string -> failure -> bool = "be_store_contains"
external materialize_wire : store -> string -> string -> bool -> failure -> unit
  = "be_store_materialize"
(* An entry is its name, its type tag and its reference or, for a symlink, its target. *)
external put_tree_wire : store -> (string * int * string) array -> failure -> string
  = "be_store_put_tree"
external put_node_wire : store -> string -> string -> failure -> string = "be_store_put_node"
external read_node_wire : store -> string -> buffer -> buffer -> failure -> unit
  = "be_store_read_node"
external read_tree_wire : store -> string -> listing -> failure -> unit = "be_store_read_tree"
external closure_wire : store -> string -> buffer -> failure -> unit = "be_store_closure"
external materialize_tree_wire : store -> string -> string -> bool -> failure -> unit
  = "be_store_materialize_tree"

(* Every call that can fail in the store goes through here. The slot exists before the call
   and is emptied on every way out, so the error object is released whether or not the
   exception could be built. The message is copied whole, straight from the error object: if
   that string cannot be allocated, [Out_of_memory] leaves instead of [Error]. *)
let guard call =
  let slot = failure_empty () in
  Fun.protect ~finally:(fun () -> failure_release slot) (fun () ->
      try call slot with Failure_in_slot ->
        raise (Error (failure_code slot, failure_message slot)))

(* The slots exist before the store is called and are emptied on every way out, so a buffer
   of the store is released whether or not its copy could be made. [use] returns OCaml strings
   only: decoding happens afterwards. *)
let with_buffers count use =
  let buffers = Array.init count (fun _ -> buffer_empty ()) in
  Fun.protect ~finally:(fun () -> Array.iter buffer_release buffers) (fun () -> use buffers)

let invalid what = raise (Error (err_invalid, "invalid " ^ what ^ " returned by store"))

let blob bytes =
  match Cas_ref.blob_of_wire bytes with
  | Some reference -> reference
  | None -> invalid "blob reference"

let tree bytes =
  match Cas_ref.any_of_wire bytes with
  | Some (Cas_ref.Tree reference) -> reference
  | _ -> invalid "tree reference"

let node bytes =
  match Cas_ref.any_of_wire bytes with
  | Some (Cas_ref.Node reference) -> reference
  | _ -> invalid "node reference"

let references bytes =
  let size = Cas_ref.wire_size in
  if String.length bytes mod size <> 0 then invalid "reference list";
  List.init (String.length bytes / size) (fun i ->
      match Cas_ref.any_of_wire (String.sub bytes (i * size) size) with
      | Some reference -> reference
      | None -> invalid "reference")

let create path ~layout_version ~algorithm ~encoding =
  guard (create_wire path layout_version algorithm encoding)

let blake3 bytes =
  match Blake3_digest.of_wire (guard (blake3_wire bytes)) with
  | Some digest -> digest
  | None -> invalid "BLAKE3 digest"

let hash_file path = blob (guard (hash_file_wire path))

(* A blob is its raw bytes: its reference has their length and their digest. *)
let hash_bytes bytes =
  match Cas_ref.of_blake3 ~size:(Int64.of_int (String.length bytes)) (Blake3_digest.wire (blake3 bytes)) with
  | Some reference -> reference
  | None -> invalid "BLAKE3 digest"
let put_file store path = blob (guard (put_file_wire store path))
let contains store reference = guard (contains_wire store (Cas_ref.wire reference))
let materialize store reference path executable =
  guard (materialize_wire store (Cas_ref.wire reference) path executable)

let put_tree store entries =
  let describe (name, entry) =
    match entry with
    | File reference -> name, 0, Cas_ref.wire reference
    | Executable reference -> name, 1, Cas_ref.wire reference
    | Directory reference -> name, 2, Cas_ref.any_wire (Cas_ref.Tree reference)
    | Symlink target -> name, 3, target
  in
  tree (guard (put_tree_wire store (Array.of_list (List.map describe entries))))

let put_node store ~refs ~payload =
  node (guard (put_node_wire store (String.concat "" (List.map Cas_ref.any_wire refs)) payload))

let read_node store reference =
  let refs, payload =
    with_buffers 2 (fun buffers ->
        guard (read_node_wire store (Cas_ref.any_wire (Cas_ref.Node reference)) buffers.(0) buffers.(1));
        buffer_contents buffers.(0), buffer_contents buffers.(1))
  in
  references refs, payload

(* As in [with_buffers], the slot exists before the call and is emptied on every way out, and
   only the copy happens while the store's tree is owned. *)
let read_tree store reference =
  let listing = listing_empty () in
  let copied =
    Fun.protect ~finally:(fun () -> listing_release listing) (fun () ->
        guard (read_tree_wire store (Cas_ref.any_wire (Cas_ref.Tree reference)) listing);
        listing_entries listing)
  in
  let entry (name, tag, data) =
    match tag with
    | 3 -> name, Symlink data
    | _ ->
        (match tag, Cas_ref.any_of_wire data with
         | 0, Some (Cas_ref.Blob reference) -> name, File reference
         | 1, Some (Cas_ref.Blob reference) -> name, Executable reference
         | 2, Some (Cas_ref.Tree reference) -> name, Directory reference
         | _ -> invalid "tree entry")
  in
  Array.fold_right (fun copy rest -> entry copy :: rest) copied []

let closure store root =
  references (with_buffers 1 (fun buffers ->
      guard (closure_wire store (Cas_ref.any_wire root) buffers.(0));
      buffer_contents buffers.(0)))

let materialize_tree store reference dest ~writable =
  guard (materialize_tree_wire store (Cas_ref.any_wire (Cas_ref.Tree reference)) dest writable)

let with_store path use =
  let store = guard (open_store path) in
  Fun.protect ~finally:(fun () -> close_store store) (fun () -> use store)
