# Kernel corpus

Conformance cases for the namespace `sexp-lang.kernel` (`Sexp_kernel.interface`), run by
`tests/kernel_test.ml`. Every expectation is derived from the specification of the kernel
(milestone M0004, step 5) and its clarifications (K1 to K12, which win over it), the
specification of modules (step 4) and the language reference, never
from the output of an implementation.

## Files

| File | Section of the table of natives |
|---|---|
| `01-types-equality-order.cases` | `type`, `=`, `compare`, `identical?` |
| `02-numbers.cases` | numbers |
| `03-strings-names.cases` | strings and names |
| `04-collections.cases` | collections, `reduce`, `sort`, `apply` |
| `05-errors-metadata.cases` | errors, metadata, `macroexpand-1`, `macroexpand` |

## How a case runs

Each case is the body of a module, loaded with `Sexp_eval.load` through an in-memory resolver:

```
(ns kernel.case {:sexp-lang/core false})
<the case's source>
```

The only interface of the host is `Sexp_kernel.interface`, so a case uses special forms and kernel
natives only. **The value of a case is the value of its definition `result`**, which the case writes
itself (usually its last form), printed by the canonical printer.

The `ns` form is line 1, so the first line of a case's source is **line 2**, in `at` as in
`ex-location`. The source is named `kernel-test`.

Each case is evaluated twice, in fresh evaluations, which must agree on the outcome, the location
and the trace.

## Format

The format of the [evaluator corpus](../eval/README.md), with the same `in` escapes: `case ID`,
optional limits (`max-depth`, `time-ms`, `memory-bytes`, `clock-step-ms`), `in` lines, then one of
`value TEXT`, `error :CATEGORY MESSAGE` (optionally followed by `at LINE:COLUMN`),
`refused LINE:COLUMN MESSAGE` or `limit KIND`. There is no `log`, `trace` or `expansion` line: the
kernel has no native to record with, and traces are observed through `ex-trace`.

What the specification leaves unspecified has no case: a comparator that returns `NaN`, which of two
equal keys or items that print differently a map or set keeps, and whether an evaluated collection
literal keeps its metadata.

## Programmatic groups

`tests/kernel_test.ml` also checks the declared interface against the table of natives, limits
reached inside `reduce`, `sort`, `str`, `pr-str` and `apply` over large collections, determinism,
and natives given opaque host values and capabilities.
