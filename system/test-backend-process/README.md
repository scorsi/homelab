# test-backend-process

Provides environments that are directories of a run, whose commands are processes of the host in
namespaces of their own.

The project is the `process` backend of the product `test` (TEST-ADR-0002): a library that
implements the [contract of a backend](../test-runner/docs/backends.md) of
[`test-runner`](../test-runner/README.md), which [`test-cli`](../test-cli) links into the
runner. Nothing is implemented yet, and the project has no build file: its targets come with its
first source.

- [`docs/process.md`](docs/process.md): the host capability, how an environment is started, what
  a command gets and sees, how host paths are hidden, and the checks that the tests make.

| Module | Role |
|---|---|
| [`Test_backend_process`](src/test_backend_process.mli) | The backend. |
| [`Test_process_linux`](src/test_process_linux.mli) | The Linux calls of its mount namespaces, as C stubs. |

The library depends on [`test-runner`](../test-runner/README.md), for the contract, on
[`test-engine`](../test-engine/README.md), for its Linux calls, and on the `unix` library of the
OCaml distribution. It needs Linux 5.12 or later, for `mount_setattr`, with user namespaces open
to unprivileged users.
