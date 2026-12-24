# Verification

What checks the test product from outside it (HOMELAB-ADR-0008): the acceptance suite of the
command, with its known-bad corpus, and the step of the handoff replay. The checks themselves
are listed where each part is specified:
[runs](../../test-engine/docs/runs.md#checks),
[test files](../../test-engine/docs/test-files.md#checks),
[planning](../../test-engine/docs/planning.md#checks),
[reuse](../../test-engine/docs/reuse.md#checks),
[the runner](../../test-runner/docs/runner.md#checks),
[the `process` backend](../../test-backend-process/docs/process.md#checks) and
[the command](cli.md#checks).

## The acceptance suite

`tests/acceptance/run.sh`, a shell script that drives the command line and nothing else of the
product, as the suites of [`hlab-build`](../../build-cli/tests/acceptance/README.md) and of
`hlab-package` do.

```
run.sh HLAB-BUILD HLAB-PACKAGE TEST-COMMAND TOOLCHAINS CAS-TEST-TOOL WORK
```

- `HLAB-BUILD`, `HLAB-PACKAGE` and `TEST-COMMAND` are restored executables; `TOOLCHAINS` is the
  directory of the pinned toolchains, which the configurations name and the test configuration
  hides; `CAS-TEST-TOOL` is the store's test tool, to create a store and to hash; `WORK` is a
  directory for everything the suite writes.
- It archives `HEAD` into a workspace, as the other suites do, and adds its fixture projects to
  copies of it. A fixture project is a directory of `tests/acceptance/fixtures/`, whose build
  file and test file are kept under other names, since a file named `build.sexp` marks a project
  wherever it lies.
- It reads the class of a run from the line of the command, and nothing of the product decides
  whether a case passes: the listing of processes, the reading of statements and of reports, and
  the comparison of output directories are the script's own.

## The known-bad corpus

One fixture project, `corpus-systemtest` of a product `corpus`, whose scenarios each end in one
class. The harness asks for each and checks the line of the command, the statement and the last
event of the report.

| Scenario | What its test does | Line | Statement | Report ends with |
|---|---|---|---|---|
| `passes` | returns | `pass` | `pass` | `end pass` |
| `failing-assertion` | `(is (= 1 2))` | `failure` | `failure`, with the message of the assertion | `end failure` |
| `uncaught-error` | raises an error of another category, with a cause | `failure` | `failure` | `end failure` |
| `exceeded-deadline` | computes without end, with a `finally` that logs | `timeout` | `timeout` | `end timeout`, after `soft-deadline` and the log |
| `outlasted-grace` | computes without end, with a `finally` that sleeps past the grace | `timeout` | none | no `end`: the report is unfinished |
| `crashed-environment` | runs a command that sleeps; the harness kills the helper of that command, which it finds from the supervision record | `infrastructure-error` | `infrastructure-error` | `end infrastructure-error`, after `lost` |
| `killed-runner` | runs a command that sleeps; the harness kills the runner | `infrastructure-error` | none | no `end` |
| `refused-capability` | anything; the configuration states `unprivileged-namespaces` absent | `unavailable`, with the capability | no file | no file |

- **A crashed environment** is an environment that the backend reports
  [lost](../../test-runner/docs/backends.md#failures): with `process`, a command whose helper
  or first process was killed from outside. Nothing that a scenario runs can cause it.
- **A refused capability** is the host capability of the backend, stated absent: the class
  `unavailable`. A procedure that uses a capability value that was revoked gets an ordinary
  error, and is a failure like another.
- Each run of the corpus but `passes` leaves the index of passes as it was.

## The handoff replay

`bootstrap/tests/handoff-replay.sh` gains, after the acceptance of `hlab-package`, what it has
for the package product, with the restored engine 1 and the restored `hlab-package`:

1. **Build the `test` product**: `run_build --product test`, on the store and the index of the
   package stage, which hold what `test-engine` links. Every target of `test-engine`,
   `test-runner`, `test-backend-process` and `test-cli` is built and every unit suite run; the
   expected runs are the test targets of their build files, written as the script writes those
   of `package-manager`.
2. **A second build of the product executes nothing** and restores the same files.
3. **Run the acceptance suite** of this document, from the verification checkout, with the
   engine, `hlab-package`, the `test-command` that step 1 restored, the toolchains and the
   store's test tool. It has no injection matrix: those are the suites of step 4.
4. **Run the external suites of the product**, each from the verification checkout, in the
   order of the table below. None is skipped: a suite that cannot run fails the replay.

**A green replay shows the fault matrices of the product**: that nothing is left behind a run
and that a kill at any point is survived (criteria 9 and 10 of the milestone M0007) rest on
these suites, and nothing else runs them again when the code changes.

| Suite, under `system/` | Arguments | Shows |
|---|---|---|
| `test-engine/tests/supervision/run.sh` | `ENGINE CONFIG WORK` | a failure and a kill at each call of a run |
| `test-engine/tests/passes/run.sh` | `ENGINE CONFIG TOOL WORK` | the same for the index of passes; its modes and its mounts |
| `test-engine/tests/fixtures/check-project-io.sh` | `PROJECTS SCRATCH` | the reading of the workspace under failed calls |
| `test-engine/tests/fixtures/check-project-mount.sh` | `PROJECTS SCRATCH` | a mount under a `modules/` directory |
| `test-engine/tests/fixtures/request/trace.sh` | `REQUEST FIXTURES SCRATCH` | the removal and the lock of a request under failed calls |
| `test-engine/tests/fixtures/plan/candidate-read.sh` | `PLAN PROJECT SCRATCH` | a failed read of the package manager's output |
| `test-runner/tests/fixtures/runner-external.sh` | `ENGINE CONFIG WORK` | the runner when it cannot report, and its signals |
| `test-backend-process/tests/isolation/run.sh` | `ENGINE CONFIG WORK` | what a command sees, and a failure at each call of the backend |

- `ENGINE` is the restored engine 1 and `CONFIG` the build configuration of the replay, the
  one that `run_build` gives; `TOOL` is the restored test tool of the store. The four suites
  that take them archive `HEAD` of the checkout and build what they trace, on a store and an
  index of their own under `WORK`.
- `PROJECTS`, `REQUEST` and `PLAN` are the executables that step 1 restored for the targets
  `test-engine:projects`, `test-engine:request` and `test-engine:plan`, whose rule [exports
  the test executable](../../build-engine/docs/rules.md#ocaml-archives-links-and-tests) under
  the name `test`: `OUT/test-engine/TARGET/test`.
- `FIXTURES` is `system/test-engine/tests/fixtures` and `PROJECT` is `system/test-engine`, both
  of the verification checkout.
- `WORK` is, for each suite, a path of its own at which nothing exists: the suite creates it,
  and `isolation/run.sh` refuses one that exists. `SCRATCH` is an existing directory in which
  the suite makes its own. All lie under the work directory of the replay, and every path is
  absolute.
- A suite passes when it exits with status 0; the replay keeps its output in a log, as it does
  for the acceptance suites.

**What these suites need of the host**, which the replay checks with its other prerequisites,
before anything is built:

| Need | Checked by |
|---|---|
| `strace`, `perl`, `timeout`, `unshare`, `mount`, `umount`, `flock`, on x86-64 Linux | their presence, and `uname -m` |
| unprivileged user, process and IPC namespaces | `unshare -Urpfi true` |
| an unprivileged private mount namespace | `unshare -Urm --propagation private true` |
| `strace` that follows a child into such namespaces, and injects failures | `strace -qq -e trace=unshare unshare -Urpfi true` |

These are the checks that `supervision/run.sh` makes for itself; the capability of the host
that the `process` backend needs is the first two.

What changes in the lists of the script, by its own rules:

| List | Change |
|---|---|
| `observed_processes`, the archives that launch two processes | Each library of the product that has C stubs is one more: `test-engine:library`, `test-backend-process:library`, and `test-runner:library` if it has stubs. |
| `expected_convention_changes`, `ocaml-library-convention` | The libraries of the product that use `library-fields` are `declared`; every target of the product that links one is `affected`. |
| `expected_historical_affected`, the two header edits | `test-engine:library` links the store's binding: it, the targets that link it and the two executables of `test-cli` are `affected`. |
| the generations, `--product build` | `build-systemtest` is of the product `build`: its `files` targets are requested, execute no action and restore their files, so the lists of executed actions do not change and the compared outputs gain those files. |
| the edits | An edit that the script makes to a source of the engine or of the store reruns no test of the `test` product, which the edits do not request. |

The script's count of `PASS` lines grows by eleven: one for each of steps 1 to 3, and one for
each suite of step 4, which names it.
