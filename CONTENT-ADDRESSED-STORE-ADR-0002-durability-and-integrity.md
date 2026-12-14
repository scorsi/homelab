---
id: CONTENT-ADDRESSED-STORE-ADR-0002
title: On-disk instance, durability and integrity
status: accepted
importance: architectural
owner: CONTENT-ADDRESSED-STORE
created: 2026-12-09
accepted: 2026-12-10
supersedes: []
superseded-by:
related: [CONTENT-ADDRESSED-STORE-ADR-0001, HOMELAB-ADR-0006, HOMELAB-ADR-0008]
---

# CONTENT-ADDRESSED-STORE-ADR-0002 — On-disk instance, durability and integrity

## Context

An acknowledged object must survive a crash. A crash must never leave an invalid object, or a structured
object that references a missing one. Corruption must be detected, never hidden or silently repaired. The
library runs embedded in its caller (tests, the bootstrap, the build of the future store daemon), with no
service. The on-disk layout must be able to evolve without an old binary misreading a newer instance.

## Decision

- **Instance**: a directory on a local filesystem, given explicitly by the caller.
  - Its root holds a layout file: the layout version and the declared configuration (hash algorithm,
    allowed storage encodings).
  - Creation requires every value. Opening an unknown layout version, or a configuration the binary does not
    support, fails.
- **Layout**: one file per object under `objects/<kind>/<two hex digits>/<id>`, and in-progress writes in
  `tmp/`.
  - The kind is part of the location: a blob can hold the exact canonical bytes of a tree or node, and so
    have the same id. Each typed object stays independently publishable and verifiable.
  - An object file is a storage header (magic, encoding tag) followed by the stored bytes.
  - The `none` encoding stores the canonical bytes as is. Every other encoding is defined by its own ADR.
- **Publication**:
  1. Write a uniquely named file in `tmp/`, hashing it on the fly, and check its id and size.
  2. fsync the file.
  3. `link` it to the final path, which never replaces an existing file.
  4. fsync the directories up to the root, then acknowledge.

  If a sync fails after the link, the write is not acknowledged. A retry is idempotent.
- **Present before referenced**: a tree or node is refused while any object it references is missing.
- **Concurrent publication**: publication is idempotent and never replaces an existing file, so concurrent
  writers in threads or processes cannot corrupt an instance.
- **Deduplication**: an existing copy is verified before it is accepted. A corrupt copy goes to
  `quarantine/` and the link is retried, so republishing a content repairs it.
- **Reads verify**: no bytes are returned as valid before their hash and size match. A streamed read reports
  a mismatch at its end, and the caller discards what it received.
- **Corruption**: a hash, size or decoding mismatch is a hard error that names the object. The store never
  rewrites or deletes a corrupt object silently.
- **Verification**, an operation of the library:
  - It checks every object's hash, size, decoding and references.
  - It reports corruption, missing references and leftover temporary files, and fails if it finds any.
  - It quarantines only when asked.
- **Crash leftovers**: temporary files are waste. They never become objects.
- **Embedded**: the library needs no service. A service uses the same library and layout.

## Rejected alternatives

- `rename`: it silently replaces an existing object. `renameat2(RENAME_NOREPLACE)`: Linux only.
- No directory fsync: a crash can lose an acknowledged object.
- Trusting an existing copy on deduplication: a corrupt object would stay forever.
- An index or SQLite for presence: the filesystem already answers, and an index would be a second truth.
- Pack files: premature; a later layout version can add them.
- Silent repair or deletion: it hides the fault.

## Consequences

- One file per object costs inodes, and every deduplication hit re-reads the existing copy.
- Local filesystems only: network filesystems do not guarantee the semantics of `link` and fsync.

## Open questions

- Pack files, once measured.
- Verified streaming of slices of large blobs.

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
