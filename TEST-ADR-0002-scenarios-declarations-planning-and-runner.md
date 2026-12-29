---
id: TEST-ADR-0002
title: Scenarios — declarations, planning and the runner
status: accepted
importance: architectural
owner: TEST
created: 2026-12-24
accepted: 2026-12-24
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0001, PACKAGE-ADR-0001, TEST-ADR-0001]
---

# TEST-ADR-0002 — Scenarios: declarations, planning and the runner

## Context

- System scenarios are written in the common language and run by the test product
  (HOMELAB-ADR-0005), each as a test run (TEST-ADR-0001).
- The language has no effect but through capability values that a host hands as arguments, and
  no cleanup of external resources may depend on it (SEXP-LANG-ADR-0001).
- A test file, a scenario and every namespace loaded while evaluating or running one belong to
  the test system, wherever they lie (HOMELAB-ADR-0010). A library edit must rerun what loads it
  and rebuild no host (SEXP-LANG-ADR-0002).
- A mistake in a scenario must be found before anything that it would start exists. The same test
  must run unchanged whatever provides its environments: processes, containers, virtual machines.
- The standard library already has tests in the language, which a host built only on the core
  must evaluate (SEXP-LANG-ADR-0002). What a host runs is what a package installs
  (PACKAGE-ADR-0001). A required choice is never implied.

## Decision

- **Two forms**: `deftest` says what a test does; `defscenario` says how it is run. A scenario
  holds one or several tests, and several scenarios may hold the same test.
- **Tests**: there is one `deftest`, that of `sexp-lang.test`. It always takes a parameter vector,
  as `defn` does, whose names say what the procedure needs from its host, none for a pure test, and
  records them as data on the definition it marks. `is` and `testing` are the library's; the
  `test.*` namespaces add only what rests on the runner's native interface. A test is identified by
  its namespace and its name; a run by its scenario and its test, each reported and reused on its
  own. A scenario namespace lives under `tests/modules/` of its project, private to it.
- **Test files**: a directory that has scenarios holds one `test.sexp`, discovered by that exact
  name: a project, or a directory of the root of the repository that is no layer. A test file
  needs no build file beside it. Its first form is `(ns test (:require …))`, a namespace that
  can never be required. The test command evaluates it, without capability and under explicit
  limits. `defscenario` binds a value of the test vocabulary to a definition that the host
  collects; nothing else declares. A scenario is no target, and `hlab-build` reads no test
  file. A request names scenarios by label, `NAME:SCENARIO`, `NAME` being the name of the
  directory, or names none (TEST-ADR-0001).
- **Scenarios**: a scenario states, as data and without default, the runner by label, its
  backend, a namespace, the tests of it that it holds by name, the environments by name with
  their contents, the deadlines, the limits and how it is asked. It never names a workspace
  path. A shared value is a definition referenced explicitly.
- **How a scenario is asked**: its field `:asked` has one of two values.
  - `:with-workspace`: it is of every request that names no label, and may be named. Its passes
    are kept and reused (TEST-ADR-0001).
  - `:by-name`: it is asked by its label alone, is run each time, and no pass of it is kept. A
    scenario states it when its verdict depends on what no key holds: the network, a program
    or a setting of the host, what the configuration hides. A review checks the choice.
- **Namespaces**: the test command resolves what a test file or a scenario loads with its own
  index of projects and its own resolver, under the allowance and the visibility of test files
  (HOMELAB-ADR-0010): `foundation/`, `system/`, and the layer of the scenario's project or lower.
- **Planning**: before any run of a request starts, the test command evaluates the test files of
  the labels, or every test file of the workspace when the request names none,
  loads each scenario namespace with the runner's native interface and no capability, asks
  `hlab-build` for every label, and refuses the request on the first of:
  - a refusal of the language, located at its form: a name that does not resolve, an operation
    that the native interface lacks included, or a call of a definition or of a native with a
    count of arguments that no arity accepts;
  - a parameter that names neither an environment of the scenario nor something the runner hands, or
    a `deftest` that no scenario of the project holds, located at the `deftest`;
  - a test that the namespace does not define, or a label that the engine refuses, located at
    the `defscenario`, with the engine's own diagnostic.
- **Backends**: a backend provides environments to the runner and is a project of its own,
  `test-backend-<name>`. A scenario names one. Each has one host capability (TEST-ADR-0001), which
  covers all that its runs need of the host, supervision included: its scenarios require it alone.
  - Every backend provides the same operations: start an environment from the contents that its
    scenario states, run in it a command given as an argument vector with an exact environment,
    read a file back, receive at a start a directory passed explicitly, and end it.
  - Conformance tests define these operations, and every backend passes them
    (SEXP-LANG-ADR-0002). A procedure sees them alone: it never names a backend.
  - Every start gives a new environment that shares no state with another. Everything a backend
    starts lives in the run's process namespace: no cleanup rests on it or on a `finally` block.
  - `process`, the first backend: a fresh directory, an empty environment and a private mount
    namespace in which the host paths (TEST-ADR-0001) show nothing and the rest of the host, its
    toolchains included, is read-only.
- **Contents**: an environment's files are artifacts placed at stated paths, or a root that
  `hlab-package` installs from a candidate of named packages. The test command runs it, named
  explicitly, as a process, to prepare the candidate while planning and to install it into the
  run directory; it contains no package manager. A candidate's platform is stated by the
  scenario. Its source revision is the word `workspace`, stated by the test command: it is
  prepared from the workspace as it is, which may be no revision, and is never delivered.
  - A scenario that makes a tool of the homelab work on a workspace may place three things of
    the request: a copy of its workspace, of the projects, of the entries of the root and of
    the fixtures that the content names, each by its name, whose files are inputs of the run;
    the toolchain declaration and the pins of that workspace; and the build configuration of
    the request, which locates the toolchains: its bytes are in the key of the run. It still
    names no path.
  - A fixture is an entry of `fixtures/` in the directory of the test file, by convention, as a
    scenario namespace is a file of `tests/modules/`: a scenario names those of its own test
    file alone. A copy holds what it names and no other file: no word means the whole workspace.
- **Toolchains**: until toolchains are packages, those of the host are part of what an
  environment has, as they are for the build engine and the package manager: a configuration
  locates them, no scenario declares them, and none is a host capability. An environment sees
  them where the host has them, and cannot change them.
  - They enter no key by themselves. A run that builds takes the toolchain declaration and the
    pins of its workspace, by a content of their own, so its key covers them, and the engine
    that it runs refuses a root that those pins do not vouch for: the identity of a toolchain
    is, as for a build action, what its installer vouches for. Where they lie is a convention
    that the test product holds until they are packages. The pins are no part of the seed
    (HOMELAB-ADR-0011): no scenario asked with the workspace copies the seed.
- **Runner**: what executes a scenario's test, the test program of its run. Its inputs are the
  normalized declaration, the files of the import closure as planning read them, and the
  contents; it resolves namespaces among those files alone. The key of the run therefore covers
  the closure's bytes, the runner's reference and, for a candidate, those of its package nodes.
- **Capabilities**: the native interface is one native namespace, without version
  (SEXP-LANG-ADR-0002); each operation takes a capability value. The runner hands a procedure
  what its parameters name: an environment of the scenario, a log, or a monotonic clock that
  reads no time beyond the deadline. Loading creates none; each is revoked when its resource ends.
- **Deadlines**: at the soft deadline the runner cancels the evaluation: operations in progress
  end, and `finally` blocks run within the grace period with their capabilities still valid. At
  the hard deadline, the soft one plus the grace, the supervisor ends the runner, so nothing
  more runs in the language. The run's deadline is the hard one.
- **Limits**, each stated: the processor time, memory and depth of the evaluation
  (SEXP-LANG-ADR-0001); a bound on the memory of the runner's process, above the language's; and
  for each operation that waits its own timeout, whose expiry is an ordinary error.
- **Classes**: pass when the procedure returns; failure when it ends on an uncaught error;
  timeout once the soft deadline is reached; infrastructure error when the runner ends otherwise
  (killed, out of memory, a limit exhausted) or an environment is lost beneath the procedure.
- **Report**: a result file in a versioned text format laid out in a format document, written
  as events happen, so that it holds what ran when the runner dies: the steps in the order they
  ran, the failure with its location and trace, and the events logged, those of the grace marked.

## Rejected alternatives

- A second `deftest` in `test.*`: two marks for one thing, and no namespace could refer both.
- An optional parameter vector: two shapes for one form, and a body whose first form is a vector
  would be read as parameters.
- `sexp-lang.test` moved to the test product: a host built only on the core must evaluate it.
- Requirements on each `deftest`: another backend would need each test declared again.
- An operation that one backend alone provides: its tests would run on that backend only.
- A backend inside `test-runner`: each later backend would grow the runner.
- A `deftest` that no scenario holds left alone: a test would be written and never run, silently.
- Scenarios declared in build files: `hlab-build` would know the test vocabulary.
- A test file that names tests by value: evaluating a declaration would load what runs.
- A dry run of the procedure against recording capabilities: its path depends on what runs.
- A list of the scenarios to ask, kept beside the test files: a scenario could be in no list.
- A fixture named by a path, or reached only as artifacts placed file by file: a scenario would
  name a workspace path, or a fixture tree would be one target for each of its directories.
- The whole workspace as an implied copy: what a checkout holds besides the sources would be
  an input, and any change would run every such scenario again.
- The directory of the seed copied for its pins: a seed is outside the test path, and an edit
  of one of its scripts would run every scenario that builds again.
- One field for how a scenario is asked and another for whether its pass is kept: a scenario by
  name whose pass is kept would be a hit on what no key holds.
- The build configuration out of the key: a pass would be a hit after a limit or a root changed.
- Operations handed as function values in a map: no name and no arity is known before the call.
- An environment laid out as the package lays it out: a second statement of the package file.
- Scenarios as OCaml programs: each is compiled, and a helper edit rebuilds every one.

## Consequences

- The language's analysis gains the arity check of direct calls, and every `deftest` a parameter
  vector, the library's included; a host that hands nothing refuses a test that asks for something.
- The engine and the package manager provide no native namespace of `test`: a declaration file
  of theirs that requires a namespace using the operations is refused before evaluation.
- The test command and the runner come from one revision: planning uses the command's interface.
  A workspace that changes that interface is tested by the `hlab-test` that it builds, installed
  first.
- With `process`, the host's kernel and file system are shared: paths are hidden, not absent.
- A pass of a run that built is reused while the copy of its workspace and its build
  configuration are unchanged: what a toolchain root holds beyond its pins is its installer's to
  keep, as for a build. A scenario runs again when a file that it copies changes, and fails on
  one that it reads without copying it.

## Open questions

- A `direct` backend, without isolation, for tests that need none: with its first use.
- How a scenario states the toolchains that it needs, and how they reach an environment: with
  toolchains as packages, when the test package states them at its installation.
- Networks between environments, snapshots and parallel runs: with their first scenario.

## Verification

- A request without a label asks every scenario `:with-workspace` and no other. A scenario
  `:by-name`, named twice, runs twice, and the index of passes holds no entry of it. A
  `defscenario` without `:asked` is refused, located.
- A request with a scenario that names an unknown target or an undefined test, a `deftest` that
  no scenario holds, a parameter that names nothing, an unknown operation or a call with a wrong
  count is refused, located; a listing shows that no run directory and no process was made.
- Edit a helper or a `test.*` macro: exactly the tests whose closure holds it run again, and no
  OCaml target is rebuilt. Rebuild the runner: every test runs again. Edit a test file without
  changing a declaration: nothing runs.
- A scenario of a `foundation/` project that loads a `system/` namespace is accepted; one whose
  closure holds a higher layer or a hidden namespace is refused. A build file that requires a
  namespace using the operations is refused before evaluation.
- The conformance tests pass on every backend. A host built only on the core evaluates the
  library's tests and refuses one with parameters.
- Two starts from one declaration do not see each other's writes; a directory given explicitly
  is seen. A command in a `process` environment finds the host paths empty.
- A scenario makes the installed engine build a copy of the workspace inside an environment,
  with the host's toolchains, and cannot write under a toolchain root. Change a pin of the
  workspace: its run is made again.
- Edit one fixture: every run whose inputs hold it is made again, by its name or by a copy that
  encloses it, and no other. A fixture that its directory lacks, and a copy that names
  nothing, are refused, located. A file beside what a copy names is not in its environment.
- Edit a script of the seed: no run of a scenario asked with the workspace is made again.
- Steps named out of alphabetical order are reported in the order they ran. Kill the runner or
  exhaust its memory at each operation in turn: an infrastructure error, with the events so far.
- A scenario cancelled at its soft deadline reports what its `finally` blocks logged within the
  grace; one whose `finally` outlasts the grace is ended at the hard deadline. Both are timeouts.
- The report matches known-answer vectors written without the product.
