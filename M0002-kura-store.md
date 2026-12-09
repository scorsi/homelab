---
id: M0002
title: Kura store
status: opened
products: [KURA]
adrs: [SEKKEIZU-ADR-0003, SEKKEIZU-ADR-0004, SEKKEIZU-ADR-0005, SEKKEIZU-ADR-0006, SEKKEIZU-ADR-0008, KURA-ADR-0001, KURA-ADR-0002]
created: 2026-12-09
opened: 2026-12-09
closed:
reference-revision:
---

# M0002 — Kura store

## Goal

Kura, at `foundation/storage/kura`, is a Zig library that implements KURA-ADR-0001 and KURA-ADR-0002 in
embedded mode, with a small CLI for administration and demonstration. The bootstrap from M0001 builds it
and runs all its tests with the pinned Zig toolchain only.

## Scope

In:

- **Objects**: blob, tree and node, with strict encoding and decoding, ids and sized references.
- **Instance**: creation, which requires every configuration value, and opening, which refuses an unknown
  layout version.
- **Publication**: blobs from bytes, from a stream and from a file; trees and nodes only once every
  referenced object is present.
- **Reading**: whole and streamed, always verified.
- **Deduplication**: the existing copy is verified, and a corrupt one is quarantined.
- **Import** of a directory into a tree, and **materialisation** of a tree into a directory that does not
  exist yet. The caller states whether the result is writable; there is no default.
- **Closure** of a reference.
- **Verify command**: read-only, and quarantines only when asked.
- **Format document** in Kura's sources: the byte layout of objects, references, the layout file and
  object files, with known-answer vectors.
- **A bootstrap step** that builds Kura and runs its tests, using the toolchain fetched by M0001.

Out:

- Deletion, roots, pins, locks and collection.
- Any storage encoding other than `none`, chunking, keyed identity and pack files.
- Kuraban, Kumiki and Dandori.
- Testing on macOS.

## Acceptance criteria

1. **Build step.** The bootstrap step builds the library and the CLI, runs every test, and exits 0. It
   uses only the toolchain fetched by M0001.
2. **Isolation and containment.** M0001's criteria on host isolation and containment also hold for this
   step.
3. **Direct compiler calls.** Zig is invoked directly (`build-lib`, `build-exe`, `test`) with explicit
   optimisation modes. There is no `build.zig`.
4. **Coverage.** Every item under *Verification* in KURA-ADR-0001 and KURA-ADR-0002 has at least one
   automated test, named in the table below.
5. **Failure and recovery tests:**
   - faults injected on write, file fsync, `link` and directory fsync;
   - a process killed with `SIGKILL` at random points while publishing, then the instance reopened and
     verified;
   - a flipped byte in a blob and in a tree, then repair by republishing;
   - a corrupt existing copy met during deduplication;
   - concurrent processes publishing overlapping objects;
   - the closure of a fixture graph;
   - a fuzzed decoder.
6. **Documentation.** The format document exists, and the vectors in it are checked by tests.
7. **Demonstration.** The demonstration below replays from a clean clone.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| An id is the BLAKE3-256 of the canonical bytes; a blob id is the plain hash of its content | KURA-ADR-0001 | *test name* |
| `encode(decode(b)) == b`; every non-canonical input is rejected | KURA-ADR-0001 | *test name* |
| Unix metadata other than the executable bit never changes a tree id | KURA-ADR-0001 | *test name* |
| Nothing is acknowledged unless it is durable | KURA-ADR-0002 | *test name* |
| A tree or node never references a missing object | KURA-ADR-0002 | *test name* |
| A crash leaves only temporary files, never an invalid object | KURA-ADR-0002 | *test name* |
| No bytes are returned as valid unless verified | KURA-ADR-0002 | *test name* |
| Corruption is reported with the object's id and never repaired silently | KURA-ADR-0002 | *test name* |

## Bootstrap

To be written by the implementation: the exact command, on top of M0001's.

## Demonstration

1. Run the bootstrap into a fresh work directory: Kura is built and its tests pass.
2. Create an instance, import Kura's own source tree, and print the tree id.
3. Materialise the tree into a new directory, and compare it with `diff -r`, executable bits included.
4. Import the tree again, after a `touch` on every file: the id is the same.
5. Flip one byte of a stored blob: reading fails and names the object, and so does the verify command.
6. Republish the original content: the verify command passes.

## Evidence

## Divergences

## Known limitations

- `SIGKILL` tests do not simulate power loss. Durability across power failure is argued from the
  publication protocol, not proven.
- Linux x86_64 only. KURA-ADR-0001's behaviour on case-insensitive filesystems is not tested.

## Review
