# build-lang

Reads and evaluates build declarations with explicit quotas and located diagnostics.

The [language reference](docs/language.md) describes the reader, evaluator and declaration data.
The evaluator uses a caller-supplied clock and input; it does not depend on the build engine,
the store or a rule backend.

## Build and test

Run `hlab-build build --product build` with the [required build options](../build-cli/docs/cli.md#build).

The `build-lang:interpreter` target links only the language modules and caches the test run
separately. Request that label with the same build options and the pinned `ocaml` toolchain;
it needs no Rust build target. The test log is `OUT/build-lang/interpreter/stdout`. The
[build product verifier](../build-cli/README.md#verification) also runs and prints it.

```sh
"$engine" build --config "$config" --workspace "$repo" --store "$store" --index "$index" \
    --scratch "$scratch" --trace "$trace" --out "$out" build-lang:interpreter
```
