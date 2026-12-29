---
id: M0017
title: The test command, run on the workspace, runs again only what changed
status: proposed
products: [TEST, BUILD, PACKAGE]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0008, HOMELAB-ADR-0011, PACKAGE-ADR-0001, TEST-ADR-0001, TEST-ADR-0002]
created: 2026-12-29
opened:
closed:
reference-revision:
---

# M0017 — The test command, run on the workspace, runs again only what changed

**Order**: this entry comes right after M0007 and before M0018 and M0008. Its number is the next
free one; the index lists it at its place.

## Goal

One runs `hlab-test` at the root of the repository, and it runs again what changed and only
that, as the build system does. **`hlab-test` says whether a revision is good**; a review by
an agent says whether a milestone is complete (HOMELAB-ADR-0008). Nothing else judges: no
script, no launcher, no list kept by hand, and no run from nothing as the routine.

M0007 delivered the scenarios, the key of a run and the index of passes. What it left is a
script, `bootstrap/gate.sh`, which gives each request a new index and runs everything from
nothing. This milestone makes the reuse real and removes the script. Its design is
`system/test-cli/docs/landing.md`.

## Scope

In:

- **The command**: `hlab-test run --config FILE [LABEL...]`, started in the workspace. The
  fourteen options of `test-command run` become lines of one configuration file, each
  required: the installed `hlab-build` and `hlab-package` with their configurations, the
  store, the action index, the index of passes, the scratch and the work directory. Nothing
  has a default, and no file is looked for at a fixed place.
- **`hlab-test` installed**: a built package of `system/test-cli`, installed by the package
  system. The runner stays what a scenario names by label.
- **The scenarios are found**: without a label, the command asks for every scenario of the
  workspace that its declaration puts in a run on the workspace.
- **A scenario states how it is asked**, a required field of `defscenario`: of a run on the
  workspace, with its passes kept; or by name only, always run and never a hit, for a verdict
  that depends on what no key can hold.
- **The index of passes is kept between runs**, with the store and the action index.
- **A key holds every input of a verdict.** The build configuration that a run is given
  enters its key by its bytes. `build-systemtest:hidden-runs`, whose verdict depends on what
  the test configuration hides, and every scenario that needs the network or a program of
  the host, are by name only.
- **What goes**: `bootstrap/gate.sh`; the scenario `bootstrap:gate-order`; the lists
  `gate.labels`, `on-demand.labels` and `hidden.labels` and the suite `checks labels`; the
  rows `seed-evaluated` and `seed-planned` of `hidden-runs`. Every scenario left in
  `bootstrap/test.sexp` is by name only. The documents follow.

Out:

- **The native tests and the suites of `checks` run by `hlab-test`**: M0018. Until then a build
  of a product runs its native tests (register, temporary), and the ten suites are ten
  commands, run by whoever changes the test product.
- **What the toolchain roots hold, as an input of a key**: with toolchains as packages, M0011.
  Until then a change of a toolchain root is followed by a run from nothing.
- **A narrower copy of the workspace**: 45 scenarios of the build product copy the whole
  workspace, so any change of any file runs them again. Right, and wider than "what
  changed". Narrowing it is not written as an entry.
- The pins, the fetch and the update: M0010 and M0011.

## Prerequisites

- M0007 closed.
- HOMELAB-ADR-0011 accepted.
- At opening, TEST-ADR-0001 and TEST-ADR-0002 revised for: the configuration file; the field
  of a scenario and what "by name only" means for reuse; the build configuration in a key;
  and whether a request still states a source revision.

## Acceptance criteria

1. `hlab-test run --config FILE`, started in the workspace without a label, asks for every
   scenario of a run on the workspace, and exits with 0. Started again at once, every run is
   a hit, and no test program is started.
2. A line that is missing from the configuration, an option other than `--config`, and a
   working directory that is no workspace are each refused, with nothing started.
3. A `defscenario` without the field is refused when the request is planned, located.
4. **One scenario's input changes**: after an edit of a namespace or of a fixture that one
   scenario loads, the runs of that scenario are made again and every other run is a hit.
5. **The engine changes**: after an edit of a source of the build engine, every run whose
   inputs hold an artifact built from it, or a copy of the workspace, is made again, and no
   run that holds neither.
6. **The build configuration changes**: after a change of one line of it, every run that is
   given the configuration is made again, and no other.
7. **What a configuration hides**: `hidden-runs` is not asked by a run without a label; asked
   by name twice, it runs twice.
8. **What no key holds**: every scenario that is by name only runs each time it is named, and
   the index of passes never holds an entry of it.
9. `hlab-test` is installed from a candidate by `hlab-package`, and the installed command
   tests the workspace.
10. `bootstrap/gate.sh`, `bootstrap:gate-order`, the three lists and `checks labels` are gone.
    No document of `main` says that a script judges a revision.
11. A run from nothing, with a new index of passes, a new store and a new action index, passes
    on the reference revision; and each of the planted mistakes of M0007 that a scenario
    finds makes `hlab-test` exit with 1 on indexes that were kept.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| A kept pass is trusted on its key alone | HOMELAB-ADR-0011 | Criteria 4 to 8 |
| A required choice is never implied | `AGENTS.md`, "No defaults" | Criteria 2 and 3 |
| The seed is outside the test path | HOMELAB-ADR-0011 | Criterion 10 |
| Only a pass is recorded | TEST-ADR-0001 | Criterion 11 |

## Build and test

The installed build engine builds what the scenarios name; `hlab-test` tests it. The seed is
unchanged, and is used only if no installed engine can build the revision.

## Demonstration

Install `hlab-test`. Run it in the workspace; run it again; edit one fixture and run it again.

## Evidence

None yet.

## Divergences

None identified, provided HOMELAB-ADR-0011 is accepted.

## Known limitations

- Between this entry and M0018 the native tests are five builds and the suites of `checks`
  ten commands: one command does not yet say everything.
- A change of any file runs again every scenario that copies the workspace.
- Nothing collects the files of a pass that is no longer indexed: the store grows.
- A tool that was wrong leaves passes that are wrong. A run from nothing is the answer, asked
  by a person.

## Carried from M0007

What the owner decided or deferred in M0007 that a later milestone must know.

| Item | The owner's word | Where it goes |
|---|---|---|
| The starts that `handoff` does not see: a test executable or an archiver started twice, and the order of the starts | « drop, mais log », 2026-12-29 | nowhere: a known limitation. What would carry it is a tracer under two builds |
| Where `handoff` lives | `build-systemtest`, 2026-12-28, and he is not sure that it is the right place | stays; its section is written to move |
| The store's ownership check | one native program, 2026-12-27; a second owner in an environment « plus tard »; in M0009 « ouais osef », 2026-12-29 | M0009 |
| `minisign` on the workstation, and the signature of a Zig pin | `later`, 2026-12-27 | M0011, with the update of a pin by the package system |
| `third-party/`, its fetch and its shell test | « c'est du code temporaire qui sera ensuite géré par le package manager », 2026-12-27 | M0010 |
| Rust artifacts hold the scratch path in their debug information | later, 2026-12-27 | M0012, whose fifth criterion compares builds |
| The build engine cannot clear a scratch directory that holds a directory without write permission | outside the milestone, 2026-12-25 | not placed: a defect of the engine, for the owner |
| The native tests | « Oui, (a) puis (b) parfait », 2026-12-29: run by the build today, by the test command then | M0018 |
| The scenarios of the bootstrap | « Oui à la demande seulement », 2026-12-29 | here: by name only; they leave in M0011 but the seed's |
| What stays native | the language's native targets and their `.cases` corpora, 2026-12-27 and 2026-12-29; the test product judged from outside | HOMELAB-ADR-0011 |

## Unblocks

M0018; and every later milestone, whose criteria name `hlab-test` and scenarios.

## Review
