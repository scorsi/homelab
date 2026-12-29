---
id: HOMELAB-ADR-0011
title: One system builds, one tests, one provides; the bootstrap is a seed
status: proposed
importance: structural
owner: HOMELAB
created: 2026-12-29
accepted:
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0005, HOMELAB-ADR-0006, HOMELAB-ADR-0008, HOMELAB-ADR-0009, BUILD-ADR-0003, PACKAGE-ADR-0001, TEST-ADR-0001]
---

# HOMELAB-ADR-0011 — One system builds, one tests, one provides; the bootstrap is a seed

## Context

- The repository is built and tested by the systems it is made of. The owner wants each duty in
  one system: a duty held in two places is where documents cross and work goes the wrong way.
- A first build engine cannot be built by a build engine (HOMELAB-ADR-0006). That is one moment,
  not a path that the rest of the repository goes through.
- What is on `main` was tested when it landed: whoever seeds an engine replays no test. Testing
  is asked as building is: on the workspace, and what did not change is not done again.
- The three systems are written with the common language: a scenario cannot judge the
  interpreter that evaluates it.

## Decision

- **The build system alone builds.** Every artifact of the repository is the output of an action
  of the build engine. Its own first engine is the one exception: the seed.
- **The test system alone tests.** The test command runs every test: scenarios in the common
  language, and the tests native to a language, which the build system compiles. No script,
  launcher or other system holds an assertion, runs a test or judges a revision.
- **Run on a workspace, the test command runs again what changed, and only that**, as a build
  does. A pass that is kept is trusted on its key alone: a key holds every input that the
  verdict depends on, and a run whose verdict depends on anything else is never kept.
- **The package system alone provides what comes from outside.** The pins are files of the
  repository that it owns; it fetches, verifies and updates what they name, and installs
  packages, toolchains included. The build engine is given a root and an identity for each
  toolchain, and fetches nothing. The three commands that a host runs are installed by it:
  `hlab-build`, `hlab-package`, `hlab-test`.
- **The bootstrap is a seed**: a short script, written for that one use, that makes a first build
  engine when no build engine can be used. It fetches by itself the archives that seeding needs,
  and those alone, reading their pins as plain data: one file for a pin, the one that the package
  system updates. It builds nothing else, updates nothing and tests nothing.
- **The seed is outside the test path.** No test, scenario or acceptance criterion starts from
  the seed, goes through it or judges what it made. A revision is built by an installed build
  engine, named explicitly, or after a seed when none can build it.
- **What says that a revision is good is `hlab-test`, run on it**; what says that a milestone is
  complete is the review of its entry (HOMELAB-ADR-0008). Nothing else judges either.
- **A check of a product is a scenario.** Written natively, and no more: the unit tests of code
  in its own language; what tests the common language itself, its native test targets and the
  corpora that they read; and the test system's judgment of itself from outside, which a
  scenario cannot give.

## Rejected alternatives

- Judging each revision by seeding again from nothing: a path used once becomes the start of every
  check, the seed a second builder, and a script a judge.
- A launcher that sequences builds, suites and requests: a second thing that decides what runs.
- Pins of the seed apart from the package system's, or a seed that fetches nothing: two versions
  of a toolchain drift, and a seed is used exactly when nothing can give it a toolchain.
- No seed, the chain starting from a kept binary: no pinned source would explain it.
- The language's tests as scenarios: the judge would be made of what it judges.

## Consequences

- A seed is exercised rarely: it may be found broken when needed, and is repaired then.
- A key that lacks an input turns a kept pass into a wrong one: each input is in the key, or the
  pass is not kept. A run from nothing is an act for a doubt, not the routine.
- Trust in the chain of engines rests on a scenario, an engine that builds itself to the same
  bytes. What holds until each duty is in its system is temporary, and is in the register.

## Open questions

- How a request names a test native to a language, and how the test system's judgment of itself
  is asked without a launcher: each with the milestone that needs it.

## Verification

- Change one input of one scenario: that scenario alone runs again. Change an input that no key
  held before: the runs that depend on it are made again.
- A review finds no assertion and no start of a test outside the test command, and no start of a
  file of `bootstrap/` in what tests a revision.
- Each pin is one file set; a change of it by the package system is what the seed then fetches.
- A scenario asked by name, when the seed changes or is to be used, shows that the engine it
  gives builds the build engine of its revision.
