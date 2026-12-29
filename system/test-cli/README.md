# test-cli

Assembles the libraries of the test product into its two executables: the test command,
`hlab-test`, and the runner.

The project is the command line of the product `test` (TEST-ADR-0001). **The test command is
installed, as `hlab-test`, by [its package](#the-package)**; the runner is never installed: a
scenario names it by label, and the engine builds it from the workspace. Both are implemented,
in `src/`, and declared by `build.sexp`.

- [`docs/cli.md`](docs/cli.md): the command line and the configuration of the test command,
  the workspace, a request from end to end, the output directory, the lines it prints, its
  errors and exit statuses.
- [`docs/host.md`](docs/host.md): what a host holds to run the command, and how it gets its
  first engine and its three installed commands.
- [`docs/verification.md`](docs/verification.md): the acceptance suite, the known-bad corpus and
  the suites of the test product.

**`hlab-test run --config FILE`, at the root of a workspace, says whether its revision is
good** (HOMELAB-ADR-0011): it runs again what changed, and only that. No script, launcher or
list of scenarios stands beside it. A review says whether a milestone is complete. Until the
native tests are test runs, a build of each product runs its native tests, and the suites of
the harness are commands run by hand. [`docs/host.md`](docs/host.md) says what a host needs.

## The two executables

| Target | File | Is | Links |
|---|---|---|---|
| `hlab-test` | `hlab-test` | The [test command](docs/cli.md). | `test-engine`, `test-runner`, `test-backend-process`, `sexp-lang`, the store's binding and archive |
| `runner` | `test-runner` | The [runner](../test-runner/docs/runner.md), a test program. | `test-runner`, `test-backend-process`, `test-engine`, `sexp-lang` |

- Both are `ocaml-binary` targets with `:distribution :relocatable`: the runner is an input of
  every scenario run, with what must lie beside it, and its files are what the key of a run
  covers. `runner` is exported `:public`, since a scenario of any product names it by label,
  `test-cli:runner`; `hlab-test` needs no export: its package is of its own project.
- **The target and its file have the name of the command**, as `build-cli:hlab-build` has: a
  command of a package is the name of an executable file of its tree, and a placement renames
  nothing ([placements](../package-manager/docs/package-files.md#placements)).
- **The backends are a list written in the program**, the same for both:
  `[Test_backend_process.backend]`. **It is written once, in `src/backends.ml`**, a source of
  both targets: the command plans with the backends that the runner has, and no test has to
  show that two lists agree.
  - `src/runner.ml` is `Test_runner.main` with that list and the arguments of the program.
  - `src/command.ml` gives [planning](../test-engine/docs/planning.md#the-runners-side) the
    runner's side from the same libraries: `Test_native.interface`, the names `log` and `clock`,
    the name and the capability of each backend of the list, and the writers of
    `Test_declaration`. It reads the command line (`src/arguments.ml`) and the configuration
    (`src/configuration.ml`), and calls `Test_request.run`.
- The command contains no build engine, no rule backend and no package manager: it runs
  `hlab-build` and `hlab-package` as processes.
- **The runner links neither the store's binding nor its archive**: it uses, of `test-engine`,
  the Linux calls and the statement, and a library gives a program only the modules that it
  uses. A use that reaches the store, through `Test_passes` or `Test_plan`, fails the link of
  the runner, loudly: the two are then added to its links, and nothing else changes.
- A backend that is added is one more value in the list, and one more library to link: nothing
  is discovered when either program runs.

## The package

`package.sexp` declares one package, as [`build-cli`](../build-cli/package.sexp) and
[`package-cli`](../package-cli/package.sexp) declare theirs (PACKAGE-ADR-0001,
HOMELAB-ADR-0011):

```
(defpackage ^{:export :public} hlab-test
  {:build    [{:target "hlab-test" :outputs :all :directory "hlab-test"}]
   :commands ["hlab-test"]
   :requires ["build-cli:hlab-build" "package-cli:hlab-package"]})
```

- **Its tree is the five files of the relocatable distribution, in the directory
  `hlab-test`**: `hlab-test`, `hlab-test-real`, `ld-linux-x86-64.so.2`, `libc.so.6` and
  `libm.so.6`. The directory keeps three distributions apart in one root, as that of
  `hlab-package` does: each carries the three files of the C runtime, and a path that two
  packages provide is refused. It goes away with theirs, once the C runtime is a package.
- **It requires the two packages whose commands the test command runs**, each named by a line
  of [its configuration](docs/cli.md#the-nine-lines). A candidate of `test-cli:hlab-test` is
  therefore the three commands that a host runs, in one root:

  | Command | In the root |
  |---|---|
  | `hlab-build` | `ROOT/hlab-build` |
  | `hlab-package` | `ROOT/hlab-package/hlab-package` |
  | `hlab-test` | `ROOT/hlab-test/hlab-test` |

- **The runner is in no package.** Test executables are never installed (HOMELAB-ADR-0003).
- What the package needs and that no package provides is assumed present, and the package
  file says so in a comment: the package `sh`, for the launcher. The toolchains are needed by
  `hlab-build`, and not by it.
- **The test command and the runner come from one revision** (TEST-ADR-0002): the installed
  command plans with the interface of the runner that it was linked with, and runs the runner
  that the workspace builds. A workspace that changes that interface is tested by the
  `hlab-test` that it builds, [installed first](docs/host.md#a-new-root).
