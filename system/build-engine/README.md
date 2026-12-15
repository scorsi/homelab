# build-engine

Resolves build graphs, plans and executes actions, and reuses validated results.

The engine defines the rule and artifact contracts, consumes declarations from
[build-lang](../build-lang/README.md) and stores content in the
[content-addressed store](../../foundation/content-addressed-store/README.md).
[build-cli](../build-cli/README.md) assembles the engine and backends into the `hlab-build` executable.

- [`docs/rules.md`](docs/rules.md): the contract between rule backends and the engine.
- [`docs/formats.md`](docs/formats.md): declarations, actions, action keys and the action index.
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

The boundary tests link the concrete backends as test dependencies. The declared test uses a
local compiler double for the executor checks and a fixture discovery report, so its run does not
need an undeclared compiler. The transitional `build` script compiles the same test executables;
`tests/check` runs the boundary suite with the pinned Rust compiler and fresh OCaml reports.
Set `store_tool` to the
absolute path to `cas-test-tool` from the
[store's verification build](../../foundation/content-addressed-store/README.md#build-and-check).

```sh
project=$repo/system/build-engine
"$project/tests/check" "$run" "$run/libcontent_addressed_store.a" "$store_tool" "$run/rust/run.sh" "$work"
"$project/tests/vectors/check.sh" "$engine" "$work"
```

See [build-cli verification](../build-cli/README.md#verification) for black-box command checks
and [build-lang](../build-lang/README.md) for the standalone interpreter tests.
