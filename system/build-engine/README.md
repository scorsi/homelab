# build-engine

Resolves build graphs, plans and executes actions, and reuses validated results.

The engine defines the rule and artifact contracts, evaluates build files written in the
[common language](../../foundation/sexp-lang/README.md) through its build host and stores
content in the [content-addressed store](../../foundation/content-addressed-store/README.md),
through the store's [OCaml binding](../../foundation/content-addressed-store/README.md#ocaml-binding).
[build-cli](../build-cli/README.md) assembles the engine and backends into the `hlab-build` executable.
The engine resolves the declarations of the [build files](docs/build-files.md), checks exports on
resolved edges and takes the action platform from the rule's toolchain catalog entry.
[`modules/`](modules/) holds the engine's part of the build vocabulary, the namespaces
`build.core` and `build.files`, and `build.engine`, what the engine, the rule backends and the
programs that contain the engine link.
`build-engine:vocabulary-modules` exports these files as [data](docs/build-files.md#rules-and-fields)
to the projects of the product, for the workspaces that tests make. Its sources are listed one by
one in the build file.

- [`docs/build-files.md`](docs/build-files.md): build files, the build host, the build vocabulary
  and how the engine resolves declarations.
- [`docs/rules.md`](docs/rules.md): the contract between rule backends and the engine.
- [`docs/formats.md`](docs/formats.md): declarations, actions, action keys, the action index, graph summaries and artifact reports.
- [`docs/execution.md`](docs/execution.md): how an action runs.
- [`docs/measurements.md`](docs/measurements.md): cold/warm timing baseline and measurement method.
- [`tests/vectors/`](tests/vectors/): known-answer action bytes and keys.

## Build and test

Run `hlab-build build --product build` with the [required build options](../build-cli/docs/cli.md#build).

The [bootstrap](../../bootstrap/README.md) builds the first `hlab-build` (engine 0)
using [`bootstrap/steps/hlab-build.sh`](../../bootstrap/steps/hlab-build.sh).
Set `repo` to the absolute checkout path and `work` to a private absolute path outside it:

```sh
"$repo/bootstrap/tools/build.sh" "$work" zig-x86_64-linux rust-x86_64-linux ocaml-x86_64-linux
```

The `Build engine:` line gives the absolute path to `RUN/build-engine/hlab-build`.
Set `engine` to that path and `run` to its run directory (`RUN`). Keep the distribution
in place: the executable uses absolute paths to its pinned loader and shared libraries
in `RUN/build-engine/lib`.

The [build product verifier](../build-cli/README.md#verification) runs the boundary target and
prints its log. `build-engine:boundary` links the concrete
backends and C wrappers that count the engine's stores and store errors, then runs with a local
compiler double and a fixture discovery report. The store's project tests its OCaml binding
itself. That cached action needs no undeclared compiler. The verifier restores
the very same executable and replays it with the real pinned Rust compiler and fresh
`ocamlopt -depend` reports from the original and edited fixture. The shell replay only
prepares those reports and invokes the executable; it does not compile a second copy.

Acceptance compares the rebuilt engine with the checked-in action vectors, independently
of the action encoder. To run just that check, give [`tests/vectors/check.sh`](tests/vectors/check.sh)
the absolute path printed as `Rebuilt engine:` and a private absolute work directory.
