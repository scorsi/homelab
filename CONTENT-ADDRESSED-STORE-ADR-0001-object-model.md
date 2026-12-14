---
id: CONTENT-ADDRESSED-STORE-ADR-0001
title: Object model, identity and canonical encoding
status: accepted
importance: architectural
owner: CONTENT-ADDRESSED-STORE
created: 2026-12-09
accepted: 2026-12-10
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0005, CONTENT-ADDRESSED-STORE-ADR-0002]
---

# CONTENT-ADDRESSED-STORE-ADR-0001 — Object model, identity and canonical encoding

## Context

The content-addressed store is a library written in Rust. Each consumer (build cache, packages,
version control, backups, transfers) opens its own instance, with its own retention and security
policies.
Identity must be reproducible across machines and builds. It must not depend on where or how bytes are
stored, and the format must be able to evolve without silent breakage. The store must traverse references
without knowing what its consumers mean.

## Decision

- **Identity**: an id is an algorithm tag and a digest. Version 1 has one algorithm, BLAKE3-256, written
  `b3:<64 hex digits>`. An object's id is the hash of its canonical bytes.
- **Reference**: a kind, a size (u64, the length of the canonical bytes) and an id.
- **Kinds**:
  - **blob**: opaque bytes with no references. Its canonical bytes are the raw content, with no header.
  - **tree**: entries sorted bytewise by unique name. An entry is a file, with or without the executable
    bit, that references a blob; a directory that references a tree; or a symlink, whose target is stored
    inline and never resolved by the store.
  - **node**: an ordered list of references plus an opaque payload defined by the consumer, such as a build
    result, a package or a commit. The store never interprets the payload.
- **Metadata**: only the entry type and the executable bit. Mtime, owner, mode, xattrs, ACLs, capabilities
  and hard links are excluded. Special files are rejected on import.
- **Names**: opaque bytes; never empty, `.` or `..`; no `/` or NUL.
- **Encoding**: a custom, strict binary format.
  - Structured objects start with a magic, a kind and a format version. Integers are little-endian and
    fixed-width; byte strings are length-prefixed.
  - The decoder rejects anything unknown or non-canonical. The exact layout is in the store's format document.
- **Limits in version 1**:
  - names are 1 to 255 bytes, and symlink targets 1 to 4095 bytes without NUL;
  - a tree has at most 2^20 entries;
  - a node has at most 2^16 references and a 64 KiB payload. Anything larger goes in a blob.
- **Versioning**: several format versions coexist in one instance. A new entry type, hash algorithm or limit
  is a new version, decided by an ADR.
- **No paths and no context**: no object encodes a path, a store location, a host or a time. Materialising
  at a stable path is a layer above the store.
- **Storage is not identity**: compression, chunking and encryption are storage encodings, and never change
  an id.
- **Traversal**: the store computes a reference's closure through trees and nodes, without opening blobs.

## Rejected alternatives

- SHA-256: universal and hardware-accelerated, but no tree structure to verify a slice of a large blob.
- BLAKE2b, SHA-3, KangarooTwelve: no advantage over BLAKE3 here. XXH3: collisions can be forged.
- Protobuf: not canonical (HOMELAB-ADR-0005). Canonical JSON: text, larger, floats.
- Deterministic CBOR: it still needs a strict decoder, for more freedom than needed.
- Manifests typed by the store: each new consumer would change its format.
- Unix metadata in entries: the same content would give different trees.
- UTF-8 NFC names only: Linux and third-party archives use arbitrary bytes.
- References without a size: adding it later would change every tree id.
- A typed blob header, as in Git: a blob's id would no longer be its plain BLAKE3 hash.

## Consequences

- A reference hidden in a node's payload is invisible to traversal. Consumers test that their payloads carry
  none.
- Backups and version control keep Unix metadata in their own nodes.
- On a case-insensitive filesystem such as macOS's, materialising colliding names fails explicitly.
- An id reveals whether a known content is present, so encrypted instances will need a keyed identity tag.
- If measurements show a need, a vectorised BLAKE3 implementation (AVX2, AVX-512) replaces the
  portable one. No id changes.

## Open questions

- Keyed identity and encryption: the backup milestone. Compression and chunking: once measured.
- Materialising packages at a stable path: before the first package.
- Tree entries that reference a node, like Git submodules: the version-control milestone.

## Verification

- `encode(decode(b)) == b` for every accepted input. A fuzzed decoder rejects every non-canonical form.
- The format document carries known-answer vectors. Blob ids match the official BLAKE3 test vectors.
- Different mtimes, owners or hard links give the same tree id. The executable bit or a symlink target
  changes it.
- Import never follows symlinks, and rejects special files and invalid names.
- The closure of a fixture node is exactly the set of objects it reaches.
