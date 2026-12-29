---
id: M0017
title: The test command, run on the workspace, runs again only what changed
status: opened
products: [TEST, BUILD, PACKAGE]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0008, HOMELAB-ADR-0011, PACKAGE-ADR-0001, TEST-ADR-0001, TEST-ADR-0002]
created: 2026-12-29
opened: 2026-12-29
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
nothing. This milestone makes the reuse real and removes the script. Its contracts are
TEST-ADR-0001 and TEST-ADR-0002; `system/test-cli/docs/landing.md` is the design note, which
the milestone turns into the documents of the product.

## Scope

In:

- **The command**: `hlab-test run --config FILE [LABEL...]`, started in the workspace. The
  fourteen options of `test-command run` become lines of one configuration file, each
  required: the installed `hlab-build` and `hlab-package` with their configurations, the
  store, the action index, the index of passes, the scratch and the work directory. Nothing
  has a default, and no file is looked for at a fixed place. **A request states no source
  revision**: the workspace is tested as it is, committed or not.
- **`hlab-test` installed**: a built package of `system/test-cli`, installed by the package
  system. The runner stays what a scenario names by label.
- **The scenarios are found**: without a label, the command asks for every scenario of the
  workspace that is `:asked :with-workspace`.
- **A scenario states how it is asked**, the required field `:asked` of `defscenario`:
  `:with-workspace`, with its passes kept; or `:by-name`, asked by its label alone, run each
  time and never kept, for a verdict that depends on what no key can hold.
- **The index of passes is kept between runs**, with the store and the action index.
- **A key holds every input of a verdict.** The build configuration that a run is given
  enters its key by its bytes. `build-systemtest:hidden-runs`, whose verdict depends on what
  the test configuration hides, and every scenario that needs the network or a program of
  the host, are `:by-name`.
- **A scenario copies what it reads of the workspace, not the whole of it.** The content of an
  environment that copies the workspace names the projects and the entries of the root that
  it copies (TEST-ADR-0002). Nothing is implied: a scenario that needs the whole workspace
  says so, with its reason. Each scenario that has such a content is read again and states
  its own: those that build a target of the repository, its project and what that project
  depends on; those that work on a fixture, the fixture and the projects whose namespaces it
  loads. The key of a run holds the files that are copied, and no other.
- **What goes**: `bootstrap/gate.sh`; the scenario `bootstrap:gate-order`; the lists
  `gate.labels`, `on-demand.labels` and `hidden.labels` and the suite `checks labels`; the
  rows `seed-evaluated` and `seed-planned` of `hidden-runs`. Every scenario left in
  `bootstrap/test.sexp` is `:by-name`. The documents follow.

Out:

- **The native tests run by `hlab-test`, and the test product judged by scenarios**: M0018.
  Until then a build of a product runs its native tests (register, temporary), and the
  suites of `test-testkit:checks` are commands, run by whoever changes the test product.
- **What the toolchain roots hold, as an input of a key**: with toolchains as packages, M0011.
  Until then a change of a toolchain root is followed by a run from nothing.
- A selection of what a scenario copies that the test command would compute from the build
  graph: a scenario states it.
- The pins, the fetch and the update: M0010 and M0011.

## Prerequisites

- M0007 closed.
- HOMELAB-ADR-0011, accepted on 2026-12-29.
- TEST-ADR-0001 and TEST-ADR-0002 as revised on 2026-12-29: the request and its configuration
  file, `:asked`, the build configuration in a key, no source revision, and what a copy of
  the workspace holds.

## Contracts

Settled by the two records: the request, the configuration and its lines, `:asked` and what
`:by-name` means for reuse, what a key holds, the revision of a candidate of a test, and
that a content names what it copies of the workspace.

Left to the documents of the product, in this milestone:

- the text of each line of the configuration and of each of its errors;
- what makes a directory the root of a workspace, and the refusal of one that is not;
- where the output and the trace of a request are under the work directory;
- the new version of the encoding of a key, with the bytes of a build configuration, and its
  known-answer vectors: every pass kept under the old version is a miss once;
- the package of `hlab-test`, declared in `system/test-cli` as `hlab-build` is in its project.
- the form in which a content names the projects and the entries of the root that it copies,
  and the refusal of one that names nothing.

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
   inputs hold an artifact built from it, or a copy of that source, is made again, and no
   run that holds neither.
6. **The build configuration changes**: after a change of one line of it, every run that is
   given the configuration is made again, and no other.
7. **What a configuration hides**: `hidden-runs` is not asked by a run without a label; asked
   by name twice, it runs twice.
8. **What no key holds**: every scenario `:by-name` runs each time it is named, and the index
   of passes never holds an entry of it.
9. `hlab-test` is installed from a candidate by `hlab-package`, and the installed command
   tests the workspace.
10. `bootstrap/gate.sh`, `bootstrap:gate-order`, the three lists and `checks labels` are gone.
    No document of `main` says that a script judges a revision.
11. A run from nothing, with a new index of passes, a new store and a new action index, passes
    on the reference revision. On indexes that were kept, a defect planted in the build
    engine, one in the package manager and one in the store, each of which a scenario finds,
    makes `hlab-test` exit with 1: the runs that hold the changed artifact are made again.
12. **A source that some scenarios copy**: after an edit of one source of a project, the
    scenarios whose contents hold that project are run again, and every other run is a hit.
    After an edit of a file that no scenario copies, a document for one, every run is a hit.
13. A scenario that reads a file outside what it copies fails: the file is not in its
    environment. No scenario passes on a file that its key does not hold.
14. The scenarios that still copy the whole workspace are listed in this entry, each with its
    reason; `build-systemtest:handoff`, which builds the build product and the store, is one.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| A kept pass is trusted on its key alone | HOMELAB-ADR-0011 | Criteria 4 to 8, 12 and 13 |
| A required choice is never implied | `AGENTS.md`, "No defaults" | Criteria 2, 3 and 14 |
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

None identified.

## Known limitations

- Between this entry and M0018 the native tests are five builds, and the suites of
  `test-testkit:checks`, nine once `labels` is gone, as many commands: one command does not
  yet say everything.
- **The copies are the larger part of this entry by count**: each scenario that copies the
  workspace is read again, 45 of the 51 of the build product and some of each other test
  file. What a scenario reads is stated by hand, and found wrong only when the scenario
  fails. A scenario that builds the engine depends on most of `system/`: its gain is small.
- Nothing collects the files of a pass that is no longer indexed: the store grows.
- A tool that was wrong leaves passes that are wrong. A run from nothing is the answer, asked
  by a person.
- The test command and the runner come from one revision (TEST-ADR-0002): a workspace that
  changes the interface between them is tested by the `hlab-test` that it builds, installed
  first.

## Carried from M0007

**How a revision is judged until criterion 10 is met**: by the script `sh bootstrap/gate.sh
WORK`, from a clean checkout, in a work directory that is new: nine lines `STEP passed`, about
fifty minutes. It builds from nothing, runs the native tests of the five products, the ten
suites of `test-testkit:checks`, and asks the test command for the labels of
`bootstrap/gate.labels`, then for `bootstrap/hidden.labels` with the toolchains hidden. It is
a temporary arrangement of the register of decisions, and this milestone removes it.

- **A false red of that script**: the suite `checks isolation` compares the whole mount table
  of the host. When `systemd-tmpfiles-clean` runs during it, two of its cases fail; run again.
- **The scenarios asked on demand today** are the seven labels of `bootstrap/on-demand.labels`:
  `bootstrap:chain`, `gate-order`, `ocaml-real`, `rust-real`, `rust-update`, `zig-real`, and
  `build-systemtest:hidden-runs`, which the script's second request asks. One that is asked
  by hand is asked with a directory of passes that is new. They become `:by-name`;
  `gate-order` goes with the script.
- **Where the scenarios are**: 51 in `system/build-systemtest`, 11 in
  `system/package-systemtest`, seven in `foundation/content-addressed-store`, one in
  `foundation/sexp-lang`, eight in `bootstrap/test.sexp`. Each has its rows in a document of
  its project, `docs/cases.md` or `docs/scenarios.md`, or `bootstrap/tests/README.md`.
- **No engine is installed on the host today.** The script builds one at each run. The first
  act of this milestone is to have one: the engine that a run of the script restored, or the
  seed, once; then the package system installs it.
- **Observed in M0007 and not changed**: after `bootstrap/tools/update.sh` passes, the pin
  directory has the mode `0700` and its files `0600`, with the same bytes;
  `bootstrap/tests/zig-check.sh` and `zig-interrupt.sh` are started by nothing; the keys of
  two generations of the engine were equal, which no row asserts.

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
| The scenarios of the bootstrap | « Oui à la demande seulement », 2026-12-29 | here: `:by-name`; they leave in M0011 but the seed's |
| What stays native | the language's native targets and their `.cases` corpora, 2026-12-27 and 2026-12-29; the unit tests of code in its own language | HOMELAB-ADR-0011 |
| The harness that judges the test product from outside | « Pour la disparition du harnais, dans M0018 », 2026-12-29 | M0018: its cases become scenarios |
| The scenarios that copy the whole workspace | « je dirais de mettre M0019 dans M0017 plutôt sinon on va encore tout ralentir », 2026-12-29 | here: criteria 12 to 14 (M0019 was a proposed entry for this work, merged here and removed by the owner before it was opened; its number is not reused) |

## Unblocks

M0018; and every later milestone, whose criteria name `hlab-test` and scenarios.

## Review
