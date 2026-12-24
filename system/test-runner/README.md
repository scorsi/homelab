# test-runner

Executes one test of a scenario: a procedure of the common language, with the capabilities it
asks for, in environments that a backend provides.

The project is a library of the product `test` (TEST-ADR-0001, TEST-ADR-0002);
[`test-cli`](../test-cli) assembles it, with the backends, into the runner: a [test
program](../test-engine/docs/runs.md) of [`test-engine`](../test-engine/README.md), which
supervises it. It also holds the `test.*` namespaces, under `modules/`, and the contract that
every backend implements. Nothing is implemented yet, and the project has no build file: its
targets come with its first source.

- [`docs/runner.md`](docs/runner.md): the runner as a test program, its inputs, its sequence,
  what a test is handed, deadlines, limits, the classes it states, and the checks that the tests
  make.
- [`docs/native-interface.md`](docs/native-interface.md): `test.native`, the capabilities and
  each operation.
- [`docs/library.md`](docs/library.md): `test.scenario`, what a scenario namespace requires.
- [`docs/backends.md`](docs/backends.md): the contract of a backend and the conformance tests.
- [`docs/formats.md`](docs/formats.md): the declaration of a run, the host paths, the report
  and the stream files, with their known-answer vectors.

| Module | Role |
|---|---|
| [`Test_backend`](src/test_backend.mli) | The contract of a backend. |
| [`Test_declaration`](src/test_declaration.mli) | The declaration of a run and the host paths: readers and writers. |
| [`Test_report`](src/test_report.mli) | The report: its events, their encoding, a writer and a reader. |
| [`Test_native`](src/test_native.mli) | `test.native` and the capabilities of a run. |
| [`Test_runner`](src/test_runner.mli) | The program. |

The library depends on [`sexp-lang`](../../foundation/sexp-lang/README.md), on
[`test-engine`](../test-engine/README.md), for the result statement and its Linux calls, and on
the `unix` library of the OCaml distribution. It depends on no backend and on no store.
