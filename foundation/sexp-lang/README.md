# sexp-lang

The common language's reader, values and exact numbers, as an OCaml library with no host.

The library links only the OCaml standard library. What exists today:

- `Sexp_budget`: the explicit time, memory and nesting depth limits of one read or evaluation,
  and its cancellation.
- `Sexp_number`: exact integers, reduced ratios, doubles and their decimal conversions.
- `Sexp_value`: values, structural equality, canonical order and persistent collections.
- `Sexp_printer`: canonical printing of values.
- `Sexp_reader`: the reader, with its code and data profiles.
- `Sexp_eval`: the analyzer and evaluator over the special forms, which also expands macros.
- `Sexp_module` (internal): `ns` forms and import graphs.
- `Sexp_kernel`: the kernel's native namespace, `sexp-lang.kernel`.
- `Sexp_describe`: descriptions of native interfaces and namespaces as data.
- The standard library, written in the language under `modules/`: `sexp-lang.core`,
  `sexp-lang.string`, `sexp-lang.set`, `sexp-lang.walk` and `sexp-lang.test`.
- Two test hosts: `tests/lang_test.ml`, which runs the tests written in the language under
  `tests/modules/`, and `tests/host_test.ml`, with its own native interface and capability.

## Documentation

- [Language reference](docs/language.md): what is read, how values compare and print, how forms
  are expanded and evaluated, modules and how input is refused.
- [Kernel reference](docs/kernel.md): the natives of `sexp-lang.kernel`.
- [Standard library reference](docs/library.md): the library namespaces and how tests are run.
- [Host interface guide](docs/host-interface.md): writing a host in OCaml.
- [Differences from Clojure](docs/differences-from-clojure.md): every deliberate difference.

## Build and test

Run `hlab-build build --product sexp-lang` with the
[required build options](../../system/build-cli/docs/cli.md#build).

Each test target is an OCaml test. Their logs are `OUT/sexp-lang/<target>/stdout`.

| Targets | What they test | Runtime sources |
|---|---|---|
| `sexp-lang:numbers`, `values`, `reader`, `eval`, `modules`, `kernel` | the OCaml library | their corpus under `tests/corpus/` |
| `sexp-lang:core-order` | the order of `sexp-lang.core` | `modules/core.sexp` |
| `sexp-lang:lang-kernel`, `lang-core`, `lang-test`, `lang-string`, `lang-set`, `lang-walk` | the tests written in the language | a test namespace and the modules it loads |
| `sexp-lang:host` | the second host and the descriptions | `modules/core.sexp` |

Two targets are exported to every project: `sexp-lang:library`, and `sexp-lang:library-modules`,
the files of `modules/` as [data](../../system/build-engine/docs/build-files.md#rules-and-fields),
for the workspaces that tests make. Its sources are listed one by one in the build file.
