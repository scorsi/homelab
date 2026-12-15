# build-engine

The homelab's build language, target graph and build command, `hlab-build`. It interprets
`build.sexp` files, plans actions, executes them and reuses validated results (BUILD-ADR-0001 to -0003).
Content is stored in the [content-addressed store](../../foundation/content-addressed-store/README.md).

- [Build language](../build-lang/docs/language.md): build files and their restricted evaluation.
- [`docs/rules.md`](docs/rules.md): the contract between rule backends and the engine.
- [`docs/formats.md`](docs/formats.md): declarations, actions, action keys and the action index.
- [`docs/execution.md`](docs/execution.md): how an action runs.
- [Command line](../build-cli/docs/cli.md).
- [`docs/measurements.md`](docs/measurements.md): cold/warm timing baseline and measurement method.
- [`tests/vectors/`](tests/vectors/) and [CLI acceptance tests](../build-cli/tests/acceptance/): oracles that
  do not depend on the build engine's implementation.

## Build and test

The [bootstrap](../../bootstrap/README.md) builds the first `hlab-build` (engine 0)
using [`bootstrap/steps/hlab-build.sh`](../../bootstrap/steps/hlab-build.sh).
Set `repo` to the absolute checkout path and `work` to a private absolute path outside it:

```sh
"$repo/bootstrap/tools/build.sh" "$work" zig-x86_64-linux rust-x86_64-linux ocaml-x86_64-linux
```

The `Build engine:` line gives the absolute path to `RUN/build-engine/hlab-build`.
Set `engine` to that path and `run` to its run directory (`RUN`). Keep the distribution
in place: the executable uses absolute paths to its pinned loader and shared libraries
in `RUN/build-engine/lib`. `evaluate` and `plan` do not need the checkout that supplied
the engine's sources. Planning hashes the catalog's selected toolchain closures; only building
executes a launcher. Use `toolchain-root rust RUN` in the [local configuration](../build-cli/docs/cli.md#configuration)
to build this repository with the bootstrap's Rust toolchain.
Use `toolchain-root ocaml RUN` when planning or building an OCaml target.

The project's `build` script is only for the `--language-tests` and `--boundary` test modes.
The interpreter checks link only the language modules, without any rule backend or engine core.
The full suite also needs the store's archive
from the bootstrap run and its `cas-test-tool` from the
[store's verification build](../../foundation/content-addressed-store/README.md).

```sh
project=$repo/system/build-engine
cli=$repo/system/build-cli
store_lib=$run/libcontent_addressed_store.a
rustc=$run/rust/run.sh
language_tests=$("$project/build" --language-tests "$run" "$work/language-check")
"$language_tests"
"$project/tests/check" "$run" "$store_lib" "$store_tool" "$rustc" "$work"
"$project/tests/vectors/check.sh" "$engine" "$work"
"$cli/tests/acceptance/run.sh" "$engine" "$rustc" "$run" "$store_tool" "$work"
"$cli/tests/hidden-runs.sh" "$run" "$work"
```

The acceptance suite uses Perl to inspect index entries and archives the checkout's committed
`HEAD`. Use a dedicated bootstrap
run for `hidden-runs.sh`; no other job may use that run while the check is in progress.
The check temporarily renames every top-level entry in `RUN` except `build-engine`,
which holds the executable and its runtime. This hides the Zig, Rust, OCaml and glibc
toolchain directories, the pin snapshots, the store archive and any future bootstrap
inputs. The plan in this check uses a separate fixture toolchain. The check restores the entries
on exit and keeps its evidence in `WORK`,
which must be outside both the checkout and `RUN`.

## Implementation

`build-lang` reads build file data, evaluates it with a supplied clock and retained-heap limit, and
validates and encodes declarations. Its bundle decoder uses the same schemas as evaluation.
The CLI registers the Rust, OCaml, C and `files` backends, which supply schemas, artifact specifications,
rule checks and action recipes. The engine resolves the graph, encodes canonical actions and plans through the
[backend contract](docs/rules.md). `execution.ml` runs actions on the
engine's single thread using `Unix.create_process_env` and returns provisional
outputs. The build command validates workspace and toolchain watches before publishing a
result. `native/` binds the store's C ABI and the Linux filesystem and clock
operations used by the core.
