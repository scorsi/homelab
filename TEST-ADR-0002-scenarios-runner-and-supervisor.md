---
id: TEST-ADR-0002
title: Scenarios, their runner and its supervisor
status: proposed
importance: architectural
owner: TEST
created: 2026-12-24
accepted:
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0010, SEXP-LANG-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0001, BUILD-ADR-0002, BUILD-ADR-0003, TEST-ADR-0001]
---

# TEST-ADR-0002 — Scenarios, their runner and its supervisor

## Context

- System scenarios are written in the common language; each run is a cached build action
  (HOMELAB-ADR-0005) that follows the test-run contract (TEST-ADR-0001).
- The language has no effect but through capability values that a host hands as arguments. A
  cancellation runs `finally` blocks within a grace period; an exhausted limit may end the
  process, so no cleanup of external resources may depend on the language (SEXP-LANG-ADR-0001).
- Namespaces loaded while a scenario runs are run-time dependencies, checked under the dependency
  rule of the project that runs it (HOMELAB-ADR-0010). A run's key must cover them, and a library
  edit must rerun what loads it without rebuilding a host (SEXP-LANG-ADR-0002).
- A mistake in a scenario must be found before anything that it would start exists. The same
  procedure must later run unchanged in other kinds of environments: a root file system, a
  virtual machine.
- Test executables are never installed (HOMELAB-ADR-0003). A required choice is never implied.

## Decision

- **Product**: `test`, in `system/`, in OCaml as a test runner (HOMELAB-ADR-0005), with C only
  as stubs for the Linux calls that OCaml's library lacks, and no third-party package.
  - `test-runner`, a library: the host of the language. It holds the native interface, the
    `test.*` namespaces under its `modules/` (HOMELAB-ADR-0003), the checks made before a run and
    the execution of a procedure.
  - `test-supervisor`, a library that knows nothing of the language: it owns every resource of a
    run, enforces its deadlines, tears it down and writes its result statement and its report.
  - `test-environment-process`, a library: the process environment, behind the interface that
    the supervisor gives to kinds of environments. Each later kind is a project of its own.
  - `test-cli` assembles them into one executable, the scenario runner. The engine builds it;
    nothing installs it, and it bears no `hlab-` name.
  - No project exists for the vocabulary alone.
- **Tests**: a test is identified by its namespace and the name of its `deftest`. `deftest`
  marks a definition whose value is the procedure, a function, and records on it, as data, the
  names of the environments that the procedure binds. A scenario namespace lives under
  `tests/modules/` of the project that runs it and is private to it; what several projects share
  lives under `modules/`, with a visibility.
- **Requirements are declarations**: a `scenario` target states, as data and without default,
  the runner by label, the namespace, the tests it runs by name, the environments by name (each
  with its kind and its files, taken from outputs of targets by label or from sources of the
  package), the host capabilities, the deadlines and the limits. A shared value is referenced
  (BUILD-ADR-0001). The same procedure runs in another kind of environment through another target.
- **Rule**: `scenario` is a rule backend of the `build` product, in a rules project of its own
  (BUILD-ADR-0001); it depends on no project of `test` and consumes the runner as an executable
  output. It emits one test run for each named test, so each is reported and reused on its own.
  A run exports its result statement, its report, the scenario's log and the streams of each
  declared environment.
- **Import closure**: the engine resolves the static import closure of the scenario namespace
  with its resolver, under the layer and visibility rules of the target's project as a run-time
  dependency (HOMELAB-ADR-0010), and mounts those files as inputs of each run. The runner
  resolves namespaces among these inputs alone, so nothing it loads escapes the key.
- **Before anything starts**: the runner loads the namespace and refuses the run, located, when
  a named test is not defined, when a procedure binds an environment that the target does not
  declare, when an environment needs a host capability that the target does not state, or when
  the language's analysis refuses a form. Analysis refuses a name that does not resolve, an
  operation that the native interface lacks included, and a call of a definition or of a native
  with a count of arguments that no arity accepts. An unknown target is refused by the engine
  when it resolves the graph.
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
  the host paths of the run (TEST-ADR-0001) show nothing.
- **Supervisor**: the engine starts the supervisor, which starts the interpreter as a child
  process of the same executable: one program, whose channel is no interface between programs
  (HOMELAB-ADR-0005).
  - The supervisor is the first process of a process namespace that holds the interpreter and
    everything that the environments start. Mounts live in namespaces of those processes;
    files live under the action directory only.
  - When the interpreter ends for any reason, the supervisor ends every environment and writes
    the result. When the supervisor ends, the kernel ends every process of its namespace, their
    mounts with them, and the engine removes the action directory.
- **Deadlines**: at the soft deadline the supervisor asks the interpreter to cancel: operations
  in progress end, and `finally` blocks run within the grace period with their capabilities
  still valid. At the hard deadline, the soft one plus the grace, the interpreter is ended and
  nothing more runs in the language. The run's deadline (TEST-ADR-0001) is the hard one plus a
  stated allowance for teardown.
- **Limits**, each stated and distinct: the processor time, memory and depth of the evaluation
  (SEXP-LANG-ADR-0001); a bound on the interpreter's process memory, above the language's; the
  soft deadline, the grace and the teardown allowance; and, for each operation that waits, its
  own timeout, an argument cut to the time that remains. An expired operation timeout is an
  ordinary error.
- **Classes**: pass when the procedure returns. Failure when the run is refused before it starts
  or the procedure ends on an uncaught error. Timeout once the soft deadline is reached.
  Infrastructure error when the interpreter ends otherwise (killed, out of memory, a limit
  exhausted) or when an environment is lost beneath the procedure.
- **Report**: a versioned text format laid out in a format document. It holds the test, its
  class, the steps in the order they ran, the failure with its location and its trace, and the
  events logged, those of the grace period marked.

## Rejected alternatives

- Requirements attached to each test in its namespace: the engine would evaluate scenario code to
  find its edges, and a procedure could not be bound to another kind of environment.
- Build files that require scenario namespaces to read requirements: the engine would have to
  provide the runner's native namespace.
- A dry run of the procedure against recording capabilities: its path depends on what commands
  return.
- Operations handed as function values in a map: no name and no arity is known before the call.
- The supervisor in the interpreter's process: it dies with what it must clean up after.
- The supervisor as a separate program: a protocol between two artifacts never deployed apart.
- The process environment in the supervisor's project: each later kind would grow the code that
  teardown rests on.
- Cleanup in `finally` blocks: it rests on a process that an exhausted limit may have ended.
- Control groups to own processes and bound memory: not every host delegates them.
- One run for all the tests of a target: no test could be reused or reported on its own.
- The rule in the `test` product: the build command line would link another product.
- A target that lists the files of its closure: a second statement of what the imports say.
- Scenarios as OCaml programs: each is compiled, and a helper edit rebuilds every one.

## Consequences

- The engine gains inputs that are the import closure of a namespace, for runs and for graph
  summaries, and the `scenario` backend; the bootstrap seed lists that backend.
- The language's analysis gains the arity check of direct calls; a call through a value is still
  checked when it runs.
- A project of `foundation/` holds no scenario: the runner and the `test.*` namespaces are in
  `system/`.
- Every scenario needs unprivileged user, process and mount namespaces, a host capability.
- The process environment shares the host's kernel and file system: paths are hidden, not absent.

## Open questions

- How a scenario requires an installed candidate rather than outputs of targets: with the root
  file system environment.
- Networks between environments, snapshots and parallel runs: with the first scenario that needs
  them.

## Verification

- A scenario that names an undefined test, binds an undeclared environment, uses an unknown
  operation or calls one with a wrong count is refused, located, and an independent listing shows
  that no environment started.
- Edit a helper or a `test.*` macro: exactly the tests whose closure holds it run again, and no
  OCaml target is rebuilt. Rebuild the runner: every test runs again.
- A scenario that requires a namespace of a higher layer or one hidden from its project is
  refused by the engine.
- Two starts from one declaration do not see each other's writes; a directory given explicitly
  is seen. A command in a process environment finds the host paths of the run empty.
- Steps named out of alphabetical order are reported in the order they ran.
- At each operation in turn, kill the interpreter, exhaust its memory, fail each system call of
  setup and teardown, and kill the supervisor: an independent listing finds no process,
  namespace or mount of the run, and no file outside the action directory. Each is an
  infrastructure error.
- A scenario cancelled at its soft deadline reports what its `finally` blocks logged within the
  grace; one whose `finally` outlasts the grace is ended at the hard deadline. Both are timeouts.
- The report matches known-answer vectors, and a harness that does not link the product reads it.
