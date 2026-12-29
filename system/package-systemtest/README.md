# package-systemtest

The system tests of the package product: scenarios that run `hlab-package` in environments,
on stores that a test made.

The project is the system-test project of the product `package` (TEST-ADR-0001, "Projects of
tests"). It holds a test file, scenario namespaces and fixtures, and no compiled code. Its
scenarios took the place of the acceptance script of `hlab-package`, which [is
removed](docs/cases.md#removed-shell-checks).

## What the project holds

| Path | Is |
|---|---|
| `build.sexp` | The build file: the project is of the product `package`, and each set of fixtures is a `files` target. |
| `test.sexp` | The [test file](../test-engine/docs/test-files.md): one `defscenario` for each scenario. |
| `tests/modules/cases.sexp` | The namespace `package.cases`, which every scenario uses. |
| `tests/modules/case/NAME.sexp` | The namespace `package.case.NAME` of the scenario `NAME`. |
| `fixtures/…` | The files that the scenarios place in their environments. |

- **A command of a scenario is an argument vector**, of `hlab-package`, of a tool, or of the
  store's test tool, and never a line of `/bin/sh`: [the
  box](../test-testkit/docs/box.md) does what a shell would be asked for.
- **A scenario states how it is asked**, in its `:asked`: with the workspace, or by its name
  alone ([test files](../test-engine/docs/test-files.md)). No list names it.
- [`docs/cases.md`](docs/cases.md) has the environment that the scenarios share, the
  namespace `package.cases`, and the scenarios, group by group.
