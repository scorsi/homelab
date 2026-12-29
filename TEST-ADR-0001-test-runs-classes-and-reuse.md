---
id: TEST-ADR-0001
title: Test runs — contract, result classes and reuse
status: accepted
importance: architectural
owner: TEST
created: 2026-12-24
accepted: 2026-12-24
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0005, HOMELAB-ADR-0008, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0004, BUILD-ADR-0002, BUILD-ADR-0003, PACKAGE-ADR-0001, TEST-ADR-0002, HOMELAB-ADR-0011]
---

# TEST-ADR-0001 — Test runs: contract, result classes and reuse

## Context

- The test product runs system scenarios and asks the build engine for the artifacts they test
  (HOMELAB-ADR-0005). One planner sees the whole build graph and validates every build the same
  way (BUILD-ADR-0002, BUILD-ADR-0003); a second resolver of labels would drift from it.
- A product that is wrong, a run that broke, a deadline that passed and a host that cannot run
  the test are four different facts. A reader must tell them apart without reading logs.
- A run that did not pass must never be returned later as a result, yet what it wrote must stay
  readable. A test whose inputs did not change must not run again.
- Nothing of a run may outlive it, whatever ends it. Some runs need what not every host has,
  such as kernel namespaces or virtualisation. A required choice is never implied, and test
  executables are never installed (HOMELAB-ADR-0003).

## Decision

- **Product**: `test`, four projects in `system/`, in OCaml as test runners (HOMELAB-ADR-0005), with
  C only as stubs for the Linux calls that OCaml's library lacks, and no third-party package.
  `test-engine` is a library: what plans, runs, supervises, classifies and records test runs.
  `test-runner` is a library: the runner, which executes a scenario. `test-backend-process` is a
  library: the first backend (TEST-ADR-0002). `test-cli` assembles them into two executables, which
  the engine builds: the test command, installed as `hlab-test` (HOMELAB-ADR-0011), and the
  runner, which nothing installs. No project exists for the vocabulary alone.
- **Who runs tests**: the test command, and nothing else (HOMELAB-ADR-0011). It plans and runs
  test runs itself: scenarios, and the tests native to a language, whose executables the build
  engine compiles (BUILD-ADR-0003) and which state no class. The build engine knows no class, no
  host capability and no test file, and runs no test.
- **Request**: `hlab-test run --config FILE [LABEL...]`, started at the root of a workspace,
  which is the workspace that it tests, as it is, committed or not. Without a label it asks for
  every scenario that is asked with the workspace (TEST-ADR-0002); with labels, for those. It
  states no source revision.
- **Configuration**: one file, named by that one option and looked for nowhere. It states every
  choice of a host, each on a line: the `hlab-build` and the `hlab-package` to run, each with its
  configuration; the store, the action index, the index of passes and the scratch, all kept
  between requests; the work directory; the limits of planning; each host capability; each path
  to hide. A required line that is missing is an error: nothing has a default.
- **One resolution**: the test command contains no build engine and no rule backend. It runs
  the configured `hlab-build` as a process, once for each project whose tests are asked: the
  engine resolves the labels for the test file of that directory: with the exports and the
  visibility of its project when it is one, public exports alone otherwise, and the layers that
  HOMELAB-ADR-0010 allows a test file, builds what is missing and reports each artifact with its
  reference. The test product resolves no label and reads no source of a target. It never reads
  or writes the engine's action index and derives nothing from the engine's state: what it knows
  of a build is that report.
- **Projects of tests**: two names mark what exists for tests and is never installed.
  - `<product>-systemtest`, a project of the product, holds its system tests: a test file, the
    scenario namespaces and the fixtures, and no compiled code. It may require the product's
    `:product` exports. A test file in another project holds tests of that project alone.
  - `<product>-testkit`, a project of the product, holds compiled tooling built for tests, such
    as a tool that drives what is tested: one language, one main artifact, as soon as such a
    tool exists. It exports with a stated visibility, and a test requires it by label, like what
    it tests: the tests of another product may require a public one.
- **Test run**: one test program, run once.
  - In: the program, an executable artifact by reference; its argument vector; its runtime
    inputs, each an artifact by reference or bytes that the test command read; its exact
    environment; its deadline; the host capabilities it requires.
  - Out: one class, the program's two streams and the result files that the run declares.
- **Supervision**: each run has a run directory of its own, under the work directory of the
  configuration, in which the test command materializes the inputs from the store. A run reads
  nothing else of the request, and of the host what the host provides to every run, as its
  toolchains (TEST-ADR-0002): what the request gave it is what its key covers, and nothing is
  measured again.
  - The test command starts a supervisor, a child process of its own program and the first
    process of a process namespace. The supervisor starts the test program, ends it at the
    deadline and, when it ends for any reason, ends every process left in the namespace.
  - Processes and their mounts live in that namespace; files live under the run directory only.
    When the supervisor is killed, the kernel ends the namespace.
  - The test command removes the run directory once the supervisor has ended, however it ended.
    A killed command leaves it; the next one on that work directory removes it first.
- **Classes**, exactly one for a run:

  | Class | Meaning |
  |---|---|
  | pass | The run reached its verdict, and what it tested holds. |
  | failure | The run reached its verdict, and what it tested does not hold. |
  | infrastructure error | The run broke before a verdict: nothing is known of what it tested. |
  | timeout | A deadline ended the run. |
  | unavailable | A host capability that the run requires is stated absent; nothing started. |

- **Result statement**: a result file in which a test program states its own class, in a
  versioned text format laid out in a format document. A kind of test program states one or not.
  With one, a missing or malformed statement, or one that disagrees with how the program ended,
  is an infrastructure error. Without one, exit status 0 is a pass and any other end a failure.
- **Reuse**: only a pass is recorded, and a request runs what no kept pass covers. The key of a
  run is a hash of a canonical encoding of everything it takes in: the names, executable flags and
  references of the artifacts, the bytes of the other inputs, the arguments, the environment and
  the deadline. It holds no path of the request, no time and no revision: a pass recorded on a
  workspace with uncommitted changes is a hit wherever a run takes in the same bytes.
  - A build configuration of the host that a run is given (TEST-ADR-0002) is among those bytes:
    such a pass is of the hosts that have that configuration.
  - A run of a scenario that is asked by name only (TEST-ADR-0002) is made each time: no pass of
    it is looked up, and none is recorded.
  - The streams and result files of a pass are blobs of the configured store instance, the one
    the artifacts are read from, written through the store's own library
    (CONTENT-ADDRESSED-STORE-ADR-0004).
  - The record that a key passed is an entry of an evictable index that the test product owns,
    in the configured directory; it holds those references. A hit needs the entry and
    its blobs: anything missing is a miss, corruption is an error, never a miss.
  - A run of any other class records nothing and fails the request; its streams and result
    files go to the output directory of the request, where those of a pass are restored.
- **Host capabilities**: a capability is a name for something that the host must provide for a
  run to happen; the project that needs it defines the name. The test command's configuration
  states each one present or absent, and nothing probes. A required one left unstated is a
  configuration error. A scenario requires one, that of its backend (TEST-ADR-0002).
  - On a miss, one stated absent makes the run unavailable: the diagnostic names it and nothing
    is materialized or started. One stated present that the host lacks is an infrastructure
    error of the run that finds out.
  - A statement enters no key, and a recorded pass is reused whatever is stated: it says where
    a run can happen, not what it showed.
- **Host paths**: what is tested must not see the paths of the request (workspace, store,
  indexes, work directories) nor those that the configuration states. They enter no key: a scenario whose verdict depends on
  what is hidden is asked by name only.

## Rejected alternatives

- Scenarios as actions of the build engine: the executor would learn classes, host capabilities
  and results that are no outputs, and its seed would carry a rule that builds nothing.
- The test command linking the engine or resolving labels itself: one executable would contain
  another product, or visibility would be checked twice.
- Reading the engine's action index to know what changed: a format and a state the engine owns.
- A key on labels or on the engine's action keys: a rebuild to identical bytes would rerun tests.
- A store instance of its own for results: a second instance to create, protect and collect.
- A store node as the record of a pass: lookup is by key, and the record must stay evictable.
- Recording a run that did not pass: a broken host would be remembered as a result.
- A configuration found at a fixed place of the workspace: an implied place is a default, and the
  file holds the paths of one host, which a repository shared by hosts and worktrees cannot.
- A source revision stated by the request: a workspace with changes has none, and no key holds it.
- A new index of passes for each request: nothing is ever reused.
- Probing the host for a capability: the same request would do different things silently.
- An absent capability that skips the run and lets the request succeed: it passes without its test.
- An absent capability that refuses a recorded pass: the pass was shown on the same inputs.
- The supervisor in the command's process: nothing would outlive it to classify and clean up.
- A test tool in the project of the library it drives: a library project would export a binary.
- System tests in a project that they exercise: a test of a whole product has no such project.
- A testkit for its own product alone: what drives a library also serves the tests of its users.

## Consequences

- `hlab-build` gains neither a rule nor a format, and its seed lists nothing new.
- Losing the index of passes costs runs, not correctness; nothing collects its blobs yet.
- A pass is trusted on its key: a tool of the request that was wrong leaves passes that are wrong.
  A request on a new index of passes, store and action index is what a doubt asks for.
- A test that passes one time in two runs again until it passes; once recorded, that is hidden.
- The index of projects and the namespace resolver exist a third time, from the same documents.

## Open questions

- How a request names a test native to a language, and one command line over the three products:
  with the milestone that moves those runs to the test command.
- An index of passes shared between hosts; one index of projects for the hosts that do not link
  the engine: each with its need.

## Verification

- A known-bad corpus yields each class, read by scenarios that the installed `hlab-test` runs on
  the test command that the workspace builds.
- Ask twice with nothing changed: the second request starts no test program. Change one input of
  one run: that run alone is made again. Change a line of a build configuration: the runs that
  are given it are made again, and no other. Omit a line of the configuration: an error.
- Fail a run, then ask again with unchanged inputs: it runs again. Pass it, then ask again: a
  hit, with no process started. Remove a blob of the pass: a miss. Corrupt the entry: an error.
  Rebuild an artifact to identical bytes: a hit. Change one byte of an input: that run alone.
- The test command reads the engine's index in no case, traced by its system calls; the engine
  builds a workspace identically with and without its test files.
- State a required capability absent: nothing starts, the request fails naming it and nothing is
  recorded; present: the run executes; unstated: a configuration error. No key changes.
- At each step of a run in turn, kill the test program, kill the supervisor and fail each system
  call of setup and teardown: an independent listing finds no process, namespace or mount of
  the run, and the run directory is gone. Kill the test command: the next command removes it.
- Keys and result statements match known-answer vectors written without the test product.
