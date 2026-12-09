---
id: KURA-ADR-0002
title: Durability, integrity and embedded instances
status: proposed
importance: architectural
owner: KURA
created: 2026-12-09
accepted:
supersedes: []
superseded-by:
related: [KURA-ADR-0001, SEKKEIZU-ADR-0006, SEKKEIZU-ADR-0008]
---

# KURA-ADR-0002 — Durability, integrity and embedded instances

## Context

An acknowledged object must survive a crash. A crash must never leave an invalid object, or a structured
object that references a missing one. Corruption must be detected, never hidden or silently repaired. The
library runs embedded in its caller (tests, the bootstrap, the build of the future store service), with no
service. Deletion (roots, pins, collection) is not needed yet, and its policies differ between consumers.

## Decision

- **Instance**: a directory on a local filesystem, given explicitly by the caller.
  - Its root holds a layout file: the layout version and the declared configuration (hash algorithm,
    allowed storage encodings).
  - Creation requires every value. Opening an unknown layout version fails.
- **Layout**: one file per object under `objects/<two hex digits>/<id>`, and in-progress writes in `tmp/`.
  - An object file is a storage header (magic, encoding tag) followed by the canonical bytes.
  - Version 1 implements only the `none` encoding. The tag is reserved for compression, chunking and
    encryption.
- **Publication**:
  1. Write a uniquely named file in `tmp/`, hashing it on the fly, and check its id and size.
  2. fsync the file.
  3. `link` it to the final path, which never replaces an existing file.
  4. fsync the directories up to the root, then acknowledge.

  If a sync fails after the link, the write is not acknowledged. A retry is idempotent.
- **Present before referenced**: a tree or node is refused while any object it references is missing.
- **Deduplication**: an existing copy is verified before it is accepted. A corrupt copy goes to
  `quarantine/` and the link is retried, so republishing a content repairs it.
- **Concurrency**: no lock. Nothing deletes or rewrites a valid object, and publication never replaces, so
  concurrent writers in threads or processes are safe.
- **Reads verify**: no bytes are returned as valid before their hash and size match. A streamed read reports
  a mismatch at its end, and the caller discards what it received.
- **Corruption**: a hash, size or decoding mismatch is a hard error that names the object. Kura never
  rewrites or deletes it silently.
- **Verify command**:
  - It checks every object's hash, size, decoding and references.
  - It reports corruption, missing references and leftover temporary files, and fails if it finds any.
  - It quarantines only when asked.
- **Embedded mode** is the only mode. A future service will use the same library and layout.
- **No deletion yet**: temporary leftovers stay until collection exists. Roots, pins and collection come in a
  later ADR that raises the layout version, so binaries without locking refuse to open the instance.

## Rejected alternatives

- `rename`: it silently replaces an existing object. `renameat2(RENAME_NOREPLACE)`: Linux only.
- No directory fsync: a crash can lose an acknowledged object.
- Trusting an existing copy on deduplication: a corrupt object would stay forever.
- An index or SQLite for presence: the filesystem already answers, and an index would be a second truth.
- Pack files: premature; a later layout version can add them.
- Locks now: nothing deletes, so there is nothing to protect.
- Silent repair or deletion: it hides the fault.

## Consequences

- An instance only grows. A build cache can be deleted whole, because it can be rebuilt.
- One file per object costs inodes, and every deduplication hit re-reads the existing copy.
- Local filesystems only: network filesystems do not guarantee `link`, fsync and lock semantics.

## Open questions

- Collection: the mechanism belongs to the library, and the policy to the consumers and the store service.
- Pack files and compression, once measured. Verified streaming of slices of large blobs.
- The store service's protocol: KURABAN-ADR-0001.

## Verification

- **Injected faults** on write, file fsync, `link` and directory fsync: either an error is returned, or the
  object is durable and valid.
- **A process killed at random points while publishing**: after reopening, verification finds only
  temporary leftovers.
- **A flipped byte** in a blob and in a tree: reads fail and name the object, verification reports it, and
  republishing repairs it.
- Concurrent processes publishing overlapping objects all succeed, and verification passes.
- A tree that references a missing blob is refused. An unknown layout version, or a missing configuration
  value, fails.
