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
   store's test tool. Its injection matrices are never skipped there.

What changes in the lists of the script, by its own rules:

| List | Change |
|---|---|
| `observed_processes`, the archives that launch two processes | Each library of the product that has C stubs is one more: `test-engine:library`, `test-backend-process:library`, and `test-runner:library` if it has stubs. |
| `expected_convention_changes`, `ocaml-library-convention` | The libraries of the product that use `library-fields` are `declared`; every target of the product that links one is `affected`. |
| `expected_historical_affected`, the two header edits | `test-engine:library` links the store's binding: it, the targets that link it and the two executables of `test-cli` are `affected`. |
| the generations, `--product build` | `build-systemtest` is of the product `build`: its `files` targets are requested, execute no action and restore their files, so the lists of executed actions do not change and the compared outputs gain those files. |
| the edits | An edit that the script makes to a source of the engine or of the store reruns no test of the `test` product, which the edits do not request. |

The script's count of `PASS` lines grows by three.
