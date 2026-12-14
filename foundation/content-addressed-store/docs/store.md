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

The [C ABI](../include/hlab-cas.h) exposes the subset used by non-Rust consumers.
The library uses Linux, glibc and procfs for reopening pinned inodes, but no
service. Rust unit tests fail one write, file sync, hard link or directory sync
at a time in blob, tree and node publication and in deduplication and repair.
They reopen, verify and retry each publication. The process tests exercise
competing writers and repairers, and reopen instances after `SIGKILL`. Neither
test simulates power loss.
