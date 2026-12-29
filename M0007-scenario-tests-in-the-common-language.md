---
id: M0007
title: Scenario tests in the common language
status: closed
products: [BUILD, TEST, SEXP-LANG, CONTENT-ADDRESSED-STORE, PACKAGE]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0007, HOMELAB-ADR-0008, HOMELAB-ADR-0005, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0002, BUILD-ADR-0003, BUILD-ADR-0001, TEST-ADR-0001, TEST-ADR-0002]
created: 2026-12-19
opened: 2026-12-24
closed: 2026-12-29
reference-revision: 29e5155f3b8635fb6fb5bd40a6fea5b30b5ee9f6
---

# M0007 — Scenario tests in the common language

## Goal

A system test is a namespace of the common language. Planning checks its requirements and the
names its procedure binds before any environment starts; a scenario runner executes the procedure
with the capabilities it grants and the deadlines it enforces; each run is a cached build action.
The first scenarios test the `hlab-build` package installed by M0006 in a process environment that
hides the workspace and the bootstrap, and one shell integration case moves to a scenario.

Product and project names below are proposals, settled when each project is created.

## Language, product and deferrals

- **The language makes possible**: test abstractions written as library code in
  `system/test-lang` (`deftest`, `is` keeping the failing form and its operands, `testing`,
  environment helpers), as macros and functions over the runner's capabilities.
- **The product verifies**: invalid scenarios fail during planning; results distinguish pass,
  failure, infrastructure error, timeout and unavailable; editing a module or macro reruns exactly
  the scenarios whose import closure contains it, without rebuilding the runner.
- **Still deferred**: rootfs and VM environments, networks between environments, parallel runs, an
  engine-level watchdog.

## Scope

In:

- A scenario runner (proposed `system/test-runner`, product `test`): an OCaml host of the language,
  built by the engine and never installed on hosts. Its versioned native interface offers process
  environments, commands with argument vectors, files read back from an environment, a monotonic
  clock bounded by the scenario's deadline, and logging, all as capability values.
- A supervisor that owns every resource the runner creates and lives outside the process that
  interprets the scenario. It tears them down when that process ends for any reason, memory
  exhaustion and kills included; resources whose lifetime the kernel can bind to a process
  (namespaces, child processes) are bound to it, and the action directory is the last fallback.
- Cancellation in two steps: at the soft deadline the scenario is cancelled and its `finally`
  blocks run within a grace period; at the hard deadline nothing more runs in the language.
- `system/test-lang`: the test vocabulary as library namespaces; `deftest` marks definitions that
  the runner discovers in the scenario namespace.
- A `scenario` rule. Its run action consumes the runner, the static import closure of the scenario
  namespace (found by the resolver, checked as run-time dependencies under HOMELAB-ADR-0010) and the
  output references of the targets it requires. It exports a versioned report, the scenario log and
  the environments' streams.
- A test-run contract shared with native tests: program, arguments, runtime inputs, environment,
  required capabilities and deadline in; classified exit, streams and result files out.
- The process backend: fresh directory, empty environment, private mount namespace hiding declared
  host paths.
- Migration of the acceptance case `distribution` to a scenario.

Out: rootfs (M0009) and VMs (M0012); networks; snapshots; parallel execution.

## Prerequisites

- M0006 closed.
- A TEST ADR, accepted at opening, for the test-run contract, result classes and reuse.

## Contracts to settle

Proposals for the TEST ADR, which decides them.

- A test is identified by its namespace and the name of its `deftest`; a `scenario` target names
  the tests it runs explicitly, and each is reported and reused on its own.
- Requirements are data (environments by target label, capabilities, deadline); the procedure is a
  function. The runner checks the names the procedure binds from its environment against the
  requirements before starting anything.
- Only a pass is reused. Unavailable names the missing capability, is never reused as a pass and
  fails the request that required it.
- Every environment starts fresh; state persists between environments only when passed explicitly.
- Cleanup belongs to the supervisor, on success, failure, timeout, signal or the death of the
  interpreting process; `finally` blocks only serve the scenario's own needs, such as collecting
  logs. If the supervisor itself dies, resources bound to its lifetime die with it and the engine
  removes the action directory; scenarios of this milestone have no effect outside the host. Steps
  run in program order.
- The distinct limits: compute budget and memory of the interpreter, soft and hard deadlines of
  the scenario, timeouts of native operations, and the grace period for `finally`.

## Steps

1. The runner's capabilities and native namespace; deadline enforcement and teardown.
2. `test-lang`, the `scenario` rule, module closure inputs, report and classification.
3. The process backend and first scenarios against the root installed by M0006.
4. Ordering, invalidation, unavailability and a known-bad corpus.
5. Migration of `distribution`; the shell case stays until the scenario fails on the same faults.

## Acceptance criteria

1. Planning a scenario that requires an unknown target, names a test its namespace does not define,
   binds an undeclared environment, uses an unknown capability operation or misuses an arity fails
   before any environment starts, located.
2. `installed-evaluates`: in a process environment hiding the checkout, the run and the stores, the
   installed `hlab-build` evaluates a fixture workspace; the digest read back equals the host's
   oracle. A second build hits the run.
3. A scenario with steps named `zeta` then `alpha` runs and reports them in that order.
4. Editing a helper or a `test-lang` macro reruns exactly the scenarios that import it, without
   rebuilding the runner; rebuilding the runner reruns every scenario.
5. Two environments from the same inputs do not see each other's writes; a directory passed
   explicitly is visible to the second.
6. With the backend's capability declared absent, the scenario is unavailable, starts nothing and
   is not reused as a pass.
7. A known-bad corpus (failing assertion, exceeded deadline, crashed environment, refused
   capability) yields the expected classes, checked by a shell harness independent of the runner.
8. A build file that requires a scenario namespace evaluates without effect: no capability exists
   during build evaluation.
9. Killing the interpreting process, or making it exhaust its memory, during a scenario leaves no
   process, namespace, mount or temporary file behind, as an independent listing shows; the run is
   classified as an infrastructure error. Killing the supervisor too leaves only the action
   directory, which the engine removes.
10. A scenario cancelled at its soft deadline runs its `finally` blocks within the grace period and
    reports them; one whose `finally` exceeds the grace is stopped at the hard deadline.
11. The `distribution` scenario fails on each fault the shell case detects and passes otherwise; the
    shell case is then removed and the acceptance documentation lists the scenario.
12. The handoff replay passes; native Rust, OCaml and C tests are unchanged.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| No effect without a granted capability | SEXP-LANG-ADR-0001 | Criteria 7 and 8 |
| Program order, not graph order | TEST ADR | Criterion 3 |
| Cleanup survives the interpreter | SEXP-LANG-ADR-0001, TEST ADR | Criterion 9 |
| Only a pass is reused | TEST ADR | Criteria 6 and 7 |
| A run's key covers its import closure | BUILD-ADR-0002 | Criterion 4 |
| The framework is checked from outside | HOMELAB-ADR-0008 | Criterion 7 and the handoff replay |

## Bootstrap

Unchanged; the runner is built by the engine.

## Demonstration

Proposed: `scenario` declarations and `hlab-build build` on them. Existing: the shell acceptance
suite and the handoff replay.

## Evidence

Platform: `shosai`, NixOS, Linux 6.18.66 x86_64, pinned toolchains only.

### Prerequisites and starting state — `main` `01fb19a`

Partial evidence: it records where the work starts; no criterion is complete.

- Revisions at the start: `main` `01fb19a`, `milestones` `6320507`, `adr` `c3209d7`, `docs`
  `20f071f`.
- Prerequisite "M0006 closed": its entry has `status: closed`, `closed: 2026-12-24`.
- Prerequisite "a TEST ADR, accepted at opening": not held at the start. No `TEST-ADR-*` existed
  on `adr` at `c3209d7`. `TEST-ADR-0001` (test runs: contract, result classes and reuse) and
  `TEST-ADR-0002` (scenarios: declarations, planning and the runner) were proposed at `adr`
  `aa5479c`, written by an agent from *Contracts to settle*, the accepted ADRs, the owner's
  decisions recorded under Divergences and the code at `01fb19a`. The owner accepted both on
  2026-12-24 (Divergences); no code of the test product was written before.
- Ran by the orchestrator: from the clean checkout at `01fb19a`,
  `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 23 `PASS` lines, their durations summing
  to 1,191 s: engine 0 built on the restricted `PATH`; engines 1 and 2 executed 123 actions each
  with no hit and restored byte-identical files (151 compared, one libtest duration normalised);
  the build suite, the store suite and the action vectors passed with the restored engine 1; the
  package product was built by engine 1 (97 executions) and its acceptance suite passed, the
  injection matrix included; the warm builds and the seven edits executed their expected lists.
- Ran by the orchestrator: with the engine restored from generation 1 of that replay, its
  configuration and its toolchain roots, `build --product build` of the tree of `01fb19a` on an
  empty store and index exited 0 with 112 `executed` lines. That engine, configuration and
  toolchain directory are what later steps build with.
- Checked by the orchestrator on the host, with `unshare` from the base system: an unprivileged
  process creates user, mount and process namespaces and mounts a `tmpfs` inside
  (`unshare -Urmpf --mount-proc`). Nothing of the repository ran in them.

### Language changes and the store's testkit — `main` `15fed83`

Partial evidence, for criterion 1 (the arity clause) and criterion 12 only. `01fb19a..15fed83` is
36 commits, each attributed: 11 by the model that wrote the specifications of the language changes
and their implementation, 14 by the model that wrote the tests from the specifications, 6 by the
model that moved the store's tool, 5 by the model that wrote the first specifications of the test
product, which that range holds as documents and interfaces only.

- Specified and implemented (`15fed83`): `deftest` of `sexp-lang.test` always takes a parameter
  vector and records it as `:arglists` (`foundation/sexp-lang/docs/library.md`, "Definition of a
  test", "Parameters of a test"); the library's test host reports a test with parameters as a
  failure without calling it. Analysis refuses a direct call whose count of arguments no arity
  accepts (`foundation/sexp-lang/docs/language.md`, "Direct calls"), in
  `foundation/sexp-lang/src/sexp_eval.ml`. The store's test tool is the target
  `content-addressed-store-testkit:tool`.
- Tests that exist (`15fed83`): `foundation/sexp-lang/tests/modules/test-test.sexp` and
  `tests/lang-host-parameters.sh` for `deftest` and the host; the corpora
  `tests/corpus/eval/12-direct-calls.cases` and `corpus/modules/10-direct-calls.cases` and checks
  of `tests/host_test.ml` for the arity check. 181 existing `deftest` forms write their vector;
  178 existing cases that called something directly with a wrong count go through a value (40)
  or expect the refusal (138), in the language's tests and in the native corpora of the build
  engine and of the package manager.
- Ran by the orchestrator on `shosai` (x86-64 Linux, NixOS), from the clean tree of `15fed83`:
  `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 23 `PASS` lines, their durations summing
  to 1,189 s; `build --product` exited 0 for `sexp-lang`, `build`, `package` and
  `content-addressed-store` with the engine of the starting state;
  `foundation/sexp-lang/tests/lang-host-parameters.sh` exited 0 with 10 `PASS` lines. At
  `6945688`, an ancestor that holds `deftest` and the testkit, the replay exited 0 with 23 `PASS`
  lines in 1,654 s.
- Review: one cross-review at `ce51d34` by a model that wrote neither code nor tests. It found
  no weakened case among the 178 conversions. It reproduced one defect of the arity check (the
  arities of a native were compared outside the evaluation's budget, so an expired time limit
  was not noticed), fixed in `cc66b17` with a check that fails before it, and one older defect
  of the library's test host (a limit met while it looks for the tests of a namespace ended the
  host), fixed in `15fed83`. Of its 52 deliberate faults, 15 were not caught; each now fails a
  case, as the reviewer showed in copies and the test authors report. The fixes were not
  reviewed again.
- Not held to the rule of a failing case: the host's defect cannot be provoked from outside the
  host, whose limits and clock are fixed in the program. Its fix rests on the reviewer's
  reproduction with an injected clock, run again by the implementer before and after.
- Decided in the documents instead of the code, after the review: the values of a `def`'s
  metadata map are analysed in the canonical order of their keys, and the test host prints no
  location for an error that has none.
- Known and not corrected: `Sexp_eval.create` validates the arities that a host declares
  without spending a budget.

### Data kind of the `files` rule — `main` `240b9fb`

Partial evidence: what the fixtures of the system tests of build are exported with
(criteria 2 and 5 need it). `41ff76f..240b9fb` is 6 commits: 4 by the model that specified and
implemented the change, 2 by the model that wrote its tests from the specification.

- Specified and implemented (`240b9fb`): the `files` rule takes `:kind :data`, plain files that
  no target links, restored non-executable (`system/build-engine/docs/build-files.md`,
  `docs/rules.md`); the identity of its backend is `files 2`. Two targets export modules as
  data: `sexp-lang:library-modules` (public) and `build-engine:vocabulary-modules` (product).
  No format changes: the artifact report encodes the kind as a named kind.
- Tests that exist (`240b9fb`): `system/build-engine/tests/corpus/native/01-files-and-c.cases`,
  `system/build-engine/tests/boundary.ml` (the eight rules that link refuse a data target) and
  the acceptance case `data-files` of `system/build-cli/tests/acceptance/run.sh`, which also
  fails when a module under `modules/` is missing from either target.
- Ran by the orchestrator on `shosai` (x86-64 Linux, NixOS), from the clean tree of `240b9fb`:
  `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 23 `PASS` lines, their durations summing
  to 1,484 s, with no change to its lists. The same six changes before a rebase onto `41ff76f`
  (`697d564`, not kept) gave 23 `PASS` lines too.
- Reported by the test author, not run again by the orchestrator: native corpus 711 cases,
  boundary 67 `PASS` lines, host 121 checks, `data-files` 37 checks, none failing.
- Not reviewed by a third model yet.

### The test product as it stands — `main` `2a81122`

Step 1 of the migration that the owner asked for on 2026-12-25 (see Divergences): the test
product, written, reviewed and corrected, with its outside tests still in shell and Perl. Partial
evidence: criterion 11 is not met at this revision (the shell case `distribution` of
`hlab-build` is still there with 60 checks; what replaces it is written on a later branch), and
the criteria below rest on suites that this milestone must still migrate.
`240b9fb..2a81122` is 287 commits, each attributed: 103 by the model that implemented, 123 by
the model that wrote the tests and the reviews' cases from the specifications, 56 by the model
that wrote the specifications, 3 and 2 by two models that made small edits.

- Exists (`2a81122`): the product `test`: `system/test-engine` (supervision of a run, statement,
  key, index of passes, artifact report, index of projects, test files, planning, a request end
  to end), `system/test-runner`, `system/test-backend-process`, `system/test-cli` (the test
  command and the runner, not installed). In the product `build`: `system/build-testkit` (the
  relocatable witness) and `system/build-systemtest` (the scenarios `installed-evaluates`,
  `ordered-steps`, `fresh-environments`, `distribution`), and the export of
  `build-cli:hlab-build` to its product. Specifications in each project's `docs/`.
- Tests that exist (`2a81122`): 17 unit targets of the product `test`; eight external suites in
  shell and Perl (fault matrices of supervision, of the index of passes and of the `process`
  backend; the runner's; four small traced scripts); the acceptance suite of the test command,
  `system/test-cli/tests/acceptance/run.sh`, 19 cases with the known-bad corpus, which observes
  by itself (a reaper of its own, exact listings, two-sided bounds of time, a host-side oracle
  of the bundle for criterion 2).
- Ran by the orchestrator on `shosai` (x86-64 Linux, NixOS), from the clean tree of `2a81122`:
  `bootstrap/tests/handoff-replay.sh WORK` exited 0 with 34 `PASS` lines, their durations summing
  to 2,059 s. Among them: the test product built by engine 1 (140 executions, 17 unit suites
  run), its second build all hits with identical restoration, its acceptance suite, and each of
  the eight external suites. The same replay on `6b6f6ff`, before four corrections of the
  script, exited 0 with 34 `PASS` lines too.
- Reported by their authors and not run again by the orchestrator outside the replay: the counts
  of cases of each suite (supervision 287, passes 163, isolation 293, runner 23, acceptance 19);
  the four scenarios pass, then hit with no build action; the bundle that the installed engine
  writes equals, byte for byte, what the built engine gives on the host for the same fixture
  workspace.
- Reviews: eight cross-reviews by a model family other than the implementer's, each with
  injected errors: supervision (5 defects confirmed, 10 of 15 injected errors found by the tests
  as they were), keys and index of passes (4; 16 of 17), index of projects and test files (5;
  18 of 22), runner (3; 15 of 16), `process` backend (4; 9 of 16 by its unit target), planning
  and request (6; 19 of 25), command, witness and scenarios (0 in the code; scenarios whose
  assertions a wrong behaviour passed), the acceptance suite (2 defects of the harness; 9 of 21),
  and the change of the replay's script (4 findings). Each defect has a case that failed before
  its fix; where the documents disagreed the designer decided and both followed; each injected
  error that passed has a case now, but one of the acceptance suite (a scenario that compares the
  built bundle with itself still exports the right bundle). The fixes were not reviewed again.
- Limits of the reviews: the review of the `process` backend compared code, documents, failure
  paths and tests, and did not search for a way around the confinement, which a provider's
  content filter stopped twice; that rests on the project's isolation suite alone.
- A hazard found and closed before anyone ran it: with `--work /` the request would have locked
  `/` and removed a leftover `/run`. The request now refuses, before any lock, a work, output or
  index directory that leads to `/`, and a work directory that holds anything it did not make.
- Not as the rule of the repository asks: the lists of the handoff replay were brought up to date
  in commits at the end of the range, not in each commit that added a target; only `2a81122`
  and `6b6f6ff` are shown to pass the replay.

### Test code leaves shell and Perl: steps 2 and 3 — `main` `46692a92`

Steps 2 and 3 of the migration that the owner asked for on 2026-12-25 (see Divergences), step 3
in part: the acceptance suite of the test command is still in shell at this revision. Partial
evidence, for criteria 7, 9, 10, 11 and 12; none is declared met here. `2a81122..46692a92` is 118
commits, each attributed: 37 to `claude-opus-5-6`, 31 to `claude-sonnet-5-6`, 27 to `gpt-6.2-sol`,
23 to `claude-fable-5-2`. Platform of every run below: `shosai`, 2026-12-25.

**Exists** (`46692a92`):

- A scenario may place a copy of the request's workspace and its build configuration
  (`system/test-engine/docs/planning.md`). The place of the configuration is in the key of the
  run, its bytes are not (`system/test-engine/docs/reuse.md`; input tag 3, `Given`, in
  `system/test-engine/src/test_key.ml`).
- `build-testkit:inspector` compares files, reads ELF headers and searches bytes inside an
  environment. `system/build-systemtest/test.sexp` declares six scenarios holding thirteen
  tests; new are the scenarios `witness-starts` and `inspector`, and the test
  `distribution-builds` of the scenario `distribution`, which makes the installed engine build.
- The project `system/test-testkit` (product `test`): `tracer`, a `ptrace` tracer that takes the
  place of `strace` in the suites; tables of the fault sites, written from the documents; and
  `checks`, with the subcommands `supervision`, `passes`, `isolation`, `runner`, `small`,
  `acceptance`, `vectors`, `formats` and `tracer`.
- Removed: the acceptance case `distribution` of `hlab-build` with `check-distribution-elf.pl`;
  `system/test-engine/tests/supervision/` and `tests/passes/`;
  `system/test-backend-process/tests/isolation/`;
  `system/test-runner/tests/fixtures/runner-external.sh`; the four small traced scripts of
  `system/test-engine/tests/fixtures/`; the two Perl encoders of vectors and their `check.sh`.
- Tracked `.sh` and `.pl` files of the whole repository: 97 with 21,593 lines at `2a81122`, 71
  with 14,728 lines at `46692a92`.
- Still in shell or Perl in the test product and in `build-testkit`: the acceptance suite
  `system/test-cli/tests/acceptance/` (`run.sh`, `observe.pl`, `proxy.pl`);
  `system/build-testkit/tests/witness.sh`, reduced to one check; two fixture programs,
  `system/test-engine/tests/fixtures/request/runner.sh` and
  `system/test-cli/tests/acceptance/fixtures/synthetic-runner`. The compiled `checks acceptance`
  exists beside the shell suite and is not what the replay runs at this revision. The other
  products and the bootstrap are not migrated.

**Ran by the orchestrator**, from the clean tree of `46692a92`:

- `sh bootstrap/tests/handoff-replay.sh WORK` printed 34 `PASS` lines and no `FAIL`, the last
  being its final line (`PASS handoff replay: three generations, restored suites, package and
  test products with their suites, warm verification and seven edit variants`); the durations sum
  to 2,427 s and the checkout was unchanged. The exit status was not recorded separately: the
  script, under `set -eu`, ends on that line.
- In that replay: the test product built by engine 1 (254 executions, 22 unit suites run), its
  second build all hits; the build suite (767 s), the package acceptance suite with its injection
  matrix, and the shell acceptance suite of the test command (446 s) passed.
- The eight external suites, all compiled now, by the result line of each one's log, 0 failed in
  each: `supervision` 260 passed, `passes` 157, `small` 17, `runner` 22, `isolation` 264,
  `vectors` 6, `formats` 12, `tracer` 13.

**Verification of each replacement against the shell suite.** The rule: a shell suite is removed
only when its replacement finds every injected error that the shell suite finds
(`46692a92:system/test-testkit/docs/checks.md`, "When a shell suite is removed"). Run by a verifier
that wrote neither side, in sessions of its own: one error at a time in a scratch copy, rebuilt,
both suites run. The verifier's model, `gpt-6.2-sol`, is of another family than the author of the
replacements, and is the model that wrote the shell suites. "Unmodified" is the count of cases
passed without an error, shell then replacement.

| Replacement | Revision | Unmodified | Errors | Both | Shell only | Replacement only | Neither |
|---|---|---|---|---|---|---|---|
| `runner` | `3e7afb5` | 22 / 22 | 3 | 3 | 0 | 0 | 0 |
| `small` | `3e7afb5` | 16 / 16 | 4 | 4 | 0 | 0 | 0 |
| `vectors` | `3e7afb5` | 6 / 6 files | 9 | 9 | 0 | 0 | 0 |
| `passes` | `3e7afb5` | 163 / 157 | 23 | 14 | 0 | 0 | 9 |
| `isolation` | `88c497f` | 293 / 262 | 8 | 8 | 0 | 0 | 0 |
| `supervision` | `7e95891` | 283 / 260 | 19 | 13 | 0 | 1 | 5 |
| `acceptance`, shell suite not removed yet | `65f18eb`, `15b8100` | see below | 31 | 29 | 0 | 0 | 2 |

- **`passes`, found by neither**: five errors of the index (the checksum read and not compared;
  the entry's key not compared with its file name; the expected file names not compared; the
  search for blobs ended at the first missing one; an oversized blob reference accepted), which
  the native test `test-engine:passes` finds; four of the run key (reference sizes not checked;
  the environment encoded in reverse; the memory limit left out; the root package references
  encoded in reverse), which `test-engine:run-key` finds.
- **`supervision`, found by neither**: an exit with status 1 accepted with a statement `pass`,
  the hard data limit lowered with the soft one, and 4,096 bytes of a statement read instead of
  4,097, which the native tests of `test-engine:supervision` find; the reason of a statement
  trimmed before it is judged, and a control byte diagnosed before invalid UTF-8, which
  `test-engine:statement` finds (`46692a92:system/test-testkit/docs/checks.md`, "Removals"; that
  run is not in the verifier's table). Found by the replacement alone: a failed `close` ignored at
  step S8.
- **`acceptance`, found by neither, nor by any other test recorded**: a scenario that compares the
  built bundle with itself instead of the installed engine's, and a scenario that no longer reads
  the fixture transferred between two environments. Seven more errors were not compared by the
  verifier: the authors of the suites report that they find them.
- **`acceptance`, unmodified**: at `65f18eb` each side passed 17 of 18 cases. `build-systemtest`
  failed on both, since the expected lists lacked four new tests of the inspector; with the
  corrected lists of `15b8100` it passed on both. The nineteenth case, `host-paths`, was run only
  as a reduced control inside a scratch directory, without its probes of `/`, `/t` and `/proc`.
- The suites `isolation`, `passes` and `supervision` changed after their verification, which was
  not run again at `46692a92`; what ran there is the replay above.

**Cross-review of step 2** at `a7304ef`, by `gpt-6.2-sol`; the product code was written by Claude
models, the scenarios mostly by the reviewer's own model. Four defects reproduced, each corrected;
the authors report a case that failed before each correction. The corrections were not reviewed
again.

- A `--trace` that is a link into the workspace was refused only after the workspace had been
  copied into the store; planning refuses it now (`88670e6`).
- A failed read of a workspace file lost the file's path in the message; it is named now, each
  file being read into the work directory first (`5fbffef`; traced case in `checks small`).
- The inspector accepted ELF files that its README refuses: version 0, a section table at offset
  0, a loaded segment or a symbol table past the end of the file (`ae02a22`; four fixtures in
  `d83b931`).
- `distribution-builds` accepted a link in the place of the bundle directory, which the removed
  shell case refused (`ea192cd`).
- Injected errors noticed by the tests as they were: 10 of 13 for the contents and key of a
  request, 3 of 7 for the inspector. Cases were added for the seven others.

**Defects that the new suites showed in the test tooling**, none in the product; the runs are
reported by the authors:

- The tracer closed the descriptor of a `close` whose result it was told to make negative
  (`26d18b7`).
- The tracer never collected a child whose creator was killed inside `clone`: 52 hangs in 200 runs
  of one supervision case before `9adfc7c`, none in 400 after.
- `test-testkit:host-units` depended on the umask and on the load of the machine (`2a363b8`,
  `9cdb998`); 22 of 22 cases pass since under umasks 077, 022 and 000 and under `strace -f`.
- The removal of a work directory by the frame of `checks` crossed mounts, and could have removed
  the files of a bound directory; it crosses none now, with a case that fails before (`414da79`).
- The shell suite of supervision failed no `close`, although its README said so; the replacement
  fails each.
- Both acceptance harnesses asked for five of the six scenarios of `build-systemtest`: no gate ran
  `witness-starts`, which had taken over all the checks of `witness.sh` but one, until `d9769dd`
  and `15b8100`.

**Cross-review of the replay's script** at `46692a92`, by `gpt-6.2-sol`: the expected lists,
derived again independently, match (34 targets, 22 unit runs, six archives with C stubs, the
expected actions of the seven edits). Four weaknesses of the gate, open at this revision:

- an external suite that runs no case, or prints nothing, passes on its status 0; covered for this
  run by the counts above, which the orchestrator read in the logs;
- the count of launches counts a failed `execve` and misses a relative path (already so at
  `2a81122`);
- the inventory of restored targets accepts a file in the place of a directory (already so at
  `2a81122`);
- the preflight does not probe unprivileged seccomp, so that its absence fails late.

### The compiled acceptance suite takes over the replay: step 3 — `main` `1fb2634b`

Partial evidence for the migration and the gate. `46692a92..1fb2634b` is 11 commits.
Platform: `shosai`, NixOS, Linux 6.18.66 x86-64, 2026-12-25.

**Exists** (`1fb2634b`):

- Step 3 of the replay runs `checks acceptance` (`128efd07:bootstrap/tests/handoff-replay.sh`).
  The verifier's comparison, V9, is recorded above. `7db1fe4e` removed the acceptance harness
  (`46692a92:system/test-cli/tests/acceptance/run.sh`,
  `46692a92:system/test-cli/tests/acceptance/observe.pl`,
  `46692a92:system/test-cli/tests/acceptance/proxy.pl`); `dbe66d8a` removed
  `46692a92:system/build-testkit/tests/witness.sh`.
- No shell or Perl suite of the `test` product remains. Shell fixtures still serve as inputs:
  `1fb2634b:system/test-engine/tests/fixtures/request/runner.sh` and
  `1fb2634b:system/test-cli/tests/acceptance/fixtures/README.md`. The whole tree tracks 67 files
  ending in `.sh` or `.pl`, with 11,754 lines.

**Ran by the orchestrator** on `1fb2634b`: `sh bootstrap/tests/handoff-replay.sh WORK` exited 0
with 34 `PASS` lines (16:34:35–17:08:16). Each compiled suite had zero failures: `acceptance` 19,
`supervision` 260, `passes` 157, `small` 17, `runner` 22, `isolation` 264, `vectors` 6,
`formats` 12 and `tracer` 13 passed. The script checks each result count against the number
documented in `1fb2634b:system/test-testkit/docs/checks.md` (`521859ab`). Engine 1 executed 254
actions for the `test` product and ran 22 unit suites. The first attempt,
on the same revision, exited 1 after 26 `PASS` lines: the test-source edit hit
`error inputs-changed /tmp changed during toolchain use`. The orchestrator reports that the
system journal shows the daily `systemd-tmpfiles-clean.service` running from 16:32:43 to 16:34:00;
the error establishes that the watched directory changed during the build.

**Follow-up to the replay cross-review**, at `46692a92` by `gpt-6.2-sol`: the script's author
reports that the corrections reject the review's reproductions for the suite result (zero
cases or missing output, a discarded failure, or the wrong suite), the launch count (failed
`execve` calls and relative paths), and a regular file in place of a target directory. The
preflight now probes unprivileged seccomp and fails there when it is unavailable. The untraced
request rejects an unknown request kind and compares the reported actions to the expected list;
it still does not count unreported launches (`1fb2634b:bootstrap/tests/handoff-replay.sh`,
`1fb2634b:bootstrap/README.md`). Separately, `checks SUITE` exits 1 if it runs no case
(`1fb2634b:system/test-testkit/src/suite.ml`, `1fb2634b:system/test-testkit/tests/frame_test.ml`).
The reviewer did not run the full replay, the acceptance harness or all cases of the five
larger suites. The corrections were not cross-reviewed again.

### Build acceptance cases and the first package scenarios: steps 4 and 5 — `main` `d15c2cbe`

Step 4 groups 1 and 2, the first two scenarios of group 3, and the first units of step 5.
`1fb2634b..d15c2cbe` is 127 commits. Platform: `shosai`, NixOS, Linux 6.18.66 x86-64.

**Exists** (`d15c2cbe`):

- The public `test-testkit:box`, a toolbox and a stand-in for another program driven by a plan
  file, with four parts and the 26 cases of `box-units`
  (`d15c2cbe:system/test-testkit/docs/box.md`, `d15c2cbe:system/test-testkit/tests/box_test.ml`).
  `checks labels` has three cases and checks the lists against the scenarios it discovers
  (`d15c2cbe:system/test-testkit/docs/checks.md`, `d15c2cbe:system/test-testkit/src/labels/labels.ml`).
  The replay asks for all 23 labels in `d15c2cbe:bootstrap/gate.labels`; the separate
  `d15c2cbe:bootstrap/on-demand.labels` is empty.
- `build-testkit:inspector` has the additional verbs `index-entry`, `data`, `definitions`,
  `action`, `reencode-action` and `vectors`, second implementations from the format documents
  (`d15c2cbe:system/build-testkit/README.md`). Its author reports that `inspector vectors`
  printed the committed `d15c2cbe:system/build-engine/tests/vectors/expected.tsv` byte for byte.
- Group 1 moves `manifest-name`, `neighbours`, `manifest-kind`, `nested`, `limits` and `language`;
  group 2 moves `links`, `store-create`, `producer`, `failure`, `test-stages` and `crash`.
  Their scenarios use `build.cases` (`d15c2cbe:system/build-systemtest/test.sexp:142-290`,
  `d15c2cbe:system/build-systemtest/tests/modules/cases.sexp`). Their shell cases were removed in
  `96696131` and `17261699`, respectively. The group 3 scenarios `index-size` and `live` exist,
  and their shell cases remain (`d15c2cbe:system/build-systemtest/test.sexp:292-312`,
  `d15c2cbe:system/build-cli/tests/acceptance/run.sh`).
- `package-testkit:tool` reads and writes package objects from the format document and stands in
  for the build engine with a plan file (`d15c2cbe:system/package-testkit/README.md`).
  `package-systemtest` declares `vectors`, `install-refusals` and `tool`
  (`d15c2cbe:system/package-systemtest/test.sexp:27-60`); `package-cli:hlab-package` is now
  exported to its product (`d15c2cbe:system/package-cli/build.sexp:7-10`).
- The `build-systemtest` acceptance case still asks for six fixed scenarios, but reads their
  expected test names from `test.sexp` rather than keeping a second list of test names
  (`d15c2cbe:system/test-testkit/src/acceptance/runs.ml:346-361`).
- The build acceptance script went from 50 to 38 `case_*` functions and from 41 to 29 names
  dispatched by default (`1fb2634b:system/build-cli/tests/acceptance/run.sh`,
  `d15c2cbe:system/build-cli/tests/acceptance/run.sh`). The whole tree tracks 67 files ending in
  `.sh` or `.pl`, with 11,400 lines (97 files and 21,593 lines at `2a81122`).

**Ran by the orchestrator** on `d15c2cbe`, 2026-12-27, with no other agent running:
`sh bootstrap/tests/handoff-replay.sh WORK` exited 0 with 36 `PASS` lines (12:09:46–12:45:54).
Each compiled suite had zero failures: `acceptance` 19, `supervision` 260, `passes` 157,
`small` 17, `runner` 22, `isolation` 264, `vectors` 6, `formats` 12, `tracer` 13 and `labels` 3
passed. Engine 1 executed 277 actions for the `test` product and ran 23 unit suites.
The new gate request reported 53 passing runs of the 23 scenarios on the list.

**Verification before the two removals**, by `gpt-6.2-sol` in separate sessions, not rerun by the
orchestrator on `d15c2cbe`. The verifier wrote the lists of faults before the scenarios existed.
One fault at a time was applied to an archived workspace. On the shell side the verifier rebuilt
with the pinned engine and ran `system/build-cli/tests/acceptance/run.sh` for the named case;
on the scenario side `test-command run … build-systemtest:CASE` built the engine under test
from the edited workspace. Both shell baselines exited 0, with 168 and 145 `PASS` lines.

| Group | Shell base | Scenario base | Mistakes | Both | Shell only | Scenario only | Neither |
|---|---|---|---:|---:|---:|---:|---:|
| 1 | `302d8383` | `afff491d`, with follow-up below | 23 | 21 | 0 | 1 | 1 |
| 2 | `3cc86e4b` | `2056be2e` | 30 | 26 | 0 | 3 | 1 |

- In group 1 the initial scenario baseline had 14 passes and one failure (exit 1).
  `limits/source-size` supplied a lone `;` argument that the box took as a separator. Both the
  verifier and the orchestrator's run of the joined scenarios found it. The verifier reran only
  `limits` and the two blocked faults on `2056be2e` with the corrected fixture from
  `2983bb78:system/build-systemtest/tests/modules/case/limits.sexp`: four baseline passes, exit 0.
  The table combines those verdicts with the initial comparison. The rule to rerun the gate's
  scenarios after changing an existing box verb is in `d15c2cbe:system/test-testkit/docs/box.md:15-23`.
  Only the scenario found `nested-before` (the first plan no longer gave a key).
  Neither found `limits-source-size` (the overflow refusal of a bounded read was removed; the
  evaluation budget still gave the expected diagnostic). Building `build-engine:host` with that
  fault on `2056be2e` also exited 0: 121 checks, zero failures.
- Group 2's six scenario labels gave ten baseline passes, exit 0. Only the scenarios caught
  `producer-host-compiler` (a host compiler ran), `stages-failure-directory` (a failed build left
  an empty directory) and `crash-exit-code` (an ordinary exit 137 in place of `SIGKILL`).
  Neither caught `producer-cold` (the changed optimization level left this fixture's archive
  bytes identical). One concurrent attempt reached a deadline; the verifier reran the case
  alone and did not use the deadline as a verdict.
- The remover, also `gpt-6.2-sol`, reports that the whole shell script passed after each
  removal: 2,540 → 2,372 → 2,227 `PASS` lines. The drops of 168 and 145 match the verifier's
  baseline counts for the removed groups.

**Other findings on the integration branch**:

- `box-units` starts the tracer and could not run under the replay's `strace`. The gate builds
  it with `tracer-units` in the same untraced request
  (`d15c2cbe:bootstrap/README.md:193-199`).
- The package acceptance shell suite stopped after 33 checks on the integration branch: its
  example of an unexported target had gained product visibility. The author of the correction
  reports 62 `PASS` lines after updating both visibility checks
  (`d15c2cbe:system/package-cli/tests/acceptance/run.sh`); the orchestrator's final replay also
  passed that suite.
- `checks labels` at this landing silently skips a `test.sexp` without a sibling `build.sexp`
  (`d15c2cbe:system/test-testkit/src/labels/labels.ml:58-65`), although
  `d15c2cbe:system/test-testkit/docs/checks.md` already describes discovery without a build file.
  The correction
  (`29850e5b:system/test-testkit/src/labels/labels.ml`) is on the integration branch.

### First scenarios in `foundation/` and `bootstrap/`: steps 6 and 7 — `main` `dd959700`

Partial evidence for the migration and the gate. `d15c2cbe..dd959700` is 50 commits.
Platform: `shosai`, NixOS, Linux 6.18.66 x86-64, 2026-12-27.

**Exists** (`dd959700`):

- `hlab-build artifacts` distinguishes `--consumer PROJECT`, `--system-consumer PROJECT`
  and `--outside-consumer NAME`; `build-systemtest:consumers` exercises the three forms
  (`dd959700:system/build-cli/docs/cli.md:239-266`,
  `dd959700:system/build-cli/src/arguments.ml`,
  `dd959700:system/build-systemtest/test.sexp:315-324`).
- The test command discovers `LAYER/NAME/test.sexp` or `NAME/test.sexp` at the root, with or
  without a sibling build file. Without one, `NAME` stands where the product does in the
  scenario's namespace, target references are restricted to public exports, and packages
  can be named as in any scenario. A test file itself cannot require namespaces from
  `tests/modules/`; the scenarios can use their own test modules
  (`dd959700:system/test-engine/src/test_projects.ml`,
  `dd959700:system/test-engine/docs/test-files.md:61-87`,
  `dd959700:system/test-engine/docs/test-files.md:253-265`). The native test author
  (`claude-sonnet-5-6`, testing implementation by `gpt-6.2-sol`) reports
  `test-engine:projects` 110, `:plan` 143, `:request` 54 and `:test-file` 158, zero failures
  on the integration branch (`a27d3eac`). The `test-file` target was already present.
- `checks labels` discovers test files in the supported locations without requiring a
  build file (`dd959700:system/test-testkit/src/labels/labels.ml`).
  `sexp-lang:lang-walk` restores its executable (`:executable :restorable`,
  `dd959700:foundation/sexp-lang/build.sexp:92-105`).
- The fifth part of `test-testkit:box` adds `bound`, `pause` and `modes`. Stand-in plans
  gain `exec-in`, `run-in`, `exchange` and `signal-parent`. `box-units` has 50 cases
  (26 at the previous landing; `dd959700:system/test-testkit/docs/box.md`,
  `dd959700:system/test-testkit/tests/box_test.ml`).
- The first `foundation/` scenarios were written by `gpt-6.2-sol`. The store has seven
  scenarios and 12 tests: `corruption` 3, `published-table` 1, `concurrency` 2, `crash` 1,
  `special-files` 1, `source-replay` 2 and `callers` 2, with support in
  `content-addressed-store.cases` (`dd959700:foundation/content-addressed-store/test.sexp`,
  `dd959700:foundation/content-addressed-store/tests/modules/cases.sexp`).
  `sexp-lang:host-parameters` has ten tests
  (`dd959700:foundation/sexp-lang/test.sexp`).
- `dd959700:bootstrap/test.sexp` has no sibling build file. Its `pins` scenario, also by
  `gpt-6.2-sol`, has three tests: `new-key`, `generations` and `several-artifacts`, with support
  in `bootstrap.cases` and eight fixtures, each with a separate digest file. It runs the
  unchanged fetch scripts from a copy of the workspace, using local `file:` URLs
  (`dd959700:bootstrap/tests/modules/cases.sexp`, `dd959700:bootstrap/tests/modules/pins.sexp`,
  `dd959700:bootstrap/tests/README.md:69-84`).
- No script was removed. The tree tracks 67 files ending in `.sh` or `.pl`, with 11,402
  lines. The three withdrawn native replacements described under Divergences never
  reached `main`.

**Ran by the orchestrator**:

- On the joined tree at `13d8b2c8`, `hlab-build build …` ran `test-engine:projects` (110),
  `:plan` (143), `:request` (54) and `test-testkit:box-units` (50), with zero failures
  reported. One `test-command run …` using an engine built from that tree exited 0 with 22
  `pass` lines for `bootstrap:pins`, `content-addressed-store:crash`, `:callers`,
  `sexp-lang:host-parameters`, `build-systemtest:consumers`, `:manifest-name` and
  `package-systemtest:tool`.
- On `dd959700`, `sh bootstrap/tests/handoff-replay.sh WORK` exited 0 with 36 `PASS` lines
  (14:04:17–14:54:53). The orchestrator reports another agent's builds running one at a time
  beside most of the replay. Engine 1 executed 278 actions for the `test` product and ran
  23 unit suites. Each compiled external suite had zero failures: `acceptance` 19,
  `supervision` 260, `passes` 157, `small` 17, `runner` 22, `isolation` 264, `vectors` 6,
  `formats` 12, `tracer` 13 and `labels` 3 passed.
- The replay reported 79 passing runs for the 33 labels in `dd959700:bootstrap/gate.labels`,
  up from 53 runs for 23 labels. The labels come from `build-systemtest`, `package-systemtest`,
  `content-addressed-store`, `sexp-lang` and `bootstrap`. The same replay ran the store's
  `check-docs.sh`, `process.sh` and `source-replay.sh` via
  `dd959700:foundation/content-addressed-store/tests/verify.sh:41-43`.
  `dd959700:foundation/sexp-lang/tests/lang-host-parameters.sh` and
  `dd959700:bootstrap/tests/pins-check.sh` remain available separately and were run for
  the comparisons below; the handoff script does not invoke them.

**Verification of the eight `foundation/` scenarios.** `gpt-6.2-sol` wrote the original
fault list and ran the shell scripts at `c4f36903` (baselines above under Divergences).
`claude-sonnet-5-6`, of a different family from the scenario authors, used
`test-command run …` on `30ad8ae1`, one fault per workspace copy. The unmodified request
for all eight labels exited 0 with 22 `pass` lines. The scripts were not rerun at that
revision. The comparison was not rerun by the orchestrator at `dd959700`.

| Faults | Total | Both | Script only | Scenario only | Neither |
|---|---:|---:|---|---:|---:|
| Required comparison | 21 | 19 | 2 (`P6`, `L9`) | 0 | 0 |
| Additional published-table probes (`D2`, `D3`) | 2 | 2 | 0 | 0 | 0 |

- **`P6`, `owner-mismatch-marks-file-executable`**: `process.sh` catches an import that
  treats a difference in owner or group as an executable bit. The scenario environment
  has one user; no landed scenario exercises the check. The owner's question is already
  recorded below (`dd959700:foundation/content-addressed-store/docs/scenarios.md:78-81`).
- **`L9`, `host-apply-swallows-language-errors`**: `lang-host-parameters.sh` catches it.
  The scenario request passed all ten tests, even when the verifier replaced every
  expected exit status with the impossible expectation `7`. The test runner was built
  from the workspace under test, so it had the same fault and swallowed the scenario's
  assertion failures. `L3` and `L8` count in the “Both” column because the affected runner
  failed before the assertions ran.
- In a separate follow-up at `13d8b2c8`, the verifier tried the relevant steps in gate
  order, using engines built by the start engine from the edited trees. The first
  failure for `L9` and `L3` was in `sh system/build-cli/tests/verify.sh …` (`L9` at
  `read-only-toolchains`, through `sexp-lang:eval`; `L3` in `describe`). `L8` first failed
  in the generation-1 build at `build-engine:host`. Built directly, four of `sexp-lang`'s
  14 test targets caught `L9` (`eval`, `modules`, `kernel`, `host`); none caught `L3`
  (`13d8b2c8:foundation/sexp-lang/build.sexp`). The full replay and steps after the first
  failure were not run on the edited trees.
- With three requests at once, `callers c-caller` sometimes exceeded its 45 s inner
  bound. Those timeouts did not count as fault detections. `ac582756` raised the inner
  bound to 180 s and `3d52615d` raised the scenario's soft deadline to 240 s; the
  verifier did not re-review the fix. For `P2`, `S1` and `S2`, the verdicts use a second
  request omitting `callers`: named targets had failed to build before any scenario ran.

**Verification of `bootstrap:pins`.** `claude-sonnet-5-6` ran
`sh bootstrap/tests/pins-check.sh WORK` at `a27d3eac` before the scenario existed
(baseline exit 0, two `PASS` lines), then used `test-command run … bootstrap:pins` at
`13d8b2c8` on individually edited workspaces (baseline exit 0, three passes). The shell
scripts under test were unchanged between those revisions; the additional `m15` probe
was run on both sides at `13d8b2c8`. The orchestrator did not rerun the comparison at
`dd959700`.

| Faults | Total | Both | Script only | Scenario only | Neither |
|---|---:|---:|---|---|---:|
| Pin snapshot, fetch and cache probes | 15 | 10 | 1 (`m09`) | 4 (`m11`–`m14`) | 0 |

- **`m09`, reuse the first snapshot of a pin on a second snapshot in the same run**:
  the script calls `snapshot_pin` twice and checks the second result;
  `bootstrap:pins` passed all three tests with the fault. The bootstrap commands take
  one snapshot of each pin per run (`dd959700:bootstrap/tests/pins-check.sh:42-61`,
  `dd959700:bootstrap/tests/README.md:129-133`).
- The scenario alone caught a snapshot kept at the wrong path (`m11`), reuse of a run
  directory (`m12`), unpacking Zig without stripping the outer directory (`m13`), and
  failure of the Zig fetch command after the fetch (`m14`).

### Build acceptance groups 3 and 4, native language gate and more scenarios — `main` `ad60e1de`

Partial evidence for the migration and the gate. `dd959700..ad60e1de` is 80 commits.
Platform: `shosai`, NixOS, Linux 6.18.66 x86-64, 2026-12-27.

**The first replay failed.** The orchestrator ran `sh bootstrap/tests/handoff-replay.sh WORK`
on `59e741fe` (17:04:45–18:04:36). It exited 1 after 25 `PASS` lines. The gate's scenario
request gave 119 passes and two failures, `build-systemtest:live-mmap` tests `driver` and
`source`: “the plan holds one O (expected: 2, actual: 3)”. The test counted `O` across a
plan that contained absolute paths. The randomly named replay directory,
`handoff-replay.vOf5dB5X`, supplied another `O`. The author's five loaded requests,
the fault comparison and the orchestrator's earlier 43-label request had not exercised
that path. The correction isolates the marker in the plan's `append` argument
(`111daa73:system/build-systemtest/tests/modules/case/live-mmap.sexp`,
`111daa73:system/build-cli/tests/acceptance/mmap-write.rs`). The scenario author
reports two failures before the fix and nine passes after it under a directory named
to exercise the collision; the fix was not cross-reviewed again. The orchestrator
then ran `test-command run …` on `111daa73` for all 46 labels with the directories
under `ABCDEFGHIJKLMNOPQRSTUVWXYZ.0123456789.error-same-absent`: exit 0, 121 passes.

**Other runs by the orchestrator**:

- Before the first replay, on the joined tree at `f56d37e9`, `hlab-build build …` ran
  `test-engine:projects` 110, `:plan` 143, `:request` 54, `test-testkit:box-units` 57
  and `:tracer-units` 42, all with zero failures reported. One `test-command run …` with
  an engine from that tree asked for 43 labels: exit 0, 115 passes. A second request
  on `59e741fe` asked for `exports`, `read-only-toolchains`, `describe`, `reader-limits`
  and `store-layout` of `build-systemtest`: exit 0, eight passes.
- The second `sh bootstrap/tests/handoff-replay.sh WORK`, on `ad60e1de`, exited 0 with
  37 `PASS` lines (18:31:12–19:23:20). The orchestrator reports one verifier's requests
  running alongside it, one at a time. The new native language step ran 14 targets
  with restored engine 1. Engine 1 executed 278 actions and ran 23 unit suites for
  the test product. Each compiled external suite had zero failures: `acceptance` 19,
  `supervision` 260, `passes` 157, `small` 17, `runner` 22, `isolation` 264, `vectors` 6,
  `formats` 12, `tracer` 13 and `labels` 3. The scenario request passed 123 runs of the
  48 labels in `ad60e1de:bootstrap/gate.labels` (previously 79 runs of 33 labels).

**Exists** (`ad60e1de`):

- Group 3 of `build-systemtest`: `write-paths`, `scratch`, `live`, `live-mmap`,
  `blocked-report`, `index-size` and `directory-listing-errors`. Group 4: `store`,
  `c-abi`, `store-layout`, `exports`, `read-only-toolchains`, `describe`,
  `evaluate-effects`, `reader-limits` and the already landed `consumers`
  (`ad60e1de:system/build-systemtest/test.sexp:296-488`,
  `ad60e1de:system/build-systemtest/docs/cases.md`). The new scenarios were written by
  `gpt-6.2-sol`. `7918b22b` removed the seven group 3 cases from
  `ad60e1de:system/build-cli/tests/acceptance/run.sh` (772 lines net) and deleted
  `dd959700:system/build-cli/tests/acceptance/block-report.pl`. There are 22 default cases
  left, with 31 `case_*` functions. The remover reports 2,227 → 1,268 `PASS` lines,
  with the retained lines identical. Group 4's eight shell cases and both Perl judges
  remain at this landing; the removal is on the integration branch (`dec46739`).
- The replay runs all 14 native language test targets before the build suite and
  before any scenario (`ad60e1de:bootstrap/tests/handoff-replay.sh:394-427`). This is
  the designer's response to `L9`. The replay author tried the new step alone with
  the two faults: `L9` failed `eval`, `host`, `kernel` and `modules`; `L3` failed
  `eval` after `d2225219` added a check of definition `:arglists` to
  `ad60e1de:foundation/sexp-lang/tests/eval_test.ml`. The full replay was not run
  with either fault. `lang-host-parameters.sh` remains.
- `eeb7b711` removed the replaced store scripts `source-replay.sh` and `check-docs.sh`
  and the two caller replays from `dd959700:foundation/content-addressed-store/tests/verify.sh`.
  `792d8ebe` reduced `ad60e1de:foundation/content-addressed-store/tests/process.sh` to
  the unresolved owner-and-group check, which `verify.sh` still calls.
- `bootstrap:zig-fetch` adds seven tests with one committed local archive and its
  digest; it uses no network. `bootstrap.cases` gained nine public definitions and
  four private helpers (`a0c8a305:bootstrap/tests/modules/cases.sexp`).
  `bootstrap:pins` now makes the `generations` exchange at the copy of the snapshot's
  checksum file itself; the verifier reports that `m05` now fails at that assertion
  (`ad60e1de:bootstrap/test.sexp:20-24`, `ad60e1de:bootstrap/tests/modules/cases.sexp`,
  `a0c8a305:bootstrap/tests/modules/pins.sexp`, specified in
  `6e1d60f7:bootstrap/tests/README.md`).
- `package-systemtest:engine-handoff` has four tests
  (`ad60e1de:system/package-systemtest/test.sexp:62-71`). The tracer's new
  `--writing-opens` option keeps write-capable file openings in the trace and filters
  read-only openings. `entry-bound` now uses the full write judge (`344c04f7`);
  the scenario author reports a trace of 418 bytes where the unfiltered trace
  exceeded the read limit (about 1.5 MB).
- The tree tracks 64 files ending in `.sh` or `.pl`, with 10,245 lines
  (67 and 11,402 at `dd959700`; 97 and 21,593 at `2a81122`).

**Deferred test coverage added; two existing defects found.** Test authors were of a
different model family from the original implementers. The fixes were shown against
the failing cases by their authors and were not cross-reviewed again.

- Seven cases for the box's fourth part brought `box-units` to 57. One saw
  `box: start-full /dev/full: …` instead of `box: start /dev/full: …` on a failed
  open (`49ea3964:system/test-testkit/tests/box_test.ml`, fixed in
  `9db91c36:system/test-testkit/src/box/box_programs.ml`).
- Coverage of inspector `action`, `reencode-action` and `vectors` brought the
  `inspector` scenario to 13 tests. There are 24 `.action` fixtures at the landing:
  the initial 23 handwritten fixtures and the added file-output collision fixture
  (`ad60e1de:system/build-systemtest/fixtures/inspector/action/README.md`).
  One test found `hash-blob printed no digest` where the inspector should report
  `inspector: CAS-TEST-TOOL: hash-blob failed` (`826fa064:system/build-testkit/src/inspector/vectors.ml`).
  The other disagreement was in a fixture that represented a file path collision
  rather than duplicate stream output (`8bcfefea`, `3138dde3`).
- Tests for `--writing-opens` brought `tracer-units` to 42 cases
  (`96285380:system/test-testkit/tests/tracer_test.ml`).

**Fault comparisons.** `claude-sonnet-5-6` ran the replacement scenarios through
`test-command run …` on copies with one fault at a time, independently of their
authors. The fault lists were prepared before or without reading the replacements,
apart from the follow-up probes noted below. For group 3, `gpt-6.2-sol` ran the
shell acceptance cases at `2fb7d785` (959 baseline passes, exit 0); those verdicts
were reused, not rerun, against the scenarios at `0fd4c535` (22 baseline passes, exit 0).
Three of its 76 diffs were ported to the scenario revision.

| Replacement | Shell base | Scenario base | Faults | Both | Shell only | Scenario only | Neither |
|---|---|---|---:|---:|---:|---:|---:|
| Build group 3, seven scenarios | `2fb7d785` | `0fd4c535` | 76 | 75 | 0 | 1 | 0 |
| Build group 4, eight scenarios tested | `0fd4c535` | `59e741fe`, `ad60e1de` | 72 | 71 | 0 | 0 | 1 |
| `bootstrap:zig-fetch` | `dba14867`, scratch repair | `cb5526ca` | 25 | 19 | 0 | 6 | 0 |
| `package-systemtest:engine-handoff` | `cb5526ca` | `344c04f7` | 67 | 60 | 7 | 0 | 0 |
| Package group 1, `install-refusals` and `vectors` | `0fd4c535` | `0fd4c535` | 51 | 49 | 1 | 1 | 0 |

- In group 3, only the scenario caught `live-empty-child-on-rejection`: a rejected
  build left an empty directory.
- For group 4 the shell baseline gave 164 passes, exit 0; the scenario baselines
  gave nine and two passes in the two parts. `consumers` was not in this comparison.
  The initial 52-fault part had 50 found by both, one found by neither, and
  `de-def-removed`, which prevented the scenario's own targets from building.
  The verifier replaced it with `de-def-omitted`, which omits the same definition
  from the description alone and fails both sides. The resulting 51 found by both
  plus 20 for `store` and `c-abi` give 71. Neither side found `de-native-order`:
  `describe` sorts natives by name, so it is unobservable. The verifier also
  corrected `st-hit-requests` so it added a request on a hit rather than stopping
  at a missing trace; both sides still failed on rerun.
- The Zig shell verdicts used `zig-check.sh` and `zig-interrupt.sh`, with `c-run.sh`
  added to the former's scratch copy and a stand-in for the unavailable `minisign`.
  The unmodified scenario
  request passed seven `zig-fetch` tests and three `pins` tests, exit 0. No result
  here verifies real signatures.
- The `engine-handoff` shell comparison used a subset of the acceptance script
  (`cb5526ca:system/package-cli/tests/acceptance/run.sh`); the full shell baseline
  gave 62 passes, exit 0, and the scenario baseline gave four passes, exit 0.
  The shell alone caught four faults with absent `--work` (`W1`–`W4`), two with an
  invented engine environment (`P16`, `P17`), and a trace line on a refusal (`H15b`,
  which replaced a variant that failed in scenario setup).
- For package group 1, the shell subset gave 14 passes and the vector check passed;
  the two unmodified scenarios gave four and one passes, exit 0. The shell alone
  caught `J-exemption-wide`, an overly broad exemption for opening `/dev/tty`; the
  scenario alone caught `J-link`, which its control exercises. The latter was added
  after reading the scenario modules.
- The designer added rows for the package misses on the integration branch
  (`6b67c600:system/package-systemtest/docs/cases.md`); they were not implemented
  in the scenarios at `ad60e1de`. The corresponding shell checks remain there.

### Remaining build and package cases, and the store's native ownership program — `main` `a41b5f3a`

Partial evidence for the migration and the gate. `ad60e1de..a41b5f3a` is 135 commits.
Platform: `shosai`, NixOS, Linux 6.18.66 x86-64.

**The first replay failed.** On 2026-12-28 the orchestrator ran
`sh bootstrap/tests/handoff-replay.sh WORK` at `11d652fd` (09:12:46–09:40:32). It exited 1
at package acceptance after **11 `PASS` lines**, including the package build and its warm
repeat. The package shell suite deleted every `package.sexp` in its workspace copy.
The new candidate fixture also contains files of that name, declared as inputs, so the
engine refused `system/package-systemtest` with `missing or non-regular input
fixtures/packaged/system/sample/package.sexp`
(`11d652fd:system/package-cli/tests/acceptance/run.sh:826`,
`11d652fd:system/package-systemtest/build.sexp`). The package verifier reported that
the unmodified suite failed before the replay reached that step; the orchestrator let
the replay reach the failure. **The orchestrator's pre-gate check had not run the
shell suites still called by the replay.** Those suites are now included in the
pre-gate checks. `d3501a80` removed the offending check along with the shell checks
retired after the six package comparisons. Before the second attempt, the orchestrator
ran the remaining package acceptance suite, with the package manager built from the
joined tree and the injection matrix included: exit 0, 16 `PASS` lines.

**Other runs by the orchestrator**:

- Before the first replay, on `11d652fd`, `test-command run …` with an engine built
  from that revision asked for all 70 labels under
  `vOf5-ON-error-hit-pass-absent.Zz9`: exit 0, 203 passes. The request spanned the
  workstation's suspension (about 23:10 on 2026-12-27 to 09:00 on 2026-12-28) and
  resumed on its own. The orchestrator also reports `hlab-build build …` checks for
  `test-engine:projects` 110, `:plan` 143, `:request` 54, `test-testkit:box-units` 63
  and `:tracer-units` 42, and a pass running the ownership program by hand.
- The second `sh bootstrap/tests/handoff-replay.sh WORK`, on `a41b5f3a` on 2026-12-28,
  exited 0 with 36 `PASS` lines (09:43:29–10:39:56), with one verifier's requests
  alongside it. The language step ran all 14 native targets. The ownership program
  passed after restoration from generation 2, which restored engine 1 built. The ten
  compiled suites each had zero failures: `acceptance` 19, `supervision` 260,
  `passes` 157, `small` 17, `runner` 22, `isolation` 264, `vectors` 6, `formats` 12,
  `tracer` 13 and `labels` 3. The scenario request passed 203 runs of the 70 labels in
  `a41b5f3a:bootstrap/gate.labels` (previously 123 runs of 48), in about 878 s.
  The replay has one fewer `PASS` line because the separate action-vectors step was removed.

**Exists** (`a41b5f3a`):

- The build acceptance suite's cases and its format and boundary tests have scenario
  counterparts. There are 49 declarations in `a41b5f3a:system/build-systemtest/test.sexp`.
  Group 5 adds `products`, `crate-chain`, `toolchain-scope`, `toolchains`, `catalog-errors`,
  `common-language`, `summarize`, `affected-summary`, `artifacts` and `data-files`;
  group 6 adds `ocaml-discovery`, `ocaml-compilation` and `ocaml-native`; group E adds
  `vectors` and `boundary-real`. The scenario authors used `gpt-6.2-sol`. The inspector
  gained `summary`, `bundle` and `report` (`1d30ec19`, `0600e9c3`); the box gained
  the plan line `arguments` (`f0dbc75f`).
- `dec46739` removed group 4's eight shell cases (518 lines net) and both Perl judges,
  `check-description.pl` and `check-read-effects.pl`. `11d652fd` removed seven format and
  boundary test files (1,212 lines) under `ad60e1de:system/build-engine/tests/`:
  `vectors/check.sh`, `vectors/setup.sh`, `vectors/encode.pl`, `actions/check.sh`,
  `actions/decode.pl`, `actions/README.md` and `boundary-real.sh`. The same commit
  removed the shell `vectors` case and the replay's action-vectors step. The 13 cases
  of groups 5 and 6 remain in `a41b5f3a:system/build-cli/tests/acceptance/run.sh`
  (2,591 lines). Group 6's comparison finished before the first replay; group 5's
  finished during the second.
- The package shell suite's cases have scenario counterparts, with distinct coverage
  limits noted below. There are 11 declarations in
  `a41b5f3a:system/package-systemtest/test.sexp`: new are `package-declarations`,
  `configuration`, `work-directory`, `install`, `candidate`, `installed-pair` and
  `install-faults`. The installed engine is placed in the scenario environments as a
  package, without changing its export (`6144ac47`, `a41b5f3a:system/package-systemtest/test.sexp`).
  `44057c5e`, `2437e8c6` and `d3501a80` removed covered checks from
  `a41b5f3a:system/package-cli/tests/acceptance/run.sh`; the first also removed the
  package manager's `vectors/check.sh` and `vectors/encode.pl`. The removal authors
  report 62 → 43 → 16 `PASS` lines with the matrix, with the kept lines identical
  in those comparisons.
- The last store shell check became a native Rust program, declared as `rust-binary`
  in `a41b5f3a:foundation/content-addressed-store-testkit/build.sexp`; the replay builds
  it and runs it separately from any action with the host's `PATH`
  (`a41b5f3a:bootstrap/tests/handoff-replay.sh:435-448`). The action `PATH` does not
  provide `unshare`, `newuidmap` or `newgidmap`, and a `rust-test` target would run the
  test as an action. `26c68635` removed the store's `process.sh` and `verify.sh`;
  `412d1992` removed `lang-host-parameters.sh`. No shell test remains in `foundation/`.
  `6ca093bf` removed `bootstrap/tests/pins-check.sh` after the owner's answer on `m09`.
- The scenario documents carry the three rules: find a marker in its field; give each
  judge a control; report a failed row in its own words. `with-row` is in the build
  scenario support (`f0a0d79a`); the group 4 controls and exact diagnostic comparisons
  are on `main` (`becc4316`, `93c26aba`, `4aa3a92d`, `c87fac07`, `b5995777`, `ddfc4649`).
  The package after-refusal checks for the four misses below are on `main` as
  `390b03f4` and `a41b5f3a`. The corresponding three shell refusals remain pending
  a repeat of that comparison. The general rule and additional rows are written on
  `m0007/next2` (`fba59688`).
- The tree tracks 49 `.sh` and `.pl` files with 6,656 lines (64 files and 10,245 lines
  at `ad60e1de`; 97 files and 21,593 lines at `2a81122`). Of the 27 non-test files
  counted separately, 22 files and 750 lines are the bootstrap proper, one file
  and 67 lines are `third-party/fetch.sh`, and four files and 39 lines are shell fixtures.

**Fault comparisons.** `claude-sonnet-5-6` ran both sides of the following comparisons,
independently of the scenario authors. The lists were prepared before or without
opening the scenarios. Scenarios were requested with `test-command run …` against
workspace copies with one fault at a time.

| Replacement | Shell base | Scenario base | Faults | Both | Shell only | Scenario only | Neither |
|---|---|---|---:|---:|---:|---:|---:|
| Build group 6, three scenarios | `91d013a6` | `4682bd4c` | 68 | 68 | 0 | 0 | 0 |
| Build group 5, ten scenarios (adapted comparison) | `91d013a6` | `4682bd4c` | 224 | 220 | 0 | 0 | 4 |
| Build group E, two scenarios | `4682bd4c` | `4682bd4c` | 40 | 37 | 0 | 2 | 1 |
| Six package scenarios | `4682bd4c`, with scratch repair | `4682bd4c` | 99 | 94 | 4 | 1 | 0 |

- Build groups 5 and 6 gave 918 and 185 baseline shell passes, exit 0; their combined
  scenario baseline gave 42 passes, exit 0. Four equivalent or ineffective group 5
  probes and two equivalent group 6 probes were excluded. In group 5 the original
  `tc-driver-left-out-of-identity` is **shell-only**: the shell edits `driver.sh`;
  the scenario at `a41b5f3a` edits `driver.sh.plan`. Both detected the replacement
  probe that omits both files. Thus the adapted table counts 220 on both sides; with
  the original probe in that slot it is 219 both and one shell-only. The fix that
  edits `driver.sh` itself, and its author's reported rerun of the original probe,
  are on the integration branch (`999ff22c`, from `74795aa9`).
- Group E's shell baselines passed: 11 lines for `vectors/check.sh`, 27 for
  `actions/check.sh`, exit 0 for `boundary-real.sh` and the repository host test.
  The scenarios gave three passes for `vectors` and one for `boundary-real`. Only
  the scenario caught `iv-env` and `iv-identity`; neither found `br-ocaml-report`
  (dropping `Unix` from a dependency report did not change these inputs' result).
  One fault counted on both sides, `br-test-arg`, stopped the shell test build
  before its boundary script ran.
- The package comparison used a scratch copy of `run.sh` that kept fixture
  `package.sexp` files and stopped before the injection matrix: 39 baseline
  passes. The six scenario baselines gave 27 passes. Only the shell found
  `X-platform-published`, `X-platform-private`, `X-flat-private` and
  `X-evaluation-published`, concerning store contents or the private directory
  after a refusal. Only the scenario caught `K-twice`, a package line printed twice.
  The 99-fault comparison predates the after-refusal checks on `main` and excludes
  `install-faults`. The author of the after-refusal checks reports a targeted
  regression that failed `refused-by-the-engine` on the store comparison; this
  did not rerun the four shell-only probes.
- For `install-faults`, its author reports three passing matrices on the
  implementation revision (`f0c3dfc1`, joined as `ee4b7444`) with
  `test-command run … package-systemtest:install-faults`: 198 installation sites,
  344 shared-directory sites and 233 candidate sites, 775 total. The author also
  reports a failing negation for each matrix. The scenario discovers its sites
  from the clean trace; the count is not fixed in
  `a41b5f3a:system/package-systemtest/tests/modules/case/install-faults.sexp`.
  The comparison against faults of the shell injection matrix had not yet run.
  A row to include openings through `/proc/self/fd` by the descriptor's destination
  is on the integration branch (`fba59688:system/package-systemtest/docs/cases.md`).
- `claude-sonnet-5-6` compared `P6` at `ae400a15`: the restored `ownership` binary
  outside a build action with the host's `PATH`, and `sh process.sh STORE_TOOL WORK`,
  both exited 0 unmodified and 1 with the fault. The failure was at `1:0`; a variant
  omitting the owner changes and their read-back passed with the fault.
- For the language, the verifier built the 14 native targets on individual edited
  copies of `127ac41b`: seven of `L1`–`L10` failed a native target then; `L4`, `L5`
  and `L7` failed only `host-parameters`. `d2225219` had added the native check for
  `L3` at the sixth landing; `cd33e9cc` added three more native checks. Their author
  and the orchestrator independently reported `hlab-build build … sexp-lang:eval`
  passing on the clean revision and failing with `L4`, `L5` and `L7` separately.
  This gives native detection for all ten across the two comparisons.

**Path-name check.** `claude-sonnet-5-6` also ran all 48 labels of `1baa6a67` with
`test-command run …` in eight groups under directories named for their markers:
123 tests passed after two reruns. `store` first exceeded its 60 s inner bound under
load and passed alone; `vectors` was first a cache hit and passed with a new store.
The names contained letters, digits, dots, underscores and hyphens; names containing
spaces and other punctuation were reviewed by reading only.

### Shell acceptance suites leave the replay — `main` `68d262bb`

Partial evidence for the migration and the gate. `a41b5f3a..68d262bb` is 18 commits.
Platform: `shosai`, NixOS, Linux 6.18.66 x86-64, 2026-12-28.

**Ran by the orchestrator**:

- Before the replay, the orchestrator reports that `hlab-build build …` on `68d262bb`
  ran `test-engine:projects` 110, `:plan` 143, `:request` 54, `test-testkit:box-units` 63
  and `:tracer-units` 42, all with zero failures. The ownership program passed by hand.
  Using an engine built from that tree and directories under
  `vOf5-N-error-hidden-pass.Qq7`, `test-command run …` exited 0 with 203 passes for
  the 70 gate labels in 954 s. The separate request with `hidden-path RUN` exited 0
  with one pass.
- `sh bootstrap/tests/handoff-replay.sh WORK` on `68d262bb` exited 0 with 35 `PASS`
  lines (12:17:14–13:00:53), while other agents ran small requests. There was no
  failed attempt. The two shell acceptance steps were gone and the hidden request
  was new. The ownership program reported `PASS import ignores owner and group`.
  The ten compiled suites each had zero failures: `acceptance` 19, `supervision` 260,
  `passes` 157, `small` 17, `runner` 22, `isolation` 264, `vectors` 6, `formats` 12,
  `tracer` 13 and `labels` 3. The gate request passed 203 runs of 70 scenarios
  (866,687 ms); the hidden request passed one run of one scenario (2,688 ms).

**Exists** (`68d262bb`):

- `bec977e2` removed `system/build-cli/tests/acceptance/run.sh`, its `README.md`
  and `system/build-cli/tests/verify.sh` (2,684 lines), moved 60 fixture files
  unchanged to `system/build-systemtest/fixtures/acceptance/`, and removed the
  replay's build-suite step. `68d262bb` removed all of `system/package-cli/tests/`
  (seven files, 1,083 lines), the package acceptance step and its preflight
  probe for an injected syscall failure. The replay still uses `strace` to
  count launches and observe publication links. The removal author,
  `claude-opus-5-6`, ran `test-command run …` before and after each removal:
  the same 127 passing scenario/test names across the 49 build gate labels
  and the same 44 across the 11 package labels. The raw build pass lines
  have different run keys.
- `build-systemtest:hidden-runs` (`5a5fbef8`, `2b2762a7`) runs in a second request
  with an extra `hidden-path` line (`60e15a35`). `bootstrap/gate.labels` still
  has 70 labels; `bootstrap/hidden.labels` has one; `bootstrap/on-demand.labels`
  names `bootstrap:gate-order` and `build-systemtest:hidden-runs`. The old
  `system/build-cli/tests/hidden-runs.sh` remains on `main`.
- `68d262bb:bootstrap/gate.sh` is a nine-step launcher that uses the programs'
  exit statuses and makes no assertions of its own. Its author, `gpt-6.2-sol`,
  recorded one full run of `bootstrap/gate.sh WORK` on a development checkout:
  exit 0 in 48 min 52 s. The orchestrator did not rerun it. The replay remains
  the judge of a landing pending verification of `handoff`.
  `bootstrap:gate-order` (`c0880580`, `claude-sonnet-5-6`) has five on-demand
  tests; the author reports five passes and four failures when two steps were
  swapped. It needs real `git` and `ln` on the build configuration's `PATH`.
- `toolchains` now edits `driver.sh` itself (`999ff22c`); `summarize` checks a
  missing non-root source (`8b091314`); `artifacts` checks that an artifact cycle
  is reported before an unknown consumer (`9725d2a7`). Package scenarios add
  configuration refusal checks, a control for individual installed file modes,
  a control for the work-directory refusal verdict and reopened tree objects
  in the matrices (`9ff1520f`, `025d2f46`, `f41b9da0`, `bac33ba8`).
- The tree tracks 41 `.sh` and `.pl` files and 3,115 lines (49 and 6,656 at
  `a41b5f3a`; 97 and 21,593 at `2a81122`). That is 1,238 lines of replay, 244 of
  `decode-summary.pl` for the replay's edits, 90 of `hidden-runs.sh`, 230 across
  five real-archive checks and two helpers, 170 in `zig-check.sh` and
  `zig-interrupt.sh`, 172 in untouched `third-party/` scripts, and 971 in the
  bootstrap proper, `gate.sh` and four shell fixtures.

**Fault comparisons.** `claude-sonnet-5-6` ran the scenarios through
`test-command run …`, independently of the scenario authors.

| Comparison | Revision and result |
|---|---|
| `install-faults` and the shell injection matrix | Matrix at `75e4b388`, scenario at `60e15a35`: 18 faults, 16 detected by both, none by one side alone, two by neither (`M06`, `M08`). |
| Six package scenarios, after adding the refusal checks | At `60e15a35` all four former shell-only probes fail the new checks. Three weakened judges also fail their controls. This was a targeted rerun, not a repeat of all 99 faults. |
| Group 5 follow-up | At `42398884`, `tc-driver-left-out-of-identity` (original probe), `su-missing-input-skipped` and `ar-consumer-graph-first-swapped` fail their scenarios; `tc-no-remeasure` fails `live-mmap`; `cl-private-name-visible` fails the native `sexp-lang:modules` target. Eleven other `toolchains` faults still fail it. The shell cases were not rerun. |
| `hidden-runs` versus `hidden-runs.sh` | At `68d262bb`, both catch the workspace-built engine's launcher using a hidden runtime loader. A second probe, in the bootstrap's first engine, fails the script alone; the landed scenario starts only the workspace-built engine. |

**Integration branch only, not on `main`** (`m0007/next2` at `2a2e42a2`, seven commits
ahead): the hidden request hides each bootstrap run entry except `build-engine`
(`0474373e`). `hidden-runs` adds `seed-evaluated` and `seed-planned` (`8b5772be`), and
`gate-order` checks the new arguments (`8d849053`). The verifier ran the second request
at `8b5772be`: the clean run passed, both loader probes failed, and negating the
`seed-evaluated` status or byte comparison failed separately. The verifier did not
run the entire gate or replay on that branch. `2a2e42a2` removes `hidden-runs.sh`.
The rows for `handoff` are specified there (`d4481483`, `82edbe33`;
`2a2e42a2:system/build-systemtest/docs/cases.md`); the scenario is not in that tree.

### Handoff on demand and the first engine with its toolchains hidden — `main` `15774ae0`

Partial evidence for the migration and the gate. `68d262bb..15774ae0` is 12 commits.
Platform: `shosai`, NixOS, Linux 6.18.66 x86-64, 2026-12-28.

**Ran by the orchestrator**:

- Before the replay, on `15774ae0`, `hlab-build build …` ran `test-engine:projects` 110,
  `:plan` 143, `:request` 54, `test-testkit:box-units` 63 and `:tracer-units` 42, all
  with zero failures. The ownership program passed by hand and `checks labels` passed
  three checks. With an engine built from that tree and directories under
  `vOf5-N-error-hidden-pass.Rr8`, four `test-command run …` requests exited 0:
  the hidden request, one pass in 20 s; `bootstrap:gate-order`, five passes in 23 s
  with `git` and `ln` on the configured `PATH`; `build-systemtest:handoff`, one pass
  in 445 s; and the 70 gate labels, 203 passes in 1,638 s.
- `sh bootstrap/tests/handoff-replay.sh WORK` from a detached checkout of `15774ae0`
  exited 0 with 35 `PASS` lines (14:03:12–15:14:25), with fault comparisons and other
  requests running alongside it. No attempt failed. The ownership program passed.
  The ten compiled suites each had zero failures: `acceptance` 19, `supervision` 260,
  `passes` 157, `small` 17, `runner` 22, `isolation` 264, `vectors` 6, `formats` 12,
  `tracer` 13 and `labels` 3. The gate request passed 203 runs of 70 scenarios
  (1,450,111 ms); the hidden request passed one run (4,831 ms). This was the first
  full replay with the per-entry hidden layout. Its generated test configuration
  was not retained; the separately run pre-gate configuration records the seven
  hidden entries, including `.ocaml-work` and excluding `build-engine`.

**Exists** (`15774ae0`):

- At the eighth landing `hidden-runs.sh` remained on `main`; since the ninth it
  is removed (`2a2e42a2`). The replay and `gate.sh` both write one `hidden-path`
  per entry of the bootstrap run except `build-engine`, in byte order, including
  dot files (`0474373e`). The `hidden` row requires that layout and the scenario
  runs the bootstrap engine in `seed-evaluated` and `seed-planned` (`8b5772be`);
  `gate-order` checks the resulting configuration (`8d849053`). On `8b5772be`,
  `claude-sonnet-5-6` ran the hidden request against the two loader faults:
  the first engine failed to start at `seed-evaluated` and failed the shell
  script; the workspace-built launcher fault failed at `evaluated`. Negating
  the `seed-evaluated` exit-status and byte comparisons also failed separately.
- `build-systemtest:handoff`, by `gpt-6.2-sol`, covers the two generations, warm
  store and seven edits in one test, with a 1,200,000 ms soft deadline and
  16 committed lists (`08bf8d89`, `89b57f07`, `4a5c4d62`). Its author reports
  `test-command run … build-systemtest:handoff` passing in 244.5 s, then hitting
  in 2.2 s. The report shows 137 launches for 137 requests **other than test runs**
  in each generation. Generation keys agreed in the log; that equality is not an
  assertion. The scenario is on demand (`15774ae0:bootstrap/on-demand.labels`).
  The verifier's list has 56 probes (26 in the behavior being tested, 30 in the
  expected lists); the comparison against the scenario was still in progress.
  The replay remains the judge of a landing.
- At the eighth landing the shell matrix and `install-faults` both missed `M06`
  and `M08`; since the ninth their scenario detects them (`c867c70e`). Both
  installation tests have a `removals` run and require the complete root after
  a failed report on standard output. `claude-sonnet-5-6` ran
  `test-command run … package-systemtest:install-faults` at `c867c70e`: three
  baseline passes, both installation tests fail separately under each fault,
  and the control confirms `removals` fails when nothing stays. The other
  16 faults were not rerun.
- `84017b35` and `82edbe33` document `gate-order` on demand with fresh passes,
  `ln` among the host prerequisites and byte ordering of the hidden paths.
  `main` tracks 40 `.sh` and `.pl` files and 3,056 lines (41 and 3,115 at
  `68d262bb`; 97 and 21,593 at `2a81122`).

**Integration branch only, not on `main`** (`m0007/next2` at `6f990472`, eight
commits ahead):

- Five on-demand scenarios use the pinned archives over the network:
  `bootstrap:zig-real`, `rust-real`, `ocaml-real`, `rust-update` and `chain`
  (`d05ceb2a`, `6ae5d02d`, `e18d51f0`, `06ec3ddb`). The author's
  `test-command run …` requests passed in roughly 20–50 s each and hit on repeat.
  An environment's command reached the host network using `curl` from the
  configured path. `claude-sonnet-5-6` compared the scenarios and the five
  replay scripts at `e18d51f0`: of 22 faults, 20 were found by both, two by
  scenarios alone and none by the scripts alone or by neither. The additional
  empty-`run.*` probe initially passed `rust-real` and failed `rust-replay.sh`.
  After the new row (`ecf78a54`, `06ec3ddb`), it failed all four scenarios that
  check run directories; the Rust and chain scripts also detected it, while
  the Zig and OCaml scripts did not.
- `6f990472` removes `zig-replay.sh`, `rust-replay.sh`, `ocaml-replay.sh`,
  `rust-update-replay.sh` and `build-replay.sh` (205 lines).
  `restrict-path.sh` stays for the handoff replay, Zig and third-party checks;
  `file-url.sh` stays for the Zig and third-party checks. The integration tree
  tracks 35 `.sh` and `.pl` files and 2,851 lines. The handoff replay and its
  `decode-summary.pl` are still present.
- A successful Rust update in the verifier's run left the pin directory at
  `0700` and its files at `0600`. The existing publication uses a staging
  directory under umask `077` (`6f990472:bootstrap/tools/common.sh`).
  The update code is unchanged; the new scenario's successful-update row
  compares the tree attributes Git records, including the executable bit,
  rather than these permissions (`1dfffd1d`, `e18d51f0`).
- `40b216f5` requires a standard-output report-write site in each installation
  matrix. Its author reports three baseline passes; excluding those sites
  failed both installation tests. This added safeguard is not on `main`.

### Replay and gate launcher run side by side — `main` `36bdc501`

Partial evidence for the migration and the gate. `15774ae0..36bdc501` is nine commits.
Platform: `shosai`, NixOS, Linux 6.18.66 x86-64, 2026-12-28.

**Ran by the orchestrator**: both commands started from the same detached checkout at
`36bdc501`, with separate work directories and up to three verifier runs alongside.
The orchestrator skipped the separate pre-gate check this time and told the owner.

- `sh bootstrap/tests/handoff-replay.sh WORK` exited 0 with 35 `PASS` lines
  (16:40:04–18:15:22). The ten compiled suites each had zero failures:
  `acceptance` 19, `supervision` 260, `passes` 157, `small` 17, `runner` 22,
  `isolation` 264, `vectors` 6, `formats` 12, `tracer` 13 and `labels` 3.
  The gate request passed 204 runs of 71 scenarios (2,457,673 ms). The hidden
  request passed one run (4,750 ms); its retained configuration has six
  `hidden-path` lines, none for `build-engine`.
- `sh bootstrap/gate.sh WORK` exited 0 in 4,833 s (16:40:06–18:00:39). All nine
  steps reported `passed`: `workspace`, `bootstrap`, `language`, `store`, `build`,
  `package-and-test`, `checks`, `scenarios`, `hidden`. The ordinary scenario log
  has 204 passes, including `build-systemtest:handoff`; the hidden log has one.
- Both runs were on a loaded machine. The replay still judges a landing;
  the launcher takes over when the replay is removed.

**Exists** (`36bdc501`):

- At the ninth landing `build-systemtest:handoff` was on demand; since the tenth
  it is in `36bdc501:bootstrap/gate.labels` (71 labels) and out of
  `36bdc501:bootstrap/on-demand.labels`. The replay still runs its own generations
  and also asks for the scenario (`36bdc501:bootstrap/tests/handoff-replay.sh`).
- At the ninth landing the five real-archive scripts remained on `main` and their
  scenarios were on the integration branch only; since the tenth the scenarios
  are on `main` and the scripts are removed (`6f990472`, 205 lines). The removed
  files were `zig-replay.sh`, `rust-replay.sh`, `ocaml-replay.sh`,
  `rust-update-replay.sh` and `build-replay.sh` under
  `15774ae0:bootstrap/tests/`. Their replacements `bootstrap:zig-real`, `rust-real`,
  `ocaml-real`, `rust-update` and `chain` stay on demand. `restrict-path.sh`
  remains in use by the handoff replay, Zig and third-party checks; `file-url.sh`
  is used by the Zig and third-party checks.
- `rust-update` compares a successful update by the attributes Git records,
  including the executable bit (`1dfffd1d`, `e18d51f0`). A successful
  `update.sh` in the verification left a pin directory of `0700` and files of
  `0600`; the update code did not change.
- At the ninth landing the report-write site check was on the integration branch
  only; since the tenth `install-faults` requires each installation matrix to
  include a `write` or `writev` on descriptor 1 (`40b216f5`,
  `36bdc501:system/package-systemtest/tests/modules/case/install-faults.sexp:151-160`).
- The tree tracks 35 `.sh` and `.pl` files and 2,851 lines (40 and 3,056 at
  `15774ae0`; 97 and 21,593 at `2a81122`). The remaining shell and Perl tests
  in the migration are `36bdc501:bootstrap/tests/handoff-replay.sh` and its
  `36bdc501:system/build-cli/tests/acceptance/decode-summary.pl`.

**Fault comparisons**:

- Two `claude-sonnet-5-6` verifiers compared the replay and
  `test-command run … build-systemtest:handoff`. The list was written from
  `d4481483`, before the scenario existed. The replay's shortened copy kept the
  assertions under comparison: its clean baseline exited 0 with 17 `PASS` lines
  in 612 s. A narrower copy for the list probes reran only the edits, reusing
  the clean run's earlier state; its baseline passed and two probes from the
  first group still failed it. The scenario at `15774ae0` passed its cold
  baseline in 543 s with the other verifier running alongside it.
- **Handoff result:** all 56 probes were detected by both sides (26 behavior,
  30 expected-list); none by one side alone or by neither. The scenario rejected
  the 30 list changes both when the count changed and when the comparison was
  reached with the count held equal. Eight negated assertions each failed.
  A warm hit under a foreign key failed at the scenario's `warm` row; the
  shortened replay first detected it in the edits.
- The real-archive comparison reported at the ninth landing used `e18d51f0`:
  of 22 faults, 20 were found by both, two by scenarios alone and none by
  the scripts alone or by neither. The additional empty `run.*` probe initially
  passed `rust-real` and failed its shell counterpart. The follow-up at
  `06ec3ddb` found it in all four scenarios that fetch or build; the Rust and
  chain scripts found it and the Zig and OCaml scripts did not.

### Last landing judged with the replay — `main` `599ffe02`

On 2026-12-28 on `shosai` (NixOS, Linux 6.18.66 x86-64), the orchestrator ran both
commands from the same detached checkout at `599ffe02`, seven commits after
`36bdc501`, with separate work directories and verifier runs alongside.

- `sh bootstrap/tests/handoff-replay.sh WORK` exited 0 with 35 `PASS` lines
  (21:30:14–22:59:58). Its gate request passed 204 runs of 71 scenarios
  (2,373,161 ms); the hidden request passed one run (5,277 ms).
- `sh bootstrap/gate.sh WORK` exited 0 with nine `passed` lines (4,406 s,
  21:30:16–22:43:42), with 204 gate passes and one hidden pass. The step logs'
  last-write times, in gate order, were 21:30:16, 21:30:42, 21:36:33, 21:37:52,
  21:38:52, 21:45:33, 22:04:28, 22:43:36 and 22:43:42.
- Both ran the ten compiled suites with zero failures and the same counts as
  at the twelfth landing below. Both finished before the overnight suspension
  (December 28 23:35:26 to December 29 08:35:11, host journal).

**Changes exercised by those runs**:

- The build scenario support checks ordered report keys, paired trace
  requests and results, and clean reports on successful builds (`7f764a05`).
  Its author's comparison of the 50 build labels recorded 128 passes before
  and after. `handoff`'s `first` checks that a repository test ran (`b7f4689c`).
  The new `test-stages` fixture row checks that a run starts its executable
  once (`880cb194`). Separately, `gate-order` gained a check of unchanged
  checkout status and `HEAD` on stand-ins (`0e7de52f`).
- `checks` refuses a suite with the wrong number of cases before starting any
  case (`a8452090`). `handoff`'s `test-product` checks the summary of the
  repository's test product against the list of 36 targets by name and rule:
  23 `ocaml-test`, seven `ocaml-binary`, six `ocaml-library` (`599ffe02`).

**Independent fault comparisons** (NixOS x86-64):

- On `36bdc501`, the verifier ran `sh bootstrap/gate.sh WORK` and
  `sh bootstrap/tests/handoff-replay.sh WORK` in fresh work directories.
  The replay detected all five faults. The gate exited 1 at `language`,
  `store`, `checks`, `scenarios` and `scenarios` (`handoff`, row `seed`),
  respectively, and started no later step. One fault was tried for each
  listed kind; none was planted in `bootstrap` or `hidden`.
- The earlier 56-fault comparison used a cut copy of the replay and
  `test-command run … build-systemtest:handoff`; the eleventh-landing verifier
  followed up at `b7f4689c` with the cut replay, `handoff` and `test-stages`.
  Ten of the follow-up table's eleven rows behaved as expected. The replay
  caught the extra archiver start at `interface`, before `header-semantic`.
  Only the replay detected the two harmless extra starts on the repository
  build; `test-stages` separately detected the second test-executable start
  on its fixture. Three negated checks failed as expected; three edit probes
  reused the earlier replay verdicts.
- Against `599ffe02`, the verifier ran `sh bootstrap/gate.sh WORK` for seven
  faults, with selected comparisons against the older replay at `36bdc501`.
  Five rows behaved as expected. The gate found `site-removed` earlier, at
  `package-and-test` (`test-testkit:sites-units`); a direct call to
  `checks supervision` also refused the count. The older replay stopped
  earlier than expected for `target-removed` (unknown `test-engine:run-key`);
  the gate detected it in `handoff` at `scenarios`. The gate caught a case
  removed from a suite; removing it together with its declared count passed.
  The verifier reran `target-added` and the older replay's `case-removed`
  after those runs spanned the suspension.

### The gate alone judges the landing — `main` `29e5155f`

On 2026-12-29 on the same host, the orchestrator ran `sh bootstrap/gate.sh WORK`
from a detached checkout at `29e5155f`, four commits after `599ffe02`.
It exited 0 with nine `passed` lines (3,017 s, 08:42:58–09:33:15). In order,
the step logs' last-write times were `workspace` 08:42:58, `bootstrap` 08:43:40,
`language` 08:48:48, `store` 08:49:44, `build` 08:50:25, `package-and-test`
08:55:47, `checks` 09:10:03, `scenarios` 09:33:12 and `hidden` 09:33:15.
The ten suites each had zero failures: `acceptance` 19, `supervision` 260,
`passes` 157, `small` 17, `runner` 22, `isolation` 264, `vectors` 6,
`formats` 12, `tracer` 13 and `labels` 3. The two requests logged 204 gate
passes and one hidden pass.

Alongside the gate, the orchestrator's `hlab-build build …` of the tools and
`test-testkit:units` exited 0 (one unit test passed). `checks labels` passed
three cases. `test-command run … bootstrap:gate-order` exited 0 with five
passes in 38 s, on demand, with `git` and `ln` on the configured `PATH` and a
new pass directory.

**Exists at `29e5155f`**:

- At the tenth landing the replay still judged the landing; it did so through
  the eleventh landing, beside the gate. Since the twelfth, the judge is
  `sh bootstrap/gate.sh WORK` alone. `30f3076b` removed
  `bootstrap/tests/handoff-replay.sh` (1,254 lines) and
  `system/build-cli/tests/acceptance/decode-summary.pl` (244 lines), the last
  file under `system/build-cli/tests/`. The gate needs neither `strace` nor Perl
  (`29e5155f:system/test-cli/docs/gate.md:180-197`). `restrict-path.sh` and
  `file-url.sh` still serve `zig-check.sh` and `third-party/tests/fetch-check.sh`.
- The test frame checks that a suite with the wrong count leaves no work
  directory (`efa6d1a4`). The gate documentation records what changed or is no
  longer shown (`8d07d7b8`, `29e5155f`).
- The tree tracks 33 shell files and 1,353 lines, with no Perl files: 27 files
  and 1,142 lines under `bootstrap/`, two and 172 under `third-party/`, four
  fixture scripts and 39 lines under `system/`. At `2a81122` the shell and
  Perl totals were 97 files and 21,593 lines.
- The `test.sexp` files declare 51 build, 11 package, seven store, one language
  and eight bootstrap scenarios. The `bootstrap/` label files have 71 gate
  labels, one hidden label and seven on-demand labels. `hidden-runs` appears
  in the last two lists and is run by the gate's separate hidden request.

## Divergences

The frozen text above is unchanged. The owner accepted `TEST-ADR-0001` and `TEST-ADR-0002` on
2026-12-24 and reviewed the revisions made in place since (`adr` `cf866fc`).

- **Prerequisite "A TEST ADR, accepted at opening"**: the milestone was opened without it. Two
  ADRs were proposed by an agent, revised with the owner and accepted by the owner on
  2026-12-24, before any code of the test product. The owner's edit of the two files was
  committed with `adr` `98858f3`, whose message names another change only.
- **The test product runs scenarios, not the build engine**: owner's decision, 2026-12-24. The
  sentence of HOMELAB-ADR-0005 that made each scenario run a cached build action was a slip,
  corrected in place and reviewed by the owner (`adr` `c9eb5a5`): the test product runs
  scenarios and asks the build engine for the artifacts they test, as the package manager asks
  it for what it packages. The build engine keeps the tests native to a language. The test
  product keeps its own record of what passed, through the store's library and never from the
  engine's data. In the frozen text:
  - "each run is a cached build action" (goal) reads: each run is recorded by the test product
    and reused when its inputs are unchanged;
  - "a `scenario` rule" and "its run action" (scope) have no object: no rule is registered, and
    the seed and the engine's formats do not change;
  - "a second build hits the run" (criterion 2) reads "a second request"; "the action directory,
    which the engine removes" (criterion 9, contracts) reads as the run directory, which the
    test product removes;
  - "a run's key covers its import closure" (invariants) has TEST-ADR-0001 as its source, not
    BUILD-ADR-0002;
  - "a hung runner hangs the build" (known limitations) no longer describes scenarios.

  Rejected: scenarios as actions of the engine, which would learn result classes, host
  capabilities and results that are no outputs.
- **No `system/test-lang`, and one `deftest`**: owner's decisions, 2026-12-24: no project holds
  code in the common language alone, and the clash with the `deftest` that the standard library
  already has is resolved by keeping one. The test vocabulary is the `test.*` namespaces under
  `modules/` of a project of the `test` product (register, 2026-12-22), which add only what
  rests on the runner's native interface; `deftest`, `is` and `testing` are those of
  `sexp-lang.test`, and `deftest` always takes a parameter vector naming what the procedure
  needs from its host (TEST-ADR-0002), a change that converts every existing test of the
  library. "`system/test-lang`" in *Language, product and deferrals*, the scope and step 2, and
  "a `test-lang` macro" in criterion 4, read as those namespaces. Rejected: a project for the
  vocabulary alone; a second `deftest`; an optional vector; the library's tests moved to
  `system/`, where a host built only on the core could not evaluate them (SEXP-LANG-ADR-0002).
- **Projects**: owner's decisions, 2026-12-24 (TEST-ADR-0001): the product is `test-engine`
  (plans, supervises, classifies and records runs), `test-runner` (executes a scenario),
  `test-backend-process` (the first backend) and `test-cli` (the test command and the runner,
  two executables); "`system/test-runner`" in the scope reads as these. The system tests of a
  whole product live in a project of that product, `<product>-systemtest`, while a test file in
  another project holds tests of that project alone; compiled tooling built for tests lives in
  `<product>-testkit`, which the tests of another product may require when it is public. This
  milestone creates `system/build-systemtest`. Outside the frozen scope, on the owner's word
  that a library's project holds no tool built for tests: the store's test tool moves to
  `foundation/content-addressed-store-testkit`.
- **Tests belong to the system wherever they lie**: owner's decision, 2026-12-24: a test file, a
  scenario and what they load are inputs of the test system, with the allowance of declaration
  files, so a project of `foundation/` may hold scenarios that load `test.*`. HOMELAB-ADR-0010
  is revised in place and reviewed by the owner (`adr` `c530ab4`, `98858f3`).
- **`deftest` says what, `defscenario` says how**: owner's decision, 2026-12-24 (TEST-ADR-0002):
  a scenario is declared by `defscenario` in a test file, `test.sexp`, at the root of a project,
  and holds one or several tests; what a procedure sees works whatever the backend. The runner
  is what executes a scenario's test; a backend provides its environments, `process` first, and
  has one host capability. "A `scenario` target names the tests it runs" (contracts) reads as a
  `defscenario`; "`deftest` marks definitions that the runner discovers" (scope) reads as the
  mark that lets planning refuse a test that no scenario holds; "requirements are data
  (environments by target label, capabilities, deadline)" lists no capability, which follows
  from the backend that the scenario names.
- **Criterion 8, a build file that requires a scenario namespace**: the engine serves no
  `tests/modules/` and provides no native namespace of the test product, so such a build file is
  refused before evaluation (SEXP-LANG-ADR-0002; TEST-ADR-0002, Verification) where the
  criterion says that it evaluates without effect. The criterion's invariant, no capability
  during build evaluation, holds. The criterion's own wording is not yet reviewed by the owner
  against that reading. Rejected: a stand-in for the runner's native interface inside the
  engine.
- **Scope widened by the owner on 2026-12-25** (his decisions, in answer to an inventory of the
  test code that is neither OCaml, Rust nor the common language; the frozen text above is not
  edited by an agent):
  - All test code in shell and in Perl migrates within this milestone, to OCaml, Rust or the
    common language: the acceptance suites of the build, package and test products, of the store
    and of the language, the fault matrices and the acceptance harness that this milestone wrote
    for the test product, and the tests of the bootstrap, the handoff replay included. C stays.
    The bootstrap itself (fetching the pinned toolchains, building engine 0) stays in shell.
  - Goal, "one shell integration case moves to a scenario", and scope, "Migration of the
    acceptance case `distribution`": read as every such test; `distribution` is the first.
  - Criterion 7, "a shell harness independent of the runner": the harness stays independent of
    the runner and stops being shell. The owner's broader answer was « Dans M0007, tout ».
    His specific words about the harness were not kept verbatim.
  - Criterion 12, "the handoff replay passes": read as the gate that replaces it passes, once
    the replay itself has migrated; until then the replay is the gate.
  - The Perl programs that are second implementations of formats may be fewer.
  - Toolchains are, for now, implicit in an environment, as for the build engine and the package
    manager; later the test package states the toolchains it needs at its installation. TEST-ADR-0002
    and one sentence of TEST-ADR-0001 are revised in place (`adr` `420fd41`), wording by an
    agent, pending the owner's review.
- **Criterion 11, the faults of the shell case `distribution`**: holds as written, by the
  decision above on toolchains: every check of the shell case moves to the scenario, which makes
  the engine build inside an environment, and the case is removed. Specified, not written yet.
  Withdrawn: the reading recorded here earlier, that the checks of the engine stay a shell case,
  and its rejection of toolchain roots visible inside an environment. That reading was an
  agent's, recorded without asking; the owner refused it.
- **Criterion 12, "native Rust, OCaml and C tests are unchanged"**: holds for their actions and
  results. The two changes to the language below change test sources of the library: every
  `deftest` writes its vector, and the cases that expect a direct call with a wrong count to
  raise when it runs go through a value or expect the refusal.
- **"Its versioned native interface"** (scope): native interfaces carry no version
  (SEXP-LANG-ADR-0002); read as an interface defined by conformance tests. The report, the
  result statement and the key encoding are versioned formats.
- **A change to the language's analysis** (TEST-ADR-0002): a direct call whose count of
  arguments no arity accepts is refused during analysis, where it was an `:arity` error when
  the call ran. Criterion 1 needs it. Not yet reviewed by the owner: the check also covers a
  call of the self name of an enclosing `fn*`, and does not cover a name without a value yet
  (a call inside its own `def` through the definition's name, mutual recursion through a
  declared name), so it is no proof that no call miscounts.
- **Supervision as specified** (`system/test-engine/docs/runs.md`), not yet reviewed by the
  owner, against sentences of TEST-ADR-0001:
  - "a child process of its own program and the first process of a process namespace": the
    supervisor is a grandchild of the test command. A holder process creates the namespaces
    and forks it, because a process cannot become the first process of the namespace it
    creates. Rejected: a `clone` with namespace flags from a stub, which bypasses what the
    OCaml runtime does at a fork.
  - the "In" list of a test run gains a bound on the memory of the program's process, a
    resource limit on its data segment: an address-space limit stops an OCaml 5 program before
    its first allocation.
  - "files live under the run directory only" holds for what the library writes; a test
    program may write wherever its user may.
- **`products: [BUILD, TEST]`**: the language's product and the store's change as said above. The
  build product changes by an acceptance case and, not yet reviewed by the owner, by a data kind
  of its `files` rule (`:kind :data`, backend identity `files 2`) with two targets that export
  modules as data: the fixture workspace of a scenario needs the modules of the language and of
  the build vocabulary as artifacts, and the rule exported C headers only. Rejected: fixtures
  declared as headers, which states a false kind, and a copy of the modules under the tests.
- **Criterion 11, follow-up of 2026-12-25**: the checks of the engine are written, as the test
  `distribution-builds` of the scenario `distribution`, and the shell case is removed (`2c20792`).
  `system/build-systemtest/README.md` maps each check of the former case to a step of the
  scenario. Whether the criterion is met is for the review of the milestone.
- **The build configuration in the key of a run**, 2026-12-25: the first implementation reused a
  pass after a scenario had lost or moved the configuration that it places. TEST-ADR-0002 is
  revised in place (`adr` `5ea6c6c`), wording by an agent, pending the owner's review: where a run
  has it is in its key, its bytes are not.
- **A tracer of the project in the place of `strace`** for the suites, 2026-12-25: the designer's
  reversal of a default of the migration plan, told to the owner
  (`46692a92:system/test-testkit/docs/tracer.md`). The replay itself still uses `strace`.
- **One target of the replay is built untraced**, 2026-12-25: `test-testkit:tracer-units` traces
  its own children, and a process has one tracer. The replay builds it in a second request, not
  traced, which may execute that target only; its launches are not counted.
- **`--trace /t` is not given by the compiled case `host-paths`**, 2026-12-25: the orchestrator's
  decision, for the safety of the workstation. The refusal of a path in `/` is shown by a case of
  `checks small`, under a tracer that fails every call that would change the host. The shell case,
  still in place at `46692a92`, gives it.
- **Applied as recommended by the designer, awaiting the owner's word**, 2026-12-25:
  - a build configuration that lies inside the workspace is copied and keyed as any other file;
  - five fixture programs in `/bin/sh`, `synthetic-runner` among them, stay as data that a test
    gives to the product;
  - six faults of the acceptance case `distribution` are lines of `/bin/sh` put in the place of a
    scenario's command, and stay as data of a scenario.
- **Outside this milestone, for the owner**, 2026-12-25: the build engine cannot clear a scratch
  directory that holds a directory without write permission, so a test that leaves one fails every
  later action.
- **Bootstrap test location**, owner's decision, 2026-12-25 (evening):
  « les tests de bootstrap, dans le test.sexp à la racine de bootstrap ».
  The bootstrap's scenarios belong in
  `bootstrap/test.sexp`, which does not exist on `main` at `d15c2cbe`.
- **Tests belong to the system wherever they lie, follow-up of 2026-12-25 (evening)**:
  « les tests peut importe leur place sont du system, donc foundation peut avoir des scenarios … Même chose que pour le build et les packages ».
  A project in `foundation/` may hold scenarios
  under the same rule as build and package declarations. The designer had read the consumer
  check (`d15c2cbe:system/build-cli/docs/cli.md:257`) as forbidding that placement and the
  orchestrator had relayed the reading as fact; it had not been run at that point.
  HOMELAB-ADR-0010 already treats test files as system inputs wherever they lie
  (`5ea6c6c8:HOMELAB-ADR-0010-imports-and-artifact-dependencies.md:39-42`).
- **A test file needs no build file**, owner's decision, 2026-12-25 (evening):
  « Un fichier test.sexp ne devrait pas requierir un fichier build.sexp ». A `test.sexp`
  stands on its own. Distinguishing the build engine's artifact callers with `--consumer`,
  `--system-consumer` and `--outside-consumer`, and discovering a test file by its directory,
  are implemented on the integration branch (`282842e7:system/build-cli/src/arguments.ml`,
  `5b2a9b68:system/test-engine/src/test_projects.ml`); they are absent from `main` at
  `d15c2cbe`.
- **Scope widening, follow-up on foundation tests, 2026-12-25 (evening)**:
  « Du coup tous les scripts dans foundation ont été migré depuis shell/perl vers du rust/ocaml pour cette raison?.. C'est vraiment pas du tout l'idée... » and
  « Les tests natifs déjà écrit devrait être en sexp, donc disparaitre... je laisse l'agent décider. Mais soit l'un soit l'autre. »
  The `foundation/` scripts are to be replaced by scenarios in
  the common language, with one form of replacement per script. The orchestrator withdrew the
  785-line Rust process test of the store, the Rust published-table case and the OCaml language
  host test from the integration branch; none reached `main`.
  - On `c4f36903`, the verifier (`gpt-6.2-sol`, x86-64 NixOS) ran the four unchanged scripts with
    `sh`: `process.sh` (8 passes), `source-replay.sh` (2), `check-docs.sh` (1) and
    `lang-host-parameters.sh` (10), all exit 0 without skips. The first three are under
    `c4f36903:foundation/content-addressed-store/tests/`, the last at
    `c4f36903:foundation/sexp-lang/tests/lang-host-parameters.sh`. In separate runs against
    single faults they caught all 21 required faults (8, 2, 1 and 10 respectively); those
    verdicts remain the comparison for the planned scenarios.
  - The verifier's historical native runs used `hlab-build build … TARGET` with the pinned
    engine. `content-addressed-store-testkit:process` at `8ef385f5` gave 10 baseline passes;
    `content-addressed-store:test` and `sexp-lang:lang-host-parameters` at `2fb7d785` gave 39
    and 10, all exit 0. The native replacements caught all 21 required faults. Four supplemental
    probes yielded two found by both and two found by the native process test alone, none by
    neither side. These runs give no verdict for the planned scenarios.
- **Code assignments**, owner's direction, 2026-12-25 (evening):
  « Essaie de donner plus de travail de code aux openai voire des modèles gratuits quand c'est possible pour des petites taches ».
  Give more implementation work to OpenAI and use free models for small tasks when possible.
  The orchestrator assigned routine code to `gpt-6.2-sol`, small exact edits to a free model,
  and kept Claude models for design and for work needing a different family from the implementer.
- **Cleanup**, owner's authorization, 2026-12-25 (evening): remove the M0005 scratch material and
  leftovers. The orchestrator reports that the M0005 scratch material was removed.
- **Pending the owner's word after the 2026-12-25 decisions**: the drafted wording changes to
  TEST-ADR-0001, TEST-ADR-0002 and one sentence of HOMELAB-ADR-0010; whether the store check
  `import_ignores_owner_and_group` stays native (the process environment has one user); and
  where the test of `third-party/fetch.sh` belongs.
- **Repeated pin snapshots (`m09`), awaiting the owner's word**, 2026-12-27: whether
  to drop the direct check of two snapshots in one run or retain
  `dd959700:bootstrap/tests/pins-check.sh` for it. The script stays pending that decision
  (`dd959700:bootstrap/tests/README.md:129-133`).
- **The language's independent test bar, awaiting the owner's word**, 2026-12-27:
  whether the native language tests run before the scenarios are the bar for replacing
  `ad60e1de:foundation/sexp-lang/tests/lang-host-parameters.sh`. The designer recommends
  accepting that bar; the gate already runs the native tests, and only the script's
  removal waits.
- **`minisign` on the workstation, awaiting the owner's word**, 2026-12-27: install it
  or defer it. This holds the signature verification work for `zig-update`.
- **Location of the third-party fetch test, follow-up of 2026-12-27**: still awaiting
  the owner's word on the location; the designer now recommends `bootstrap`.
- **Rust artifact bytes depend on the scratch path, for the owner**, 2026-12-27:
  address it now or later. The designer recommends later; this is outside the milestone.
- **Store ownership check, owner's answer, 2026-12-27**: `native`. Keep one Rust
  program for this check in the store's testkit; the replay runs it outside an action
  and the shell script is removed (`a41b5f3a:foundation/content-addressed-store/docs/scenarios.md`).
- **Repeated pin snapshots (`m09`), owner's answer, 2026-12-27**: `drop`.
  The direct check of two snapshots in one run is dropped and `pins-check.sh`
  is removed (`6ca093bf`).
- **The language's independent test bar, owner's answer, 2026-12-27**: `yes`.
  The 14 native targets run before any scenario; the old shell check leaves after
  the ten planted language faults all fail native targets
  (`b9b969ba:foundation/sexp-lang/docs/scenarios.md`, `412d1992`).
- **`minisign`, owner's answer, 2026-12-27**: `later`. The signature scenario
  `zig-update` is deferred, and `zig-check.sh` and `zig-interrupt.sh` stay.
- **Optional `strace` checks of `ocaml-native`, owner's answer, 2026-12-27**: `drop`.
  The scenario does not carry the three optional shell observations
  (`1b0b5bda:system/build-systemtest/docs/cases.md`).
- **Rust outputs and scratch, owner's answer, 2026-12-27**: `later`. This is a
  finding for the build product outside M0007 (`c3ea5b04:system/test-cli/docs/cli.md`).
- **Three ADR revisions, owner's answer, 2026-12-27**: « Tu peux edit directement les ADRs concernés. »
  Apply the drafted changes directly: a test file can stand on its own; build target
  resolution uses the test file's directory and applicable visibility; scenario
  inputs have the test file's layer allowance. Applied on `adr` at `0e39532a` in
  TEST-ADR-0002, TEST-ADR-0001 and HOMELAB-ADR-0010. This answer does not cover the
  other in-place revisions of December 25 flagged in the ADR index.
- **Third-party fetch, owner's answer, 2026-12-27**:
  « Pour la partie third-party: à ignorer, ça va disparaitre à terme. »
  « Oui, on n'y touche pas, c'est du code temporaire qui sera ensuite géré par le package manager »
  Leave the temporary third-party code and `third-party/tests/fetch-check.sh` as they
  are until the package manager takes over; this test is outside the migration
  (`96656322:bootstrap/tests/README.md`).
- **A second owner in the test system, owner's answer, 2026-12-27**:
  « Plus tard je pense à noter dans le rapport de la milestone. »
  A later milestone gives the test environment the tools and second owner needed
  to make the ownership check a scenario.
- **Continuation, owner's direction, 2026-12-27**: « Je te laisse avancer en autonomie. »
  Continue the work autonomously.
- **Waiting for the owner's word, 2026-12-28**: whether step 8's `handoff` scenario
  lives in `build-systemtest` (the designer's recommendation) or `bootstrap`;
  whether a host that cannot map subordinate IDs fails as written or skips the
  ownership case; and whether to align or leave the two remaining parts of
  TEST-ADR-0001, “once for each project whose tests are asked” and its `related` line
  (`0e39532a:TEST-ADR-0001-test-runs-classes-and-reuse.md`).
- **Location of `handoff`, owner's decision, 2026-12-28**:
  « ok laisse le dans build-systemtest je ne suis pas sûr cependant que ce soit la bonne place »
  Keep it in `build-systemtest`; the owner reserves the option to reconsider the
  location. The specification is written so it can move. The designer estimates
  that a move to `bootstrap` would duplicate about 350 lines of support and lose
  the inspector checks unless `build-testkit:inspector` became public
  (`82edbe33:system/build-systemtest/docs/cases.md`).
- **Gate launcher and order checks, orchestrator's decisions, 2026-12-28**:
  `bootstrap/gate.sh` is a shell launcher of the bootstrap. Keep `gate-order`
  on demand rather than adding `git` and `ln` to the gate's configured `PATH`.
  The owner was told and did not object.
- **Still awaiting the owner's word, 2026-12-28**: fail or skip the ownership
  case on a host without subordinate IDs, and align or leave the two remaining
  parts of TEST-ADR-0001 named above.
- **Clean runs at landings, owner's direction, 2026-12-28**:
  « ok continue comme tu fais là ». Keep running from a clean state at each
  landing, rather than at each new test. Keeping the pass index between
  landings was noted as an idea for a later milestone, with no decision.
  The owner reported the push at 16:43; the local remote-tracking reflog records
  `origin/main` moving to `15774ae0` at 16:41:06.

- **Repository launch observations, owner's decision, 2026-12-29**:
  « drop, mais log ». Drop the replay's observation of start order and of
  harmless second starts of a test executable or the archiver of a library
  with C stubs on the repository build. `handoff` counts compiler starts;
  `test-stages` checks a single executable start on a fixture, `ocaml-native`
  checks the fixture archive's bytes, and `scratch` checks an action's place
  between its request and result. The proposed check of two builds under the
  project's tracer remains work for a later milestone
  (`29e5155f:system/build-systemtest/docs/cases.md:2197-2220`).

- **Changes in what the landing observes**: the first engine builds and runs
  the language and store tests in steps 3 and 4, rather than a restored engine
  as in the replay; `handoff` separately exercises the store tests with later
  engines. The gate takes the ownership program's exit status as its verdict
  without comparing its output line. Kernel and host capabilities are
  discovered by the step that needs them, rather than in a preflight
  (`29e5155f:system/test-cli/docs/gate.md:139-141`).

- **Seed and division of responsibilities, owner's decision, 2026-12-29**:
  « On s'en fiche qu'on ne puisse pas tester au bootstrap, tout ce qui est sur la branch main est testé, si un jour on utilise le bootstrap (peu de chance) on ne va pas jouer tout les tests, on va juste bootstrap le build system qui lui ensuite va gérer le reste du repo, y'a pas à lancer des tests ou quoi dans le bootstrap en fait... »
  « le test system est le seul à devoir tester quoi que ce soit en tout logique, le build system est le seul à devoir construire quoi que ce soit (amorçage initial pour lui build lui en plus) et le package system est le seul à gérer les pins et les packages dont les toolchains ».
- **Language corpus, owner's decision, 2026-12-29**: keep `.cases`:
  « Évidemment le cas des .cases par exemple est à garder ofc puisqu'ils testent le langage lui-même ».
- **Validation after the temporary gate, owner's decision, 2026-12-29**:
  « Oui on clos M0007 maintenant. Par contre à terme, plus aucune gate. C'est hlab-test qui dira si c'est ok ou non + une review par un agent pour validation que la milestone est complète. »
  The owner closed M0007 on what it delivered; `bootstrap/gate.sh` is temporary
  (`adr` register, `7ec0e4f8:README.md:73`), and the rework belongs to the proposed
  [M0017](./M0017-test-command-runs-only-what-changed.md) and
  [M0018](./M0018-native-tests-run-by-the-test-command.md), with M0017 naming
  `seed-evaluated`, `seed-planned`, the three label lists and `bootstrap:gate-order`
  for removal.
- **Answers to the separate review, owner's decision, 2026-12-29**:
  « sur tes 8 point, je suis d'accord avec tes reco. les ADRs c'est ok aussi. j'ai closed M0007 ».
  The review is preserved below (`90577734`); the owner agreed to these readings
  and follow-ups:
  1. **Criterion 12**: use the run of `bootstrap/gate.sh` with `handoff` at
     `29e5155f` in place of the replay, which last passed at `599ffe02` and was
     removed by `30f3076b`. The owner also accepted the changes to native test sources,
     including those of the language, build engine and package manager.
  2. **Criterion 8**: accept refusal of a build file that requires a scenario
     namespace as stricter than evaluation without effect.
  3. **Criterion 7**: confirm the December 25 decision: the independent harness
     is compiled OCaml (`test-testkit:checks`), standing in for the shell harness.
  4. **Scope not delivered**: M0007 does not share the test-run contract with
     native tests. They stay outside that contract and are run by the build
     engine until the proposed M0018 moves their execution to the test command.
  5. Record the owner's December 29 decisions under Divergences, as above.
  6. Carry the open choices to M0017: whether the ownership program should
     fail as it does now or skip on a host without subordinate IDs, and
     whether to align or leave the two TEST-ADR-0001 leftovers (“once for
     each project whose tests are asked” and the `related` line).
  7. Add SEXP-LANG, CONTENT-ADDRESSED-STORE and PACKAGE to `products` and
     TEST-ADR-0001 and TEST-ADR-0002 to `adrs`.
  8. Use `29e5155f` as the reference revision.

## Known limitations

### At the twelfth landing

At the tenth landing five trace and report assertions were
open; since the twelfth, their disposition is recorded in
`29e5155f:system/test-cli/docs/gate.md:134-136` and in
`29e5155f:system/build-systemtest/docs/cases.md#what-every-build-is-held-to`:

1. Rule 5 requires adjacent request and result lines with the same key:
   `ok` for an executed or rejected action and `error CODE` for a failed one.
2. Rule 2 checks request order against the report, including failed and
   rejected attempts as well as `executed` lines.
3. Rule 1 counts unknown kinds with the other non-`test-run` requests;
   there is no explicit refusal based on an inventory of known kinds.
4. `handoff` counts compiler starts and checks that a repository test ran.
   Start order and harmless extra starts on the repository build were
   dropped by the owner's decision above. An extra start that disturbs
   a test can still fail the test, as the follow-up comparison showed.
5. Rule 6 refuses `skipped`, `failed` and `rejected` lines in all successful
   builds checked by the support, including the three warm checks.

- **Restored engine and native language tests.** The gate runs them only with
  the first engine (`29e5155f:system/test-cli/docs/gate.md:139`).
- **Ownership output.** The gate checks the program's status without comparing
  its output line (`29e5155f:system/test-cli/docs/gate.md:140`).
- **Host preflight.** The gate checks for prerequisite programs up front,
  but missing kernel capabilities are found by the step that needs them
  (`29e5155f:system/test-cli/docs/gate.md:141,180-194`).
- **Package and test product launch counts.** The gate's own builds of those
  products are not traced for counts (`29e5155f:system/test-cli/docs/gate.md:129`).
- **Package and test product warm builds.** The gate does not show all hits
  and identical files on a warm build of either product. `handoff` shows
  warm behavior on the build product and store (`29e5155f:system/test-cli/docs/gate.md:130`).
- **Test product libraries.** The archives of its six libraries are not
  compared (`29e5155f:system/test-cli/docs/gate.md:138`).
- **Test product test streams.** The streams of its tests are not compared
  (`29e5155f:system/test-cli/docs/gate.md:138`).
- **Suite membership.** The count check cannot detect a substitution that
  preserves the count, or a removal paired with a reduction in the table;
  the replay's count check had the same limit
  (`29e5155f:system/test-testkit/docs/checks.md:34-49`; count probe above).
- **Gate order and checkout preservation.** A passing landing does not
  independently check the launcher's order or the final checkout status
  and `HEAD`. `gate-order` checks both on stand-ins and is run on demand
  with `git` and `ln` on the configured `PATH`
  (`29e5155f:system/test-cli/docs/gate.md:133,145-174`).
- **Real archives.** A landing does not run the five on-demand scenarios
  that need the network. The gate's bootstrap still verifies the pinned
  archives it uses (`29e5155f:system/test-cli/docs/gate.md:153-178`).
- **Bootstrap leftovers.** A landing does not check for files left in `HOME`
  or `TMPDIR` or inspect whether a host compiler tripwire ran. `bootstrap:chain`
  covers these on demand (`29e5155f:system/test-cli/docs/gate.md:132`).
- **Pass reuse.** On-demand requests need a new pass directory: the key does
  not reflect the presence of host tools or the network. Keeping the gate's
  pass index across landings remains an idea for a later milestone, with no
  decision (`29e5155f:system/test-cli/docs/gate.md:169-174`; owner's direction
  on clean runs above).
- **Host mounts.** `checks isolation` compares the whole mount table. When
  `systemd-tmpfiles-clean` changed it during two comparison runs on December
  28 (18:56:34–18:56:51, host journal), two cases failed in each run; on rerun
  both passed `checks`. The replay was exposed to the same false failure
  (five-fault comparison above;
  `29e5155f:system/test-testkit/docs/checks.md#isolation`).
- **Toolchain ancestor directories.** System cleanup can also change a
  directory above the toolchains and cause `inputs-changed`
  (`29e5155f:system/test-cli/docs/gate.md:199-204`).
- **First-engine declaration planning.** `hidden-runs` does not carry
  `plan --declarations` (`29e5155f:system/build-systemtest/docs/cases.md#hidden-runs`).
- **Visible-toolchain comparison.** `hidden-runs` does not compare the
  first engine's runs with and without toolchains visible
  (`29e5155f:system/build-systemtest/docs/cases.md#hidden-runs`).
- **First-engine identity.** The `hidden-runs` rows can pass if the
  workspace-built engine is silently substituted
  (`29e5155f:system/build-systemtest/docs/cases.md#hidden-runs`).
- **Repository package nodes and closures.** The scenario checks these on
  fixture packages, without inspecting the nodes and closures of the
  repository's own two packages
  (`29e5155f:system/package-systemtest/docs/cases.md:894-898`).
- **Repository installed modes.** Exact `0555`/`0444` modes are shown on
  fixtures, without checking them for the repository's own two installed
  packages (`29e5155f:system/package-systemtest/docs/cases.md:894-898`).
- **Repository distribution report.** The engine's report of the
  `hlab-build` distribution is not checked for the repository's own package
  (`29e5155f:system/package-systemtest/docs/cases.md:894-898`).
- **Masked inputs of the installed engine.** The replacement does not
  compare the repository's built and installed engines with inputs masked
  by bind mounts (`29e5155f:system/package-systemtest/docs/cases.md:894-898`).
- **Published pin modes.** A successful Rust `update.sh` left the pin
  directory at `0700` and files at `0600`. The success row checks attributes
  Git records rather than those modes
  (`e18d51f0:bootstrap/tests/modules/rust-update.sexp`).
- **Zig pin signatures.** Signature coverage is deferred with `minisign`;
  `zig-check.sh` and `zig-interrupt.sh` stay in shell and neither is run by
  the gate. The former still omits `c-run.sh` from its tree copy
  (`29e5155f:bootstrap/tests/README.md#zig-update`).
- **Third-party fetch.** Its shell test is outside this migration by the
  owner's decision, recorded above (`29e5155f:bootstrap/tests/README.md`).
- **Ownership isolation.** The native ownership program runs outside a
  build action. A test environment with a second owner is deferred
  (`29e5155f:foundation/content-addressed-store/docs/scenarios.md#the-one-native-case-ownership`).
- **Ownership without subordinate IDs.** The program fails as written.
  Whether to fail or skip on such a host remains open for M0017
  (`29e5155f:system/test-cli/docs/gate.md:189-194`; Divergences above).
- **TEST-ADR-0001.** Aligning or leaving the “once for each project whose
  tests are asked” wording and the `related` line remains open for M0017
  (`0e39532a:TEST-ADR-0001-test-runs-classes-and-reuse.md`; Divergences above).

### Earlier verification limits and follow-ups

- The process backend shares the host kernel and filesystem; host paths are masked, not absent.
- Timing assertions are reproducible in their inputs, not deterministic in their outcome.
- The engine has no watchdog: a hung runner hangs the build until the harness kills it.
- No case forces the race of a process killed while it creates a child: the tracer's correction
  rests on a loop of runs.
- No case mounts something under the inputs of a run to see the refusal; the flags that the calls
  ask for are checked.
- The witness bundle that the replay restores from generation 1 is compared byte for byte between
  generations and started only without its `libm`; the scenarios check bundles built for them.
- The replay can fail when daily system cleanup changes `/tmp` during a build under it
  (`d15c2cbe:bootstrap/README.md:75-79`, `d15c2cbe:system/test-cli/docs/verification.md:338-344`).
- At `d15c2cbe`, the replay builds `test-testkit:tracer-units` and `test-testkit:box-units`
  without counting their launches (`d15c2cbe:bootstrap/README.md:193-199`).
- The `limits` comparison and `build-engine:host` both miss the bounded-read overflow refusal
  fault. No test is recorded as detecting it.
- The `entry-bound` test in `package-systemtest:install-refusals` checks a restricted set of
  writing calls, omitting file openings because the full trace is too large to read back from
  the environment. This is weaker than the stated requirement to observe refusal before any write
  (`d15c2cbe:system/package-systemtest/docs/cases.md:125-129`,
  `d15c2cbe:system/package-systemtest/tests/modules/case/install-refusals.sexp:129-168`).
  **Lifted at `ad60e1de`**: `entry-bound` now uses the full write judge, including
  write-capable openings, with `--writing-opens` to keep the trace readable
  (`ad60e1de:system/package-systemtest/tests/modules/case/install-refusals.sexp:144-156`,
  `ad60e1de:system/package-systemtest/tests/modules/cases.sexp:198-200`).
- Four package vector values first came from the Perl encoder: `package-command-case-order`,
  `package-artifact-case-order`, `refused-command-case-order` and `refused-artifact-case-order`.
  The format document now has rows for all four (`ff5319be:system/package-manager/docs/formats.md`).
- A workspace's scenarios cannot independently verify the language implementation that
  runs them. The runner is built from the workspace it judges. `L9` made the runner
  swallow assertion failures and report ten passes even with deliberately wrong
  expectations. The same runner executes scenarios outside the language's own suite.
  `lang-host-parameters.sh` remains; how to cover this class of fault after the shell
  suites are removed is open.
- `bootstrap:pins`'s `generations` test only observes that the pin was exchanged, not
  that it was exchanged *while* it was read: with `m05` the exchange occurs later and
  `generations` passes. `several-artifacts` catches the fault. Several pin probes fail
  with a missing file or command status instead of the assertion described by their
  specified row (`dd959700:bootstrap/tests/README.md:90-117`).
  **Follow-up at `ad60e1de`**: the verifier reports that `generations` now also detects
  `m05` (`a0c8a305:bootstrap/tests/modules/pins.sexp`).
- `content-addressed-store:source-replay` compares references without explicitly changing
  the modification time as the shell script does. The specification says times do not
  contribute to the reference
  (`dd959700:foundation/content-addressed-store/docs/scenarios.md:102-109`,
  `dd959700:foundation/content-addressed-store/tests/source-replay.sh:44-46`,
  `dd959700:foundation/content-addressed-store/tests/modules/source-replay.sexp:31-53`).
- If a target named by one scenario fails to build during planning, the request prints
  no scenario verdict for any of its labels (`dd959700:system/test-engine/src/test_plan.ml:874-887`).
- The replay author's partial run did not cover `acceptance`, `supervision`, `passes`,
  `runner` or `isolation`. The orchestrator's full replay on `dd959700` ran all five.
- A scenario can accidentally depend on the spelling of a directory: the first replay
  for the sixth landing exposed this in `live-mmap`. The integration-branch specification
  now requires locating markers in their own fields and running new scenarios under
  directory names containing their markers (`d664209e:system/build-systemtest/docs/cases.md`).
  The 46-label path test did not cover every marker of every scenario.
- Five group 4 judges lack a control that notices weakening: the byte comparison in
  `store`, diagnostic comparison in `c-abi`, the refusal in `read-only-toolchains`,
  the nonblank documentation check in `describe` and required openings in
  `evaluate-effects`. With the unmodified engine, the scenarios still passed after
  those judge changes. Rows for the missing controls are on the integration branch
  (`d664209e:system/build-systemtest/docs/cases.md`); the scenarios at `ad60e1de` do
  not yet implement those rows.
- Five group 3 faults stop a test in a helper before an assertion, so the message does
  not name the intended row: `live-mmap-provisional`, `scratch-missing-execute-mode`,
  `scratch-publish-while-held`, `scratch-hit-waits` and `scratch-inherited-lock`.
- The committed `zig-check.sh` cannot complete: its tree copy omits `c-run.sh`,
  which `fetch_zig` has needed since `cc0c2c7e`
  (`ad60e1de:bootstrap/tests/zig-check.sh:15-19`,
  `ad60e1de:bootstrap/toolchains/zig/fetch.sh:13`). The gate exercises the unsigned
  fetch behavior through `zig-fetch`; no signature check ran with real `minisign`,
  which was unavailable.
- A probe with a different `--scratch` changed the Rust executable of
  `content-addressed-store-testkit:tool`: debug information contains the scratch path.
  The engine includes the scratch root in its action key, so this does not produce
  a false cache hit (`ad60e1de:system/build-engine/src/action.ml:156`). The correction
  to the claim of identical bytes is on the integration branch, in the test command's
  CLI documentation (`ea7a8413:system/test-cli/docs/cli.md`).
- The Rust ownership program runs outside a build action. The program fails, and
  the gate refuses to proceed, if the host cannot map subordinate IDs. By the
  owner's decision, a later milestone gives a test environment a second owner and
  the required `unshare`, `newuidmap` and `newgidmap`; the ownership check then
  becomes a scenario. `P6` stops at the owner-only iteration, so nothing yet shows
  that the group-only iteration would detect a fault
  (`a41b5f3a:foundation/content-addressed-store/docs/scenarios.md:179-200`).
- With the independent native tests in the gate and the new evaluator checks,
  `lang-host-parameters.sh` was removed at `a41b5f3a`. The limit remains: the
  scenarios cannot independently verify their own language implementation
  (`a41b5f3a:foundation/sexp-lang/docs/scenarios.md:49-80`).
- Four group 5 faults went undetected by either side: no second measurement of
  the toolchain before publication; accepting a missing literal source other than
  the crate root; allowing a private name when qualified; and reporting an
  unknown consumer before an artifact cycle. The designer assigned coverage on
  the integration branch, including a scenario for the mapped edit and a native
  language check for the qualified name. Those checks have not been added at
  `a41b5f3a` (`fba59688:system/build-systemtest/docs/cases.md`).
- A control shows that its judge rejects the wrong result it is given. Five narrower
  changes to group 4 judges still passed in the verifier's follow-up; two of those
  changes were addressed by exact diagnostic comparisons in `c-abi` and
  `read-only-toolchains` (`ddfc4649`). The follow-up's other three gaps concern a
  byte difference at the start of a file, absent documentation, and a missing
  opening of the first required file.
- The scenario part of the gate took about a quarter of an hour (878 s for 203 runs).
  Suspending the workstation mid-run makes elapsed durations unusable and can
  trip a wall-clock deadline. No retained verdict was such a timeout; the verifiers
  repeated the individual probes that spanned the suspension.
- The two acceptance scripts and `hidden-runs.sh` still exist. Signature checks
  remain deferred; the five bootstrap scripts using real archives have yet to
  migrate. The step 8 gate and its `handoff` scenario are design only on the
  integration branch (`75e4b388:system/test-cli/docs/gate.md`), absent at `a41b5f3a`.
- **Follow-up at `68d262bb`**: both acceptance scripts are gone, and the gate
  launcher exists; `hidden-runs.sh` is removed only on `m0007/next2`. The gate does
  not check its own step order on every run. When asking for `gate-order`, use a
  new directory of passes: a stored pass can hide a missing host program
  (`84017b35:system/test-cli/docs/gate.md`).
- For the repository's own two packages, the replacement does not carry the
  node and closure checks, exact `0555`/`0444` installed modes, the engine's
  report of the `hlab-build` distribution, or the built-versus-installed
  engine comparison with inputs masked by bind mounts. Related checks use
  fixture packages or a separate scenario environment
  (`68d262bb:system/package-systemtest/docs/cases.md:869-873`).
- Neither fault matrix exposes `M06` (omitting the installation cleanup
  diagnostic) or `M08` (a failed report removes the installed root). One failed
  call leaves no unreported entry for `M06`; either matrix accepts the absent
  root for `M08`, which the separate `install` scenario catches. The new rules
  for both are specified only on the integration branch
  (`84017b35:system/package-systemtest/docs/cases.md`).
- The integration-branch `hidden-runs` does not carry the first engine's
  `plan --declarations` or the comparison against a run with toolchains
  visible. Its two first-engine rows pass if the test silently substitutes the
  workspace-built engine; the path identifies which engine is run
  (`2a2e42a2:system/build-systemtest/docs/cases.md:1925-1945`).
- **Ninth-landing follow-up**: at the eighth landing this hidden-runs coverage
  was on the integration branch only; since the ninth it is on `main`. The same
  two omissions and the engine-substitution limit still apply. The designer
  explicitly left out the first engine's `plan --declarations`; the owner may
  ask for that row (`15774ae0:system/build-systemtest/docs/cases.md:1925-1945`).
- At the eighth landing neither matrix exposed `M06` or `M08`; since the ninth
  both faults fail `install-faults`. The ninth-landing matrix could still
  discover no report-write site without reporting that omission. The explicit
  site check was on the integration branch at the ninth landing and has been
  on `main` since the tenth (`40b216f5`).
- The integration branch's real-archive scenarios need the network and are on
  demand. Since the tenth landing they are on `main`, still on demand
  (`36bdc501:bootstrap/on-demand.labels`).
- The real-archive scenarios and `gate-order` remain on demand and are not
  asked by either landing command. The real-archive scenarios need network
  access (`36bdc501:bootstrap/on-demand.labels`).
- A separate comparison of five faults under both the replay and `gate.sh`
  was in progress at the tenth landing. Its verdicts are recorded in the
  eleventh-landing evidence above.

## Unblocks

The same scenarios in a rootfs (M0009) and in virtual machines (M0012).

## Review

Reviewed on 2026-12-29 by `claude-opus-5-6`, in a fresh session started for this review. It wrote
none of the evidence and none of this entry; the same model wrote part of the code (190 of the
901 commits of `01fb19a..29e5155f` name it). It judged `main` `29e5155f`, the revision of the last
landing. This section reports; it closes nothing.

**Verdicts on the twelve criteria**: 6 shown, 6 shown otherwise than the criterion says, 0 not
shown, 0 that cannot be judged. "Otherwise" means that the words of the criterion no longer match
what exists. Unless a row says more, a criterion is shown at `29e5155f` by the named case of
`checks acceptance`, in the orchestrator's run of the gate, and again in the reviewer's own run.

| # | Verdict | By what, and what differs |
|---|---|---|
| 1 | shown | `planning`: each refusal located, no run directory and no runner started. |
| 2 | otherwise | `installed-evaluates` compares with a bundle made on the host; `host-paths` probes what is hidden (gate only). A second *request* hits, not a second build: owner's decision of 2026-12-24. |
| 3 | shown | `ordered-steps`; the reviewer read the report: `zeta`, then `alpha`. |
| 4 | otherwise | `reuse`, on five runs of a fixture project: a helper, a macro, the runner. The macro is of `test.*`, not of a `test-lang`: owner's decision of 2026-12-24. |
| 5 | shown | `fresh-environments`. |
| 6 | shown | `capability`; also asked by hand: `unavailable`, nothing recorded, then a real run. |
| 7 | otherwise | `corpus`, by a compiled OCaml harness that links nothing of the test product, not a shell one. Recorded as the owner's decision of 2026-12-25, without his words. With a timeout reported as a failure, planted by the reviewer, the case fails. |
| 8 | otherwise | `effects`: such a build file is refused, it does not evaluate. TEST-ADR-0002, accepted, says so; the owner has not ruled on the criterion's words. |
| 9 | otherwise | `cleanup`, `corpus`, `checks supervision`. The run directory is removed by the test product, not by the engine: owner's decision of 2026-12-24. The reviewer killed the runner, the supervisor and the command by hand: no process, namespace or mount stayed. |
| 10 | shown | `corpus`: `finally` logged at 3,000 ms; the run that outlasts its grace ended at 6,000 ms. |
| 11 | shown | `distribution`; the shell case is gone (`2c20792`). See the first finding below. |
| 12 | otherwise | The replay last passed at `599ffe02` and was removed by `30f3076b`: at `29e5155f` no replay exists to pass. What ran there is `bootstrap/gate.sh`, exit 0, with the scenario `handoff`; its documented losses are under Known limitations. The native tests pass, but their sources changed. Whether this meets the criterion is the owner's reading. |

**Invariants**: 5 of 6 shown (no effect without a capability, program order, cleanup, only a pass
reused, the key covers the closure). The sixth, "checked from outside", is shown by criterion 7
alone, since the handoff replay that it also names is gone.

**Scope**: delivered as the Divergences read it, but for one item that they do not name: the
test-run contract is "shared with native tests" in its design only. No native test runs through
it; the build engine runs them.

**What the reviewer ran** at `29e5155f`, on `shosai` (NixOS, Linux 6.18.66 x86-64), with tools
built from an archive of that revision:

- `checks acceptance` for ten of its nineteen cases: `10 passed, 0 failed`, exit 0. `host-paths`
  was left out, since it names `/`.
- `test-command run` for `distribution`, `installed-evaluates`, `ordered-steps` and
  `fresh-environments`: 5 passes, then 5 hits with no action executed.
- Three faults planted in the build engine or its vocabulary (a program not stripped, an
  interpreter kept, a default for `:distribution`): `distribution` fails on each.
- Not run: the gate, the other nine cases, the other nine suites, and the other scenarios. For
  these the review rests on the logs of the orchestrator's run.

**Findings**

1. Criterion 11's evidence was missing from this entry. On 2026-12-25 the scenario's author ran
   60 faulty variants of the test `distribution-builds`, one or more for each check of the shell
   case, and all failed; a second model added seven failures of its own. The same faults were
   not run against the shell case.
2. The owner's words of 2026-12-29 are not under Divergences: the test system alone tests, no
   gate remains in the end, and this milestone closes on what it delivered. The reading of
   criterion 12 recorded there, "the gate that replaces it", predates them.
3. TEST-ADR-0001, as revised on 2026-12-29 and pending the owner's review, has the test command
   run every test, native ones included, and be installed as `hlab-test`. This milestone
   delivers neither, and no divergence says so.
4. The divergence on native tests names the library's sources only. The corpora and tests of the
   build engine and of the package manager changed too, for the arity check and `files 2`.
5. `products` lacks SEXP-LANG, CONTENT-ADDRESSED-STORE and PACKAGE, all changed here.
6. Both things that the Demonstration calls existing, the shell suite and the replay, are gone.
   What can be replayed is `sh bootstrap/gate.sh WORK`.
7. Limits not stated above: any change of the workspace reruns every scenario that copies it, and
   nothing collects the stored files of passes that are no longer indexed.
8. Still marked as awaiting the owner: the arity check, the supervision as specified, the data
   kind of `files`, three choices applied as recommended, and the in-place revisions of
   TEST-ADR-0001 and TEST-ADR-0002.

**Checked against their sources**: the revision, step lines and durations of every replay cited,
the failed ones that have a log included; the suite and scenario counts from `46692a92` on; the
three runs of the gate; the totals of the fault tables; the commit counts and the shell and Perl
line counts. An exit status is on record from `1fb2634b` on. The single verdicts inside the fault
tables were read, not run again.
