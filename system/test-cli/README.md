# test-cli

Assembles the libraries of the test product into its two executables: the test command and the
runner.

The project is the command line of the product `test` (TEST-ADR-0001). Neither executable is
installed, and neither bears an `hlab-` name: they are built by the engine and run from where it
restores them. Both are implemented, in `src/`, and declared by `build.sexp`.

- [`docs/cli.md`](docs/cli.md): the command line and the configuration of the test command, a
  request from end to end, the output directory, the lines it prints, its errors and exit
  statuses.
- [`docs/verification.md`](docs/verification.md): the acceptance suite, the known-bad corpus and
  the suites of the test product that the gate starts.
- [`docs/gate.md`](docs/gate.md): the gate, by which a landing is judged.

## The two executables

| Target | File | Is | Links |
|---|---|---|---|
| `command` | `test-command` | The [test command](docs/cli.md). | `test-engine`, `test-runner`, `test-backend-process`, `sexp-lang`, the store's binding and archive |
| `runner` | `test-runner` | The [runner](../test-runner/docs/runner.md), a test program. | `test-runner`, `test-backend-process`, `test-engine`, `sexp-lang` |

- Both are `ocaml-binary` targets with `:distribution :relocatable`: the runner is an input of
  every scenario run, with what must lie beside it, and its files are what the key of a run
  covers. `runner` is exported `:public`, since a scenario of any product names it by label,
  `test-cli:runner`; `command` needs no export.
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
