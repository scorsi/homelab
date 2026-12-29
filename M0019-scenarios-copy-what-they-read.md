---
id: M0019
title: A scenario copies what it reads of the workspace, not the whole of it
status: proposed
products: [TEST, BUILD]
adrs: [HOMELAB-ADR-0008, HOMELAB-ADR-0011, TEST-ADR-0001, TEST-ADR-0002]
created: 2026-12-29
opened:
closed:
reference-revision:
---

# M0019 — A scenario copies what it reads of the workspace, not the whole of it

**Order**: this entry comes after M0018. It depends on nothing after it, and M0008 does not wait
for it. The index lists it at its place.

**Awaiting the owner's word**: this work is an entry of its own, as written here, or a
criterion of M0017. If it is merged into M0017, this entry is abandoned and its number is not
used again.

## Goal

After an edit of a source, `hlab-test` runs again the scenarios that read that source, and
only those. Today a scenario that works on the workspace is given a copy of the whole of it,
each file an input of its key: 45 of the 51 scenarios of the build product, and some of each
of the four other test files, run again after any change of any file, a README as the
engine. That is right, and wider than "what changed" (HOMELAB-ADR-0011).

## Scope

In:

- The content of an environment that copies the workspace states what it copies: the projects
  and the files of the root that the scenario reads. Nothing is implied: a scenario that needs
  the whole workspace says so, with its reason.
- Each scenario that has such a content is read again, and states its own: those that build a
  target of the repository, its project and what that project depends on; those that work on
  a fixture, the fixture and the projects whose namespaces it loads.
- The key of a run holds the files that are copied, and no other.

Out: a selection that the test command would compute from the build graph; any change of what
a scenario asserts.

## Prerequisites

- M0018 closed, so that a run of one command is what is measured.
- At opening, TEST-ADR-0002 says how a content states what it copies of the workspace.

## Acceptance criteria

1. After an edit of one source of a project, the scenarios whose contents hold that project
   are run again, and every other run is a hit.
2. After an edit of a file that no scenario copies, a document for one, every run is a hit.
3. A scenario that reads a file outside what it copies fails: the file is not in its
   environment. No scenario passes on a file that its key does not hold.
4. The scenarios that still copy the whole workspace are listed in the entry, each with its
   reason; `build-systemtest:handoff`, which builds the build product and the store, is one.
5. The time of `hlab-test run` after an edit of one source of the build engine is recorded,
   before and after.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| A kept pass is trusted on its key alone | HOMELAB-ADR-0011 | Criterion 3 |
| A required choice is never implied | `AGENTS.md`, "No defaults" | A content that states nothing is refused |

## Build and test

The installed build engine builds; `hlab-test` tests. The seed is unchanged.

## Demonstration

Edit a README, run `hlab-test`: nothing runs. Edit a source of the store, run it: the
scenarios of the store and those that build it run, and no other.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- What a scenario reads is stated by hand, and found wrong only when the scenario fails.
- A scenario that builds the engine depends on most of `system/`: for those the gain is small.

## Unblocks

Nothing waits for it.

## Review
