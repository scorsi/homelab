---
id: M0018
title: The test command runs the native tests; the build engine runs none
status: proposed
products: [TEST, BUILD]
adrs: [HOMELAB-ADR-0005, HOMELAB-ADR-0008, HOMELAB-ADR-0011, BUILD-ADR-0002, BUILD-ADR-0003, TEST-ADR-0001, TEST-ADR-0002]
created: 2026-12-29
opened:
closed:
reference-revision:
---

# M0018 — The test command runs the native tests; the build engine runs none

**Order**: this entry comes after M0017 and before M0008. The index lists it at its place.

## Goal

The build system compiles the tests native to a language, and the test system runs them
(HOMELAB-ADR-0011): `hlab-test`, run on the workspace, runs the scenarios and the native
tests, and runs again only those whose inputs changed. Nothing of them is rewritten. The ten
suites with which the test product is judged from outside are run the same way. After this
milestone **one command says whether a revision is good**, and a build runs no test.

## Scope

In:

- **The rules of a test** (Rust, OCaml, C): a test target has its compilation, whose output is
  its executable, and no action that runs it. What a run needs is reported with the artifact:
  the executable, its arguments and the inputs that the target declares for its run.
- **The test command**: a native test is a test run of a program that states no class
  (TEST-ADR-0001): status 0 is a pass. Without a label, the command finds the test targets of
  the workspace as it finds the scenarios; a request may name one.
- **The key of such a run** holds the executable and each declared input by reference, as
  for a scenario.
- **The ten suites of `test-testkit:checks`** are native tests. They judge the test product
  from outside: a program that links nothing of it starts the test command and reads what it
  did, on a known-bad corpus and on matrices of faults. The installed `hlab-test` runs each
  suite, with the test command that the workspace builds, its runner, the tracer and the
  tables as inputs. What is judged is the built command, not the one that runs. When a
  workspace changes the interface between the command and its runner, the installed command
  runs the suites first, and the built one is installed after they pass.
- The temporary row of the register on test actions is removed; the documents follow.

Out: rewriting a native test as a scenario; the store's ownership check (M0009).

## Prerequisites

- M0017 closed.
- TEST-ADR-0001 and TEST-ADR-0002 as M0017 left them.

## Contracts to settle

At opening, in TEST-ADR-0001 and in the documents of the build product:

- how a request names a native test, and how one is found without a label;
- whether a native test states how it is asked, as a scenario does with `:asked`;
- what a test target reports with its executable: its arguments, its environment and the
  inputs that it declares for its run;
- what of the host a suite of `checks` needs, stated as a capability: user, PID and mount
  namespaces, the right to trace its children.

## Acceptance criteria

1. `hlab-test run`, on the workspace and without a label, runs every native test that a build
   of the five products runs today, about 410, counted by product at the opening, and the
   scenarios.
2. `hlab-build build --product P` starts no test: its trace has no request of a run of a test.
3. A native test that fails makes `hlab-test` exit with 1 and leaves its compilation reusable;
   the build that compiled it passes.
4. After an edit of one test's source, that test is compiled and run again, and every other
   run is a hit. After an edit of an input that a test declares for its run, it runs again
   without being compiled.
5. The ten suites are runs of `hlab-test`, each held to its number of cases, which the frame of
   `checks` reads in `system/test-testkit/src/checks.ml`. With nothing of the test product
   changed, each is a hit.
6. A workspace whose test command passes every run fails the suites, run by the installed
   command.
7. The language's native targets and their corpora are unchanged, and are run by `hlab-test`.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The test system alone tests | HOMELAB-ADR-0011 | Criteria 1 and 2 |
| The framework is checked from outside | HOMELAB-ADR-0008 | Criteria 5 and 6 |
| A failing run never invalidates a compilation | BUILD-ADR-0003 | Criterion 3 |
| A kept pass is trusted on its key alone | HOMELAB-ADR-0011 | Criterion 4 |

## Build and test

The installed build engine builds; `hlab-test` tests. The seed is unchanged.

## Demonstration

`hlab-test run` in the workspace; edit one unit test; run again.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- Whether the ten suites pass under the supervisor of a run, with the namespaces that they
  make and the tracer that they start, is known only by running them.
- The suite `isolation` compares the whole mount table of the host: it fails when
  `systemd-tmpfiles-clean` runs during it, and is run again.
- Until this entry is done, a build of a product runs its native tests, and the ten suites are
  ten commands: a temporary row of the register of decisions.

## Unblocks

M0008, whose Zig test is then a test like the others; a run of one command on every later
milestone.

## Review
