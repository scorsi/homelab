# test-engine

Plans, runs, supervises, classifies and records test runs.

The project is the library of the product `test` (TEST-ADR-0001, TEST-ADR-0002). So far it
specifies one part, which knows nothing of the common language nor of the store: a test program
run once under supervision, the class of that run, and the directory it runs in. The scenario
runner is one such program. Nothing is implemented yet, and the project has no build file: its
targets come with its first source.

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
