# build-engine

The homelab's build language, target graph and build command, `hlab-build`. It interprets build
files, plans actions, executes them and reuses validated results (BUILD-ENGINE-ADR-0001 to -0003).
Content is stored in the [content-addressed store](../../foundation/content-addressed-store/README.md).

- [`docs/language.md`](docs/language.md): build files and their restricted evaluation.
- [`docs/formats.md`](docs/formats.md): declarations, actions, action keys and the action index.
- [`docs/execution.md`](docs/execution.md): how an action runs.
- [`docs/cli.md`](docs/cli.md): the command line.
- [`tests/vectors/`](tests/vectors/) and [`tests/acceptance/`](tests/acceptance/): oracles that
  do not depend on the build engine's implementation.

## Build and test

[`bootstrap/tools/build.sh`](../../bootstrap/README.md) builds `hlab-build` into its run
directory. To build it by hand, use a run directory that provides the pinned OCaml compiler,
Zig driver and C runtime, and an explicit `libcontent_addressed_store.a` built against
[`hlab-cas.h`](../../foundation/content-addressed-store/include/hlab-cas.h). No language package
manager or evaluator runtime is needed.

```sh
project=/absolute/path/to/checkout/system/build-engine
engine=$("$project/build" "$run" "$store_lib" "$work/distribution")
```

The distribution contains `hlab-build` and the pinned loader and shared libraries.
Build it at its final absolute path. At runtime `evaluate` and `plan` need
neither the checkout nor the bootstrap run. Planning hashes the configured
launcher file; only building executes it.

Run the interpreter checks without the store. The full suite needs the store's
archive and test tool, and the bootstrap run, which provides the pinned `rustc` launcher,
the `zig cc` linker driver and the glibc policy. Set `rustc` to `$run/rust/run.sh`.

```sh
language_tests=$("$project/build" --language-tests "$run" "$work/language-check")
"$language_tests"
"$project/tests/check" "$run" "$store_lib" "$store_tool" "$rustc" "$work"
"$project/tests/vectors/check" "$engine" "$work"
"$project/tests/acceptance/run" "$engine" "$rustc" "$run" "$store_tool" "$work"
"$project/tests/hidden-runs" "$engine" "$work"
```

The acceptance suite archives the checkout's committed `HEAD`. The hidden-runs
check renames `run.*` directories in `work`, then restores them; run it only
when no other job is using those runs.

## Implementation

`lang/` reads and lexically checks BUILD data, evaluates it with a monotonic
deadline and retained-heap limit, and encodes declarations. `core/` resolves
the graph and prepares canonical actions. `execution.ml` runs actions on the
engine's single thread using `Unix.create_process_env` and returns provisional
outputs. The build command validates workspace watches before publishing a
result. `native/` binds the store's C ABI and the Linux filesystem and clock
operations used by the core.
