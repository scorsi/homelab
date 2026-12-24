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
  `TEST-ADR-0002` (scenarios: declarations, planning and the runner) are proposed at `adr`
  `aa5479c`, written by an agent from *Contracts to settle*, the accepted ADRs, the owner's
  decisions recorded under Divergences and the code at `01fb19a`; neither is accepted. No code
  of the test product, and no change that the language needs for it, is written before the
  owner accepts them.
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

## Divergences

The frozen text above is unchanged. `TEST-ADR-0001` and `TEST-ADR-0002` are proposals at `adr`
`aa5479c`: every reading below that rests on them is not yet reviewed by the owner.

- **Prerequisite "A TEST ADR, accepted at opening"**: the milestone was opened without it. Two
  ADRs are proposed; nothing that they decide is implemented before the owner accepts them.
- **The test product runs scenarios, not the build engine**: owner's decision, 2026-12-24. The
  sentence of HOMELAB-ADR-0005 that made each scenario run a cached build action was a slip,
  corrected in place and reviewed by the owner (`adr` `c9eb5a5`): the test product runs
  scenarios and asks the build engine for the artifacts they test, as the package manager asks
  it for what it packages. The build engine keeps the tests native to a language and builds
  testkits, artifacts made for tests and never installed. The test product keeps its own record
  of what passed, through the store's library and never from the engine's data. In the frozen
  text:
  - "each run is a cached build action" (goal) reads: each run is recorded by the test product
    and reused when its inputs are unchanged;
  - "a `scenario` rule" and "its run action" (scope) have no object: no rule is registered, and
    the seed and the engine's formats do not change;
  - "a second build hits the run" (criterion 2) reads "a second request"; "the action directory,
    which the engine removes" (criterion 9, contracts) reads as the run directory, which the
    test product removes;
  - "a run's key covers its import closure" (invariants) has the TEST ADR as its source, not
    BUILD-ADR-0002;
  - "a hung runner hangs the build" (known limitations) no longer describes scenarios.

  Rejected: scenarios as actions of the engine, which would learn result classes, host
  capabilities and results that are no outputs.
- **No `system/test-lang`, and one `deftest`**: owner's decision, 2026-12-24: no project holds
  code in the common language alone. The test vocabulary is the `test.*` namespaces under
  `modules/` of projects of the `test` product (register, 2026-12-22). "`system/test-lang`" in
  *Language, product and deferrals*, the scope and step 2, and "a `test-lang` macro" in
  criterion 4, read as those namespaces. The standard library already has `deftest`, `is` and
  `testing` (`sexp-lang.test`), and the owner asks that the clash be handled. Consequence, not
  yet reviewed by the owner: `TEST-ADR-0002` proposes one `deftest`, the library's, with an
  optional parameter vector naming what the procedure needs from its host; `is` and `testing`
  are the library's, and `test.*` adds only what rests on the runner's native interface.
  Rejected: a project for the vocabulary alone; a second `deftest`; the library's tests moved to
  `system/`, where a host built only on the core could not evaluate them (SEXP-LANG-ADR-0002).
- **Projects of the product, of system tests and of testkits**: owner's decisions, 2026-12-24:
  the product separates its libraries from the executables that assemble them, as the build and
  package products do; the system tests of a whole product live in a project of that product,
  `<product>-systemtest`, while a test file in another project holds tests of that project
  alone; a library's project does not hold a tool built for tests. Consequences, not yet
  reviewed by the owner: `TEST-ADR-0001` proposes `test-manager` (plans, supervises, classifies
  and records runs), `test-runner` (the runner and the first backend) and `test-cli` (the test
  command and the runner, two executables), and `<product>-testkit` for compiled tooling built
  for tests; this milestone creates `system/build-systemtest` and moves no existing tool.
  Rejected: one project for the whole product; system tests in a project they exercise.
- **Tests belong to the system wherever they lie**: owner's decision, 2026-12-24: a test file, a
  scenario and what they load are inputs of the test system, with the allowance of declaration
  files, so a project of `foundation/` may hold scenarios that load `test.*`. HOMELAB-ADR-0010
  is revised in place (`adr` `c530ab4`, wording pending the owner's review).
- **`deftest` says what, `defscenario` says how**: owner's decision, 2026-12-24: a scenario is
  declared by `defscenario` in a test file, `test.sexp`, at the root of a project, and holds one
  or several tests; what a procedure sees works whatever the backend. The runner is what
  executes a scenario's test; a backend provides its environments, `process` first. "A
  `scenario` target names the tests it runs" (contracts) reads as a `defscenario`; "`deftest`
  marks definitions that the runner discovers" (scope) reads, not yet reviewed by the owner, as
  the mark that lets planning refuse a test that no scenario holds; "requirements are data
  (environments by target label, capabilities, deadline)" lists no capability, which follows
  from the backend that the scenario names.
- **Criterion 8, a build file that requires a scenario namespace**: not yet reviewed by the
  owner. The engine serves no `tests/modules/` and provides no native namespace of the test
  product, so such a build file is refused before evaluation (SEXP-LANG-ADR-0002) where the
  criterion says that it evaluates without effect; a build file that requires a `test.*`
  namespace using no operation evaluates without effect. The criterion's invariant, no
  capability during build evaluation, holds. Rejected: a stand-in for the runner's native
  interface inside the engine.
- **Criterion 11, the faults of the shell case `distribution`**: not yet reviewed by the owner.
  The shell case also checks the engine itself: a missing `:distribution` is refused, a fresh
  output directory restores from the index, and two cold builds on different scratch roots,
  stores and indexes give identical bytes. Those need the engine to build with a toolchain
  inside an environment, and a toolchain root is a host path that no key covers. Proposed
  reading: the scenario takes over every check of the distribution's files and of its relocated
  run, and the checks of the engine stay a shell case until toolchains are packages. Rejected:
  toolchain roots visible inside a process environment.
- **Criterion 12, "native Rust, OCaml and C tests are unchanged"**: holds for their actions and
  results. Not yet reviewed by the owner: the arity check below changes the cases of the
  language's own tests that expect a direct call with a wrong count to raise when it runs.
- **"Its versioned native interface"** (scope): native interfaces carry no version
  (SEXP-LANG-ADR-0002); read as an interface defined by conformance tests. The report, the
  result statement and the key encoding are versioned formats.
- **A change to the language**, reported and not applied before the owner decides: the analysis
  would refuse a direct call whose count of arguments no arity accepts, which is today an
  `:arity` error when the call runs. Criterion 1 needs it; no sentence of a SEXP-LANG ADR
  forbids it, and the language reference changes.
- **`products: [BUILD, TEST]`**: under the proposals the build product changes only by an
  acceptance case, and the language's product changes by the arity check.

## Known limitations

- The process backend shares the host kernel and filesystem; host paths are masked, not absent.
- Timing assertions are reproducible in their inputs, not deterministic in their outcome.
- The engine has no watchdog: a hung runner hangs the build until the harness kills it.

## Unblocks

The same scenarios in a rootfs (M0009) and in virtual machines (M0012).

## Review
