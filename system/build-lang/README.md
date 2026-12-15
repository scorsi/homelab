# build-lang

Reads and evaluates build declarations with explicit quotas and located diagnostics.

The [language reference](docs/language.md) describes the reader, evaluator and declaration data.
The evaluator uses a caller-supplied clock and input; it does not depend on the build engine,
the store or a rule backend.

## Build and test

Run `hlab-build build --product build` with the [required build options](../build-cli/docs/cli.md#build).

The interpreter tests link only the language modules. To run them with the OCaml compiler
from a [bootstrap run](../../bootstrap/README.md), pass its absolute path as `run` and choose
a new absolute output directory `out` outside the checkout:

```sh
runner=$(system/build-engine/build --language-tests "$run" "$out")
"$runner"
```
