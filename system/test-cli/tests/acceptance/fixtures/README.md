# Fixtures of the test command acceptance

Read by [`checks acceptance`](../../../../test-testkit/docs/checks.md#acceptance) from the
workspace that it is given. They are data of the suite, not tests of their own.

| File | Is |
|---|---|
| `corpus-systemtest/` | A project of a product `corpus`, in the common language. The suite copies it into the workspace of each case. It holds the [known-bad corpus](../../../docs/verification.md#the-known-bad-corpus) and the scenarios that the other cases ask for. |
| `synthetic-runner` | A program of `/bin/sh` that the case `output-copy` puts in the place of the runner: an oversized statement, two streams, a declared report and an unlisted file. |

`build.fixture`, `test.fixture` and `package.fixture` of the project are renamed to `*.sexp`
in the disposable workspace: a file named `build.sexp` marks a project wherever it lies.
