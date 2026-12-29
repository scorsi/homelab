---
id: M0017
title: The test command, run on the workspace, runs again only what changed
status: closed
products: [TEST, BUILD, PACKAGE]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0008, HOMELAB-ADR-0011, PACKAGE-ADR-0001, TEST-ADR-0001, TEST-ADR-0002]
created: 2026-12-29
opened: 2026-12-29
closed: 2026-12-29
reference-revision: e5bdb5a8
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

- **First advance of `main`** (`9cf947da` to `37cd339d`, documentation only): the orchestrator ran
  `sh bootstrap/gate.sh WORK` from a clean checkout of `37cd339d` on `shosai` (NixOS, Linux 6.18.66,
  x86-64), from 2026-12-29 12:21:26 to 12:58:17 CET. Exit status 0, nine lines ending in `passed`;
  the journal showed no suspend or system temporary-directory cleanup during the run.
  `claude-sonnet-5-6` wrote the changes in `84be16b3` and `37cd339d`. `gpt-6.2-sol` reviewed them;
  the orchestrator checked the last three corrections in the diff, which the reviewer did not reread.
- **First engine installed**: `gpt-6.2-sol` replayed the host procedure written by `claude-fable-5-2`
  from a clean checkout of `37cd339d` on the same host. The procedure is now published at
  `e5bdb5a8:system/test-cli/docs/host.md:130-213`.
  `hlab-package` installed both commands under `~/.local/state/hlab/installed/1`. The second identical
  `hlab-build build` request for `--product build` exited 0: 132 hits, no executions. Not verified by another agent.

- **Second advance of `main`** (`37cd339d` to `be443d59`, six commits): `claude-opus-5-6` made
  `:asked` required and made runs by name skip pass lookup and publication (`3fa9bb27`), then
  added the reference of the supplied build configuration's bytes to version 2 of the run key
  (`2416f396`). `gpt-6.2-sol` wrote the version 2 known-answer vectors and the harness's
  independent readers from the specification without reading the test product's sources (`06a91120`).
  A separate `gpt-6.2-sol` session wrote the tests (`3d0504f4`, `729273e5`, `be443d59`):
  63 lines added, 22 removed, no new fixture or case. A static review by `gpt-6.2-sol` at high
  effort found no blocking or major issues and five minor ones. The implementer applied the
  corrections and squashed them into its two commits; only the orchestrator read the corrections.

  Before adding the tests to the join (published counterpart `06a91120`), the writer built all five products with
  their native tests and ran four `test-testkit:checks` suites on `shosai`: `vectors` 6/6,
  `formats` 12/12, `small` 17/17 and `acceptance` 19/19. The product's key and the independent
  vectors agreed. Three one-off defect plants each failed the intended assertion: accepting a
  missing `:asked`, recording a pass for a run by name, and omitting the configuration bytes
  from the key. The plants are not kept as tests.

  The orchestrator ran `sh bootstrap/gate.sh WORK` from a clean checkout of `be443d59` on
  `shosai` (NixOS, Linux 6.18.66, x86-64), from 2026-12-29 13:52:22 to 14:43:52 CET, under
  the load of other builds. Exit status 0, nine lines ending in `passed`; the scenario step
  passed 204 runs, 10 by name, and the hidden request ran `hidden-runs` by name. The journal
  showed no suspend or system temporary-directory cleanup during the run.

  This is evidence toward criteria 3, 7 and 8: the existing command refuses a scenario without
  `:asked` and never keeps a run by name. The new `hlab-test` and the request without a label
  were not yet built. Changing one build configuration line reran the run given that file
  (`be443d59:system/test-testkit/src/acceptance/runs.ml:891-907`), evidence toward criterion 6
  on a harness fixture rather than on the repository.

- **Third advance of `main`** (`be443d59` to `fadf5f8d`, four commits): `claude-opus-5-6` made
  the workspace copy read only the named projects, root entries and fixtures (`678babea`);
  added `:request :toolchains` to place the toolchain declaration and pin files, with the
  temporary convention marked in one place (`a3076457`); and made every scenario name what it
  is given, with no scenario asked with the workspace naming `bootstrap` (`55e7ef16`).
  `gpt-6.2-sol` added one table-driven native test for refusals and one assertion on the exact
  inputs (`fadf5f8d`), adding about 0.3 s to the test product build and no fixture.

  A static review by `gpt-6.2-sol` at high effort found one blocking issue (the copy reopened
  the workspace root by pathname after the guard checked it), one major issue (the toolchains
  reader skipped a pin directory named `.git`), and five minor ones. The corrections were
  squashed into the implementation commits and read afterward only by the orchestrator.
  The implementer checked the blocking issue by hand: when the workspace was replaced during
  the read, the earlier build copied the other tree into the store; the corrected build ended
  with `changed while the workspace was read`. A `.git` pin directory, the 255-byte path
  component limit and cleanup errors were not exercised. On an archive of the implementation
  tip the implementer ran the 71 labels of the script's list: 204 runs passed. Four files
  planted beside the named inputs were absent from the `handoff` run directory.

  The orchestrator ran `sh bootstrap/gate.sh WORK` from a clean checkout of `fadf5f8d` on
  `shosai` (NixOS, Linux 6.18.66, x86-64) on 2026-12-29. The first run (15:19:14 to 15:29:54 CET)
  failed at its sixth step, `package-and-test`, with status 1. The native test `test-testkit:host-units`
  ended with `FAIL a process that ends during the listing is not a failure: Failure("no listing met one of those that end")`.
  The test fails if none of its fifty iterations meets a process that ends during listing;
  that failure does not show a defect in the listing (`fadf5f8d:system/test-testkit/tests/host_test.ml:269-289`).
  The second run on the same revision (15:30:12 to 16:42:08 CET), under the load of six other
  builds, exited 0 with nine lines ending in `passed` and 204 runs passed in the scenario step.
  The journal showed no suspend or system temporary-directory cleanup during that run.

  The absent files are evidence toward criterion 13 on the existing command: files outside
  what the scenario names were absent from its environment. This advance does not yet provide
  evidence for criteria 12 and 14; the scenario-by-scenario narrowing has not landed on `main`.

- **Fourth advance of `main`** (`fadf5f8d` to `dad48ab6`, 23 commits):
  - `claude-opus-5-6` wrote the `hlab-test run --config FILE [LABEL...]` request and configuration
    (`7a212c4f`), the package (`6d65f2c5`), `hidden-runs` without the seed rows (`6e0446ed`), and
    the harness changes for the new command (`d033880a`). The author built the five products, ran
    `small`, `passes`, `supervision` and `acceptance`, and checked passes and hits on named requests.
    `gpt-6.2-sol` reviewed the switch statically at high effort in two rounds.
  - `claude-sonnet-5-6` removed the script and three lists (`627dde61`), `gate-order` (`dcb930a2`),
    `checks labels` (`010b9706`) and the script's notes (`6cfe9669`), updated the checkout rule
    (`2a1d68cf`) and separated the runner's vector inputs (`8ba49117`). The author built `test`
    with its native tests and ran `bootstrap:pins`; the join and the verifier checked the removals.
  - `claude-sonnet-5-6` wrote the three audit corrections (`b6d4324b`, `0092c1d7`, `dfcb6839`)
    and ran the affected builds and scenarios. `gpt-6.2-sol` reviewed them and reran the three
    experiments independently.
  - `gpt-6.2-sol` narrowed the store, language and package scenario copies, and `claude-opus-5-6`
    narrowed the build scenario copies (`c93fff46` through `b6d584ad`). The authors ran their
    named scenarios and built all five products; `claude-sonnet-5-6` reviewed the store, language
    and package changes, and `gpt-6.2-sol` reviewed the build changes, statically.
  - `claude-opus-5-6` joined the changes and made `handoff` ask for the store's new
    `canonical-table` target (`94051ef1`). The join built the five products at each of its 22
    commits and ran `small`, `acceptance`, `handoff`, seven other named scenarios and both
    configurations of `hidden-runs`. `claude-sonnet-5-6` wrote the work-directory conditions
    (`dad48ab6`); that last commit changed three documents and was read only by its author.

  `gpt-6.2-sol`, who wrote none of the changes, judged `94051ef1` without the script on
  `shosai` (NixOS, Linux 6.18.66, x86-64). The verifier used `hlab-package` to install all three
  commands from a candidate of that revision into a new root. In a clean checkout, the installed
  `hlab-test run --config FILE` without a label exited 0 with `planned 194` and 194 `pass` in
  19 min 37 s. The pass index was new; the store and action index were kept. The immediate
  repeat exited 0 with 194 `hit` in 7.1 s, no build action executed and no test program started,
  as the process trace showed. Both requests printed eight `by-name` lines.

  The verifier asked for `build-systemtest:hidden-runs` by name twice with the toolchain roots
  hidden: both requests ran and passed, and the pass index remained unchanged, with no entry for
  the scenario. The ordinary host configuration exited 1 at the first row. The three omitted
  configuration lines (`hlab-build`, `package-config`, `passes`), unknown `--workspace` option,
  non-workspace working directory and configuration that did not hide itself each gave status 2
  when tried separately. Removing `:asked` gave status 1 with a located refusal. Tracing showed
  no child process started and no run directory created for any of the seven refusals.

  By hand on that revision, the verifier ran `hlab-build build --product` for `sexp-lang`,
  `content-addressed-store`, `build`, `package` and `test`, including their native test targets.
  All passed, with some actions reused. The verifier also ran the nine `test-testkit:checks`
  suites: `acceptance`, `supervision`, `passes`, `small`, `runner`, `isolation`, `vectors`,
  `formats` and `tracer`, with 770 cases passed. The separate reviewer repeated the five
  product builds and nine suites on `e5bdb5a8`: all build actions hit and all 770 suite cases
  passed (`26b9665c:M0017-test-command-runs-only-what-changed.md:709-713`).
  The verifier's removal checks found no tracked script, label lists or old notes, no
  `gate-order` or `checks labels` references, and a
  status-2 unknown-suite refusal from `checks labels`. The join's searches found only the
  `test-command` namespace and test barriers named `gate`; neither set of searches found a
  document that still says a script judges a revision (`627dde61`, `dcb930a2`, `010b9706`, `6cfe9669`).

  This is evidence toward both parts of criterion 1 and criteria 2, 3, 7, 8, 9 and 10.
  Criteria 4, 5, 6, 11, 12 and 13 are being replayed separately; criterion 14's list is under Divergences.
  Only the switch reviewer reread the post-review corrections. Its second review left findings
  the orchestrator chose not to correct, as recorded under Divergences.
- **Fifth advance of `main`** (`dad48ab6` to `d1d69008`): `gpt-6.2-sol` narrowed the seed's
  scenario copies and made their declaration fields explicit (`b5db9240`, `d1d69008`);
  `claude-sonnet-5-6` accepted the changes after static review. The author ran `bootstrap:pins`
  and `bootstrap:zig-fetch` by name (3 and 7 passes). Four network replays were narrowed to
  `bootstrap` by reading, without running them; `chain` kept its wide copy.
  The orchestrator judged a clean checkout of `d1d69008` on `shosai` with the installed
  `hlab-test run --config FILE`: status 0 in 11 s, `planned 194`, 193 `hit` and one `pass`.
  The one rerun, `build-systemtest:consumers`, alone copies `test-cli` and `test-engine`, where
  `dad48ab6` changed three documents. There were no additional manual builds or suites for the
  judgement of this revision, which changes one test file and two documents.
- **Sixth advance of `main`** (`d1d69008` to `e5bdb5a8`): `claude-sonnet-5-6` documented
  which builds supply the executables for the nine suites, what reruns after a comment or a
  change to the store, and how a revision is judged (`73f1ee70`), then updated the root
  `README.md` (`e5bdb5a8`). Only the author read the changes; the author checked 174 links
  and ran none of the documented commands. The orchestrator judged a clean checkout of
  `e5bdb5a8` on `shosai` with the installed `hlab-test run --config FILE`: status 0 in 5 s,
  `planned 194`, 193 `hit` and one `pass`, `build-systemtest:consumers`, whose copy holds
  `test-cli`. No builds or suites were run by hand for this documents-only advance.

- **The criteria replayed on kept indexes**: three independent sessions of `gpt-6.2-sol`, none
  of which wrote the code, ran the installed `hlab-test` from `installed/2` on `94051ef1` on
  `shosai` (NixOS, Linux 6.18.66, x86-64). Each started in its own clean checkout with its own
  work directory and a copy of the fourth advance's pass index; they shared the store, action
  index and scratch. They ran `hlab-test run --config FILE`, adding a label only for criterion 13.
  Each baseline gave 194 hits. After reverting each unlabeled edit, all 194 hit again with the
  baseline's keys; the two labeled restorations each gave the one requested hit on its baseline key.

  | Criterion | Edit | Status | Ran again | Hits | Why those runs ran again |
  |---|---|---:|---:|---:|---|
  | 4a | Add a comment to `nested`'s Rust fixture | 0 | 1 | 193 | Only `nested` copies the fixture. |
  | 4b | Add a comment to `build.case.nested` | 0 | 1 | 193 | Only `nested` loads the namespace. |
  | 4c | Add a comment to `package.case.install-refusals` | 0 | 4 | 190 | Only `install-refusals` loads the namespace; all four of its tests reran. |
  | 4d | Add a comment to the store's `published-table` namespace | 0 | 27 | 167 | One run loads the namespace; 26, including `handoff`, copy the store project whole. |
  | 12a | Add a comment to the engine's native `classification` test source | 0 | 1 | 193 | Only `consumers` copies `test-engine`; no scenario places the native test artifact, and `handoff` hit. |
  | 12b | Edit the root `README.md` | 0 | 0 | 194 | No run asked with the workspace copies or builds from it. |
  | 12c | Edit `package-manager/README.md` | 0 | 36 | 158 | Nine package scenarios copy `package-manager` whole. |
  | 13a | Omit `nested`'s named fixture | 1 | 1 | 0 | Only `nested` was asked; its overlay failed because the fixture was absent. |
  | 13b | Omit the `package-manager` copy from `vectors` | 1 | 1 | 0 | Only `package-systemtest:vectors` was asked; reading the missing vectors failed. |
  | 5a | Change an internal engine error string | 0 | 149 | 45 | 117 hold both the changed source and rebuilt engine artifacts or packages, 31 the source alone, one the artifacts and package alone. |
  | 5b | Edit only a comment in the same engine source | 0 | 148 | 46 | Only source copies changed; all artifact, package and candidate references matched the baseline. |
  | 11, engine | Let `affected` accept an unknown product | 1 | 149 | 45 | Same input groups as 5a; only `build-systemtest:affected-summary`, test `products`, row `absent`, failed. |
  | 6 | Change one evaluation limit in the build configuration | 0 | 117 | 77 | Exactly the runs given that file reran: 108 build and nine package runs. |
  | 11, package manager | Accept an unprefixed command in a decoded package node | 1 | 44 | 150 | All 44 package runs place the changed package tool; `install-refusals` failed in `invalid-node`, row `prefix`. |
  | 11, store | Skip character devices instead of refusing their import | 1 | 180 | 14 | 178 place the changed store tool and two more copy the store project; `special-files` failed at `rejects-character-device`. |

  The declared inputs are in `94051ef1:system/build-systemtest/test.sexp`,
  `94051ef1:system/package-systemtest/test.sexp` and `94051ef1:foundation/content-addressed-store/test.sexp`.
  The planted defects and all edits were discarded; none is kept as a test. For criterion 11's
  first sentence, see **The run from nothing on `e5bdb5a8`** below.
  For criterion 14, all seven seed scenarios still named the layers at `94051ef1:bootstrap/test.sexp:4-62`;
  the fifth advance narrowed six (`b5db9240`), leaving `bootstrap:chain` as listed under Divergences.
- **The run from nothing on `e5bdb5a8`** (criterion 11's first sentence and criterion 9 on this
  revision): a `gpt-6.2-sol` session that wrote none of the code used a clean checkout on
  `shosai` (NixOS, Linux 6.18.66, x86-64), a new store made with `hlab-build store-create`, a
  new action index, new scratch and a new pass index. Leave the action index path nonexistent
  so the build engine can initialize it; an existing empty directory was refused before any
  action ran (`e5bdb5a8:system/build-engine/src/index.ml:38-57`).

  `hlab-package candidate` for `test-cli:hlab-test` exited 0 in 19.6 s: 190 actions executed,
  with 60 hits on keys already executed within the candidate build and none from earlier state.
  `hlab-package install` installed `hlab-build`, `hlab-package` and `hlab-test` from that
  candidate into the new root `installed/3`. The installed `hlab-test run --config FILE` without
  a label exited 0 in 18 min 13 s: `planned 194`, 194 `pass`, 0 `hit`; 81 build actions executed
  and 785 hit before the runs, using the index initialized by the candidate. The immediate
  repeat exited 0 in 4.4 s with 194 `hit` on the same keys and no build actions executed.

  This verifier did not separately run the five product builds with native tests or the nine
  harness suites. The fourth advance's verifier ran them on `94051ef1`, and the separate
  reviewer repeated them on `e5bdb5a8` as noted above. The only differences between the revisions are
  `bootstrap/test.sexp` and eight documents: the root `README.md`, `bootstrap/README.md`,
  `bootstrap/tests/README.md`, `system/test-cli/README.md`, `system/test-cli/docs/cli.md`,
  `system/test-cli/docs/verification.md`, `system/test-engine/docs/planning.md` and
  `system/test-engine/docs/runs.md`. No product source or native test changed.

- **After the reference revision** (`e5bdb5a8` to `c98f38de`): `claude-sonnet-5-6` updated seven
  project rows of the root `README.md` (`f07b77cf`) and corrected the `system/test-runner` and
  `system/test-backend-process` READMEs (`c98f38de`). Only the author read both documentation
  commits. The orchestrator judged a clean checkout of `c98f38de` on `shosai` with the installed
  `hlab-test run --config FILE`: status 0 in 5 s, `planned 194`, 193 `hit` and one `pass`,
  `build-systemtest:consumers`, whose copy holds the two projects. No builds or suites were run
  by hand. The reference revision remains `e5bdb5a8`, which the separate review judged.

The separate review determines which acceptance criteria are met; this entry records the evidence.

## Divergences

- **Opened by the owner on 2026-12-29**: « J'ai opened M0017 btw ». The entry and index record
  the opening (`59b0137c:M0017-test-command-runs-only-what-changed.md:1-9`; `59b0137c:README.md:27`).
- **The reference revision**, 2026-12-29: « Oui ok tu peux noter le dernier commit ». On that
  word the orchestrator writes `e5bdb5a8` in the front matter; the status and closing date
  remain the owner's.
- **The register is not changed now**, 2026-12-29:
  « je dirais que ce n'est pas nécessaire on va aussitôt la retirer après M0018 et M0019. »
  The orchestrator had proposed removing the temporary script row, adding a row for the
  interval of manual suites and native tests, and adding to TEST-ADR-0001 that a configuration
  hides its own files. The register still says the script judges a landing (`db78b097:README.md:73`),
  although no such script exists from `dad48ab6`.
- **The orchestrator's two decisions confirmed**, 2026-12-29: « 4. ok. » confirms no further
  work-directory hardening in M0017 and the consumer that `artifacts` asks as. The orchestrator
  is to launch the separate review on the owner's word, also on 2026-12-29:
  « lance-là toi-même, c'est pour valider que la milestone rempli bien les objectifs. »
- **Host directories**, 2026-12-29: « `~/.local/state/hlab/`: c'est bien ». The first engine is
  installed there (Evidence); reinstalling there when a landing changes a command is the orchestrator's reading.
- **No implied whole workspace**, 2026-12-29: « « Tout le workspace » peut-il rester une forme implicite: non, explicite. »
  Contents name projects, root entries and fixtures (`d88cf1de:TEST-ADR-0002-scenarios-declarations-planning-and-runner.md:92-100`).
  Criterion 14 reads as “name every layer or every project”; see its list below.
- **A fixture is named**, 2026-12-29: « oui s'il le faut il faut étendre et edit in-place l'adr TEST-ADR-0002, car c'est une erreur dedans plus qu'un amend. »
  TEST-ADR-0002 was revised in place to let a scenario name a fixture from its test file's `fixtures/` directory
  (`d88cf1de:TEST-ADR-0002-scenarios-declarations-planning-and-runner.md:92-100`).
  Also on 2026-12-29: « OK pour ADR ». The owner reviewed the revision; the index no longer flags it (`db78b097:README.md:35`).
- **The seed is outside workspace runs**, 2026-12-29: « bootstrap/ entier dans chaque run qui construit: non, bootstrap c'est une seed pour amorcer seulement, ça ne doit pas être prit dans les tests! »
  Workspace runs do not copy the seed (`d88cf1de:TEST-ADR-0002-scenarios-declarations-planning-and-runner.md:105-110`).
  Also on 2026-12-29: « 2. Pourquoi les runs ont-ils besoin des pins ? Ok, au plus simple. » The orchestrator's reading
  adds a separate `:request :toolchains` content to “its project and what that project depends on”
  in Scope: it gives a run that builds the toolchain declaration and pin manifests, and nothing
  else under `bootstrap/`. The test product holds this convention until toolchains are packages;
  the pins stay where the engine's catalog format requires them (`37cd339d:system/build-engine/docs/formats.md:100-105`).
- **Discovery is unchanged; the checkout holds nothing private**, 2026-12-29: « La découverte dans un checkout : ouais d'ailleurs tu peux delete passation-locale. Fait comme tu suggères. »
  The orchestrator deleted the Git-ignored private directory at the root on the owner's word;
  the three commands still list every real directory under the root except those named `.git`
  (`e5bdb5a8:system/test-cli/docs/cli.md:48-62`).
- **Tests of the command's new behaviour**, 2026-12-29: « Où vivent les tests du nouveau comportement de la commande ? au plus simple. »
  The orchestrator's reading is to add rows to existing harness cases and use native unit tests.
  Also on 2026-12-29: « "Tests du nouveau comportement : au plus simple": je précise que c'est temporaire puisque ça va être delete dans M0018 right? »
  The rows leave with the harness in M0018, when its cases become scenarios; the unit tests stay.
- **The switch is early**, 2026-12-29: « La bascule tôt, à l'étape 3 plutôt qu'à la fin ? Oui ok. »
  The script goes at the landing that changes the request; the `hlab-test` built there judges
  the landing from nothing, with the five builds and nine suites run by hand.
- **The switch landed early, and how a revision is judged since**: from `dad48ab6`,
  `bootstrap/gate.sh` is gone. A revision is judged by `hlab-test` on kept indexes, with
  the builds and suites run by hand as each advance's report records.
- **What the code does not guarantee when another process changes the work directory during a request**:
  the specification promised that nothing would be removed or written outside the locked work
  directory. In its second static review `gpt-6.2-sol` left two blocking and two major findings:
  - **Blocking**: cleanup can empty a stale `run` directory moved out of the work directory while the command waits.
  - **Blocking**: access to the staging file and run outputs uses pathnames, so writes or cleanup can go elsewhere.
  - **Major**: a protected configuration file absent at the check can later be read outside the hidden paths.
  - **Major**: work paths given to the build and package commands are checked once per batch, not for each invocation.

  The orchestrator told the owner on 2026-12-29 that M0017 would not harden the code further;
  the owner may reverse that decision. “What a request relies on” states the conditions and
  remaining limits (`dad48ab6:system/test-cli/docs/cli.md:302-322`). Recorded here for M0019.
- **`handoff` and criterion 4**, 2026-12-29: « 3. handoff, c'est quoi ? Ok, il faut faire en sorte (comme tous les tests en fait) que ça ne se lance que quand c'est nécessaire. »
  `handoff` checks that the build engine reproduces itself byte for byte while building the
  build product and store, and checks reuse (`9cf947da:system/build-systemtest/tests/modules/case/handoff.sexp`).
  Also on 2026-12-29: « Une limite restera pour handoff: imo c'est une erreur. Ça voudrait dire qu'au moindre changement dans le repo on relance le handoff, c'est tout bonnement inutile. Ça doit se rejouer que quand le build system change sinon on va passer notre temps à rejouer un test qui sera fort probablement toujours en succès car si un fichier build.sexp était invalide, on le saurait directement avant même de lancer des tests... »
  The owner overruled the orchestrator's earlier reading: `handoff` is to rerun only when the build
  system changes, subject to the known limitations below. The design names eight projects:
  `build-cli`, `build-engine`, `build-rules-c`, `build-rules-ocaml`, `build-rules-rust`, `sexp-lang`,
  `content-addressed-store` and `content-addressed-store-testkit`, plus the toolchains content and the
  named `handoff` fixture (`e5bdb5a8:system/build-systemtest/docs/cases.md:2162-2193`). No scenario
  asked with the workspace is to name a layer or copy every project. Criterion 14's sentence on
  `handoff` no longer holds, and criterion 4 needs no exception for `handoff` on the build and
  package systemtest edits.
  Also on 2026-12-29: « oui ok pour les six choses que handoff cesse de vérifier. » The owner accepted
  these removals and the remaining coverage (`e5bdb5a8:system/build-systemtest/docs/cases.md:2343-2360`):
  - The 36 test product targets held by name: shown nowhere else; for the test product's own scenarios in M0018.
  - The 24 lines of the three `.affected` lists and the computed test product entries: cross-product effects are shown by `affected-summary`.
  - Six lines of `ocaml-library-convention.declared`: convention changes are still checked in `handoff` on the six retained targets.
  - Six package-manager tests affected by the convention: `handoff` still checks the fourteen language tests affected by it.
  - Whole-repository summaries: no scenario checks them; request planning still evaluates the workspace and catches refused build files.
  - Comparing `build-testkit` and `build-systemtest` targets across two generations: `handoff` still compares the engine, library, rules and command; the request builds the inspector and witness once.

  The designer found that criterion 4 still does not hold as written for the eight scenarios of
  `content-addressed-store` and `sexp-lang`: their namespaces and fixtures sit inside projects
  other scenarios copy to build them. Treating them as an exception is the orchestrator's reading;
  the owner's word is asked. A copy computed from what build files declare would exclude those
  extra inputs, but is out of scope here (`e5bdb5a8:system/build-systemtest/docs/cases.md:94-102`).
- **A proposed entry as a trace**, 2026-12-29: « Peux-tu logger un peu tout ce qui est cité dans une milestone m0019 en proposed pour le moment, je voudrais garder une trace et l'ouvrir si je ne suis toujours pas satisfait après m0018. corrige ce qui te semble pertinent maintenant durant m0017 ou à la fin. »
  M0019 is proposed after M0018 and records the audit and discussion for the owner to revisit if
  he is still dissatisfied after M0018 (`fd2a7603:M0019-tests-cost-less-to-keep-and-run.md:1-23`).
  On its number, also on 2026-12-29: « Y'a pas de m0019 pourquoi tu fait ça? je l'avais delete car c'était une création idiote (une milestone minuscule et mal ordonée), où trouves-tu une trace de m0019? »
  By the owner's word, the sentence in “Carried from M0007” that says of M0019 “its number is not reused”
  no longer holds (`fd2a7603:M0017-test-command-runs-only-what-changed.md:381`).
- **What is corrected now from the audit**: under the owner's instruction above, the orchestrator
  chose three small corrections. `claude-sonnet-5-6` wrote them and `gpt-6.2-sol` independently
  reran each experiment once and found no false red on the present inputs. They landed in the
  fourth advance (Evidence) and add no test, fixture, target or scenario:
  - An empty vector file or corpus now fails with the file named. An emptied vector file had
    left `sexp-lang:values` passing; the untouched `printer` group passed all 1,467 cases before
    and after. The package manager's corpus already failed when empty; its error now names the file.
  - The `boundary-real` controls check why the program failed.
  - The language's pure test host visits only `*-test.sexp`. With no argument it went from
    seven namespaces and one load failure to six namespaces and no failure, with 234 tests both times.
- **The volume of tests**, 2026-12-29: « En fait globalement, je trouve qu'il y a eu beaucoup trop d'écriture de tests (y'a presque 2x plus de lignes tests/fixtures/cases/action... que de code en lui-même)... et ça a un coup énorme aujourd'hui d'où cette milestone: on passe une heure facile à itérer sur une seule ligne de code modifiée quelque part dans le repo, ce n'est pas viable du tout. »
  The orchestrator's reading for this milestone is to add few tests and keep them cheap. Planted defects
  are run once for the evidence and are not kept as tests; removing an existing check stays the owner's
  decision, and the orchestrator will give him each scenario's cost and what it alone checks at the end.
  At `37cd339d`, the orchestrator's crude count found about 74,000 lines of `src/` and `modules/`
  under `foundation/` and `system/` versus about 144,000 lines of tests, fixtures and testkits;
  it counted testkit sources with the product code. In the 37-minute run that judged the first
  advance (Evidence), the scenario step took about 18.5 minutes for 204 runs, and the harness
  suites about 9.5 minutes, estimated from the step logs (`37cd339d:bootstrap/gate.sh:182-197`).

  In a separate audit commissioned by the owner on 2026-12-29, `gpt-6.3-astra` counted from the
  code at `9cf947da`: 31,640 lines of product code and operational scripts versus 77,130 of
  tests and tooling, a ratio of 2.44 (34,875 lines for native tests and local supports, 18,540 for
  test modules in the common language, 21,892 for testkits and 1,823 for declarations). The test product alone had
  9,638 lines of code versus 35,386 of tests and tooling. Of 215 scenario tests, 211 declare
  a whole-workspace copy. The audit is the owner's, outside the work of this milestone.
  The owner had its findings logged in M0019 and left to the orchestrator what to correct in M0017
  (see the bullets above).
- **The interval by hand**, 2026-12-29: « Non on reste à la main, au plus simple pour le moment ça va changer rapidement ensuite. »
  From the switch to M0018, the harness suites and native tests are run by hand. Each advance's
  report says which were run on its revision.
- **Working in parallel**, 2026-12-29: « Essaie de parallèliser au plus pour accélerer un peu la cadance stp »
  Narrowing the copies started alongside the switch, with one agent responsible for each test
  file and one check per scenario using the command available that day. It lands after the switch.
- **`artifacts` asks as another consumer**: it asks as `build-engine` instead of `build-systemtest`,
  so the copy need not hold the whole `build-systemtest` project
  (`dad48ab6:system/build-systemtest/tests/modules/case/artifacts.sexp:29-51`). Scenarios in that
  test file that name product-visible artifacts still show that a systemtest project can ask for
  them, for example `witness-starts` (`dad48ab6:system/build-systemtest/test.sexp:115-121`).
  The orchestrator reported this change to the owner.
- **Criterion 14's list**: after narrowing, no scenario asked with the workspace names a layer
  or copies the whole repository. One scenario still names every entry:
  - `bootstrap:chain` is asked by name, needs the network and was not run in M0017. It bootstraps
    an engine that evaluates the workspace; a narrower set of inputs was not verified
    (`d1d69008:bootstrap/tests/README.md:452-459`).

  Criterion 14's sentence on `handoff` no longer holds.
- **What each scenario costs**: selected first-pass wall times on the loaded host, including
  preparation, heaviest first. The [complete timing table](./M0019-tests-cost-less-to-keep-and-run.md#scenario-costs)
  is in the M0019 log.
  - `handoff` 501 s (394 s in the join), `live-mmap` 399 s, `read-only-toolchains` 310 s, store `callers` 301 s.
  - `crate-chain` 154 s, `boundary-real` 139 s, `toolchains` 129 s, `store` 121 s.
  - `install-faults` 115 s, `candidate` 89–98 s, store `corruption` 93 s.

  Sums of individual requests by test file: `build-systemtest` about 44 min (51 scenarios);
  `package-systemtest` about 306 s (11); `content-addressed-store` about 420 s (7);
  `sexp-lang` about 14 s (1). These sums are not the wall time of a workspace request.
- **The store's ownership program**, 2026-12-29: « 4. Qu'est-ce qui bloque l'automatisation du programme d'ownership ? Et le backend nspawn résoudrait ça? Sinon on delay pour le moment, avec une note qu'il faudra le porter plus tard. »
  The orchestrator's reading is to defer automation and have whoever changes what it checks run
  it by hand; it is to be ported later to a backend whose environment can give a file a second
  owner. The open choice from the M0007 review goes with it: fail or skip without subordinate IDs
  (`59b0137c:M0007-scenario-tests-in-the-common-language.md:1685-1688`).
- **What an environment does not see**, 2026-12-29: « 5. Ce qu'un environnement ne voit pas : pour et contre Je penche également pour la 3ème option perso. »
  The orchestrator's reading is that only `hidden-path` lines add to the paths hidden for the
  request, and the command refuses a configuration whose lines do not cover itself, the build and
  package configuration files, and the directories of the installed executables. At its next revision,
  TEST-ADR-0001's “nor those that the configuration states” is to specify “as paths to hide”
  (`d88cf1de:TEST-ADR-0001-test-runs-classes-and-reuse.md:124-126`).
- **Three proposals accepted**, 2026-12-29: « le reste ok. » The orchestrator's reading is that
  a request without a label is refused if it finds no scenario to run, and prints one line for
  each `:by-name` scenario it leaves out; the harness run by hand is given a clean worktree.
- **What goes with the script**, 2026-12-29: « le reste ok. » The orchestrator's reading is that
  this also covers the designer's list: the clean-checkout refusal and `HEAD` archive, the seed's compiler tripwires and
  empty `HOME` and `TMPDIR`, ordered steps and fail-fast sequencing, routine runs from nothing,
  native tests compiled by the seed's engine, the hidden seed request and its two rows, the host
  program preflight, per-step logs, and `bootstrap:gate-order` (`37cd339d:bootstrap/gate.sh`).
- **Frozen entry discrepancies**: 74 of 78 scenarios copied the workspace at `9cf947da`, including
  47 of 51 in `build-systemtest`: 45 share the workspace content directly or through its traced
  variant, plus `distribution` and `inspector` (`9cf947da:system/build-systemtest/test.sexp`).
  The other declarations are in `9cf947da:bootstrap/test.sexp`, `9cf947da:system/package-systemtest/test.sexp`,
  `9cf947da:foundation/content-addressed-store/test.sexp` and `9cf947da:foundation/sexp-lang/test.sexp`.
  Criterion 5 needs an edit that changes artifact references: identical bytes give a hit
  (`d88cf1de:TEST-ADR-0001-test-runs-classes-and-reuse.md:171-176`). Criterion 12 needs a source
  from which no placed artifact is built, then a root document no scenario copies. Criterion 7
  needs a second configuration hiding the toolchain roots (`37cd339d:system/test-cli/docs/landing.md:98`).
  “Carried from M0007” omits the fail-or-skip choice above and two TEST-ADR-0001 leftovers:
  “once for each project whose tests are asked” versus a retry per scenario to locate a refusal
  (`9cf947da:system/test-engine/docs/planning.md:233-237`), and the `related` line missing
  HOMELAB-ADR-0010 and HOMELAB-ADR-0004. Front matter omits CONTENT-ADDRESSED-STORE and SEXP-LANG
  from `products`, and HOMELAB-ADR-0006 and HOMELAB-ADR-0010 from `adrs`.
- **Probe for M0018**: `claude-agent/opus` ran the test command built from `37cd339d` inside a process
  backend environment on `shosai`: `ordered-steps` passed and then hit on the same key;
  `fresh-environments` also passed. No host setting changed and nothing landed. The probe did not
  establish tracing of the inner command, inner `hlab-package` execution, or failure, timeout and
  kill handling for inner runs.
- **Answers to the separate review** (`26b9665c:M0017-test-command-runs-only-what-changed.md:718-766`):
  1. Known limitations now records host files that can affect a verdict without entering its key.
     The second sentence of criterion 13 and the first invariant promise more; the owner's word is asked.
  2. Known limitations gives the reviewer's measured cost of whole-project copies, including
     document edits that rerun `handoff`. M0019 logs a copy derived from build files as a possible remedy.
  3. The work-directory divergence now names the two blocking and two major findings. The
     owner's confirmation of the decision to leave them is recorded above.
  4. The citations now point to the published passages. For the pre-test join of the second
     advance, `06a91120` is the published counterpart; it includes the squashed review corrections.
  5. The switch departed from `e5bdb5a8:ORCHESTRATION.md:39-42`: “Tests and reviews go to a model
     family other than the implementer's.” The orchestrator let `claude-opus-5-6` write the rows
     and assertions adapting the existing tests and harness to the new request (about 143 lines),
     to keep the change in one piece and under the owner's steer on test volume (`7a212c4f`, `d033880a`).
     Another family (`gpt-6.2-sol`) reviewed twice statically and ran the fourth advance's verification;
     the separate review repeated the builds and suites on the reference revision.
  6. The stand-in cases diverge from TEST-ADR-0002's requirement that a run that builds take the
     toolchain declaration and pins (`db78b097:TEST-ADR-0002-scenarios-declarations-planning-and-runner.md:101-110`).
     `crate-chain` and `producer`, for example, start the pinned Rust compiler by path as an oracle
     without taking the toolchains content. The build configuration is in their key and names the
     root (`e5bdb5a8:system/build-systemtest/docs/cases.md:79-82`, `:1308`). Logged for M0019.
  7. The [complete timing table](./M0019-tests-cost-less-to-keep-and-run.md#scenario-costs) is in M0019.
     The orchestrator promised the owner what each scenario alone checks and did not produce it.
     It is left for M0019, starting from the audit's description of the 78 scenarios.
  8. On `main` after `e5bdb5a8`, `f07b77cf` corrects seven project rows in the root `README.md`
     and `c98f38de` corrects the `test-runner` and `test-backend-process` READMEs. The host
     configuration is pointed to the last installed root in the cleanup. The `host-units`
     limitation now says to rerun the build. The register is left as it is by the owner's word,
     recorded above.

  Before closing, the owner's word is asked on criterion 13's second sentence and on the
  exception to criterion 4 for the eight store and language scenarios, which is the designer's
  finding and the orchestrator's reading rather than an owner decision.
- **The closing**, 2026-12-29: « J'ai closed la milestone. Je suis ok avec tout. Je te laisse mettre tout au propre (commit milestone genre) et pousser. »
  The owner closed the milestone on what it delivered, after the separate review. His word
  answers the two points that the review left to him: the second sentence of criterion 13 is
  taken with the limitation as written (a pass can rest on a file of the host that no key holds;
  no scenario of `main` does so), and the exception to criterion 4 for the eight scenarios of
  the store and of the language stands. The reference revision stays `e5bdb5a8`, which the
  review judged; `main` holds two commits of documents after it (Evidence, "After the reference
  revision").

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
- A file change under any watched directory in a checkout while a build runs fails the request
  (`inputs-changed`). The engine watches every directory it discovers, including `adr/`, `docs/`
  and `milestones/` under the owner's checkout (`e5bdb5a8:system/test-cli/docs/cli.md:48-61`).
- Git-ignored files inside a named project are copied and tested: the workspace as it is.
- A scenario that copies a project whole runs again when any file in that copy changes.
  This includes `handoff` on a document or test in any of its eight projects. A change to the bytes of
  the runner or a test tool shared by all scenarios runs every scenario again
  (`e5bdb5a8:system/build-systemtest/docs/cases.md:2183-2193`). The reviewer measured that adding
  one line to the README of `build-engine`, `sexp-lang` or `build-rules-ocaml` would rerun 148,
  143 or 117 of 194 runs respectively; `handoff` reruns even for a document of the store or
  language (`26b9665c:M0017-test-command-runs-only-what-changed.md:732-738`).
- After the switch nothing automatically starts the store's ownership program.
- A request without a label evaluates every test file, including `bootstrap/test.sexp`; a
  refused `defscenario` there refuses any such request.
- An installation replaces nothing: each new root is a new directory, and the configuration
  is edited by hand to name it (`e5bdb5a8:system/test-cli/docs/host.md:250-271`).
- The native test `test-testkit:host-units` can fail when it does not encounter the race it
  waits for, as seen once under load (Evidence). If that is the only failure, rerun the build
  of the `test` product.
  Recorded here for M0019.
- Another process changing paths during a request can defeat checks for stale-run cleanup,
  staging and output writes, configuration hiding, and paths passed to the build and package commands
  (`dad48ab6:system/test-cli/docs/cli.md:302-322`).
- Editing a project's document reruns scenarios that copy it, as `consumers` did at the fifth advance.
- The engine resolves the whole copy's build graph first, so the copy must include projects
  its build files link to even if the scenario builds none of them
  (`dad48ab6:system/build-systemtest/docs/cases.md:1778`; `b6d584ad`).
- A key can depend on the resolved scratch path through the bytes of a Rust tool. Changing
  scratch reruns every scenario holding the changed tool; a run whose artifacts are byte-identical
  can still hit (`dad48ab6:system/test-cli/docs/cli.md:556-569`).
- An environment sees the host read-only except for the paths of the request and its `hidden-path`
  lines. A scenario that reads a visible host file outside its inputs can pass; changing that
  file can still leave a hit. The reviewer found no such reads in the scenarios of `main` beyond
  the trusted base system and toolchains. TEST-ADR-0002 says paths are hidden, not absent
  (`db78b097:TEST-ADR-0002-scenarios-declarations-planning-and-runner.md:80-85`;
  `26b9665c:M0017-test-command-runs-only-what-changed.md:720-731`).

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

Reviewed on 2026-12-29 by `claude-opus-5-6`, in a session started for this review. It took no part
in the work and wrote nothing of this entry but this section. The same model wrote part of the
code: 11 of the 39 commits of `9cf947da..e5bdb5a8` name it, the switch to `hlab-test` among them.
The evidence, most tests, and Evidence and Divergences are of `gpt-6.2-sol`; the specification and
the briefs, of `claude-fable-5-2`. It judged `main` `e5bdb5a8`. This section reports; it closes nothing.

**Verdicts on the fourteen criteria**: 9 shown, 4 shown otherwise than the criterion says, 1 not
shown, 0 that cannot be judged. "Otherwise" means that the words of the criterion no longer match
what exists. Unless a row says more, the evidence is in this entry with its command, result,
platform and revision. "Again" marks what the reviewer also saw at `e5bdb5a8`.

| # | Verdict | By what, and what differs |
|---|---|---|
| 1 | shown | 194 passes, then 194 hits, at `94051ef1` and at `e5bdb5a8`. That no test program starts was traced at `94051ef1` only. Again: 194 hits, no action executed, 4.4 s. |
| 2 | shown | Three missing lines, one option, one directory, each traced. Each of the nine lines in turn is held by the harness only (`acceptance`, case `config`). Again: another line, another option, another directory, status 2. |
| 3 | shown | Located refusal, on a request without a label. Again, on another test file. |
| 4 | otherwise | Edits 4a to 4c are as written. 4d is not: 27 runs, 26 of them through copies of the store project. The owner's word on `handoff` (« Ça doit se rejouer que quand le build system change ») changed the criterion for `handoff`. For the eight scenarios of the store and of the language, the exception is the orchestrator's reading: no word of the owner is quoted. Again: the same four counts. |
| 5 | otherwise | 5a is as written: 149 runs. In 5b `installed-evaluates` holds an artifact built from the edited source and is a hit, since the bytes are the same: TEST-ADR-0001 says so, not the criterion. |
| 6 | shown | 117 runs, those that are given the file; it costs 24 minutes. |
| 7 | shown | With a second configuration that hides the toolchains. Again: twice by name; status 1 with the ordinary one. |
| 8 | shown | `hidden-runs` twice, index unchanged. Again: `bootstrap:pins` twice, index unchanged. "Every" rests on the code, where a run by name has no key (`e5bdb5a8:system/test-engine/src/test_request.ml:194-212`), and on a native test: the five scenarios that need the network were not run in this milestone. |
| 9 | shown | At both revisions. Again: the three installed programs are, byte for byte, those that the reviewer's builds of `e5bdb5a8` give. |
| 10 | shown | The reviewer searched `main`: the script, the lists, `gate-order` and `checks labels` are gone, and no document has a script judge a revision. |
| 11 | shown | Three defects at `94051ef1`, each status 1 at the named row. The run from nothing is on `e5bdb5a8`; its action index had been filled by the candidate just before, as the entry says. |
| 12 | otherwise | Shown on a source from which no placed artifact is built, as Divergences explains; a source that changes an artifact runs more. The second sentence holds for a document of the root, not for one of a project: finding 2. Again: 1, 0 and 36 runs. |
| 13 | **not shown** | The first sentence is shown, for the workspace. The second is a universal that the evidence does not show, and that is false of a scenario that one can write: finding 1. |
| 14 | otherwise | The list has one scenario, `bootstrap:chain`, by name. `handoff` left it by the owner's word (« c'est tout bonnement inutile »), and he accepted what it stops checking. |

**Invariants**

| Invariant | Verdict |
|---|---|
| A kept pass is trusted on its key alone | Shown for the artifacts, the copies, the closure and the build configuration. Not for the rest of the host: finding 1. |
| A required choice is never implied | Shown: criteria 2 and 3, and a copy that names nothing is refused (native test `plan`). |
| The seed is outside the test path | Shown, and more than criterion 10 says: no scenario asked with the workspace names `bootstrap`, and an edit of `bootstrap/tools/build.sh` leaves 194 hits. They get the pins alone. |
| Only a pass is recorded | Shown by the native test `request`, which asks twice for a run that fails and sees it run twice. The replays of criterion 11 do not show it by themselves. |

**Definition of Done** (HOMELAB-ADR-0008)

| Item | State |
|---|---|
| 1 specification, 2 invariants | present |
| 3 implementation and divergences | present, but for findings 3, 5 and 6 |
| 4 tests | **Held by native tests that stay**: `:asked`, runs by name, the request without a label, the bytes of the configuration in the key, what a copy names and its refusals, the link turned under the lock. **Held only by the harness, which is run by hand and leaves in M0018**: the text of each line of the configuration, the six rules of the paths, the command line. **Held by nothing that stays**: that an edit runs again those runs and no other on the repository itself (criteria 4, 5, 12), so a copy that grows too wide fails nothing. Recovery: no new persistent state; the matrices of the index of passes and of a killed run are in the harness. |
| 5 formats | The key, version 2: documented, with vectors by another model. The configuration, version 2: documented, without vectors. |
| 6 what builds and what tests | Named; their configurations are in `e5bdb5a8:system/test-cli/docs/host.md`, to which the entry gives no link at a landed revision. |
| 7 demonstration | Three sentences, without the commands or the expected result. It can be replayed with `host.md`, and the reviewer did. |
| 8 evidence, 9 reference revision | present. For `e5bdb5a8` this entry has no product build and no suite; the reviewer ran them (below). |
| 10 known limitations | present, but for findings 1 and 2 |

**The owner's rules**

- **No gate, no launcher**: none is left and none is new. The commands of `host.md` are typed by a
  person. The milestone adds four files that are no move: one document, one package file, one module
  and its interface.
- **The test system alone tests**: four things still test outside it. Three are stated here with
  their end: the native tests, the nine suites, the ownership program. The fourth is shell:
  `third-party/tests/fetch-check.sh`, sent to M0010, and `bootstrap/tests/zig-check.sh` and
  `zig-interrupt.sh`, which "Carried from M0007" says nothing starts; M0011 takes them, which this
  entry does not say.
- **Few tests**: no new suite, scenario or fixture. Outside documents and moved files, the test side
  gains 1,248 lines and loses 1,891; the native tests of `test-engine` gain 526 and lose 272, the
  harness gains 576 and loses 742. The sources of the test product gain 1,141 and lose 520. What
  was added holds the new contracts, with the gaps of item 4.

**What the reviewer ran** at `e5bdb5a8`, in a clean checkout on `shosai` (NixOS, Linux 6.18.66,
x86-64), with the commands installed from that revision, a copy of the host's index of passes and a
work directory of its own; the store, the action index and the scratch were the host's:

- `hlab-test run --config FILE`: status 0, `planned 194`, 194 `hit`.
- The Demonstration, on the fixture `nested`: predicted 1 run and 193 hits; seen so, status 0, 5.7 s.
  Reverted: 194 hits on the first keys.
- `hlab-build build --product P` for the five products: status 0, every action a hit, so the native
  results kept from before are those of this revision. The first try of `sexp-lang` ended with
  `inputs-changed`: the reviewer was editing the checkout, the limitation stated above.
- The nine suites of `test-testkit:checks`: status 0 each, 770 cases passed and none failed
  (`acceptance` 19, in 403 s; `supervision` 260; `isolation` 264; `passes` 157; the five others 70).
- **Which runs an edit makes again, without making them**: the same request with the capability
  stated `absent`, where a kept pass is a `hit` and any other run is `unavailable`. 30 edits, each
  reverted. The seven edits of criteria 4 and 12 gave the counts of the table above.

**Findings**, the most important first

1. **A pass can rest on a file that no key holds, and this entry does not say so.** An environment
   sees the host read-only, but for the paths of the request and the `hidden-path` lines. The
   reviewer made `fresh-environments` read a file outside the workspace: it passed; the file was
   changed, and the pass was a hit; on a new index the same key failed. The same scenario read the
   `README.md` of another checkout of the repository and passed. The workspace under test itself
   is hidden, as it must be. The reviewer searched the paths written in the scenarios and found none
   that does this today, beyond the base system and the toolchains, which the documents declare
   trusted. TEST-ADR-0002 says that paths are hidden and not absent, so the code follows the record;
   the second sentence of criterion 13 and the first invariant promise more. To do: a known
   limitation, and the owner's word on that sentence. A `hidden-path` on the home of the user would
   close the most likely case; it must leave the toolchains and the `PATH` of actions in sight,
   which lie there today.
2. **"Only what changed" is true by project, and the most copied projects are the build system's.**
   One line added to a README runs again, of 194 runs: `build-engine` 148, `sexp-lang` 143,
   `build-rules-ocaml` 117, `build-rules-c` and `build-rules-rust` 108 each, `package-manager` 36,
   `content-addressed-store` 26, `build-testkit` 21, `build-cli` 17, two or fewer for each other
   project. Runs of 148 and 149 took 16 to 24 minutes in the replays above. The limitation is
   stated in general; its size is not, and `handoff` runs again on a document of the store or of
   the language, short of « que quand le build system change ».
3. **The second review of the switch asked for corrections: two findings that it called blocking
   and two major.** Divergences lists the four cases and the decision not to correct them, which the
   owner confirmed (« 4. ok. »), but not the severities. The first can empty a directory that was
   moved out of the work directory. All need another process to change the work directory during a
   request, and `cli.md` states that condition.
4. **Eight citations rest on commits that are on no published branch**: `9c5a2a95` (four),
   `781c4a06` (three) and `9e5cefb4` (one) are on a local design branch, and `c63d1343`, named as
   the tree of a test run, is on no branch. The list of what `handoff` stops checking is among them.
   Once the working branches are removed they lead nowhere. These passages are on `main`, one
   of them reworded, and can be cited there.
5. **The tests of the switch were written by the author of its code.** `7a212c4f` holds the request
   and its native tests, `d033880a` the harness, both of `claude-opus-5-6`. `ORCHESTRATION.md:41`
   gives tests to another family. The entry names the author of the harness and does not say that
   this departs from the rule. What makes up for it: a static review and a run of everything by
   another family.
6. **Scenarios that start the real Rust compiler behind the stand-in toolchain hold no pin in their
   key**, `crate-chain` and `producer` for two: an edit of `toolchains.sexp` runs 29 runs again and
   none of theirs. TEST-ADR-0002 says that a run that builds takes the declaration and the pins.
   `cases.md` explains the choice; Divergences does not record it. The risk is small: the build
   configuration, which is in their key, names the root, and a new fetch makes a new root.
7. **The costs are not all here.** The entry sends to narrowing reports that the repository does not
   hold, and cites a section of a verification report in the same way. What each scenario alone
   checks, which Divergences says the owner will be given, is not here.
8. Smaller: the root `README.md` still says of `test-cli` "so far its specification", and of
   `test-engine` that planning and the request "are specified only"; the host's configuration still
   names the root installed before the last one, whose programs have the same bytes; the limitation on
   `host-units` says to rerun "the request", but it is a build that runs that test; the register still
   has the script judge a landing, by the owner's word.

**The orchestrator's own decisions.** Not hardening the work directory, and the consumer of
`artifacts`: recorded, and confirmed by the owner. Judging the fifth and sixth advances by one request:
recorded with what was not run; the reviewer's builds and suites at `e5bdb5a8` now cover it.

**Not judged**: the scenarios that need the network, so also the four narrowed copies that were never
run and whether the seed still works; the replays that take minutes, read from their logs and not
made again (criteria 5, 6 and 11); the run from nothing, read from its log.
