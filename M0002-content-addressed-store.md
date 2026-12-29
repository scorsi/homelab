---
id: M0002
title: Content-addressed store
status: closed
products: [CONTENT-ADDRESSED-STORE]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0006, HOMELAB-ADR-0008, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0002, CONTENT-ADDRESSED-STORE-ADR-0003]
created: 2026-12-09
opened: 2026-12-10
closed: 2026-12-10
reference-revision: 5b790da
---

# M0002 — Content-addressed store

## Goal

The content-addressed store, at `foundation/content-addressed-store`, is a Rust library that
implements CONTENT-ADDRESSED-STORE-ADR-0001 and -0002 in embedded mode, with the C ABI of -0003 for
non-Rust consumers. The bootstrap from M0001 builds it, and a separate verification command runs all
its tests, with the pinned toolchains only.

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
- **Closure** of a reference, and **verification** of an instance, read-only unless quarantine is asked.
- **C ABI**: the hand-maintained header and the operations the build engine needs, with a C caller test.
- **Format documents** in the project's sources: the byte layout of objects, references, the layout file
  and object files, with known-answer vectors.
- **A test executable**, never installed, that drives the library for process tests and the
  demonstration.
- **A bootstrap step** that builds the library with the toolchains fetched by M0001.

Out:

- Deletion, roots, pins, locks and collection.
- Any storage encoding other than `none`, chunking, keyed identity and pack files.
- The store daemon and the build engine.
- Third-party crates. Testing on macOS.

## Acceptance criteria

1. **Build step.** The bootstrap step builds the static library with the pinned `rustc`, linked by
   `zig cc`, and exits 0. A separate verification command builds the test kit with the same toolchains,
   runs every test, and exits 0.
2. **Isolation and containment.** M0001's criteria on host isolation and containment also hold.
3. **Direct compiler calls.** `rustc` is invoked directly with explicit options. There is no Cargo.
4. **Coverage.** Every item under *Verification* in CONTENT-ADDRESSED-STORE-ADR-0001 to -0003 has at
   least one automated test, named in the table below.
5. **Failure and recovery tests:**
   - faults injected on write, file fsync, `link` and directory fsync;
   - a process killed with `SIGKILL` at random points while publishing, then the instance reopened and
     verified;
   - a flipped byte in a blob and in a tree, then repair by republishing;
   - a corrupt existing copy met during deduplication, and competing repairers;
   - concurrent processes publishing overlapping objects;
   - the closure of a fixture graph;
   - a fuzzed decoder.
6. **Documentation.** The format documents exist, and the vectors in them are checked by tests.
7. **Demonstration.** The demonstration below replays from a clean clone.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| An id is the BLAKE3-256 of the canonical bytes; a blob id is the plain hash of its content | CONTENT-ADDRESSED-STORE-ADR-0001 | Canonical vectors table and official BLAKE3 vectors |
| `encode(decode(b)) == b`; every non-canonical input is rejected | CONTENT-ADDRESSED-STORE-ADR-0001 | Strict decoder tests; bounded mutation fuzz |
| Unix metadata other than the executable bit never changes a tree id | CONTENT-ADDRESSED-STORE-ADR-0001 | Import identity tests |
| Nothing is acknowledged unless it is durable | CONTENT-ADDRESSED-STORE-ADR-0002 | Injected faults; overlapping process writers |
| A tree or node never references a missing object | CONTENT-ADDRESSED-STORE-ADR-0002 | Typed publication and interrupted-child tests |
| A crash leaves only temporary files, never an invalid object | CONTENT-ADDRESSED-STORE-ADR-0002 | Seeded `SIGKILL` during publication |
| No bytes are returned as valid unless verified; corruption names the object | CONTENT-ADDRESSED-STORE-ADR-0002 | Flipped blob and tree; deduplication recheck; competing repairs |
| Closure opens no blobs and returns exactly the reachable typed references | CONTENT-ADDRESSED-STORE-ADR-0001 | Closure of a shared graph |
| A consumer receives an error, never a panic, and releases what the library allocated | CONTENT-ADDRESSED-STORE-ADR-0003 | C caller test |

## Bootstrap

From the clone root, run the bootstrap build into a private work directory outside the clone, as
described in `bootstrap/README.md`. It prints the static library path. The project's README gives the
separate verification command.

## Demonstration

1. Run the bootstrap into a fresh work directory: the library is built. Run the verification command:
   every test passes.
2. Create an instance, import the project's own source tree, and print the tree id.
3. Materialise the tree into a new directory, and compare it with `diff -r`, executable bits included.
4. Import the tree again, after a `touch` on every file: the id is the same.
5. Flip one byte of a stored blob: reading fails and names the object, and so does verification.
6. Republish the original content: verification passes.

## Evidence

Platform: `shosai`, NixOS 26.05, Linux 6.18.66 x86_64, pinned toolchains only, in clean checkouts.

- `e43f96e`: with the run fetched by `bootstrap/tools/fetch.sh "$W" rust-x86_64-linux zig-x86_64-linux`,
  `foundation/content-addressed-store/build "$run" "$W/cas"`, `tests/check "$run" "$W/check"` and
  `tests/source-replay "$W/cas/cas-test-tool" "$W/replay"` exited 0.
- `5b790da`: the same three commands exited 0 with the run of `bootstrap/tools/build.sh`.
  `tests/check` reported `test result: ok. 6 passed`, `PASS canonical documentation matches the
  vectors`, the six process groups including `PASS seeded_sigkill_during_publication (32 seeds in
  crash-seeds)`, and `PASS static store C ABI: ownership, verified output, existing destination
  and corruption`. `bootstrap/tests/build-replay.sh "$W"` built the library on a restricted `PATH`.
- The canonical vectors for the tree and the node were recomputed for the `HCAS` header by hashing
  hand-written bytes with the store's BLAKE3; the same method reproduces the blob vectors, which
  are the official BLAKE3 ones.

Coverage gaps found by reading the tests at `5b790da:foundation/content-addressed-store` (six Rust
tests, six process groups, a C caller and a source replay). No automated test covers:

- faults injected on write, file fsync, `link` and directory fsync (criterion 5);
- mutation fuzzing of the decoder; only truncation and a trailing byte are checked on the vectors;
- tree identity under different owners or hard links, and rejection of special files and invalid
  names on import; only mtime changes and symbolic links are exercised.

## Divergences

None identified against the applicable decisions.

## Known limitations

- The handoff replay cited in the later evidence describes the earlier
  verification. Since the twelfth landing of
  [M0007](./M0007-scenario-tests-in-the-common-language.md), a landing is judged
  by `sh bootstrap/gate.sh WORK` alone (`29e5155f:system/test-cli/docs/gate.md:3-13`).

- `SIGKILL` tests do not simulate power loss. Durability across power failure is argued from the
  publication protocol, not proven.
- Linux x86_64 only. Behaviour on case-insensitive filesystems is not tested.
- Files are opened with `openat2(RESOLVE_NO_SYMLINKS)`, with a fallback to walking ancestors when the
  kernel lacks it (`ENOSYS`). An `EPERM` from a seccomp filter is reported, not handled by the fallback.
- Allocation failures inside Rust's standard library can still abort the consumer's process.
- A failed materialisation may leave a partial destination. A failed create may leave an incomplete
  instance directory.
- Mutation fuzzing is bounded; no long-running coverage-guided fuzz campaign is claimed.

## Review

## Later evidence (2026-12-15)

Recorded after closure, at `main` revision `e1bca15`. It does not change the criteria, scope or
evidence above, which apply to their own revisions. Paths are those of `e1bca15`.

- The three coverage gaps listed under *Evidence* now have automated tests:
  - faults injected separately at each write, file `fsync`, `link` and directory `fsync` of
    every publication path, followed by reopening, verification and retry
    (`foundation/content-addressed-store/tests/unit.rs`);
  - decoder mutations, insertions and truncations against independently assembled bytes, and
    seeded round trips (`tests/canonical.rs`);
  - import identity under owner, group, mode, xattr, mtime and hard-link changes, special-file
    and byte-name handling, partly in user namespaces (`tests/import.rs`, `tests/process.sh`).
- Blob identities are checked against 35 official BLAKE3 vectors with varied streaming splits
  (`tests/blake3-official.tsv`).
- Opening refuses an instance without a mandatory namespace; buffer hashing at the C ABI is
  fallible; the C ABI can create an instance (ABI version 3).
- Platform: `shosai`, NixOS 26.05, Linux 6.18.66 x86_64, pinned toolchains fetched without a
  cache from a fresh clone. An independent reviewer ran `bootstrap/tests/handoff-replay.sh`,
  which runs `foundation/content-addressed-store/tests/verify.sh` with a build engine restored
  from the store: 33 Rust tests passed, the C caller replay and an independent store
  verification passed, and the process scenarios passed. Exit status 0.
- Limits unchanged: injected faults and `SIGKILL` do not simulate power loss; the process,
  documentation and source-replay scenarios are shell scripts rather than OCaml test programs
  (HOMELAB-ADR-0005).
