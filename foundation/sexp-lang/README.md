# sexp-lang

The common language's reader, values and exact numbers, as an OCaml library with no host.

The library links only the OCaml standard library. What exists today:

- `Sexp_budget`: the explicit time, memory and nesting depth limits of one read or evaluation.
- `Sexp_number`: exact integers, reduced ratios, doubles and their decimal conversions.
- `Sexp_value`: data values, structural equality, canonical order and persistent collections.
- `Sexp_printer`: canonical printing of data values.
- `Sexp_reader`: the reader, with its code and data profiles.

The [language reference](docs/language.md) describes what is read, how values compare and print,
and how input is refused. The evaluator, namespaces and the standard library are not there yet.

## Build and test

Run `hlab-build build --product sexp-lang` with the
[required build options](../../system/build-cli/docs/cli.md#build).

The test targets are `sexp-lang:numbers`, `sexp-lang:values` and `sexp-lang:reader`. Each is an
OCaml test whose runtime sources are its corpus under `tests/corpus/`. Their logs are
`OUT/sexp-lang/<target>/stdout`.
