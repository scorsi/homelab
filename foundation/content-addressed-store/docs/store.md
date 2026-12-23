# Local store, layout 1

The instance path is explicit. This layout is for a trusted instance directory
on one local Linux filesystem that supports hard links and file and directory
`fsync`. Quarantine requires atomic `renameat2(RENAME_NOREPLACE)`. There are
no file or directory locks. Neither network filesystems nor simultaneous
out-of-band changes to the instance are supported.

## Instance creation and opening

Creation requires an existing parent directory and a new instance path. The
caller must explicitly supply the layout version (`1`), hash algorithm (`b3`)
and storage encoding (`none`). In the [C ABI](../include/hlab-cas.h), use
`hlab_cas_store_create` with an absolute path. It returns `HLAB_CAS_ERR_INVALID`
for unsupported configuration and `HLAB_CAS_ERR_EXISTS` if the path already
exists. Creation does not return a handle; call `hlab_cas_store_open` separately.

Opening only accepts an existing instance with a readable, supported `layout`
file and all mandatory directories. It never creates or upgrades anything.
If creation is interrupted, the directory may be incomplete; it will not
be completed automatically.

## Bytes and names

`layout` is a regular file. Its complete content is the following ASCII text
with LF after **each** line, including the last. Nothing else is accepted.

```text
content-addressed-store layout 1
algorithm=b3
encoding=none
```

| Relative path | Contents |
|---|---|
| `objects/{blob,tree,node}/` | The three mandatory object namespaces |
| `objects/<kind>/<shard>/<id>` | Regular object file; shard = first two lowercase hex digits of digest; id = full canonical `b3:…` text |
| `tmp/<nonce>` | In-progress or abandoned output; never an object |
| `quarantine/<kind>-<id>-<token>` | Preserved original corrupt file; never an object |

A nonce is 16 random bytes rendered as 32 lowercase hexadecimal digits. A
temporary name is created exclusively. The quarantine token is the observed
inode number padded to 32 lowercase hex digits. Older random tokens remain
evidence. Do not remove quarantine entries while the library is running or mix
writers using different repair protocols. Shards are created on demand. An object file starts with the
four ASCII bytes `HOBJ` and a one-byte storage encoding (`00` = none), then all
canonical bytes. There is no separate length field or trailer. For example:

```text
objects/blob/2d/b3:2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213
file hex: 484f424a0000
canonical size: 1
```

The last byte is the one-zero-byte blob from the canonical vectors. Only that
byte contributes to its digest.

## Publication and recovery

Publication and deduplication may overlap across callers. Verification is a
live scan, not a snapshot: an active writer's temporary file can be reported.
Verify after writers finish for a quiescent result.

1. For a tree or node, strictly decode the input, then open and verify every
   direct typed reference (size, hash, and syntax). Sync the child's shard,
   kind, `objects`, root and `tmp` before proceeding. A child left linked by
   an interrupted writer cannot become a dependency merely because it exists.
2. Write the storage header and canonical bytes into an exclusive temporary
   file, counting and hashing the bytes. Check the expected id and size when
   provided by the byte-based operation, then sync the file.
3. Hard-link it to the typed final name. If that name exists, read and verify
   the existing copy. A matching copy is a deduplication hit. For corrupt
   content, atomically move the final name to the quarantine name derived
   from the inode actually verified, without replacing an existing entry.
   The first mover preserves the original and clears the final name in one
   operation. A stale observer cannot move a newer healthy copy: its old
   destination already exists. Sync quarantine and the source shard; retry
   the final hard link. Only quarantine uses rename. Operational
   failures such as I/O or allocation failure do not authorise quarantine.
4. Sync quarantine (another repairer could have been interrupted), shard,
   kind, `objects`, and root, even on a deduplication hit. Unlink
   the temporary name, sync `tmp`, then acknowledge. On any failure, return
   an error; a failed write may already be visible. Retry the same publication.

Temporary leftovers may remain after a crash. Verification reports them but
never promotes or removes them. A crash during repair may leave a corrupt or
absent final name: the object was already corrupt, and the original evidence
   is moved, not deleted. Retry with known-good bytes to complete repair.

## Rust API

- `Store::create(path, version, algorithm, encoding)` requires an existing parent and
  an absent instance path. All three values are mandatory: `1`, `"b3"`, `"none"`.
  `Store::open(path)` opens an existing instance. See [`src/layout.rs`](../src/layout.rs).
- `hash_stream(reader)` and `hash_file(path)` compute a blob reference without
  publishing it. See [`src/stream.rs`](../src/stream.rs).
- `put_bytes(kind, canonical)`, `put_object(object)`, `put_stream(reader)` and
  `put_file(path)` return a sized `Ref`. Streams and files are blobs; file inputs
  must be regular files. Blob streaming uses bounded memory. See [`src/publish.rs`](../src/publish.rs).
- `read(reference)` returns owned canonical bytes only after verification.
  `read_stream(reference, writer)` can deliver provisional bytes before a
  mismatch is known: **discard all output on error**. It does not flush the
  writer. Structured reads buffer canonical bytes to validate syntax; individual
  reads do not traverse children. `contains(reference)` verifies a present object
  and returns `false` for an absent object. A missing kind directory is an I/O
  error, not an absent object. See [`src/verify.rs`](../src/verify.rs) for reads and closure traversal.
- `materialize_blob(reference, path, mode)` writes a verified blob to an absent
  destination. See [`src/filesystem.rs`](../src/filesystem.rs) for import and materialization.
- `Error::Corrupt(reference)` and `Error::Missing(reference)` identify the requested
  object without reconstructing an id from suspect bytes. I/O and memory errors
  are separate (see [`src/error.rs`](../src/error.rs)). Publication calls the optional
  `on_quarantine(reference)` callback at the move, before sync. This is not a durability acknowledgement.
- `verify(quarantine, writer)` checks names and shard placement, headers, canonical
  bytes, hashes, sizes and direct references. With `false`, no content changes.
  With `true`, only individually corrupt objects with valid names are quarantined.
  A bad child does not quarantine its parent; invalid names and unexpected entries
  are reported, not moved. A missing `objects/<kind>` directory is reported by
  name, with the referencing object identified when checking a child in that
  directory. A run finding integrity issues returns `Error::Integrity`
  even if it quarantined all bad copies. A run finding only temporary leftovers
  lists `temporary: tmp/<name>` and returns `Error::Temporary`. See [`src/verify.rs`](../src/verify.rs).

The [C ABI](#c-abi-version-5) exposes the subset used by non-Rust consumers.
The library uses Linux, glibc and procfs for reopening pinned inodes, but no
service. Rust unit tests fail one write, file sync, hard link or directory sync
at a time in blob, tree and node publication and in deduplication and repair.
They reopen, verify and retry each publication. The process tests exercise
competing writers and repairers, and reopen instances after `SIGKILL`. Neither
test simulates power loss.

## C ABI, version 5

[`include/hlab-cas.h`](../include/hlab-cas.h) is the contract with non-Rust consumers
(CONTENT-ADDRESSED-STORE-ADR-0003); where this section and the header differ, the header is right.
The ABI exposes the operations those consumers need, not the Rust API: there is no import, no
streamed read and no instance verification.

Version 5 keeps every version 4 function, its signature and its behaviour, and adds:

| Function | Operation |
|---|---|
| `hlab_cas_read_tree` | Read a verified tree, one level: its own entries |
| `hlab_cas_tree_entries`, `hlab_cas_tree_free` | Read and release a tree that the store returned |

A version 4 consumer changes nothing but the version that it expects. Version 4 kept every
version 3 function and its signature, and added:

| Function | Operation |
|---|---|
| `hlab_cas_put_tree` | Publish a tree from an array of entry descriptions |
| `hlab_cas_put_node` | Publish a node from its references and its payload |
| `hlab_cas_read_node` | Read a verified node as two byte buffers: references, payload |
| `hlab_cas_closure` | List what a reference reaches through trees and nodes |
| `hlab_cas_materialize_tree` | Write a verified tree to a new directory |
| `hlab_cas_bytes_data`, `hlab_cas_bytes_free` | Read and release a byte buffer that the store returned |

A consumer compares `hlab_cas_abi_version()` with `HLAB_CAS_ABI_VERSION` before any other call.

### Errors and ownership

| Code | Value | Meaning |
|---|---|---|
| `HLAB_CAS_ERR_INVALID` | 1 | A rejected argument, or an unsupported creation configuration |
| `HLAB_CAS_ERR_IO` | 2 | A filesystem failure, an incomplete or unsupported instance, an unsupported file type |
| `HLAB_CAS_ERR_CORRUPT` | 3 | Detected corruption |
| `HLAB_CAS_ERR_EXISTS` | 4 | A destination that must be new already exists |
| `HLAB_CAS_ERR_MEMORY` | 5 | An allocation failure |
| `HLAB_CAS_ERR_MISSING` | 6 | A requested or referenced object is absent |

- Arguments are checked before the instance is read or written. When a rejected argument and
  another error apply to the same call, the call returns `HLAB_CAS_ERR_INVALID`.
- On error a function writes no output except the error object, and leaves nothing else to release.
- The caller releases an error object with `hlab_cas_error_free`, a byte buffer with
  `hlab_cas_bytes_free`, a tree with `hlab_cas_tree_free` and a handle with
  `hlab_cas_store_close`. Each accepts `NULL`.
- An error object, a byte buffer and a tree hold nothing of the handle of the call that returned
  them: each stays valid until its own release, also after `hlab_cas_store_close`.
- A handle is used by one thread at a time. The store never calls its caller. A panic inside the
  store is caught at the boundary and returned as `HLAB_CAS_ERR_IO`.
- `HLAB_CAS_ERR_MEMORY` does not cover every allocation: an allocation failure inside Rust's
  standard library can still abort the consumer's process (CONTENT-ADDRESSED-STORE-ADR-0003). The
  contract does not say which allocations of a call are reported and which abort.

`HLAB_CAS_ERR_MISSING` is new in version 4. An object is absent when its file, or the shard
directory that would hold it, does not exist. In version 3 only `hlab_cas_materialize_blob` could
fail on an absent object, and it returned `HLAB_CAS_ERR_IO`; it now returns
`HLAB_CAS_ERR_MISSING`. `hlab_cas_contains` still reports an absent object through `*out_present`.
A missing namespace directory (`objects/blob`, `objects/tree` or `objects/node`) is not an absent
object: it stays `HLAB_CAS_ERR_IO`.

Messages are written for people, except for their end, which names the object. `REF` is a
reference in its text form, `KIND,SIZE,b3:DIGEST`, for example
`blob,1,b3:2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213`:

| Code | Function | The message ends with |
|---|---|---|
| `HLAB_CAS_ERR_MISSING` | `hlab_cas_materialize_tree` | `missing REF at "PATH"` |
| `HLAB_CAS_ERR_MISSING` | every other function | `missing REF` |
| `HLAB_CAS_ERR_CORRUPT` | `hlab_cas_materialize_tree` | `corrupt REF at "PATH"` |
| `HLAB_CAS_ERR_CORRUPT` | `hlab_cas_closure`, for conflicting sizes | `conflicting sizes for b3:DIGEST` |
| `HLAB_CAS_ERR_CORRUPT` | every other case | `corrupt REF` |

### Publishing trees and nodes

`hlab_cas_put_tree` takes its entries in any order and sorts them by name, so two callers that
describe the same directory get the same reference. An entry is a `hlab_cas_tree_entry`: a name,
a type with the numeric tags of the [canonical format](canonical.md), and either a pointer to a
42-byte reference (a blob for the two file types, a tree for a directory) or a symlink target.
The fields that a type does not use must be `NULL` and `0`. `hlab_cas_put_node` takes its
references as one buffer of `ref_count` × 42 bytes, keeps their order and their repetitions, and
never interprets the payload.

Both return `HLAB_CAS_ERR_INVALID`, before touching the instance, for anything that the canonical
format forbids: an invalid or duplicate name, an invalid symlink target, a reference of the wrong
kind for its entry type, more than 1,048,576 entries, more than 65,536 references or a payload of
more than 65,536 bytes.

Both apply *present before referenced* (CONTENT-ADDRESSED-STORE-ADR-0002), as publication step 1
above describes: every directly referenced object is read completely and verified before the new
object is written. This costs one full read of each referenced object, blobs included. The
objects are checked in their stored order (name order for a tree, the given order for a node) and
the first failure is returned: `HLAB_CAS_ERR_MISSING` or `HLAB_CAS_ERR_CORRUPT`, naming that
object. What a referenced tree or node references in turn was checked when it was published and
is not checked again.

### Reading a node

`hlab_cas_read_node` returns a node only after its stored bytes match the size and digest of the
reference and decode as a canonical node. It returns two byte buffers, the references (42 bytes
each, in stored order) and the payload, and the caller releases both, even when one is empty. The
two outputs must be distinct pointers: the same pointer for both is `HLAB_CAS_ERR_INVALID`, since
one buffer would overwrite the other and could not be released. It
reads no referenced object: use the closure to learn whether they are there.

### Reading a tree

`hlab_cas_read_tree` returns a tree only after its stored bytes match the size and digest of the
reference and decode as a canonical tree
(reads verify, CONTENT-ADDRESSED-STORE-ADR-0002): the bytes are read and verified whole first,
and no entry comes from bytes that were not. It returns a tree object, `hlab_cas_tree`, that the
caller releases with `hlab_cas_tree_free`, also when the tree has no entry.

`hlab_cas_tree_entries` gives the entries of that object as one array of `hlab_cas_tree_entry`,
the structure that `hlab_cas_put_tree` takes, with its count:

| Field | Regular file, executable file | Directory | Symbolic link |
|---|---|---|---|
| `name`, `name_len` | The name, 1 to 255 bytes | The name | The name |
| `type` | `HLAB_CAS_ENTRY_FILE` (0), `HLAB_CAS_ENTRY_EXECUTABLE` (1) | `HLAB_CAS_ENTRY_DIRECTORY` (2) | `HLAB_CAS_ENTRY_SYMLINK` (3) |
| `ref` | 42 bytes: the reference of its blob | 42 bytes: the reference of its tree | `NULL` |
| `target`, `target_len` | `NULL`, 0 | `NULL`, 0 | The stored target, 1 to 4,095 bytes |

- These are the four entry types of the [canonical format](canonical.md), with its tags: the
  object model has no other. The executable flag is the type.
- The entries are in their stored order, the canonical one: strictly increasing by name, the
  names compared as unsigned bytes, a proper prefix first. A caller never sorts them.
- The array, the names, the references and the targets belong to the tree object and stay valid
  until it is released. No NUL follows a name or a target: each has its length.
- The array is a valid argument of `hlab_cas_put_tree`, which then returns the reference that
  was read: reading and publishing are inverse.

**One call reads one level.** A directory entry gives the reference of another tree, and the
caller reads it with another call when it needs it. There is no recursive listing:

- A tree object is the unit that the store verifies: one object, one size, one digest. A listing
  of several objects would have to say what it returns when the tenth one is absent.
- A caller that walks knows the path of every entry that it follows, so it reports the path that
  needs an absent or a corrupt tree. The store does not: it names the object, and its messages
  here end with `missing REF` and `corrupt REF`, with no path.
- One level is bounded by the format: at most 1,048,576 entries, each with a name of at most 255
  bytes and a reference or a target of at most 4,095 bytes. Everything that a tree reaches is
  not: trees share their subtrees, and one small object can be reached by many paths.
- A caller that needs only part of a tree, or that stops at the first fault, reads only that.
  One that needs everything that a reference reaches, without paths, has the
  [closure](#closure).

| Case | Code |
|---|---|
| A reference whose kind is not tree, and every other rejected argument | `HLAB_CAS_ERR_INVALID` |
| The tree is absent | `HLAB_CAS_ERR_MISSING`, ending with `missing REF` |
| The stored bytes do not have the size and digest of the reference, or are not a canonical tree | `HLAB_CAS_ERR_CORRUPT`, ending with `corrupt REF` |
| The namespace `objects/tree` is missing, or another filesystem failure | `HLAB_CAS_ERR_IO` |
| An allocation failure that the store reports | `HLAB_CAS_ERR_MEMORY` |

On every error the output is not written and no tree is left to release. The objects that the
entries reference are neither read nor checked: a blob or a subtree may be absent or corrupt,
and the call that reads or materializes it says so. The whole tree is in memory from its
verification until its release.

### Closure

`hlab_cas_closure` returns the references of every object that a root reaches through trees and
nodes, the root first, each object once. Two references are the same object when their 42 bytes
are equal, so a blob and a tree with the same canonical bytes are two objects. The order is the
first-seen order of a breadth-first traversal, which is the order of `Store::closure`:

1. The list starts with the root.
2. The store takes the listed references one by one, from the first.
3. It reads and verifies each tree or node, then appends the references that object holds and
   that are not listed yet, in their stored order: for a tree, those of its file and directory
   entries in name order (a symlink holds none); for a node, its references in order.

For a root node that references a tree `T` and then a blob `X`, where `T` holds the file `a`
(blob `A`) and the file `b` (blob `X`), the closure is: the node, `T`, `X`, `A`.

Blobs are listed but never opened, and their presence is not checked: the closure of a blob
reference is that reference alone, whether or not the blob is stored. An absent tree or node is
`HLAB_CAS_ERR_MISSING` and a corrupt one `HLAB_CAS_ERR_CORRUPT`. A closure that succeeds therefore
proves that every tree and node is present and valid, and proves nothing about the blobs. A
consumer that needs their bytes has each one verified when it reads or materializes it, or asks
`hlab_cas_contains` for each blob of the list.

Two references met during the traversal that give one digest two different sizes cannot both name
a stored object. Publication never produces them, since it verifies the size of every object it
references. The closure reports them as `HLAB_CAS_ERR_CORRUPT`.

A closure error names the object only: neither the tree or node that references it, nor a path.
A consumer that must report which path needs an absent tree walks the trees itself with
[`hlab_cas_read_tree`](#reading-a-tree), or obtains the path from `hlab_cas_materialize_tree`,
whose message carries it, when it writes the tree. One that must report which node needs an
absent node reads the nodes itself with `hlab_cas_read_node` and follows their references.

### Materializing a tree

`hlab_cas_materialize_tree` writes a tree to a destination that must not exist, and takes a
required `writable` argument. The permission bits are exact; they do not depend on the umask:

| `writable` | Regular file | Executable file | Directory, destination included |
|---|---|---|---|
| `0` | `0444` | `0555` | `0555` |
| `1` | `0644` | `0755` | `0755` |

Nothing else is restored: the canonical format holds no owner, time or other mode bit. A symlink
is created with its stored target, which the store never resolves or follows. No symlink is
followed in the destination path either: a symlink among its ancestors is `HLAB_CAS_ERR_IO`.

An existing destination, of any file type, is `HLAB_CAS_ERR_EXISTS`. Both materialization
functions decide this before they read the object, so an existing destination is reported even
when the blob or the root tree is absent or corrupt. For a tree it is the only meaning of that
code: the call has written nothing, and a name that collides below the destination, on a
filesystem that folds names, is `HLAB_CAS_ERR_IO`. The store creates the destination itself and
never adopts an existing file. When `hlab_cas_materialize_tree` fails with a code other than
`HLAB_CAS_ERR_EXISTS` and `HLAB_CAS_ERR_INVALID`, whatever exists at the destination was therefore
created by that call, and the caller may remove it. Two reservations apply:

- The store refuses only a destination that the process can look up. Under a directory that the
  process may not search, the lookup fails with `HLAB_CAS_ERR_IO`: nothing has been written, and
  a destination that exists there was not created by the call.
- The check and the creation are two steps, so the statement holds only if nothing else can
  create the destination during the call. If the destination appears between the two steps, the
  creation still fails with `HLAB_CAS_ERR_EXISTS`, but a failure found before the creation, such
  as an absent root tree, is reported although the call did not create that destination.

The root tree is read and verified before the destination is created. Entries are then written
depth first, in name order. A directory is created only after its tree has been read and verified.
A file is written under a temporary name in its directory while its blob is hashed, and linked
under its own name only once the blob is verified. An unverified byte is therefore never visible
under an entry's name.

The first failure stops the operation, and the store removes nothing: what is already written
stays at the destination, in directories whose permissions are not final. A caller materializes
into a staging location, discards it on error, and moves it into place on success. Discarding a
read-only partial tree requires giving its finished directories their write bit back.

The traversal keeps one directory open for each level of the tree while it writes that level's
entries. The depth it can write is therefore bounded by the open-file limit of the process
(`RLIMIT_NOFILE`), less the descriptors that the process already uses: a deeper tree fails with
`HLAB_CAS_ERR_IO` ("Too many open files"), and that message names no path.

When the failure is an absent or corrupt object, nothing exists at the path that needs it and
the message ends with the object's reference and that path:

```text
materialize tree: missing blob,5,b3:<64 hex digits> at "lib/name"
materialize tree: corrupt tree,48,b3:<64 hex digits> at "lib"
materialize tree: missing tree,10,b3:<64 hex digits> at "."
```

The path is relative to the root of the tree: the entry names from the root, joined by `/`. For
the root tree itself it is `.`, and the destination is not created. Names are bytes, so the path
is rendered in printable ASCII:

| Byte | Rendered as |
|---|---|
| `0x20` to `0x7e`, except the two below | Itself |
| `"` (`0x22`) | `\"` |
| `\` (`0x5c`) | `\\` |
| Any other byte | `\x` and its two lowercase hexadecimal digits, for example `\x0a` or `\xc3` |
