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
- What is on `main` was tested when it landed: whoever seeds an engine replays no test.
- The three systems are written with the common language: a scenario cannot judge the
  interpreter that evaluates it.

## Decision

- **The build system alone builds.** Every artifact of the repository is the output of an action
  of the build engine. Its own first engine is the one exception: the seed.
- **The test system alone tests.** A check of the repository is a scenario in the common
  language, asked of the test command, and a revision is judged by such requests on what the
  build system built. No script, launcher or other system holds an assertion.
- **The package system alone provides what comes from outside**: pins, fetching, verification
  and updates, and the installation of packages, toolchains included. The build engine is given a
  root and an identity for each toolchain, and fetches nothing.
- **The bootstrap is a seed**: a short script that makes a first build engine from pinned inputs,
  for the moment when no build engine can be used. It builds nothing else and tests nothing. The
  engine it gives then builds the repository, the build engine included.
- **The seed is outside the test path.** No test, scenario, landing check or acceptance criterion
  starts from the seed, goes through it or judges what it made. A revision is built by a build
  engine that exists, named explicitly: the one of the revision before it, or a seed when none
  can build it.
- **What stays native**, and no more:
  - what tests the common language itself: its native test targets and the corpora that they read;
  - the test system's judgment of itself from outside, which a scenario cannot give.
- **Tests native to a language** are compiled by the build system. Which system runs them is the
  open question below; until it is decided, BUILD-ADR-0003 stands.
- **Amended with this record**: the handoff criterion and the verification of HOMELAB-ADR-0006,
  and the sixth item of HOMELAB-ADR-0008. Offline recovery is untouched.

## Rejected alternatives

- Judging each revision by seeding again from nothing: a path used once becomes the start of every
  check, the seed a second builder, and a script a judge.
- Testing the seed's scripts with every revision: the repository waits on a path it does not use.
- Pins kept by the bootstrap and read by the package system: one duty with two owners.
- No seed, the chain starting from a kept binary: no pinned source would explain it.
- The language's tests as scenarios: the judge would be made of what it judges.

## Consequences

- A seed is exercised rarely: it may be found broken when needed, and is repaired then.
- Trust in the chain of engines rests on a scenario, an engine that builds itself to the same
  bytes, not on seeding at each revision.
- Until toolchains are packages, what provides the seed's compilers is temporary: see the register.
- A milestone owes no bootstrap procedure unless it changes the seed.

## Open questions

- Whether the test command also runs the tests native to a language, the build engine then
  compiling them and running none (open in TEST-ADR-0001): the owner's, before the next milestone.
- How a seed obtains its compilers from pins that the package system owns, without evaluating a
  recipe: with toolchains as packages.

## Verification

- A review finds no start of a file of `bootstrap/` in what judges a revision, and no assertion
  outside the test system and the two native exceptions.
- Each pin exists once, under the package system, once toolchains are packages.
- A scenario asked on demand, when the seed changes or is to be used, shows that the engine it
  gives builds the build engine of its revision.
