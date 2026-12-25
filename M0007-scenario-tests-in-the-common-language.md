---
id: M0007
title: Scenario tests in the common language
status: opened
products: [BUILD, TEST]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0007, HOMELAB-ADR-0008, HOMELAB-ADR-0005, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0002, BUILD-ADR-0003, BUILD-ADR-0001]
created: 2026-12-19
opened: 2026-12-24
closed:
reference-revision:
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
    the runner and stops being shell.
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

## Known limitations

- The process backend shares the host kernel and filesystem; host paths are masked, not absent.
- Timing assertions are reproducible in their inputs, not deterministic in their outcome.
- The engine has no watchdog: a hung runner hangs the build until the harness kills it.

## Unblocks

The same scenarios in a rootfs (M0009) and in virtual machines (M0012).

## Review
