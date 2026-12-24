# test-engine

Plans, runs, supervises, classifies and records test runs.

The project is the library of the product `test` (TEST-ADR-0001, TEST-ADR-0002), with its
tests and the vocabulary of test files. Two parts are specified here. The first, supervised
runs, is implemented. Of the second, what stands between a request and a run, the index of
projects, test files, keys, the index of passes and the reader of the engine's report are
implemented; planning and the request are specified, and their two interfaces have no
implementation yet.

The first part knows nothing of the common language nor of the store: a test program run once
under supervision, the class of that run, and the directory it runs in. The scenario runner is
one such program.

- [`docs/runs.md`](docs/runs.md): the work directory and its lock, the run directory, the test
  run, the processes and each step of a run, the deadline, the memory bound, classification,
  the result, removal, what a failure leaves, and the checks that the tests make.
- [`docs/formats.md`](docs/formats.md): the result statement, with its known-answer vectors,
  the supervision record and the outcome record.

| Module | Role |
|---|---|
| [`Test_statement`](src/test_statement.mli) | The result statement: its value, its reader and its writer. |
| [`Test_linux`](src/test_linux.mli) | The Linux calls that OCaml's library lacks, as C stubs. |
| [`Test_work`](src/test_work.mli) | The work directory, its lock, the run directory and its removal. |
| [`Test_run`](src/test_run.mli) | The test run, its supervision, its classification and its result. |

This part depends on the `unix` library of the OCaml distribution and on no other project: not
on [`sexp-lang`](../../foundation/sexp-lang/README.md), and not on the
[content-addressed store](../../foundation/content-addressed-store/README.md), whose objects
the caller of a run places in the run directory itself. It needs Linux 5.9 or later, for
`close_range`, with user namespaces open to unprivileged users.

## From a request to its runs

The second part is what stands between a request and a supervised run: it knows the common
language, the store, `hlab-build` and `hlab-package`. The command that uses it is
[`test-cli`](../test-cli/README.md).

- [`docs/test-files.md`](docs/test-files.md): the index of projects and the resolver, each
  written whole with its refusals, the test file and its host, `defscenario`, every field of a
  scenario with its checks, the diagnostics, and what a scenario becomes for each of its tests.
- [`docs/planning.md`](docs/planning.md): the steps of planning and their refusals, the loading
  of a scenario namespace, the requests to `hlab-build` and to `hlab-package`, and the
  materialization of what a run takes in.
- [`docs/reuse.md`](docs/reuse.md): the key of a run and the index of passes, with their
  formats, every call of a creation and of a publication, what a killed command leaves, and
  their known-answer vectors.

| Module | Role | State |
|---|---|---|
| [`Test_projects`](src/test_projects.mli) | The index of projects, the resolver and the diagnostics. | implemented |
| [`Test_file`](src/test_file.mli) | The host of test files, the checks of a scenario and its value. | implemented |
| [`Test_artifact_report`](src/test_artifact_report.mli) | The reader of the report of `hlab-build artifacts`. | implemented |
| [`Test_key`](src/test_key.mli) | The canonical encoding of a run and its key. | implemented |
| [`Test_passes`](src/test_passes.mli) | The index of passes: lookup, publication, restoration. | implemented |
| [`Test_plan`](src/test_plan.mli) | Planning and materialization. | interface only |
| [`Test_request`](src/test_request.mli) | A request from end to end. | interface only |

The implementations are those of the first reading of these documents: where a correction of
the documents came after them, the documents are the reference.

The vocabulary is one namespace, `test.core`, in `modules/core.sexp`: the macro `defscenario`.

This part depends on [`sexp-lang`](../../foundation/sexp-lang/README.md) and on the OCaml
binding of the [content-addressed store](../../foundation/content-addressed-store/README.md),
which the library of the project links. It links nothing of the build engine, of the package
manager or of the runner: what it must know of the runner is [given to
it](docs/planning.md#the-runners-side).
