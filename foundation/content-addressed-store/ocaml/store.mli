(** Binding of the content-addressed store's C ABI, version 5 ([hlab-cas.h]).

    Ownership: the binding releases every object that the store allocates for a call, error
    objects, byte buffers and trees alike, and every temporary of its own, before the function
    returns or raises. This holds on success, on every error of the store, and when building the
    OCaml result raises. Only the handle of {!with_store} outlives a call. *)

type store

(** [Error (code, message)]: an operation of the store failed. [code] is a status of the C ABI,
    one of the six values below. [message] is the store's complete message, whatever its
    length: for {!materialize_tree}, the path that ends it is never cut. If the message cannot
    be allocated, [Out_of_memory] is raised in place of this exception, and the store's error
    object is released as on every other path.

    The binding raises this exception itself, with {!err_invalid}, in two cases: the linked
    library does not have the ABI version of the header, and the store returns bytes that are
    not a valid digest, reference of the expected kind or entry of a tree. It never raises it
    for its own allocations: when one of them fails, [Out_of_memory] is raised.

    The version is checked by every function that takes no handle ({!create}, {!with_store},
    {!blake3}, {!hash_file}, {!hash_bytes}), before any other call of the store: the version
    that the linked library answers must equal the [HLAB_CAS_ABI_VERSION] of the header that the
    binding was compiled with, 5. The message is
    [store ABI version mismatch: expected E, got G], both in decimal. A handle exists only once
    that check has passed. *)
exception Error of int * string

(** [HLAB_CAS_ERR_INVALID], 1: a rejected argument or an unsupported creation configuration. *)
val err_invalid : int

(** [HLAB_CAS_ERR_IO], 2: a filesystem failure, an incomplete or unsupported instance, an
    unsupported file type. *)
val err_io : int

(** [HLAB_CAS_ERR_CORRUPT], 3: detected corruption; the message names the object. *)
val err_corrupt : int

(** [HLAB_CAS_ERR_EXISTS], 4: a destination that must be new already exists. *)
val err_exists : int

(** [HLAB_CAS_ERR_MEMORY], 5: an allocation failure. *)
val err_memory : int

(** [HLAB_CAS_ERR_MISSING], 6: an object that was requested, or that is referenced, is absent
    from the instance; the message ends with [missing REF], where [REF] is the text form of its
    reference ({!Cas_ref.any_text}). {!materialize_tree} appends the path that needs it. *)
val err_missing : int

(** Create an instance at a new absolute path. [layout_version] carries a uint32 bit pattern. *)
val create : string -> layout_version:int32 -> algorithm:string -> encoding:string -> unit

(** The handle is valid only during the callback. *)
val with_store : string -> (store -> 'a) -> 'a

val blake3 : string -> Blake3_digest.t
val hash_file : string -> Cas_ref.blob

(** The reference that {!hash_file} gives for a file that has exactly these bytes. *)
val hash_bytes : string -> Cas_ref.blob
val put_file : store -> string -> Cas_ref.blob
val contains : store -> Cas_ref.blob -> bool

(** [materialize store blob dest executable] writes a verified blob to the absolute path
    [dest], which must not exist. An absent blob is {!err_missing}. *)
val materialize : store -> Cas_ref.blob -> string -> bool -> unit

(** What an entry of a tree holds. [Symlink] carries the target, 1 to 4095 bytes without NUL,
    which the store never resolves. *)
type entry =
  | File of Cas_ref.blob
  | Executable of Cas_ref.blob
  | Directory of Cas_ref.tree
  | Symlink of string

(** [put_tree store entries] publishes the tree that has these [(name, entry)] pairs and returns
    its reference. The pairs may come in any order: the store sorts them by name, as bytes. The
    empty list is the empty tree. A name has 1 to 255 bytes, without NUL or ['/'], and is neither
    ["."] nor [".."].

    {!err_invalid}: an invalid name, two pairs with the same name, an invalid symlink target, or
    more than 1,048,576 pairs. Every referenced blob and tree must already be in the instance:
    the store reads and verifies each one, in name order, and the first failure is
    {!err_missing} for an absent object or {!err_corrupt} for a corrupt one. *)
val put_tree : store -> (string * entry) list -> Cas_ref.tree

(** [put_node store ~refs ~payload] publishes a node and returns its reference. The references
    keep their order and may repeat; the store never interprets the payload.

    {!err_invalid}: more than 65,536 references, or a payload of more than 65,536 bytes. Every
    referenced object must already be in the instance: the store reads and verifies each one, in
    the order of [refs], and the first failure is {!err_missing} for an absent object or
    {!err_corrupt} for a corrupt one. *)
val put_node : store -> refs:Cas_ref.t list -> payload:string -> Cas_ref.node

(** [read_node store node] is the references of a verified node, in their stored order, and its
    payload. An absent node is {!err_missing} and a corrupt one {!err_corrupt}. The objects that
    the node references are neither read nor checked. *)
val read_node : store -> Cas_ref.node -> Cas_ref.t list * string

(** [read_tree store tree] is the entries of a verified tree, one level: its [(name, entry)]
    pairs in their stored order, strictly ascending by name, the names compared as unsigned
    bytes, a proper prefix first. The empty tree is the empty list. A file is {!File} or
    {!Executable} with the reference of its blob, a directory is {!Directory} with the reference
    of its tree, and a symbolic link is {!Symlink} with its stored target, never resolved. The
    type {!entry} is the executable flag: there is no other.

    The result is what {!put_tree} takes: [put_tree store (read_tree store tree)] is [tree] when
    every object that the entries reference is in the instance.

    One call reads one tree object. To walk a tree, call this function again on each
    {!Directory}: the caller then knows the path of the entry whose tree is absent or corrupt,
    which the store's message does not name.

    An absent tree is {!err_missing}, with a message that ends with [missing REF]. A tree whose
    stored bytes do not have the size and digest of the reference, or are not a canonical tree,
    is {!err_corrupt}, with a message that ends with [corrupt REF]: no entry is returned from
    bytes that were not verified whole. [REF] is {!Cas_ref.any_text} of [Tree tree]. The objects
    that the entries reference are neither read nor checked.

    The binding copies the names, the references and the targets into the result and releases
    the store's tree before it returns or raises, as for every object of the store: when a copy
    fails, [Out_of_memory] is raised and nothing is left owned. It raises {!Error} with
    {!err_invalid} itself, and the message [invalid tree entry returned by store], when the
    store returns an entry that has not the fields of its type, as [hlab-cas.h] states them:
    - any entry whose type is none of the four, or whose name is a [NULL] pointer;
    - a file, executable or not, or a directory without a reference, with a reference that is
      not one of the kind of its type, with a target, or with a target length other than 0;
    - a symbolic link with a reference, or whose target is a [NULL] pointer.
    The binding checks nothing else of an entry: what a name and a target hold, their lengths
    and the order of the names are those that the store verified. *)
val read_tree : store -> Cas_ref.tree -> (string * entry) list

(** [closure store root] is every object that [root] reaches through trees and nodes: [root]
    first, each object once, in the first-seen order of a breadth-first traversal. The store
    takes the listed references one by one from the first, reads and verifies each tree or node,
    and appends the references it holds that are not listed yet, in their stored order: for a
    tree, those of its file and directory entries in name order; for a node, its references in
    order.

    Blobs are listed but never opened, and their presence is not checked: the closure of a blob
    is that blob alone, stored or not. An absent tree or node is {!err_missing} and a corrupt
    one {!err_corrupt}. Two references that give one digest two sizes are {!err_corrupt}, with a
    message that ends with [conflicting sizes for b3:HEX]. *)
val closure : store -> Cas_ref.t -> Cas_ref.t list

(** [materialize_tree store tree dest ~writable] writes a verified tree to the absolute path
    [dest], which must not exist ({!err_exists}). [writable] is required. The permission bits
    do not depend on the umask: with [~writable:false], [0o444] for a file and [0o555] for an
    executable file and for a directory, [dest] included; with [~writable:true], [0o644] and
    [0o755]. A symlink is created with its stored target and is never followed.

    Every tree and blob is verified before it appears under its name. On error, what is already
    written stays at [dest]: materialize into a staging location and discard it on error. An
    absent object is {!err_missing} and a corrupt one {!err_corrupt}; the message then ends with
    [missing REF at "PATH"] or [corrupt REF at "PATH"]. [REF] is the text form of the object's
    reference. [PATH] is the path of the entry that references it, relative to the root of the
    tree, or [.] for the root tree itself, in which case [dest] is not created. In [PATH], a
    byte from 0x20 to 0x7e is written as itself, except the double quote and the backslash,
    each preceded by a backslash; any other byte is written as a backslash, [x] and its two
    lowercase hexadecimal digits. *)
val materialize_tree : store -> Cas_ref.tree -> string -> writable:bool -> unit
