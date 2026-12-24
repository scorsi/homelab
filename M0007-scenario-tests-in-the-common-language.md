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

None yet.

## Divergences

None identified.

## Known limitations

- The process backend shares the host kernel and filesystem; host paths are masked, not absent.
- Timing assertions are reproducible in their inputs, not deterministic in their outcome.
- The engine has no watchdog: a hung runner hangs the build until the harness kills it.

## Unblocks

The same scenarios in a rootfs (M0009) and in virtual machines (M0012).

## Review
