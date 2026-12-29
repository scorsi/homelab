---
id: M0018
title: The test command runs every test, the native ones and those of the test product itself
status: proposed
products: [TEST, BUILD]
adrs: [HOMELAB-ADR-0005, HOMELAB-ADR-0008, HOMELAB-ADR-0011, BUILD-ADR-0002, BUILD-ADR-0003, TEST-ADR-0001, TEST-ADR-0002]
created: 2026-12-29
opened:
closed:
reference-revision:
---

# M0018 — The test command runs every test, the native ones and those of the test product itself

**Order**: this entry comes after M0017 and before M0008. The index lists it at its place.

## Goal

The build system compiles the tests native to a language, and the test system runs them
(HOMELAB-ADR-0011): `hlab-test`, run on the workspace, runs the scenarios and the native
tests, and runs again only those whose inputs changed. Nothing of them is rewritten.

**The test product is judged as the others are**: by scenarios, which the installed
`hlab-test` runs on the test command that the workspace builds. The harness that judged it
from outside, `test-testkit:checks`, leaves; its cases become scenarios. After this milestone
one command says whether a revision is good, and a build runs no test.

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
- **A new project, `system/test-systemtest`**: the system tests of the product `test`, as
  `build-systemtest` and `package-systemtest` are for theirs. Its scenarios place the test
  command and the runner that the workspace builds in an environment, start that command
  there, and read what it did.
- **The cases of the suites of `test-testkit:checks`** become scenarios of that project: the
  known-bad corpus that yields each class, the matrices of faults that the tracer drives
  (supervision, passes, isolation), the runner, the formats and their known-answer vectors,
  the tracer. A matrix is a scenario whose tests walk its table of sites, as
  `package-systemtest:install-faults` does.
- **`test-testkit:checks` is removed**, with its frame, its table of numbers and its unit
  tests. `test-testkit` keeps what scenarios place: the tracer and the box.
- The temporary row of the register on test actions is removed; the documents follow.

Out: rewriting a native unit test as a scenario; the store's ownership check (M0009).

## Prerequisites

- M0017 closed.
- TEST-ADR-0001 and TEST-ADR-0002 as M0017 left them.

## Contracts to settle

At opening, in TEST-ADR-0001 and in the documents of the build product:

- how a request names a native test, and how one is found without a label;
- whether a native test states how it is asked, as a scenario does with `:asked`;
- what a test target reports with its executable: its arguments, its environment and the
  inputs that it declares for its run;
- what a scenario that starts the test command inside an environment needs of the host, as a
  capability: user, PID and mount namespaces inside those of its run, and the right of a
  process there to trace its children.

## Steps

Each step ends on a revision that `hlab-test` passes, and can be landed alone.

1. **The native tests.** The rules report a test's executable and its inputs; `hlab-test` finds
   and runs them; a build runs none. Criteria 1 to 4 and 9.
2. **The first scenario of `system/test-systemtest`**: the smallest suite, `small`, 17 cases.
   It shows that the test command that the workspace builds runs inside an environment. **If
   it does not, the orchestrator tells the owner before anything else is written.**
3. **The suites one by one**, each in a landing of its own: `runner` (22), `formats` (12) and
   `vectors` (6), `tracer` (13), `acceptance` (19), then the three matrices, `passes` (157),
   `supervision` (260), `isolation` (264). For each: its scenarios; the planted mistakes that
   the suite found, replayed on the scenarios (criterion 7); then the suite is removed from
   `checks`, with its number.
4. **The harness leaves**: `test-testkit:checks`, its frame and its unit tests, when its last
   suite is gone. Criterion 8.

After step 1 one command runs every test but those of the test product. If the milestone must
be cut, it is cut after step 2 or between two suites: what is not done stays a suite of
`checks`, run by hand, and goes to an entry of its own.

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
5. Each case of the nine suites is a row of a scenario of `system/test-systemtest`, or is
   listed in this entry as dropped, with its reason. The entry gives, for each suite, the
   cases carried and the cases dropped.
6. A workspace whose test command passes every run fails those scenarios, run by the installed
   command.
7. For each suite, the planted mistakes that it found, which
   `system/test-testkit/docs/checks.md` lists, are found by its scenarios before it is removed.
8. `test-testkit:checks`, its frame and its table of numbers do not exist. No program outside
   the test command starts a test or holds an assertion.
9. The language's native targets and their corpora are unchanged, and are run by `hlab-test`.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The test system alone tests | HOMELAB-ADR-0011 | Criteria 1, 2 and 8 |
| The test product is judged by an installed one | HOMELAB-ADR-0011 | Criterion 6 |
| A failing run never invalidates a compilation | BUILD-ADR-0003 | Criterion 3 |
| A kept pass is trusted on its key alone | HOMELAB-ADR-0011 | Criterion 4 |

## Build and test

The installed build engine builds; `hlab-test` tests. The seed is unchanged.

## Demonstration

`hlab-test run` in the workspace; edit one unit test; run again. Then a workspace whose test
command passes everything: the installed command fails it.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- **The size.** The nine suites hold about 770 cases: 19, 260, 157, 17, 22, 264, 6, 12 and
  13. 681 of them are three matrices of faults, driven by the tracer, with tables of sites.
  The harness is about 17,000 lines of OCaml, the tracer and the box apart. Steps 3 and 4 are the larger part of this
  entry by far, and are ordered so that it can be cut.
- **Judge and judged share one origin** (HOMELAB-ADR-0011): the installed `hlab-test` is an
  earlier test product. When a workspace changes the interface between the command and its
  runner, the `hlab-test` that it builds is installed first (TEST-ADR-0002), and that revision
  is then judged by itself: a review reads such a change.
- Whether the test command runs inside an environment of the process backend, with the
  namespaces that it makes and the tracer that a matrix places, is known only by running it:
  step 2.
- The suite `isolation` compares the whole mount table of the host: it fails when
  `systemd-tmpfiles-clean` runs during it, and is run again. Its scenarios say what they
  compare inside an environment instead.
- Until this entry is done, a build of a product runs its native tests, and the suites that
  are left are commands run by hand: a temporary row of the register of decisions.

## Unblocks

M0008, whose Zig test is then a test like the others; a run of one command on every later
milestone.

## Review
