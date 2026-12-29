---
id: M0005
title: Native build integration and migration to the common language
status: closed
products: [BUILD, SEXP-LANG]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0007, HOMELAB-ADR-0008, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0001, BUILD-ADR-0002, BUILD-ADR-0003]
created: 2026-12-19
opened: 2026-12-22
closed: 2026-12-23
reference-revision:
---

# M0005 — Native build integration and migration to the common language

## Goal

The build engine is the first real host of the common language. Every build file declares its
targets with `deftarget` and the build vocabulary of the `build.*` namespaces;
the version 3 interpreter is
gone. From a clean checkout, the bootstrap seed evaluates the new files and the engine rebuilds
itself. Independent comparisons show that the migration changed no normalized declaration and only
the action keys whose inputs changed, and `affected` compares a revision with its predecessor
written in version 3.

## Language, product and deferrals

- **The language makes possible**: build conventions as library values, functions and macros,
  shared across projects; targets referenced by value within a file.
- **The product verifies**: a convention change affects exactly the targets whose declarations
  change; declaration files respect HOMELAB-ADR-0010; signatures come from the schemas.
- **Still deferred**: rules written in the language (M0008), package vocabulary (M0006).

## Scope

In:

- `system/build-engine`, the build host: a native interface whose rule functions come
  from registered schemas, with conformance tests; target values, `deftarget` collection, export
  metadata and references by value; the monorepo resolver (projects from each `(ns build …)`
  attribute map, `PRODUCT.a.b` mapped to `modules/a/b.sexp` in one project of the product,
  visibility, HOMELAB-ADR-0010 checks);
  namespace files under watch coverage; the declaration schema and bundle codec, moved from
  `build-lang`; the resolved-graph summary and its comparison.
- The build vocabulary as library namespaces, each under `modules/` of the project it describes:
  `build.core` (`deftarget`, policies) and `build.files` in `system/build-engine`; `build.rust`,
  `build.ocaml` and `build.c` in `system/build-rules-rust`, `-ocaml` and `-c`.
  `system/build-lang` is deleted with the version 3 interpreter.
- `hlab-build` links `foundation/sexp-lang`; the version 3 reader, evaluator and tests are deleted;
  the bootstrap seed step lists the new modules.
- Conversion of the 7 build files, the 16 `*.sexp.in` fixtures, `duplicate.sexp` and the build
  files written inline by the acceptance suite, the boundary test and the interpreter tests.
- `toolchains.sexp` read through the data profile, unchanged and with unchanged toolchain
  identities; it stays interim until M0011.
- A configuration line naming where `foundation/sexp-lang` is read from, explicit per workspace.
- Proposed commands: `hlab-build describe`, a command that emits the resolved-graph summary, and
  `affected` options that compare two summaries.

Out: rules written in the language; package, test and image vocabularies.

## Prerequisites

- M0004 closed; the revision of BUILD-ADR-0001 confirmed by the owner.
- `bootstrap/tests/handoff-replay.sh` passes at the starting revision; its evidence is the baseline.

## Contracts to settle

Details within BUILD-ADR-0001 and HOMELAB-ADR-0010.

- Mapping from target values to declaration fields (strings, keywords as atoms, vectors and sets as
  items, glob values as patterns, references by value as labels), so that a converted file yields a
  byte-identical declaration set.
- The resolved-graph summary format and its version.
- How the library location is named for the repository and for fixture workspaces.

## Steps

1. Record the baseline with existing commands: the bundle from `hlab-build evaluate`, the plans from
   `hlab-build plan --emit-actions` for `--product build` and the store's targets at a fixed
   scratch path, and the affected sets of the handoff replay's edits.
2. Implement the build host, `deftarget`, the resolver and the `build.*` namespaces beside
   version 3.
3. Switch in one change: convert every file without factoring, delete the version 3 code, read the
   catalog through the data profile, update the seed step.
4. Compare with the baseline (criteria 2 and 3).
5. Factor the build files through the `build.*` namespaces; compare again (criterion 4).
6. Add the summary, its comparison, `describe` and the remaining cases.

## Acceptance criteria

1. From a clean checkout on x86_64 Linux, `bootstrap/tests/handoff-replay.sh` passes: engine 0
   evaluates the converted files, engine 1 rebuilds both products, every restored file is
   byte-identical between generations and the warm build hits every action.
2. **Declarations**: the bundle the new engine evaluates from the converted, unfactored files is
   byte-identical to the baseline bundle evaluated by the previous engine from version 3 files.
3. **Keys**: the previous engine, planning the new workspace from the new bundle
   (`plan --declarations`), emits the same action keys as the new engine. Between the baseline and
   the new revision, a decoder independent of the engine shows that every key that differs belongs
   to an action with a changed input or consumed output; the store's keys are all unchanged.
4. **Factoring**, at unchanged engine sources: summaries and every action key equal those of step 3.
   Values shared by targets of different build files are written once, in a `build.*` namespace.
5. **Targets**: two targets with equal fields keep distinct labels; referencing a target value not
   named by `deftarget` is refused; an `:export` value other than `:product` or `:public` is refused.
6. **Transitive change**: editing a field of a convention reached through two requires changes
   exactly the declarations of the targets using it; `affected` lists those targets and their
   dependents only; the next build executes exactly an independently written list of actions.
7. **Host recompilation**: editing a Rust convention executes no action of `build-cli:hlab-build`;
   editing an OCaml convention used by the engine's libraries executes exactly their dependent
   subgraph, `build-cli:hlab-build` included.
8. **Declaration files**: `foundation/content-addressed-store/build.sexp` requires `build.rust`;
   a system build file that requires an infrastructure namespace, a hidden namespace or an
   unexported name is refused before any action; an import cycle and an artifact cycle are each
   refused by their own check.
9. **Errors in modules**: an error written in a library is reported with its location and the chain
   through requires, calls and expansions; the build file contributes nothing.
10. **Effects**: under `strace`, evaluating the repository opens only build files, library modules
    and the catalog, and starts no process.
11. **Data file**: `toolchains.sexp`, comments and symbols included, reads as data and its
    toolchain identities equal the baseline's. A catalog that contains code, whose first form is
    not `(toolchain-catalog 2)` or whose last form is invalid is refused, located; a build file
    cannot require the catalog as a namespace.
12. **Comparing revisions**: `affected` between the baseline (summary emitted by the previous
    engine) and the conversion revision lists no target; on the handoff replay's edits, comparing
    summaries gives the same affected sets as one engine comparing both workspaces; summaries of
    different formats report every target affected, with the reason.
13. **Interfaces**: the native interface carries no version; a build file that requires a native
    namespace or names a rule function the binary does not register is refused before any
    action, located; the conformance tests of the interface cover every registered rule function.
14. **Description and measurements**: `describe` prints every rule schema and the build vocabulary,
    checked against the language reference; evaluation times of the repository and of the
    1,000-package synthetic workload of `system/build-engine/docs/measurements.md` are recorded.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| A failed evaluation contributes no declaration | BUILD-ADR-0001 | Criterion 9 |
| Library bytes never enter an action key | BUILD-ADR-0001, BUILD-ADR-0002 | Criteria 3, 4 and 7 |
| Only `deftarget` declares | BUILD-ADR-0001 | Criterion 5 and a library defining marked values outside `build` |
| Imports and artifact edges are checked apart | HOMELAB-ADR-0010 | Criterion 8 |
| One schema validates files, libraries and bundles | BUILD-ADR-0001 | The same invalid field through each path |

## Bootstrap

The seed step compiles `foundation/sexp-lang` and the engine with the pinned `ocamlopt`, and
evaluates build files with the library of the workspace it builds. No file is generated.

## Demonstration

Existing: `evaluate`, `plan`, `affected`, `build` and the handoff replay. Proposed: `describe`, the
summary command and the summary options of `affected`.

## Evidence

Platform: `shosai`, NixOS, Linux 6.18.66 x86_64, pinned toolchains only. Worktrees: `adr`
`297535c`, `docs` `20f071f`. `W` is the workspace of `git archive a2fe404`, `C` the configuration
the handoff replay writes, and `X` one fixed scratch path, the same for every command below.

### Prerequisite and step 1 — baseline at `main` `a2fe404`

Partial evidence: it records the baseline; no criterion is complete.

- Prerequisite, ran: from the clean checkout at `a2fe404`, `bootstrap/tests/handoff-replay.sh WORK`
  exited 0. Engine 0 was built on the restricted `PATH`; generations 1 and 2 executed 85 actions
  each with no hit and restored byte-identical files (one libtest duration normalised); the build
  suite, the store suite and the action vectors passed with the restored engine 1; the warm build
  hit every action and published nothing; the five edits executed exactly their expected lists.
- Baseline, ran with the restored engine 1 and existing commands:
  - `hlab-build evaluate --config C --workspace W --emit bundle`: exit 0; 9,484 bytes, SHA-256
    `a47d0fad483ad8e15cc46f2611568db2ae75279f66b8c68319cbfaa60fbaef3f`.
  - `hlab-build plan --config C --workspace W --scratch X --emit-actions D --product build`: 9
    `action` and 8 `pending` lines; for the six targets of the store: 3 `action`, 4 `pending`.
    With every assumption the command accepts (the 8 discovery reports and 142 exported outputs,
    read from the index of the build below): 30 `action`, 55 `pending`.
  - `hlab-build build --config C --workspace W --store S --index I --scratch X --trace T --out O
    --product build` and the six labels of the store, on a new store and an absent index: exit 0,
    85 actions executed; their keys are the baseline keys.
  - `hlab-build affected --config C --base W --head W'`, `W'` being the workspace of each edit of
    the replay: `test-source` lists `content-addressed-store:test`; `manifest-comment` lists
    nothing; `interface` lists `build-cli:hlab-build`, `build-engine:boundary`,
    `build-engine:library` and the three `build-rules-*:library`; `header-comment` and
    `header-semantic` list those six, `content-addressed-store:caller` and
    `content-addressed-store:header`.
- Action bytes of the 85 actions, ran: a probe, the engine of `a2fe404` with twelve more lines of
  `build_command.ml` that write the encoded bytes of each action it keys, was built by engine 1 and
  run warm on `W` with `S`, `I` and `X`: 85 hits, the same keys as the stock engine. The decoder
  below recomputed every key from the written bytes and found the stock engine's keys, so the
  bytes are the preimages of those keys whatever the probe does; the 30 files that `plan` emits
  are byte-identical to the probe's.
- Code that exists (`main` `e7c8dad`): `system/build-engine/tests/actions/decode.pl`, a decoder
  and comparer of actions written from `system/build-engine/docs/formats.md` by a model that did
  not read the engine's sources, and its self-test `check.sh`.
- Tests that ran: `system/build-engine/tests/actions/check.sh TOOL WORK` exited 0 with 27 `PASS`
  lines: the nine known-answer vectors decoded, their keys recomputed and their bytes rebuilt
  exactly; nine malformed actions refused; every comparison status, with and without
  `--require-input-change`. `TOOL` is the `cas-test-tool` restored by the replay.

### Step 2 — the host beside version 3, at `main` `d97e827`

Partial evidence: the host exists and is tested through its OCaml interface; no command calls it
yet, so no criterion is complete. `e7c8dad..d97e827` is 58 commits, each attributed.

- Specified (`d97e827`): `system/build-engine/docs/build-files.md` (index, resolver, natives,
  `deftarget`, collection, diagnostics, conversion table, conformance tests), the graph summary
  format `(6, 1)` in `system/build-engine/docs/formats.md`, and configuration version 3,
  `summarize`, the summary options of `affected` and `describe` in `system/build-cli/docs/cli.md`.
  Configuration version 3, the `affected` options and `describe` are specified only.
- Code that exists (`d97e827`): `system/build-engine/src/build_native.ml`, `build_index.ml`,
  `build_resolver.ml`, `build_host.ml`, `summary.ml`; the command `summarize` in
  `system/build-cli/src`; the implementation identity of each backend in `rule.ml`; the
  vocabulary modules `system/build-engine/modules/{core,files}.sexp` and
  `system/build-rules-{rust,ocaml,c}/modules/*.sexp`; `sexp-lang:library` exported and linked
  into the engine, and compiled by `bootstrap/steps/hlab-build.sh`.
- Tests that exist, each written from the specification by a model that did not write the code
  under test: `system/build-engine/tests/native_test.ml` with `tests/corpus/native/*.cases`,
  `tests/summary_test.ml`, `tests/host_test.ml` with `tests/converted/` and
  `tests/repository-inputs/`, and the `summarize` group of
  `system/build-cli/tests/acceptance/run.sh` with `decode-summary.pl`.
- Tests that ran at `d97e827`, by the orchestrator:
  - `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 18 `PASS` lines: engines 1 and 2
    restored with 127 executions and no hit each, the build suite (which includes the
    `summarize` cases and the check of `tests/repository-inputs/` against the live files) and
    the store suite with the restored engine, the warm build, and the five targeted changes.
    Its expected subgraphs for the interface and header changes were extended with the three
    new test targets in `d97e827`.
  - The engine seeded from the tip then `build --product build` exited 0: `build-engine:native`
    705 cases, 11 natives and 69 fields covered, 0 failure; `build-engine:summary` 69 checks;
    `build-engine:host` 129 checks; `build-engine:boundary` and `build-lang:interpreter` pass.
- Criterion 2, before the switch: the equivalence group of `host_test.ml` evaluates each
  version 3 build file through version 3 and its hand conversion through the host and requires
  equal `Declaration.encode_declaration` bytes: the 8 build files of the repository, the 16
  fixture files, the `duplicate.sexp` variant, and the bundle of the whole repository. This is
  not the criterion's check, which is made on the pure-conversion workspace at the switch.
- Review: one cross-review by a model that wrote neither code nor tests reproduced ten defects.
  All ten are fixed (`1e583cc..4abcb18` and `d3565f1`); nine have a regression case written from
  the corrected specification (`429768a`, `dbd4b1e`, `129f481`). The failing `close` (`c62c8c0`)
  has none: it was reproduced before and after only under `strace` fault injection. Two of the
  ten changed results: the path of the checkout reached declarations and action keys through
  `ex-location`, and an evaluation over its limits could still yield targets. The fixes were
  not reviewed again.
- Measured, by the host's author, not rerun: about 5.5 ms of CPU for one build file, of which
  about 4.2 ms is the evaluation of `sexp-lang.core`; 43 ms for the 8 build files.

### Steps 3 and 4 — the switch and its comparisons, at `main` `8cfa893`

Partial evidence. `d97e827` is the last revision that reads version 3 build files; `d97e827..8cfa893`
is 28 commits, each attributed; `48b0356` is the commit that could not be split.

- Reference, recorded with the restored engine 1 of `d97e827`, the configuration `C` its handoff
  replay wrote and the scratch path `X`: `evaluate` gives a bundle of 11,250 bytes, SHA-256
  `4ce0b369152b12914bbc796039c239dfd550c16738b96a7433f0cee808878340`; `summarize` gives 38,358
  bytes, SHA-256 `d15585802fef34618e5ac19ee3056739df58713a023844b11b33e3f055bc450d`, the same on
  two runs; a cold build executes 127 actions; the probe of step 1, rebuilt for `d97e827`, wrote
  the bytes of the 127 actions and the decoder recomputed their keys. Keys depend on the paths in
  `C`: every keyed command below uses `C`, or `C3`, the same lines as configuration version 3
  with `eval-depth-limit 10000` and `language-library foundation/sexp-lang`.
- Code that exists (`8cfa893`): every command evaluates build files through the host
  (`system/build-engine/src/workspace.ml`, `discovery.ml`, `plan.ml`); configuration version 3
  (`config.ml`); the catalog read through the data profile (`toolchain_catalog.ml`); the 7 build
  files of the repository converted one for one; `system/build-lang` deleted, `Declaration` and
  `Lexical` moved into the engine; the second measurement of evaluated files, catalog and
  declaration bundle when an action is validated (`build_command.ml`).
- Criterion 1, ran by the orchestrator: from the clean checkout at `8cfa893`,
  `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 18 `PASS` lines; engines 1 and 2
  executed 114 actions each with no hit; restored files agree byte for byte; the warm build hit
  every action; the build suite (1,591 `PASS` lines, no failure), the store suite and the five edits passed.
- Criterion 2, ran by the orchestrator and again by an agent: on the pure-conversion workspace
  (the tree of `d97e827` with its 8 build files converted one for one), the restored engine 1 of
  the switch evaluates a bundle byte-identical to the reference's.
- Criterion 3, ran by an agent with `8cfa893` as the new revision (files and commands under the
  agent's record, not in the repository):
  - the engine of `d97e827`, given the new bundle (`--declarations`; 10,439 bytes, SHA-256
    `9b9c135726615650b93847b2461f8a78e7f6040fe4d1fb53b3dcc371ad528251`) and the new workspace,
    emits with `plan` the same reports and the same action files as the new engine: 25 `action`
    and 89 `pending` lines with every assumption the command accepts. `plan` keys 25 of the 114
    actions; for the other 89, `build --declarations` with the engine of `d97e827`, warm on a copy
    of the new engine's store and index, hit all 114 actions under the same keys, and its probe
    wrote the same action bytes;
  - between the reference and the new revision, paired by the source file an action compiles:
    43 actions equal, 70 changed, 14 only in the reference (the deleted `build-lang`), 1 only in
    the new revision (`workspace.ml`). The independent decoder, `compare
    --require-input-change`, exited 0: each of the 70 has a changed input or consumed output. In
    5 of them, all in `build-engine:library`, no common file differs and files are only removed:
    their sources reached `Lexical` alone, which moved into the engine, so the interfaces of the
    linked targets are no longer mounted;
  - the 7 keys of `content-addressed-store` are unchanged.
- Criterion 12, first clause, data only (`affected` on summaries does not exist yet): on the
  pure-conversion workspace the summary differs from the reference's in one target entry,
  `build-engine:host`, by the digest of its input `build.sexp`. See Divergences.
- Criteria 8, 9, 11 and 13 have black-box cases in the group `common-language` of
  `system/build-cli/tests/acceptance/run.sh`, written from the specification by a model that did
  not write the engine; they pass in the replay above. Criterion 10 was observed by the switch's
  author and by the reviewer under `strace` (7 build files, 6 modules, no child process); it has
  no recorded run by the orchestrator yet.
- Review: one cross-review of the switch by a model that wrote neither code nor tests
  reproduced seven defects, three of which let a stale action be published (an external project
  appearing after the watch was set; a write through a shared mapping to a build file, a module
  or the catalog; a declaration bundle changing during the build, older than the switch). All
  are fixed (`434ddb2..c97bf5f`, `8cfa893`) with regression cases (`d812800..dd3116c`). The exact
  timing of the first one has no automatic case. The fixes were not reviewed again.

### Step 5 — factoring, at `main` `a52aebf`

Partial evidence. `8cfa893..a52aebf` is 12 commits that change build files, `modules/*.sexp`,
documents and the copies under `system/build-engine/tests/repository-inputs/`; no source of the
engine, of the language or of the bootstrap.

- Code that exists (`a52aebf`): the conventions `optimized-fields`, `test-fields` and
  `archive-link-flags` in `build.rust`; `strict-flags` in `build.c`; `compile-flags`,
  `src-modules`, `library-fields`, `pure-library-fields` and `test-fields` in `build.ocaml`; the
  new namespace `build.engine` (`system/build-engine/modules/engine.sexp`, visible to the product)
  with `toolchain-libraries`, `program-fields`, `backend-library-fields` and `program-links`. The
  7 build files use them. A convention reached through two requires exists:
  `system/build-cli/build.sexp` requires `build.engine`, which requires `build.rust` for
  `archive-link-flags`.
- Criterion 4, ran by the orchestrator with the restored engine 1 of `8cfa893` (unchanged engine
  sources), `C3` and `X`: `evaluate` on the tree of `a52aebf` gives the bundle of step 3 byte for
  byte (10,439 bytes, SHA-256
  `9b9c135726615650b93847b2461f8a78e7f6040fe4d1fb53b3dcc371ad528251`); `summarize` differs from
  step 3's summary in two target entries, `build-engine:boundary` and `build-engine:host`. At
  `b15b270`, before the last three commits, a cold build gave 112 of the 114 keys of step 3; the
  two others are the `run` actions of those two targets. The author's warm build at `a52aebf`
  executed those two actions and hit the 112 others. See Divergences.
- Criterion 1, ran by the orchestrator: `bootstrap/tests/handoff-replay.sh WORK` from the clean
  checkout at `a52aebf` exited 0 with 18 `PASS` lines; engines 1 and 2 executed 114 actions each
  with no hit.
- Review: one cross-review by a model that wrote neither code nor tests found no wrong result;
  for each public convention, an edit of one of its fields changed the declarations of exactly
  the targets that use it. It found two values still written in several build files, fixed in
  `9a55dee..a52aebf`, and that no test of the engine loads `build.engine`: left for step 6.

### Step 6 — summaries compared, `describe`, remaining cases, at `main` `fa496bd`

Evidence of the agents' work. The owner closed the milestone on 2026-12-23 after reading the
reports. `a52aebf..fa496bd` is 21 commits; `e7c8dad..fa496bd` is 119, each attributed.

- Code that exists (`fa496bd`): `affected --base-summary FILE --head-summary FILE [--product P]`
  (`system/build-engine/src/summary.ml`, `system/build-cli/src/cli.ml`); `describe`
  (`system/build-engine/src/build_describe.ml`, `Build_host.vocabulary`); a reader of summaries
  and of declaration bundles that stops at the first invalid element and reads a summary of
  another version only up to its `projects`. `system/build-cli/docs/cli.md` no longer specifies
  anything the binary does not have.
- Criterion 1, ran by the orchestrator: from the clean checkout at `fa496bd`,
  `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 20 `PASS` lines: engine 0 built on the
  restricted `PATH`; engines 1 and 2 executed 116 actions each with no hit and restored
  byte-identical files; the warm build hit every action; the build suite passed with 1,786 `PASS`
  lines and no failure or skip; the store suite, the action vectors and seven edits passed.
- Criteria 6 and 7, in that replay, as two edits with lists of actions written before the run by
  a model that did not write the engine: editing `build.rust/test-fields` changes the declaration
  of `content-addressed-store:test` only and executes 4 actions, none of `build-cli:hlab-build`
  (its `compile` and `run`, and the `run` of `build-engine:boundary` and `build-engine:host`);
  editing `build.ocaml/library-fields` changes the declarations of the 5 OCaml libraries, lists
  24 targets and executes 96 actions, the link of `build-cli:hlab-build` among them. Both hold
  with the exceptions recorded under Divergences.
- Criterion 12: for each of the seven edits of the replay, `affected` on the two summaries
  prints what `affected` on the two workspaces prints, and for the five older edits both equal a
  report written by reasoning on the graph. With the summaries recorded from the engine of
  `d97e827`, the orchestrator ran `affected --base-summary --head-summary` for the five edits:
  each output equals the recorded comparison of workspaces. A summary of another version on
  either side gives `reason summary-format BASE HEAD` and every target (group `affected-summary`,
  137 checks). First clause: see Divergences.
- Criterion 14: `describe` prints 16 lines on the repository (the native interface, 9 rules,
  6 namespaces); the group `describe` reads it back as data and checks every rule schema in full
  and every public name against the tables of `system/build-engine/docs/build-files.md`, in both
  directions; eight mutations that the review showed passing are now rejected. Measurements, by
  an agent, not rerun (`fa496bd:system/build-engine/docs/measurements.md`): `evaluate` of the
  repository, median 37.0 ms against 9.3 ms for the engine of `d97e827`; of 1,000 synthetic
  packages, 6,746 ms against 1,672 ms; both engines evaluate the synthetic workload to the same
  bundle. The synthetic layout is flat, unlike the older one, which both engines now refuse.
- Criterion 10: the group `evaluate-effects` runs `evaluate`, `describe` and `affected` on
  summaries under `strace` in the replay above and classifies every successful open, inside and
  outside the workspace; evaluation starts no process and opens, in the workspace, directories,
  build files and modules only. An agent's separate trace counts 134 directories, 7 build files
  and 7 modules for `evaluate`, and shows `plan` opening the catalog, the pin records and the
  declared inputs as well. The criterion does not name the directories.
- Criteria 5, 8, 9, 11 and 13: groups `common-language` of the acceptance suite and
  `build-engine:host` (119 checks), `build-engine:native` (705 cases, every registered rule
  function and field covered), in the replay above.
- Reviews: four cross-reviews in all (steps 2, 3, 5, 6) by a model that wrote neither code nor
  tests. The last one found no wrong result of `affected` or `describe`; it reproduced two
  defects of the summary reader, fixed in `851b27f..09e3071` with regression cases
  (`30a4c26`, `7f6db7f`), and three weak checks, strengthened in `911d552..4c1a2bd`. Fixes
  were not reviewed again.

### After the owner's first reading — requires between vocabularies, at `main` `2e49e7e`

`fa496bd..2e49e7e` is 13 commits, each attributed. Owner's rule, 2026-12-23: a `build.*`
namespace of a rules project may depend on `build.native` or on a `build.*` namespace of
`build-engine`, and on nothing else; a namespace of `build-engine` on `build.native` only.

- Code that exists (`2e49e7e`): `build.engine` requires nothing and holds `toolchain-libraries`,
  `backend-links` and `program-links`; `program-fields` and `backend-library-fields`, recorded
  under step 5, no longer exist; the build files of `build-cli` and `build-engine` take
  `archive-link-flags` from `build.rust` themselves. The five modules `build.core`,
  `build.files`, `build.c`, `build.ocaml` and `build.rust` require `build.native` only.
  `system/build-engine/tests/host_test.ml` reads the `ns` form of each of the six modules and
  fails on a require that the rule forbids.
- Ran by the orchestrator: `evaluate` on the tree of `2e49e7e`, with the restored engine 1 of
  `fa496bd`, gives the bundle of step 3 byte for byte (SHA-256
  `9b9c135726615650b93847b2461f8a78e7f6040fe4d1fb53b3dcc371ad528251`).
- Criterion 1, ran by the test author from the clean worktree at `2e49e7e`, log read by the
  orchestrator: `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 20 `PASS` lines; engines 1
  and 2 executed 116 actions each with no hit; the seven edits passed with the lists of step 6
  (4 and 96 actions for the two conventions).
- Criterion 6: see Divergences. The fixture `convention-user` of the acceptance group
  `affected-summary` has a build file that requires `convention.shared`, which requires
  `convention.options`: editing a field there changes the declarations of `alpha` and `beta`
  only, both forms of `affected` list `alpha`, `beta` and `dependent`, and the next build
  executes the three `compile` actions written before the run; a comment changes and executes
  nothing.

## Divergences

- **Criteria 2 and 12 against the switch**: the switch deletes `system/build-lang` and replaces
  its links, and it changes the engine's sources. The bundle of the switch revision therefore
  cannot equal the bundle before it, and `affected` between both cannot be empty; criterion 3
  expects those changes. Owner's decision, 2026-12-22: criteria 2 and 12 are checked on a
  pure-conversion workspace, the tree of the last version 3 revision in which only the build
  files are converted one for one; the remaining differences of the switch revision are shown
  apart, with the independent decoder. The reference is produced by the engine of that last
  version 3 revision, which must emit the summary: the summary format and its emission move from
  step 6 to step 2.
- **Step 3, "in one change"**: owner's decision, 2026-12-22: the switch is a series of small
  attributed commits, advanced on `main` together; the bootstrap is checked at its tip. The part
  that cannot be split (the engine reads the common language and the repository's build files
  are converted) is one commit.
- **Scope, "a configuration line"**: test workspaces hold neither `foundation/sexp-lang` nor the
  projects of the `build.*` namespaces. Owner's decision, 2026-12-22: the configuration has one
  required line naming the project of the language library, relative to each workspace or
  absolute, and repeatable lines naming external projects that only provide namespaces.
- **Step 1 and criterion 3, action bytes**: with every assumption it accepts,
  `plan --emit-actions` emits 30 of the 85 actions, because an action that consumes an internal
  output of its own target stays pending. The bytes of all 85 come from a probe built from the
  same revision; the decoder checks them against the keys of the stock engine. Chosen by the
  agent; accepted by the owner, 2026-12-23.
- **Invariant "Only `deftarget` declares"**: the host collects the definitions of `build` that
  bear the mark `:build/target` and whose value was named by the native `target`, which is what
  `deftarget` expands to. The same definition written by hand, without the macro, declares the
  same target (`d97e827:system/build-engine/docs/build-files.md`, "Collection"). The language
  gives a host no way to tell an expansion from its hand-written text. Alternatives: hide
  `build.native/target` from build files, which needs the language to resolve a name of an
  expansion in a namespace that the expanding module does not require; or have the host
  recognize the `deftarget` form before evaluation, which breaks macros that expand to it.
  Kept as specified, by the agent; accepted by the owner, 2026-12-23.
- **Criterion 12, "lists no target"**: at `d97e827` the test target `build-engine:host` declared
  its own `build.sexp` as a run source. Converting that file changes the bytes of an input of
  that target, so the comparison of the reference with the pure-conversion workspace lists
  `build-engine:host`, and only it; its declaration is unchanged. The last version 3 revision
  was already on `main` when this was seen. Alternatives: record the reference from a version 3
  revision made for the purpose, in which the target does not select its build file; or accept
  one listed target with this explanation. The second is applied, by the agent; accepted by
  the owner, 2026-12-23.

- **Criteria 4 and 6, module files selected as test inputs**: the test targets
  `build-engine:boundary` and `build-engine:host` select `modules/*.sexp` and the copies of the
  other projects' modules under `tests/repository-inputs/` as run sources, because they evaluate
  build files against the real vocabulary. An edit of a module therefore changes an input of
  their `run` actions. Criterion 4 says "every action key" equals step 3: two keys differ, with
  equal declarations. Criterion 6 says `affected` lists the targets using a convention "and their
  dependents only": once the copies are refreshed, those two targets are listed too.
  Alternatives: tests that write a stand-in vocabulary instead of reading the real modules,
  which no longer check the real one; or accept the two targets with this explanation. The
  second is applied, by the agent; accepted by the owner, 2026-12-23, who finds it
  preferable to tests on a stand-in vocabulary.
- **Criterion 7, "editing a Rust convention executes no action of `build-cli:hlab-build`"**:
  `build-cli:hlab-build` links the Rust archive of the store with link flags that Rust requires.
  An edit of `build.rust/optimized-fields` changes that archive, and an edit of
  `build.rust/archive-link-flags` changes the declaration of `build-cli:hlab-build`: both
  execute its `link` action, and no compilation of it. The criterion holds for a Rust convention
  that the archive does not use: it is shown with `build.rust/test-fields`. Recorded by the
  agent; accepted by the owner, 2026-12-23.

- **Criterion 6, "a convention reached through two requires"**: under the owner's rule on the
  requires of `build.*` namespaces, no module of the repository requires another vocabulary
  module, so the repository has no such convention. The two-require part is shown on a fixture
  workspace of the acceptance suite; on the repository, the replay shows a convention reached
  through one require (`build.ocaml/library-fields`). Applied by the agent after the owner's
  rule; accepted by the owner, 2026-12-23.


## Known limitations

- The handoff replay and its Perl decoder in the evidence describe the
  verification at those revisions. Since the twelfth landing of
  [M0007](./M0007-scenario-tests-in-the-common-language.md), both are removed
  (`30f3076b`) and `sh bootstrap/gate.sh WORK` alone judges a landing.

- The link flags a Rust static archive requires stay a named convention value; carrying them on the
  artifact is an engine change for later.
- A change to the language converts all build files in the same change.
- `plan --declarations` does not notice a bundle that changes while it plans; `build` measures
  the bundle again only when it validates an action.
- A directory of `modules/` replaced by a symbolic link between its check and the opening of the
  file below it is followed: the refusal of links holds for a tree that does not change during
  the command.
- Each build file evaluates `sexp-lang.core` again: about 4 ms of CPU per build file. Owner's
  suggestion, 2026-12-23, for a later milestone: keep the interpreted modules in the language's
  evaluator for the length of a command instead of reading and evaluating them again for each
  build file. To settle then: how the shared loading is charged to the budgets, and how
  diagnostics and provenance stay per build file.
- A string of a summary or of a bundle whose declared length is present in the file is loaded
  before it is checked: a name of hundreds of megabytes exhausts memory instead of being refused.
- Starting the budget of an evaluation runs a full garbage collection, whose cost grows with what
  the earlier build files retain: about 2.9 ms per build file at 1,000 packages.
- Cold builds of the repository take about 12 s with both engines where the measurements of
  2026-12-14 had 1.7 s; the cause was not looked for.

- Owner's notes, 2026-12-23, for later work outside this milestone: the rule backends
  (`system/build-engine/src/files_rules.ml`, `system/build-rules-rust`, `-ocaml`, `-c`) are each
  written in a different style, variable names included, and should be made uniform; and
  `build-rules-c` depending on `build-rules-ocaml` looks like an architecture error to correct.
  What exists today: the OCaml sources of `build-rules-c` reference no module of
  `build-rules-ocaml`; its build file requires `build.ocaml`, because the backend is an OCaml
  library, and `build.ocaml.backend`, a namespace of `build-rules-ocaml` that the three backends
  share.

## Unblocks

Package management (M0006), scenario tests (M0007) and rules in the language (M0008).

## Review
