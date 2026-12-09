---
id: M0001
title: Kura store and its bootstrap
status: proposed
products: [KURA]
adrs: [SEKKEIZU-ADR-0003, SEKKEIZU-ADR-0004, SEKKEIZU-ADR-0005, SEKKEIZU-ADR-0006, SEKKEIZU-ADR-0008, KURA-ADR-0001, KURA-ADR-0002]
created: 2026-12-09
opened:
closed:
reference-revision:
---

# M0001 — Kura store and its bootstrap

## Goal

Kura, at `foundation/storage/kura`, is a Zig library that implements KURA-ADR-0001 and KURA-ADR-0002 in
embedded mode, with a small CLI for administration and demonstration. A routine bootstrap builds it and
runs all its tests with the pinned Zig toolchain only, on a Linux host that provides nothing beyond the
listed prerequisites.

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
- **Bootstrap** under `bootstrap/` at the repository root:
  - a POSIX `sh` script;
  - pin files that the script only reads: for each toolchain and platform, a `.url` file (one URL per
    line, tried in order) and a `.sha256` file in `sha256sum -c` format;
  - Zig's minisign public key, kept for verifying signatures when a pin changes.

Out:

- Deletion, roots, pins, locks and collection.
- Any storage encoding other than `none`, chunking, keyed identity and pack files.
- Kuraban, Kumiki and Dandori.
- Testing on macOS.
- Tooling to upgrade toolchains, including minisign verification.

## Acceptance criteria

1. **Bootstrap.**
   - `bootstrap/<script> <work-dir>` fails without an explicit work directory.
   - It checks its prerequisites (POSIX `sh`, coreutils, `tar`, `xz`, `curl`) and names any that are
     missing.
   - It downloads the pinned Zig and verifies its SHA-256 before extracting anything.
   - It builds the library and the CLI, runs every test, and exits 0.
2. **Refusal.** A tampered archive, or a mismatching `.sha256`, is refused before extraction or execution.
3. **Host isolation.** The bootstrap never runs a `zig` found on `PATH`. A failing fake `zig` placed first
   on `PATH` changes nothing.
4. **Containment.**
   - The bootstrap writes only inside the work directory; this includes Zig's global and local caches.
   - `git status` in the repository is unchanged afterwards.
5. **Direct compiler calls.** Zig is invoked directly (`build-lib`, `build-exe`, `test`) with explicit
   optimisation modes. There is no `build.zig`.
6. **Coverage.** Every item under *Verification* in KURA-ADR-0001 and KURA-ADR-0002 has at least one
   automated test, named in the table below.
7. **Failure and recovery tests:**
   - faults injected on write, file fsync, `link` and directory fsync;
   - a process killed with `SIGKILL` at random points while publishing, then the instance reopened and
     verified;
   - a flipped byte in a blob and in a tree, then repair by republishing;
   - a corrupt existing copy met during deduplication;
   - concurrent processes publishing overlapping objects;
   - the closure of a fixture graph;
   - a fuzzed decoder.
8. **Documentation.** The format document exists, and the vectors in it are checked by tests.
9. **Demonstration.** The demonstration below replays from a clean clone.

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
| The bootstrap uses only pinned, verified toolchains | SEKKEIZU-ADR-0006 | *test name* |

## Bootstrap

To be written by the implementation: the exact command, the prerequisites and the expected output.

## Demonstration

1. Run the bootstrap into a fresh work directory.
2. Create an instance, import Kura's own source tree, and print the tree id.
3. Materialise the tree into a new directory, and compare it with `diff -r`, executable bits included.
4. Import the tree again, after a `touch` on every file: the id is the same.
5. Flip one byte of a stored blob: reading fails and names the object, and so does the verify command.
6. Republish the original content: the verify command passes.

## Evidence

## Divergences

## Known limitations

- No clean Linux machine or VM is available. The bootstrap is checked on the owner's workstation, with a
  `PATH` restricted to the prerequisites.
- `SIGKILL` tests do not simulate power loss. Durability across power failure is argued from the
  publication protocol, not proven.
- Linux x86_64 only.

## Review
