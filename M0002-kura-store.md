---
id: M0002
title: Kura store
status: closed
products: [KURA]
adrs: [SEKKEIZU-ADR-0003, SEKKEIZU-ADR-0004, SEKKEIZU-ADR-0005, SEKKEIZU-ADR-0006, SEKKEIZU-ADR-0008, KURA-ADR-0001, KURA-ADR-0002]
created: 2026-12-09
opened: 2026-12-10
closed: 2026-12-10
reference-revision: 3cb0259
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

1. **Build step.** The bootstrap step builds the embedded library with the toolchain fetched by M0001, and
   exits 0. A separate verification command builds the test kit (CLI and fixtures) with the same
   toolchain, runs every test, and exits 0.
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
| An id is the BLAKE3-256 of the canonical bytes; a blob id is the plain hash of its content | KURA-ADR-0001 | `canonical vectors in the format document and official blob hashes`; `disk vector and file and stream publication agree across buffer boundaries` |
| `encode(decode(b)) == b`; every non-canonical input is rejected | KURA-ADR-0001 | `strict decoder rejects malformed fields, truncation and trailing bytes`; `bounded mutation fuzz of a mixed tree and an ordered node`; `fuzz arbitrary and mutated structured bytes round trip exactly when accepted` |
| Unix metadata other than the executable bit never changes a tree id | KURA-ADR-0001 | `filesystem import identity and materialization preserve only tree metadata`; `filesystem names are opaque single components`; `entry type executable bit and symlink target affect identity` |
| Nothing is acknowledged unless it is durable | KURA-ADR-0002 | `injected failures never acknowledge and retries survive reopening`; `each post-link directory failure forces a full durable dedup retry`; `overlapping_process_writers` |
| A tree or node never references a missing object | KURA-ADR-0002 | `typed paths separate equal bytes and require children before publication`; `a linked child from an interrupted writer must cross every barrier before a parent is published` |
| A crash leaves only temporary files, never an invalid object | KURA-ADR-0002 | `seeded_sigkill_during_publication` (initially valid store) |
| No bytes are returned as valid unless verified | KURA-ADR-0002 | `matching digest does not conceal malformed structured bytes`; `corrupt blob and tree are diagnosed quarantined and repaired on retry` |
| Corruption is reported with the object's id and never repaired silently | KURA-ADR-0002 | `flipped_blob_tree_and_dedup_repair`; `dedup_rechecks_old_corrupt_copy`; `explicit_quarantine_and_missing_reference`; `atomic quarantine preserves evidence and can retry either directory barrier`; `competing_repairs_preserve_one_damaged_copy` |
| Closure opens no blobs and returns exactly the reachable typed references | KURA-ADR-0001 | `closure of a shared graph contains exactly the reachable typed references without opening blobs`; `reopened store traverses both kinds of an identical canonical byte sequence` |
| Only the declared instance configuration and layout are accepted | KURA-ADR-0002 | `creation and opening require the exact declared configuration` |

## Bootstrap

From the clone root, run `bootstrap/tools/build "$work" zig-x86_64-linux`, with a private
work directory outside the clone. The command reuses M0001's checksum, extraction and smoke
procedure. It prints the absolute library path. Pass its containing directory to
`foundation/storage/kura/tests/check "$run"` for CLI construction and milestone tests.

## Demonstration

1. Run the bootstrap into a fresh work directory: Kura is built and its tests pass.
2. Create an instance, import Kura's own source tree, and print the tree id.
3. Materialise the tree into a new directory, and compare it with `diff -r`, executable bits included.
4. Import the tree again, after a `touch` on every file: the id is the same.
5. Flip one byte of a stored blob: reading fails and names the object, and so does the verify command.
6. Republish the original content: the verify command passes.

## Evidence

**Revision mapping.** The history of `main` was rewritten on 2026-12-10. Evidence below that cites an
earlier hash refers to the pre-rewrite history, which is no longer kept and whose intermediate
revisions were squashed.
`093130a`, the final pre-rewrite state, has the same tree as `3cb0259` except for `AGENTS.md`, which
gained the commit convention. `git diff --stat 093130a 3cb0259` lists only that file. Later
rewrites the same day edited only commit messages; the trees are unchanged.
*Review* records a replay at `3cb0259`.

At `093130a` on NixOS 26.05, Linux 6.18.66 x86_64, from a clean local clone:
`bootstrap/tests/build-replay "$W/work"`, `foundation/storage/kura/tests/check "$run"`
(restricted test PATH), and `foundation/storage/kura/tests/source-replay "$cli" "$W/work"`
all passed. 26 Zig tests, C fixture, six process groups, unchanged clone status.
Eight repairers returned the same reference; only one CLI reported the quarantine and
the single preserved file matched the damaged bytes. A deterministic stale-observer
test covered the interleaving after a healthy replacement was published. All 32 crash
seeds replayed. Verification now takes no locks and does not provide a snapshot while
writers run. Only the CLI selects terminal streams; the embedded caller owns its
diagnostic writer and optional quarantine callback.

At `17680c3` on NixOS 26.05, Linux 6.18.66 x86_64, from a clean local clone:
`bootstrap/tests/build-replay "$W/work"` passed on the M0001 prerequisite PATH,
producing `libkura.a` and checking that `kura-cli` was absent. Separately,
`foundation/storage/kura/tests/check "$run"` passed on the restricted Kura test PATH:
25 Zig tests (including the vectors from `docs/canonical.md`), C fixture and all
five process groups. `foundation/storage/kura/tests/source-replay "$cli" "$W/work"`
passed both groups; Git status remained clean.

After separating the library, CLI and C fixture at `9d1b154`, on NixOS 26.05,
Linux 6.18.66 x86_64, `bootstrap/tests/build-replay "$W/work"` exited 0 from a
fresh local clone. All 25 Zig tests, the C fixture, five process groups (including
eight writers and the same 32 kill seeds listed below), source replay and bootstrap
isolation checks passed. The library's `src/` tree imported as
`tree,497,b3:27d79b2b222154475bebebe461ddb9daf326b8df9540537998528fe146ee552c`.
The internal recipe is `9d1b154:bootstrap/steps/kura.sh`. The separate executable
imports `src/kura.zig` as a named Zig module; the C export exists only in
`9d1b154:foundation/storage/kura/tests/c-abi/adapter.zig`.

At `bc3bb91` on NixOS 26.05, Linux 6.18.66 x86_64, from a clean local clone:
`bootstrap/tests/kura-replay "$W/work"` (fresh external `W`), exit 0.

- Restricted `PATH`: M0001 verified the archive and passed its smoke test. The step
  built the library and CLI, linked and executed a C ABI known-answer test, passed
  all 25 Zig tests, and matched the CLI's empty-blob digest. The compiler calls
  and optimization modes are in `bc3bb91:bootstrap/tools/kura`.
- The five process groups passed, including eight overlapping writers and 32
  `SIGKILL`/reopen checks. Seeds (delay in microseconds = seed modulo 8000):
  `42890 43755 60448 56505 20870 37783 1340 60165 10434 643 12696 56721
  18750 17327 44340 41053 3834 58139 62480 24425 5622 44231 49708 34485
  14898 44211 5000 49729 38830 11999 9252 65037`. Actual OS scheduling is not deterministic.
- The source tree was `tree,701,b3:cf2cdb39541a253af0ac920a02f21116b8bcf4b2a5d269ddffe53f85f2d36ae6`.
  Both materializations matched by `diff -r --no-dereference` and mode checks;
  touching files preserved the tree reference. Corrupting the blob for `kura.zig`
  made read and verify fail with its id. Republishing restored the original bytes and verify passed.
- Both caches existed inside the work directory, the fake `zig` was unused,
  the external sentinel HOME/TMPDIR remained empty and the clone's status stayed clean.
  These observable checks do not constitute a filesystem sandbox.

The implementation, format vectors and test sources are at `bc3bb91:foundation/storage/kura`;
the acceptance replay is at `bc3bb91:bootstrap/tests/kura-replay`.

## Divergences

- At the owner's direction, the CLI and acceptance tests are a separate verification
  command, rather than routine bootstrap outputs as originally specified in criterion 1.
  The routine Kura step builds only the embedded library. The owner can align the criterion
  with this build/verification split during review.
- KURA-ADR-0002 at `7426c1a` specifies `objects/<shard>/<id>`. A blob can contain
  the exact canonical bytes of a tree or node and both typed objects have the same id.
  Checking by magic alone would treat some opaque blobs as objects with outgoing edges.
  The owner approved `objects/<kind>/<shard>/<id>` for M0002. This changes placement only;
  ids and references retain KURA-ADR-0001 semantics. The design branch still needs to record
  the approved correction. The reopened-store test exercises coexistence and verification.

## Known limitations

- `SIGKILL` tests do not simulate power loss. Durability across power failure is argued from the
  publication protocol, not proven.
- Linux x86_64 only. KURA-ADR-0001's behaviour on case-insensitive filesystems is not tested.
- No build file: the Dandori build language has not been designed. The bootstrap invokes Zig directly.
- The unprivileged run covered mtime, hard links and modes; the conditional real `chown` assertion
  did not execute. The filesystem adapter requires Linux `/proc/self/fd`. A failed materialization
  may leave a partial destination. A failed create may leave an incomplete instance directory.
- Mutation fuzzing is bounded (2,048 seeded mutations plus malformed fixtures); no long-running
  coverage-guided fuzz campaign is claimed.

## Review

Separate review on 2026-12-10, by the design-session agent, which did not write the implementation.

Replay at `17680c3`, from a fresh clone, on `shosai` (NixOS 26.05, Linux 6.18.66 x86_64), using the
commands under *Evidence*. Work directories were outside the clone.

- `bootstrap/tests/build-replay`: exit 0, `libkura.a` built, and
  `PASS bootstrap_isolation_and_containment`.
- `foundation/storage/kura/tests/check` on the restricted `PATH`: exit 0. All 25 Zig tests passed, and
  so did the five process groups, including `seeded_sigkill_during_publication` with 32 seeds.
- `foundation/storage/kura/tests/source-replay`: both groups passed. The source tree id
  `b3:b58fe6e8…97cc` matches the implementer's, and `git status` stayed clean.

Code reading of `src/store.zig` and `docs/store.md` at `17680c3` confirms the publication protocol of
KURA-ADR-0002: temporary file, file sync, non-replacing `link`, directory syncs, then acknowledgement.
It also confirms verification of an existing copy on deduplication, with quarantine before unlink, and
verified reads.

Findings, for the owner to decide:

1. **Undeclared divergence: locking.**
   - The milestone's scope excludes locks, and KURA-ADR-0002 relies on idempotent, non-replacing
     publication rather than locks.
   - The implementation takes an exclusive `flock` on the instance for every publication, and a shared
     one for every read (`docs/store.md`, *Publication and recovery*).
   - Publication streams and hashes the whole blob while holding the exclusive lock. All writers, in
     threads and processes alike, are serialised, and readers wait.
   - This is correct, but it is a design choice the entry does not list. It would serialise parallel
     build actions in the next milestone.
2. **The library writes to `stderr`.** `publish` prints the quarantine message with `std.debug.print`
   (`src/store.zig:278`). The implementer reported this as well. An embedded library should return the
   event to its caller.
3. **The cost of syncing children.** Publishing a tree or node syncs five directories per direct child.
   This is correct, but it is unmeasured for large trees.

The two declared divergences (criterion 1 and the typed object layout) still need the owner's decision,
recorded in the entry and in KURA-ADR-0002 respectively.

Follow-up on 2026-12-10, after `093130a`:

- **Replay** at `093130a` from a fresh clone, with the same commands and platform: all checks exit 0.
  - `build-replay` passes.
  - All 26 Zig tests pass, along with six process groups. The new group is
    `competing_repairs_preserve_one_damaged_copy`; `seeded_sigkill_during_publication` again runs 32
    seeds.
  - Both source-replay groups pass, and `git status` stays clean.
- **Finding 1 is resolved.** Publication takes no lock.
  - Quarantine moves the damaged name with `renameat2(RENAME_NOREPLACE)` to a destination derived from the
    damaged inode. A stale concurrent repairer therefore finds that destination taken, and cannot move a
    good replacement away.
  - This protocol is now Linux-specific. A macOS port needs an equivalent exclusive rename.
- **Finding 2 is resolved.** `src/` no longer prints. Quarantine is reported through `store.repaired`
  and an optional callback.
- **Typed object layout.** It is now recorded in KURA-ADR-0002, by an in-place edit at the owner's
  request.
- **Criterion 1** still states the original wording. The owner's decision is that the bootstrap builds
  only the library, and that the CLI is part of the test kit.

Replay at the rewritten reference `3cb0259` on 2026-12-10, from a fresh clone, on the same platform:

- `build-replay` passed.
- All 26 Zig tests and the six process groups passed, including 32 `SIGKILL` seeds.
- Both source-replay groups passed, and `git status` was clean.
