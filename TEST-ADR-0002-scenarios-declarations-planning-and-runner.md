---
id: TEST-ADR-0002
title: Scenarios — declarations, planning and the runner
status: proposed
importance: architectural
owner: TEST
created: 2026-12-24
accepted:
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0001, PACKAGE-ADR-0001, TEST-ADR-0001]
---

# TEST-ADR-0002 — Scenarios: declarations, planning and the runner

## Context

- System scenarios are written in the common language and run by the test product
  (HOMELAB-ADR-0005), each as a test run (TEST-ADR-0001).
- The language has no effect but through capability values that a host hands as arguments. A
  cancellation runs `finally` blocks within a grace period; an exhausted limit may end the
  process, so no cleanup of external resources may depend on the language (SEXP-LANG-ADR-0001).
- A declaration file and what it loads belong to the build system; namespaces loaded while a
  scenario runs are run-time dependencies of the project that runs it (HOMELAB-ADR-0010). A
  library edit must rerun what loads it and rebuild no host (SEXP-LANG-ADR-0002).
- A mistake in a scenario must be found before anything that it would start exists. The same
  procedure must later run unchanged in a root file system or a virtual machine.
- What a host runs is what a package installs (PACKAGE-ADR-0001); a test of it must not restate
  the package's layout. A required choice is never implied.

## Decision

- **Test files**: a project that has scenarios holds one `test.sexp`, beside its build file and
  discovered by that exact name. Its first form is `(ns test (:require …))`, and that namespace
  can never be required. The test command is the host that evaluates it, without capability and
  under explicit limits; it belongs to the build system (HOMELAB-ADR-0010). `defscenario` binds
  a value of the test vocabulary to a definition that the host collects; nothing else declares.
  A scenario is not a target: `hlab-build` never reads a test file. A request names scenarios
  by label, `PROJECT:SCENARIO`.
- **Scenarios**: a scenario states, as data and without default, the runner by label, a
  namespace, the tests of it that it runs by name, the environments by name, the host
  capabilities, the deadlines and the limits. It never names a workspace path. A shared value
  is a definition referenced explicitly. The same tests run in another kind of environment
  through another scenario.
- **Tests**: a test is identified by its namespace and the name of its `deftest`; a run by its
  scenario and its test, each reported and reused on its own. `deftest` marks a definition
  whose value is the procedure, a function, and records on it, as data, the names of the
  environments that the procedure binds. A scenario namespace lives under `tests/modules/` of
  its project and is private to it; what several projects share lives under `modules/`.
- **Running code**: the test command resolves the namespaces of a scenario with its own index of
  projects and its own resolver, under the layer and visibility rules of the scenario's project
  as run-time dependencies (HOMELAB-ADR-0010), without the allowance of declaration files.
- **Planning**: before any run of a request starts, the test command evaluates the test files,
  loads each scenario namespace with the runner's native interface and no capability, asks
  `hlab-build` for every label, and refuses the request on the first of:
  - a refusal of the language, located at its form: a name that does not resolve, an operation
    that the native interface lacks included, or a call of a definition or of a native with a
    count of arguments that no arity accepts;
  - a procedure that binds an environment its scenario does not declare, located at the `deftest`;
  - a test that the namespace does not define, an environment that needs a host capability the
    scenario does not state, or a label that the engine refuses, located at the `defscenario`,
    with the engine's own diagnostic for a label.
- **Environment contents**: an environment's files are artifacts placed at stated paths, or a
  root that `hlab-package` installs from a candidate of named packages. The test command runs
  `hlab-package`, named explicitly, as a process, to prepare the candidate while planning and to
  install it into the run directory; it contains no package manager. The request states the
  source revision and the scenario the platform that a candidate needs.
- **Runner**: the test program of a scenario run (TEST-ADR-0001). Its inputs are the scenario's
  normalized declaration, the files of the import closure as planning read them, and the
  contents of the environments; it resolves namespaces among those files alone. The key of
  the run therefore covers the closure's bytes, the runner's own reference and, for a
  candidate, the references of its package nodes.
- **Capabilities**: the native interface is one native namespace, without version
  (SEXP-LANG-ADR-0002); each operation takes a capability value. A procedure receives one
  capability for each environment it binds, a clock and a log.
  - An environment capability starts an environment of its declaration. A started environment
    runs commands given as argument vectors, with an exact environment, and reads files back.
  - The clock is monotonic and reads no time beyond the scenario's deadline.
  - Loading creates no capability; each is revoked when its resource ends.
- **Environments**: every start gives a new environment that shares no state with another;
  state passes only as a directory capability given explicitly at a start. The process
  environment is a fresh directory, an empty environment and a private mount namespace in which
  the host paths (TEST-ADR-0001) show nothing. Whatever an environment starts lives in the
  run's process namespace: no cleanup rests on the runner or on a `finally` block.
- **Deadlines**: at the soft deadline the runner cancels the evaluation: operations in progress
  end, and `finally` blocks run within the grace period with their capabilities still valid. At
  the hard deadline, the soft one plus the grace, the supervisor ends the runner, so nothing
  more runs in the language. The run's deadline is the hard one.
- **Limits**, each stated and distinct: the processor time, memory and depth of the evaluation
  (SEXP-LANG-ADR-0001); a bound on the memory of the runner's process, above the language's; the
  soft deadline and the grace; and, for each operation that waits, its own timeout, an argument
  cut to the time that remains. An expired operation timeout is an ordinary error.
- **Classes**: pass when the procedure returns; failure when it ends on an uncaught error;
  timeout once the soft deadline is reached; infrastructure error when the runner ends otherwise
  (killed, out of memory, a limit exhausted) or an environment is lost beneath the procedure.
- **Report**: a result file in a versioned text format laid out in a format document, written
  as events happen, so that it holds what ran when the runner dies: the steps in the order they
  ran, the failure with its location and its trace, and the events logged, those of the grace
  period marked.

## Rejected alternatives

- Requirements on each `deftest`, the namespace named in the request: nothing would list a
  project's scenarios but its directories, and another kind of environment would need each test
  declared again.
- Scenarios declared in build files: `hlab-build` would know the test vocabulary.
- A test file that requires the scenario namespace to name tests by value: the declaration would
  load run-time code under the rule of declaration files.
- A dry run of the procedure against recording capabilities: its path depends on what runs.
- Operations handed as function values in a map: no name and no arity is known before the call.
- Planning in the runner alone: the artifacts would be built before a mistake is found.
- An environment laid out as the package lays it out: a second statement of the package file.
- A report written when the run ends: the runner's death would leave nothing to read.
- Scenarios as OCaml programs: each is compiled, and a helper edit rebuilds every one.

## Consequences

- The language's analysis gains the arity check of direct calls; a call through a value is still
  checked when it runs.
- The engine and the package manager provide no native namespace of `test`: a declaration file
  of theirs that requires a namespace using the operations is refused before evaluation.
- A project of `foundation/` holds no scenario: the runner and `test.*` are in `system/`.
- Running a scenario that installs a candidate needs `hlab-package` beside the test command.
- The test command and the runner come from one revision: planning checks against the native
  interface that the command links.
- The process environment shares the host's kernel and file system: paths are hidden, not absent.

## Open questions

- Environments that show nothing of the host, and scenarios that need a toolchain, such as one
  that makes the engine build: with the root file system environment and toolchains as packages.
- Networks between environments, snapshots and parallel runs: with their first scenario.

## Verification

- A request with a scenario that names an unknown target or an undefined test, binds an
  undeclared environment, uses an unknown operation or calls one with a wrong count is refused,
  located, and an independent listing shows that no run directory and no process was made.
- Edit a helper or a `test.*` macro: exactly the tests whose closure holds it run again, and no
  OCaml target is rebuilt. Rebuild the runner: every test runs again. Edit a test file without
  changing a declaration: nothing runs.
- A scenario whose closure holds a namespace of a higher layer, or one hidden from its project,
  is refused; a build file that requires a namespace using the operations is refused before
  evaluation, and one that requires a pure `test.*` namespace evaluates without effect.
- Two starts from one declaration do not see each other's writes; a directory given explicitly
  is seen. A command in a process environment finds the host paths empty.
- The root of an environment that installs a candidate is the one `hlab-package` gives for it;
  its commands run with the workspace and the stores hidden.
- Steps named out of alphabetical order are reported in the order they ran.
- Kill the runner or exhaust its memory at each operation in turn: an infrastructure error,
  whose report holds the events until then.
- A scenario cancelled at its soft deadline reports what its `finally` blocks logged within the
  grace; one whose `finally` outlasts the grace is ended at the hard deadline. Both are timeouts.
- The report matches known-answer vectors written without the product.
