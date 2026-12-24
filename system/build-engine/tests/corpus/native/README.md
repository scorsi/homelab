# Build native corpus

These are conformance cases for `build.native`, derived from the [build file
reference](../../../docs/build-files.md#conformance-tests) and the registered
schemas. The runner is `tests/native_test.ml`, built and run by `build-engine:native`.

| File | Theme |
|---|---|
| `01-files-and-c.cases` | `files` (C headers and data) and `c-test`, their schemas and normalization |
| `02-rust.cases` | The four Rust rule functions, their schemas and normalization |
| `03-ocaml.cases` | The three OCaml rule functions, their schemas and normalization |
| `04-check-order-and-lists.cases` | Check precedence, flat lists, dependency and source normalization, unresolved native |
| `05-glob.cases` | Pattern grammar and opaque glob values |
| `06-target.cases` | Naming, refusals, equality and order of opaque targets |

## How a case runs

The runner reads `.cases` files in name order from `tests/corpus/native`, mounted
under its run directory. Each case is the body of the module `build`, loaded by
`Sexp_eval.load` using an in-memory resolver and this fixed first line:

```clojure
(ns build {:project "case" :product "case"} (:require [build.native :as n]))
```

The source is named `native-test`. The first line of the decoded case body is
**line 2**; columns count Unicode scalar values. The kernel and `build.native`
are the only native interfaces. The resolver serves the implicitly required
`sexp-lang.core` from memory with the two definitions used for joining lists,
`reverse` and `concat`.

Each body runs twice in fresh evaluations with explicit limits: 60,000 ms of
processor time, 1 GiB and depth 10,000. The runs must agree on the printed outcome,
location and trace. In particular, a successful load is checked by printing the
value of the case's definition `result`.

## Format

The directives follow the language's [kernel corpus format][kernel], with the
three outcomes below. Files are UTF-8. Empty lines and lines starting with `#`
are ignored. Directives have no trailing spaces, tabs or carriage returns.

1. `case ID` starts a case. Use `NATIVE.SCENARIO` (a rule, `glob` or `target`) or
   `RULE/FIELD.SCENARIO` (a schema field). Each name segment uses `a-z`, `0-9`
   and `-`. The scenario suffix distinguishes cases for one subject; it may be
   omitted when there is only one case. Whole identifiers are unique in the corpus.
2. One or more `in TEXT` lines supply the body, concatenated with nothing
   inserted between them. The escapes are `\n`, `\t`, `\r`, `\s` (space), `\\`
   and `\xHH` (a byte in hexadecimal).
3. Give one verbatim expectation: `value TEXT` for a canonical printed value,
   `error :CATEGORY MESSAGE` followed by `at LINE:COLUMN` for an uncaught error,
   or `refused LINE:COLUMN MESSAGE` for an analysis refusal.

For example:

```text
case files/kind.invalid-text
in (def result (n/files {:kind :header :role "include" :srcs ["src/b.h"]}))
error :build/invalid files: field :kind: invalid value
at 2:13
```

The runner also checks the interface description and requires at least one case
for every native and for every registered rule field. `:stdlib-libraries` is a
sequence with only one allowed item (`"unix"`) and no duplicates, so there is no
legal pair of distinct items to permute. The corpus tests the other sequence
checks for that field and tests order on every sequence that can be permuted.

[kernel]: ../../../../../foundation/sexp-lang/tests/corpus/kernel/README.md
