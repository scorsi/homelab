# build-systemtest

The system tests of the build product: scenarios that run what the product builds and installs,
in environments that hide the checkout, the toolchains and the stores.

The project is the system-test project of the product `build` (TEST-ADR-0001, "Projects of
tests"). It holds a test file, scenario namespaces and fixtures, and no compiled code. Nothing
is written yet: this document says what the project holds and what each scenario must show, for
whoever writes them from the specifications of the test product.

## What the project holds

| Path | Is |
|---|---|
| `build.sexp` | The build file: the project is of the product `build`, and each set of fixtures is a `files` target. |
| `test.sexp` | The [test file](../test-engine/docs/test-files.md): one `defscenario` for each scenario below. |
| `tests/modules/…` | The scenario namespaces, `build.…`, private to the project. |
| `fixtures/…` | The files that the scenarios place in their environments. |

- A scenario reaches a fixture as an artifact of a `files` target, placed by a
  [content](../test-engine/docs/test-files.md#contents) of its environment: a file content gives
  it the name it has there, a directory content places every file of a target under one
  directory.
- **A fixture cannot be named `build.sexp`, `package.sexp` or `test.sexp`**: a file of that name
  marks a project, or is read as one of its files. The build files of a fixture workspace are
  kept under other names and placed under theirs by file contents.
- The `files` rule exports each file under its base name, which must differ within a target:
  the files of one directory of a fixture are one target, and a fixture tree is one target for
  each of its directories.
- The `files` rule accepts today the one kind `c-header`. **The fixtures need a kind of their
  own**, `:kind :data`: an artifact that is a plain file, with no ABI. Until the rule has it, a
  fixture would have to be declared a C header.
- The scenarios name the runner `test-cli:runner`, the backend `process`, and their limits and
  deadlines explicitly; values that several share are definitions of the test file.
- A command needs absolute paths where `hlab-build` asks for them. A procedure knows no path of
  the host: it runs `/bin/sh` with a command that uses `$PWD`, which the shell sets to the
  working directory of the command, the root of its environment.

## The scenarios

### `installed-evaluates`

Milestone M0007, criterion 2. One environment, `host`, whose contents are:

| Content | From |
|---|---|
| a root at `installed` | the candidate of the package `build-cli:hlab-build`, for the platform of the toolchain |
| a directory at `built` | the target `build-cli:hlab-build`: the engine as it is built, not installed |
| a fixture workspace at `workspace`, and a configuration of the engine at `config` | `files` targets of this project, and of `sexp-lang` and `build-engine` for the modules that a build file needs |

The test runs the installed engine, then the built one, each with `evaluate` on the fixture
workspace, each writing its bundle in the environment; it reads both bundles back with
`read-bytes` and asserts that they are equal, and that each command exited with status 0.

- **The oracle is the engine as built**: the bundle that the build gives for the same workspace
  from the same sources. No digest is computed: the bytes are compared, in hexadecimal. A
  bundle of this fixture is far below the bound of a file that is read back.
- The environment hides the checkout, the toolchains and the stores: they are the host paths of
  the request and of its configuration. The installed engine starts through its launcher,
  `/bin/sh` and its own loader and libraries.
- `sexp-lang` and `build-engine` each need a `files` target that exports their modules, public
  for the first and for the product for the second.

### `ordered-steps`

Criterion 3. A test with the parameter `log` and two steps, `zeta` then `alpha`, each of which
logs a line. Its report has `step-begin "zeta"`, `step-end "zeta" returned`,
`step-begin "alpha"`, `step-end "alpha" returned`, in that order. It needs no environment.

### `fresh-environments`

Criterion 5. One environment, `box`, with one fixture file.

- The test starts `box` twice. In the first it runs a command that writes a file and changes
  the fixture; it reads both back. In the second, it asserts that the file does not exist
  (`read-file` raises `:test/no-file`) and that the fixture is as its contents have it.
- It then starts `box` a third time with `(directory first "state")` passed at `received`, and
  asserts that the file written in the first is read at `received/…` in the third.

### `distribution`

Criterion 11: what moves from the shell case `distribution` of the [acceptance suite of
`hlab-build`](../build-cli/tests/acceptance/README.md), and what stays.

| Check of the shell case | Becomes |
|---|---|
| the bundle runs from a path with spaces and separators, with the build paths masked | a directory content at such a path; the host paths hide the checkout, the toolchains and the stores |
| it receives its arguments unchanged and prints the path it was started by | a command with those arguments, and an assertion on `:stdout` |
| the loader initializes the bundled `libc.so.6` and `libm.so.6`, not the host's | `LD_DEBUG=libs` in the environment of the command, and assertions on `:stderr` |
| without its `libm.so.6`, the launcher refuses and names the missing file | a second environment whose contents place four of the five files, and an assertion on `:exit` and `:stderr` |
| `:distribution` must be explicit; a fresh output restores without a request; two cold builds on different scratch roots, stores and indexes give identical files | **stays in shell**: it makes the engine build with a toolchain, which a scenario cannot be given |
| the five files, their types and modes; the runtime files equal to the pinned toolchain's; the ELF headers; no build path in any file | **stays in shell**: it compares with the toolchain and with paths of the host |

- The subject is a relocatable program that prints its arguments: the witness that the shell
  case builds from a fixture. For a scenario it must be a target of the workspace: **a project
  `build-testkit`**, which holds it as compiled tooling built for tests.
- The shell case keeps its name for what stays, and the acceptance documentation of
  `hlab-build` lists the scenario beside it.

## The known-bad corpus

The scenarios that must not pass are not here: a request for every scenario of this project
passes. They are fixtures of the [acceptance suite of the test
command](../test-cli/docs/verification.md#the-known-bad-corpus).
