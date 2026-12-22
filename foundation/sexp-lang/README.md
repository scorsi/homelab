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

The [language reference](docs/language.md) describes what is read, how values compare and print,
how forms are expanded and evaluated and how input is refused. The
[kernel reference](docs/kernel.md) describes the natives of `sexp-lang.kernel`. The standard
library and the test hosts are not there yet.

## Build and test

Run `hlab-build build --product sexp-lang` with the
[required build options](../../system/build-cli/docs/cli.md#build).

The test targets are `sexp-lang:numbers`, `sexp-lang:values`, `sexp-lang:reader`,
`sexp-lang:eval`, `sexp-lang:modules` and `sexp-lang:kernel`. Each is an OCaml test whose runtime
sources are its corpus under `tests/corpus/`. Their logs are
`OUT/sexp-lang/<target>/stdout`.
