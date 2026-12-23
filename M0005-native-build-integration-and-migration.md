---
id: M0005
title: Native build integration and migration to the common language
status: opened
products: [BUILD, SEXP-LANG]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0007, HOMELAB-ADR-0008, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0001, BUILD-ADR-0002, BUILD-ADR-0003]
created: 2026-12-19
opened: 2026-12-22
closed:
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
  agent; not yet reviewed by the owner.
- **Invariant "Only `deftarget` declares"**: the host collects the definitions of `build` that
  bear the mark `:build/target` and whose value was named by the native `target`, which is what
  `deftarget` expands to. The same definition written by hand, without the macro, declares the
  same target (`d97e827:system/build-engine/docs/build-files.md`, "Collection"). The language
  gives a host no way to tell an expansion from its hand-written text. Alternatives: hide
  `build.native/target` from build files, which needs the language to resolve a name of an
  expansion in a namespace that the expanding module does not require; or have the host
  recognize the `deftarget` form before evaluation, which breaks macros that expand to it.
  Kept as specified, by the agent; not yet reviewed by the owner.

## Known limitations

- The link flags a Rust static archive requires stay a named convention value; carrying them on the
  artifact is an engine change for later.
- A change to the language converts all build files in the same change.
- A directory of `modules/` replaced by a symbolic link between its check and the opening of the
  file below it is followed: the refusal of links holds for a tree that does not change during
  the command.
- Each build file evaluates `sexp-lang.core` again: about 4 ms of CPU per build file.

## Unblocks

Package management (M0006), scenario tests (M0007) and rules in the language (M0008).

## Review
