# Macro corpus

Cases for macros, syntax-quote, generated symbols, the function shorthand and printable expansions,
run by `tests/eval_test.ml` with the [evaluator corpus](../eval/README.md), whose format and test
natives they share. Every expectation is derived from the specification of milestone M0004, step 3,
its clarifications, the language reference, the rules of step 4 for qualified symbols in
syntax-quote (C1, F2 of its clarifications), and SEXP-LANG-ADR-0001 and 0002, never from the output of
an implementation. `§` refers to that specification, and `A1` to `E3` to its clarifications, which win
over it.

## Files

| File | Theme |
|---|---|
| `01-names.cases` | qualified symbols, the namespace being evaluated, home namespaces (§1) |
| `02-macros.cases` | definition, expansion, order of use, refusals, expansion errors, limits (§2, A3, B2–B4, D1, D2) |
| `03-syntax-quote.cases` | templates, unquote, splicing, symbols, metadata, refusals (§3, A1, A2, C1) |
| `04-generated.cases` | names and counter, binding, hygiene (§4, A4, C3, D3) |
| `05-shorthand.cases` | `#(…)`: parameters, arities, shadowing, templates (§5, A2, E1–E3) |
| `06-locations.cases` | locations, traces and chains through expansions (§2, B1) |
| `07-expansions.cases` | what `Sexp_eval.eval_expanded` prints (§6, C2) |

A trace such as `trace ^boom@2:21 f@3:6` reads: the error was raised at a form that the macro `boom`,
called at 2:21, produced, while `f`, called at 3:6, was running.

## What the driver checks beyond the corpus

The group `macros` of `tests/eval_test.ml`: every special form name as a template; endless expansions
at several maximum depths; defects of natives in a macro; definitions made by macros (A5);
`Sexp_eval.gensym` (names, counter, invalid bases, one counter per evaluation); `eval_expanded`; and
criterion 6: the printed expansions of a source are the same bytes in two evaluations, whatever other
evaluations did before or do meanwhile. The group `host interface` checks the namespaces that
`Sexp_eval.create` and `Sexp_eval.refer` refuse (D4).

## Left out

- Which limit, depth or time, ends an endless expansion is unspecified on purpose. The driver accepts
  either, and checks that nothing catches it.
- No case relies on the order in which a map or set built by a template is evaluated once it is
  analyzed as code.
