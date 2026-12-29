---
id: M0019
title: The tests cost less to keep and to run again
status: proposed
products: [TEST, BUILD, PACKAGE, CONTENT-ADDRESSED-STORE, SEXP-LANG]
adrs: [HOMELAB-ADR-0008, HOMELAB-ADR-0010, HOMELAB-ADR-0011, TEST-ADR-0001, TEST-ADR-0002]
created: 2026-12-29
opened:
closed:
reference-revision:
---

# M0019 — The tests cost less to keep and to run again

**Order**: this entry comes after M0018 and before M0008. The index lists it at its place.

**What this entry is.** A trace, kept so that it can be opened as it is. On 2026-12-29 the owner
commissioned an independent audit of the tests, made on the code alone at `main` `9cf947da`.
M0017 was under way. The owner asked that everything it cites be logged in a proposed entry, to
be opened if he is still not satisfied after M0018: « Peux-tu logger un peu tout ce qui est cité
dans une milestone m0019 en proposed pour le moment, je voudrais garder une trace et l'ouvrir si
je ne suis toujours pas satisfait après m0018. corrige ce qui te semble pertinent maintenant
durant m0017 ou à la fin. » The section "The log" gives every finding, with what was checked and
where it went. The rest of the entry is the work that was left for here.

## Goal

A person who changes a test, or who reads one that fails, meets one copy of each helper and of
each module, and an error that says why. A full run is shorter. **No test is added for its own
sake, and the lines of test support go down.**

**Why.** The owner, 2026-12-29: « En fait globalement, je trouve qu'il y a eu beaucoup trop
d'écriture de tests (y'a presque 2x plus de lignes tests/fixtures/cases/action... que de code en
lui-même)... et ça a un coup énorme aujourd'hui d'où cette milestone: on passe une heure facile à
itérer sur une seule ligne de code modifiée quelque part dans le repo, ce n'est pas viable du
tout. »

**The numbers behind it.**

- **Volume**, by the audit's count at `9cf947da`, of lines with blanks and comments: 31,640 of
  implementation in 212 files; 53,415 of tests and their direct support, 1.69 times; 77,130
  with the testkits and the declarations, 2.44 times. For the test product alone: 9,638 of
  implementation, 16,310 of tests, 19,076 of testkit. Not recounted since.
- **Time**, measured on the workstation at `37cd339d`: a full run from nothing took about 37
  minutes; the 204 scenario runs about 18.5, the suites of the harness about 9.5, the package
  and test products with their native tests about 4, the language about 3
  (`8e66b1bf:M0017-test-command-runs-only-what-changed.md:156-159`, `:224-231`).
- **Where the hour came from**, by the audit: 201 of the 205 scenario runs that the script
  asked carried a copy of the whole repository, so one edited line changed their keys. That is
  M0017's subject, not this entry's.

**An opinion of the orchestrator of M0017, recorded as an opinion.** Once the copies are narrow,
what is left to gain on a change of the engine, which runs many scenarios again by right, is
**runs in parallel**: 204 runs go one after the other, at about 5.5 s each, on a machine of 12
threads, and TEST-ADR-0002 leaves parallel runs open
(`db78b097:TEST-ADR-0002-scenarios-declarations-planning-and-runner.md:180`). And the heaviest
writing of tests still ahead is M0018's port of about 770 cases of the harness into scenarios;
the cheaper alternative, running the suites as they are under `hlab-test`, is what
HOMELAB-ADR-0011 rejects today
(`db78b097:HOMELAB-ADR-0011-three-systems-and-the-seed.md:65`).

## Scope

In, as six steps. **Each step ends on a revision that `hlab-test` passes and can be landed
alone; the entry can be cut after any of them.**

1. **One protocol of the box.** The start of the box, the check of its streams, `root`, and
   the reading of a line of `list` are written three times, in the support namespace of the
   build product, of the package product and of the store, and the three cut a line of `list`
   by three rules: at ` link ` first, at the suffixes first, at the first space
   (`37cd339d:system/build-systemtest/tests/modules/cases.sexp:18-66`;
   `37cd339d:system/package-systemtest/tests/modules/cases.sexp:15-40`;
   `37cd339d:foundation/content-addressed-store/tests/modules/cases.sexp:10-50`). They become
   one public namespace of `system/test-testkit`, which has no `modules/` today, and the three
   copies go. A test file and what it loads belong to the test system wherever they lie
   (`db78b097:HOMELAB-ADR-0010-imports-and-artifact-dependencies.md:39-43`). The interpretation
   of a build report or of a package transaction stays in its product.
2. **A row that fails says why.** The package product's `for-row` turns every error into a
   false assertion with a message, and loses its category, its data and its cause
   (`37cd339d:system/package-systemtest/tests/modules/cases.sexp:500-504`); the build product's
   `with-row` raises it again with all three
   (`37cd339d:system/build-systemtest/tests/modules/cases.sexp:534-541`). One helper, the
   second behaviour, for both.
3. **Native support written once in its project.** Lines 2 to 72 of
   `system/test-runner/tests/declaration_test.ml` and of `report_test.ml` are the same; four
   drivers of the language hold the same 46 lines (`37cd339d:foundation/sexp-lang/tests/reader_test.ml:82-127`,
   `eval_test.ml:377-422`, `kernel_test.ml:169-214`, `module_test.ml:507-552`). Each becomes a
   private support module of its project. The corpora, the grammars and the expected places of
   errors of each driver do not move. **And no namespace that bears a test is required for its
   helpers**: `build.case.store` and `build.case.crate-chain` require `build.case.test-stages`
   (`37cd339d:system/build-systemtest/tests/modules/case/store.sexp:2-3`, `crate-chain.sexp:2`),
   so an edit of that test runs three scenarios again; the helpers move to a namespace without
   a test.
4. **The copied modules go.** Thirteen files are byte-for-byte copies of modules of other
   projects, 5,183 lines: eight under `system/build-engine/tests/repository-inputs/`, three
   under `system/test-engine/tests/fixtures/`, two under
   `system/test-runner/tests/fixtures/sexp-lang/`. They exist because a native test reads local
   sources alone (`37cd339d:system/build-engine/docs/build-files.md:489`). After M0018 a native
   test is a run of the test command with declared inputs: this step lets such a run be given
   the exports of a target of another project, as `sexp-lang:library-modules`
   (`37cd339d:foundation/sexp-lang/build.sexp:13-23`), at stated paths, and removes the copies.
   A module that is made different on purpose stays.
5. **Removals, regroupings, and one page of conventions.** Each removal names the proof that
   stays, the fault that the removed check found, and shows that proof finding it. The
   candidates are in the log. The page says where a fixture goes by who gives it and who reads
   it: a corpus of cases, a known-answer vector, a datum of one native test, a fixture of a
   scenario, a program of a testkit.
6. **The time of a full run.** First measured apart: the planning, the files and bytes
   materialized, the programs started, the bodies of the tests. Then, if the measure says so,
   runs of one request in parallel, which is a decision of its own: the work directory, the
   locks, the signals, the logs and the tests of timing all meet it.

Out:

- **Any test that the audit proposes to add**: they are in the log, each marked "not taken". One
  is taken up only when a defect shows that it would have found.
- **The port of the harness, and whether its matrices are kept**: M0018.
- Rewriting a native test as a scenario; changing a corpus of the language or its generator.
- A structured output of `box list`: a new format with its tests. Step 1 makes the three
  readings one; the page of step 5 states the limit of that one.
- A selection of what a scenario copies that the test command would compute from the build
  graph: M0017 puts it out of scope and nothing here brings it back.

## Prerequisites

- M0018 closed.

## Contracts to settle

At opening:

- the name and the visibility of the shared namespace of step 1, and whether the helper of
  step 2 lives in it or in `test.scenario`;
- how the run of a native test is given the exports of another target (step 4): on what M0018
  left of "what a test target reports with its executable";
- **whether runs go in parallel** (step 6): TEST-ADR-0002 leaves it open. It is a decision of
  the owner, in a record, before any code.

## Acceptance criteria

1. The protocol of the box is written once, in a namespace that every scenario project
   requires. No project has a copy of it, and no second rule cuts a line of `list`.
2. A row that fails reports its words, and the category, the data and the cause of the error
   that failed it. Shown once, in a scenario of each product, on three planted failures: a
   wrong nested equality, a file that is not there, a command that fails.
3. No file of the repository is a byte-for-byte copy of a module of another project. One that
   stays is listed in this entry with its reason.
4. The entry gives, at its opening and at its closing, the lines of test support, of
   declarations and of copied modules, by a count that the repository can replay. The second is
   lower. Every check that was removed is listed with the proof that stays and the planted
   fault that this proof found.
5. The entry gives the time of a full run from nothing on the workstation, and where it goes,
   at its opening and at its closing. If runs in parallel landed: the verdicts are the same,
   and the time is lower.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The test system alone tests | HOMELAB-ADR-0011 | Criteria 1 and 3: what is shared is a namespace or an artifact, never a second launcher |
| A kept pass is trusted on its key alone | HOMELAB-ADR-0011 | Criterion 3: a module that a test reads is an input of its run |
| A required choice is never implied | `AGENTS.md`, "No defaults" | Criterion 1: the shared namespace takes a path and a timeout, and gives none |
| A removal names the proof that stays | this entry | Criterion 4 |

## Build and test

The installed build engine builds; `hlab-test`, run on the workspace, tests. The seed is
unchanged.

## Demonstration

Make one row of a scenario of the package product fail: its report gives the row, the category
and the data. Edit `modules/core.sexp` of the language: the unit tests of the test engine run
again on it, and no copy has to be refreshed. Run `hlab-test` from nothing and read where the
time went.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- The numbers of the audit were measured by it and not replayed, but where the log says
  "read" or "compared".
- Step 4 rests on a contract that M0018 settles; if M0018 leaves a native test with local
  inputs alone, step 4 opens that contract again.
- Step 6 may end on a measure and a decision not to go further.

## The log

Every finding and proposal of the audit, and what became of it. **State as of 2026-12-29**: the
corrections that M0017 landed through `d1d69008` are named by revision. "Read" means that the
designer of M0017 read the code cited; "compared" that the
files were compared byte for byte; "not checked" that the claim is the audit's alone.

### Corrected or planned in M0017

| Finding | Checked | State |
|---|---|---|
| 201 of the 205 scenario runs of the script carry the whole repository; 74 scenarios and 211 tests have a copy | read, on the declarations | **M0017**: explicit copies in `678babea`–`55e7ef16`; workspace scenarios narrowed in `c93fff46`–`b6d584ad`, and six by-name seed scenarios in `b5db9240`. Only `bootstrap:chain` stays wide (`d1d69008:bootstrap/tests/README.md:452-459`). |
| The build configuration is given to 138 tests and its bytes were in no key | read | **M0017**, second landing: `2416f396`, with its vectors `06a91120` |
| Six scenarios were asked by hand only, and nothing in a declaration said so | read | **M0017**, second landing: the field `:asked`, `3fa9bb27`; a run by name is never kept |
| The suite `labels` reads `(defscenario ` at the start of a line as text: an indented scenario is evaluated and not counted (`37cd339d:system/test-testkit/src/labels/labels.ml:34`, `:49-53`) | read | **M0017**: the script and three lists removed in `627dde61`, `gate-order` in `dcb930a2` and `checks labels` in `010b9706`; `7a212c4f` asks by evaluation when no label is supplied. |
| An empty vector file left `sexp-lang:values` passing with fewer cases (`37cd339d:foundation/sexp-lang/tests/value_test.ml:1295-1304`); the audit lost 1,348 checks of 1,467 with status 0. The package manager's corpus already refused an empty file without naming it. | read and replayed | **M0017**: `b6d4324b` refuses empty vectors and names the offending file in both diagnostics. |
| The two negative controls of `boundary-real` accept a failure of any cause (`37cd339d:system/build-systemtest/tests/modules/case/boundary-real.sexp:107-122`) | read and replayed; `ocaml-discovery` already asserted the product's refusal | **M0017**: `0092c1d7` makes both controls check the specific reason for failure. |
| The test host of the language, started as its guide says, visits a scenario namespace and fails to load it (`37cd339d:foundation/sexp-lang/tests/lang_test.ml:86-107`; `docs/library.md:578-586`) | read and replayed; the six targets already named their files | **M0017**: `dfcb6839` limits the pure host to `*-test.sexp`. |
| Explicit profiles of declaration: one shared map and `assoc`; by the audit 960 lines become 631 and the 69 evaluated records are equal | read; replayed with kept keys where the declaration is not itself copied | **M0017**: store `6635c29e`, language `a51e65a1`, package `95a21c70`, build `b6d584ad`, seed `d1d69008`. The build profile landed with its narrowing; the store's `source-replay` ran again because it copies its own `test.sexp`. |
| Copies finer than a project for `published-table`, package `vectors`, `inspector` and `host-parameters` | read | **M0017**: `published-table` takes two files as artifacts (`c93fff46`); `host-parameters` takes a named fixture and module artifacts (`62c75b30`, `fdee1e8f`). Package `vectors` still copies `package-manager`, and `inspector` still copies `build-testkit` and `build-engine` (`10ed7eaa`, `b6d584ad`). |
| Two package systemtest `files` targets are unused after narrowing (`37cd339d:system/package-systemtest/build.sexp:31-42`) | read | **M0017**: removed in `10ed7eaa`. |
| `report` and `declaration` each get the six vector files of the runner, 6.3 MB of which one reads none (`37cd339d:system/test-runner/build.sexp:38-43`) | read | **M0017**: `8ba49117` gives each its own inputs. |
| `tool/candidate` writes the node vectors a second time (`37cd339d:system/package-systemtest/tests/modules/case/tool.sexp:247-253`) | read | **M0017**: `10ed7eaa` removes the second write; `vectors` checks both files byte for byte, including the line counts and final line feed. |
| `absent?` of `build.case.test-stages` is used by nothing; the former whole-copy helpers became redundant with narrowing | read | **M0017**: removed in `b6d584ad` and `10ed7eaa`. |
| Stale texts: a record cited as proposed; the README of the test engine on `Test_plan` and `Test_request`; 45 scenarios where 47 copy | read | **M0017**: `84be16b3`, `37cd339d` and `8ba49117`; the count is corrected in M0017's Divergences. |
| The cost of each scenario with what it alone checks | see the measurements below | **M0017**: the timing table is in `cbdce366:M0017-test-command-runs-only-what-changed.md:420-429`. |

### Held by M0018, to read when it opens

Facts and opinions of the audit that bear on M0018. They are recorded here and change nothing
of that entry.

| Finding | Checked |
|---|---|
| 50 native targets by the audit's count, which are neither 50 assertions nor 50 processes: one Rust binary runs 38 tests, one OCaml target gave 491 passes. A count of native tests needs its unit | not recounted |
| Removing the harness is not a net gain of its 19,076 lines of testkit: the box and the tracer stay, and what its cases check must live somewhere | not checked |
| Porting its OCaml into the language line for line would be a bad migration: keep in narrow tools what needs system code, and the assertions in scenarios | opinion |
| 681 of its 770 cases are three matrices of faults (`37cd339d:system/test-testkit/src/checks.ml:3-6`). The audit would keep them; the owner finds the volume of tests too high | read |
| `ordered-steps` and `fresh-environments` are subjects of the test product whose proof is in the harness, which reads their reports (`37cd339d:system/test-testkit/src/acceptance/runs.ml:346-349`): they belong with it | read |
| In the suite `acceptance`, a case written and left out of the list of the order is never run, and the count stays 19 (`37cd339d:system/test-testkit/src/acceptance/acceptance.ml:4-22`) | read |
| A second text reader of test files, for six scenarios, wants `(defscenario NAME` at the start of a line and one literal vector after `:tests` (`runs.ml:281-338`): it goes with the harness | read |
| Between the removal of the script and the end of M0018, the suites that test the test command are run by hand: the audit calls it the most fragile point of the transition. The owner decided the early removal | — |

### Left for this entry

| Finding | Checked | Step |
|---|---|---|
| Three readings of `box list` and three copies of the box's wrappers | read | 1 |
| `same-tree` compares structure, bytes, link targets and the owner's execute bit: it does not show that nothing was written, which an assertion of the package product says with it | not checked | 1: rename the assertion |
| `for-row` against `with-row`: 84 and 258 calls by the audit | read | 2 |
| The 71 lines shared by two drivers of the runner; the 46 lines shared by four of the language; 60 more shared by two | compared; the last not checked | 3 |
| Namespaces that bear a test and are required for their helpers: `build.case.test-stages`; `bootstrap.zig-real`, required by four namespaces | read | 3 |
| `build.cases` is 1,081 lines for 107 tests: split it by use, without a facade that requires all | `wc -l` | 3, if the measure of step 6 shows that its edits cost |
| The 13 copied modules, 5,183 lines | compared | 4 |
| The five of them that belong to the test product have no automatic comparison with their originals | not checked | 4: removing them is the answer, not a comparison |
| Four refusals of ELF files, each a run of its own, beside five in a table: four starts and four verdicts fewer if joined | not checked | 5 |
| `evaluate` written in two cases; identical calls of the store's tool | not checked | 5 |
| One of two identical entries `a#b` of the reader's corpus | not checked | 5; the audit itself says it is not worth a commit |
| Four test files above 1,000 lines, to cut by phase | — | 5, comfort |
| A convention of places; a table in each rules project from an entry point to the corpus and the scenario that try it | — | 5 |
| A native target that declares a glob of corpus files and opens one by name (`37cd339d:system/package-manager/build.sexp:44-45`): a second file would do nothing | read | 5: read the directory, as the engine's driver does |
| A file `*-test.sexp` of the language that no target lists, and a namespace under `tests/modules` that no scenario names, are run by nothing, and nothing says so (`37cd339d:system/test-engine/src/test_plan.ml:296-304` sees loaded namespaces alone) | read | 5: the planner of a request without a label reports them |
| In the package product's fault matrices, each repetition starts the box to ask for a root that it already knows | not checked | 6, after the measure |
| `check-build` builds the set of the asked keys once for each hit | not checked | 6 |
| Follow apart the planning, the files and bytes materialized, the programs started and the bodies | — | 6 |

- **A copy computed from what a project's build files declare** remains out of scope in M0017.
  At `94051ef1`, editing a store scenario namespace reran 27 runs (26 through whole-project copies);
  editing `package-manager`'s README reran 36; an engine source comment reran 148 of 194 with every artifact unchanged.
- **Runs in parallel**, the M0017 orchestrator's opinion, for step 6 after a decision: at `94051ef1`,
  a request without a label on a new pass index took 19 min 37 s for 194 runs, then about 7 s for 194 hits.
  The engine edit reran 149 of 194, the store edit 180 and the build configuration limit change 117.
- **Work-directory checks during a request**: another process's changes can go unnoticed during
  stale-run cleanup, staging and output writes, checks of hidden configuration files, and use of paths
  by child commands (`cbdce366:M0017-test-command-runs-only-what-changed.md:330-341`).
- **`test-testkit:host-units`** can fail if it never sees the process-listing race it waits for.
  Seen once under load at `fadf5f8d:system/test-testkit/tests/host_test.ml:269-289`; a repeat passed.
- **Splits that would help**: separating `inspector-vectors` would make an engine edit rerun one
  `inspector` test instead of all sixteen (`d1d69008:system/build-systemtest/test.sexp:123-146`).
  `distribution` and the `repository` tests of `summarize` and `data-files` also share copies with tests that need less.
- **The `consumers` copy** includes four test product projects to reach one public target,
  `test-cli:runner` (`94051ef1:system/build-systemtest/test.sexp:388-399`, `:system/build-systemtest/docs/cases.md:961-973`).
- **Scratch-dependent keys**: a different resolved scratch path changes the bytes of a Rust tool and
  reruns scenarios that hold it; byte-identical artifacts can still hit (`dad48ab6:system/test-cli/docs/cli.md:556-569`).
- **What each scenario alone checks** was not produced in M0017. Start with the audit's
  description of the 78 scenarios at `9cf947da`; the wall-time measurements below answer only
  how long requests took.
- **Pinned compiler without pins in the key**: `crate-chain` and `producer`, among the cases
  behind the stand-in toolchain, call the real Rust compiler by path as an oracle without a
  toolchains content. The keyed build configuration names the root
  (`e5bdb5a8:system/build-systemtest/docs/cases.md:79-82`, `:1308`;
  `26b9665c:M0017-test-command-runs-only-what-changed.md:754-758`).
- **Host files outside scenario inputs**: reading a visible host file can yield a pass that
  still hits after the file changes. The reviewer proposed a `hidden-path` for the user's home while
  keeping the toolchains and the actions' `PATH` in sight
  (`26b9665c:M0017-test-command-runs-only-what-changed.md:720-731`).

#### Scenario costs

These are wall times during narrowing for the first full passing request of each label on the loaded
`shosai`, including preparation and any builds the request needed; the five network scenarios were not run.

| Label | Tests | Wall time (s) |
|---|---:|---:|
| `build-systemtest:handoff` | 1 | 501.4 |
| `build-systemtest:live-mmap` | 7 | 398.5 |
| `build-systemtest:read-only-toolchains` | 1 | 310.0 |
| `content-addressed-store:callers` | 2 | 300.913 |
| `build-systemtest:crate-chain` | 3 | 154.3 |
| `build-systemtest:boundary-real` | 1 | 138.8 |
| `build-systemtest:toolchains` | 1 | 128.9 |
| `build-systemtest:store` | 1 | 121.0 |
| `package-systemtest:install-faults` | 3 | 115.064 |
| `package-systemtest:candidate` | 6 | 98.165 |
| `content-addressed-store:corruption` | 3 | 92.932 |
| `build-systemtest:links` | 2 | 85.0 |
| `build-systemtest:test-stages` | 1 | 81.9 |
| `build-systemtest:producer` | 1 | 74.3 |
| `build-systemtest:products` | 2 | 72.0 |
| `build-systemtest:ocaml-native` | 2 | 71.4 |
| `build-systemtest:live` | 2 | 67.6 |
| `build-systemtest:evaluate-effects` | 1 | 38.3 |
| `build-systemtest:directory-listing-errors` | 1 | 36.2 |
| `build-systemtest:c-abi` | 1 | 32.6 |
| `build-systemtest:scratch` | 5 | 31.7 |
| `build-systemtest:inspector` | 16 | 31.6 |
| `build-systemtest:describe` | 4 | 26.3 |
| `package-systemtest:installed-pair` | 3 | 23.128 |
| `build-systemtest:summarize` | 5 | 23.0 |
| `build-systemtest:limits` | 4 | 20.0 |
| `build-systemtest:write-paths` | 4 | 18.5 |
| `build-systemtest:exports` | 1 | 16.7 |
| `package-systemtest:install` | 6 | 16.389 |
| `build-systemtest:distribution` | 2 | 16.2 |
| `content-addressed-store:crash` | 1 | 16.111 |
| `build-systemtest:language` | 5 | 15.2 |
| `build-systemtest:data-files` | 2 | 15.0 |
| `build-systemtest:artifacts` | 3 | 14.3 |
| `sexp-lang:host-parameters` | 10 | 14.247 |
| `build-systemtest:common-language` | 9 | 13.9 |
| `build-systemtest:reader-limits` | 1 | 13.8 |
| `package-systemtest:tool` | 4 | 12.728 |
| `package-systemtest:install-refusals` | 4 | 10.398 |
| `build-systemtest:vectors` | 3 | 10.1 |
| `build-systemtest:witness-starts` | 1 | 10.0 |
| `build-systemtest:ocaml-compilation` | 2 | 9.4 |
| `package-systemtest:package-declarations` | 5 | 9.370 |
| `build-systemtest:affected-summary` | 7 | 9.2 |
| `build-systemtest:neighbours` | 1 | 8.1 |
| `package-systemtest:configuration` | 4 | 6.943 |
| `build-systemtest:crash` | 3 | 6.7 |
| `package-systemtest:engine-handoff` | 5 | 6.519 |
| `build-systemtest:ocaml-discovery` | 3 | 6.1 |
| `build-systemtest:store-layout` | 1 | 5.5 |
| `build-systemtest:manifest-kind` | 3 | 5.4 |
| `package-systemtest:work-directory` | 3 | 5.246 |
| `build-systemtest:catalog-errors` | 2 | 5.2 |
| `build-systemtest:failure` | 2 | 5.1 |
| `build-systemtest:manifest-name` | 1 | 5.0 |
| `build-systemtest:blocked-report` | 2 | 4.3 |
| `build-systemtest:toolchain-scope` | 1 | 4.1 |
| `content-addressed-store:source-replay` | 2 | 4.044 |
| `build-systemtest:store-create` | 1 | 3.8 |
| `build-systemtest:consumers` | 1 | 3.5 |
| `content-addressed-store:concurrency` | 2 | 3.204 |
| `build-systemtest:index-size` | 1 | 3.0 |
| `bootstrap:zig-fetch` | 7 | 3 |
| `build-systemtest:nested` | 1 | 2.7 |
| `build-systemtest:hidden-runs` | 1 | 2.4 |
| `build-systemtest:installed-evaluates` | 1 | 2.1 |
| `package-systemtest:vectors` | 1 | 2.067 |
| `bootstrap:pins` | 3 | 2 |
| `content-addressed-store:special-files` | 1 | 1.590 |
| `content-addressed-store:published-table` | 1 | 1.529 |
| `build-systemtest:ordered-steps` | 1 | 0.7 |
| `build-systemtest:fresh-environments` | 1 | 0.6 |
| `bootstrap:chain` | 1 | Not run |
| `bootstrap:ocaml-real` | 1 | Not run |
| `bootstrap:rust-real` | 1 | Not run |
| `bootstrap:rust-update` | 1 | Not run |
| `bootstrap:zig-real` | 1 | Not run |

### Not taken

Each is a test or a contract that the audit proposes to add. None is taken unless a defect shows
that it would have found.

| Proposal | Why not |
|---|---|
| A witness repository with an independent list of expected scenarios | a fixture and a test; the report of step 5 is smaller |
| Five variants for each corpus reader: missing file, no byte, comments alone, an extra file, a bad last line | the correction of M0017 refuses the empty file; the reads refuse the others |
| Versioned families of errors, so that a removed row of a vector file is seen | a new contract; a legitimate removal must stay possible, as the audit says |
| A structured mode of `box list` | a new format |
| A table of the argument errors of `hlab-package` | new tests |
| A marker of readiness for each participant of the store's concurrency test; a distinct diagnostic when its crash test misses its window; the count of skipped tests of extended attributes | new tests or new output |
| Planted errors on the branches of the vocabulary corpus | new tests |
| Shared samples of build reports between the package and test products | a new corpus; two independent writers are the point |
| One cleaning abstraction for the three `test_support.ml` | the audit itself warns: their guarantees differ |
| A check with a toolchain replaced at the same path | what a toolchain root holds enters a key with toolchains as packages, M0011 |
| An option that forces a real run | a configuration whose index of passes is new already does |
| Removing the repeated numeric vectors while the test runs | the audit measured it slower: 7.63 s against 6.31 s. Not to be tried again |

## Unblocks

Nothing waits for it.

## Review
