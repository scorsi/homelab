# Evaluator corpus

Cases for `Sexp_eval`, run by `tests/eval_test.ml`. Each case gives a source and how
`Sexp_eval.run` must end for it. Every expectation is derived from the specification of the
analyzer and evaluator (milestone M0004, step 2), its clarifications (quoted by their number, A1 to
H8, which win over it), the language reference and SEXP-LANG-ADR-0001, never from the output of an
implementation. `§` refers to the specification.

## Files

| File | Theme |
|---|---|
| `01-literals.cases` | literals, source-order evaluation, `:duplicate-key`, `:not-orderable` |
| `02-special-forms.cases` | `quote`, `if`, `do`, `let*`, `throw` shapes, reserved names |
| `03-def.cases` | definitions, declarations, once per name, top level only |
| `04-functions.cases` | arities, variadics, closures, `:arity`, malformed `fn*` |
| `05-loop-recur.cases` | `loop*`, `recur` and each of its refusals |
| `06-calls.cases` | order of a call, `:not-callable`, natives that call back |
| `07-errors.cases` | error values, `throw`, `try`, `catch`, `finally` |
| `08-locations.cases` | location and trace of errors, tail calls included |
| `09-differences.cases` | the table of deliberate differences, unresolved symbols, `x#` |
| `10-analysis.cases` | analysis before evaluation, one top-level form at a time |
| `11-limits-cancellation.cases` | limits and cancellation as outcomes |

The driver reads every `*.cases` file of this directory and of [`macros`](../macros/README.md), in
name order. The format and the test natives below serve both.

## Format

A file is UTF-8 text, one directive per line. A line that is empty or starts with `#` is ignored.
No line ends with a space, a tab or a carriage return. A directive is a word, one space, and the
rest of the line.

```
case trace-one-call
in (def f (fn* f [x] (throw (ex-info "boom" {}))))\n
in (f 1)
error :user boom
at 1:19
trace f@2:1
```

A case is, in this order:

1. `case ID`: `ID` is made of `a-z`, `0-9` and `-`, and is unique in the corpus.
2. Optional limits, each a positive number:

   | Directive | Meaning | Without it |
   |---|---|---|
   | `max-depth N` | maximum nesting depth | 10,000 |
   | `time-ms N` | time limit, on the fake clock | 60,000 |
   | `memory-bytes N` | memory limit | 1 GiB |
   | `clock-step-ms N` | what each reading adds to the fake clock | 0: the clock stands still |

3. `in TEXT`, one or more: the source, **escaped**. Several `in` lines are concatenated with
   nothing between them. The escapes are those of the [reader corpus](../reader/README.md):
   `\n`, `\t`, `\r`, `\s` (space), `\\` and `\xHH`; every other byte stands for itself.
4. One expectation, **verbatim** (no escape):

   | Expectation | Outcome |
   |---|---|
   | `value TEXT` | the canonical printing of the final value |
   | `error :CATEGORY MESSAGE` | an uncaught error |
   | `refused LINE:COLUMN MESSAGE` | an analysis refusal |
   | `reader LINE:COLUMN MESSAGE` | a refusal of the reader |
   | `cancelled` | the evaluation was cancelled |
   | `limit KIND` | a limit failure: `time`, `memory`, `depth` or `grace` |

5. After an `error` only: `at LINE:COLUMN`, its location.
6. After an `error` or a `refused`: `trace FRAME…`, the whole trace of the error, or the chain of
   expansions the refused form comes from, innermost first. A frame is `LABEL`,
   `LABEL@LINE:COLUMN` to check the site of the call too, or `LABEL@-` for a call without a site
   (made by a native, D4). A `^` before the label marks the frame of a macro expansion:
   `^LABEL@LINE:COLUMN`. `trace` alone is an empty trace. Without `at` or `trace`, the driver
   checks nothing about it for an error; a `refused` without `trace` comes from no expansion.
7. `log TEXT`, once per value recorded by `record!`, in order. The log is always checked: a case
   without a `log` line records nothing.
8. After a `value` only: `expansion TEXT`, the canonical printing of what
   `Sexp_eval.eval_expanded` returns for a top-level form. The lines are those of the **last**
   top-level forms of the source, in order.

The driver evaluates each case twice, in fresh evaluations: with `Sexp_eval.run`, then one form at a
time with `Sexp_eval.eval_expanded`. Both must give the same outcome, location, trace and log.

Every location is in the source `eval-test`, the namespace is `test.user`, and the test natives are
referred from `test.natives`.

Most refusals sit on line 2, after `:ok` on line 1 and the string `"é😀"`: a column counts Unicode
scalar values, so the form starts at column 6.

## Test natives

The evaluator of this step has no kernel. Before each case, the driver refers these natives,
built on the public interfaces only. They are test fixtures, not the language's kernel. A wrong
number or kind of arguments is a `:type` error that no case relies on.

| Native | What it does |
|---|---|
| `(+ a b)` `(- a b)` `(* a b)` `(/ a b)` | `Sexp_number` arithmetic. Dividing an exact by an exact zero raises `:arithmetic`, `division by zero` |
| `(< a b)` | compares two numbers |
| `(= a b)` | `Sexp_value.equal` |
| `(list x…)` `(vector x…)` | a list, a vector |
| `(conj c x)` | adds at the end of a vector, at the front of a list, or to a set |
| `(first c)` `(rest c)` | of a list, a vector or `nil`; `rest` gives a list |
| `(count c)` | number of items or entries |
| `(nth c i)` | an item of a list or vector; raises `:out-of-bounds` |
| `(get m k)` | a value of a map, or `nil` |
| `(apply f c)` | calls `f` with the items of `c` through `Sexp_eval.apply` |
| `(ex-info message data)` `(ex-info message data cause)` | an error of category `:user`, not raised |
| `(ex-message e)` `(ex-data e)` `(ex-category e)` `(ex-cause e)` | the fields of an error |
| `(ex-location e)` | `[source line column]`, or `nil` |
| `(ex-trace e)` | the labels of the trace, a vector of strings |
| `(host-error category message)` | raises an error of that category, without a location |
| `(symbol text)` | the symbol that source code writes `text`, without a location; refuses a `#` |
| `(symbol? x)` | whether `x` is a symbol |
| `(gensym)` `(gensym base)` | `Sexp_eval.gensym` with the base `g`, or `base` |
| `(meta x)` | the metadata of `x`, a map, or `nil` |
| `(with-meta x m)` | `x` with the metadata `m`; its location is kept |
| `(escape-not-orderable x)` | lets `Sexp_value.Not_orderable x` escape (D5) |
| `(escape-division-by-zero)` | lets `Division_by_zero` escape (D5) |
| `(escape-defect)` | lets `Failure` escape: a defect, which ends the evaluation (D5, H6) |
| `(record! x)` | appends the printing of `x` to the log, and returns `x` |
| `(cancel! ms…)` | asks for a cancellation once per argument, in order, with that grace |
| `(advance-clock! ms)` | moves the fake clock |
| `(spin n)` | ticks the budget `n` times |

`record!` prints under a budget of its own, so recording never notices a cancellation or a limit.
A cancellation is noticed at the next real check of the budget: a case calls `spin` with a large
count after `cancel!` or `advance-clock!` to reach one.

## What the driver checks beyond the corpus

`tests/eval_test.ml` holds, as groups of their own: limits (endless recursion in every position,
ten million tail calls in a maximum depth of 100, time, memory), cancellation, the budget
interface, function and error values, every special form name in every binding position and as a
value, and the host interface (`refer`, `eval`, `apply`, `definitions`, metadata, namespaces,
defects of natives, determinism). The group `limits under nesting` holds limits reached inside
deeply nested forms, long traces and long forms, and cancellations asked for by the host's clock.
A last group covers macros: see the README of that corpus.

Whether a cancellation requested at the very end is noticed is free (G3): the driver checks that
the outcome agrees with `Sexp_budget.cancelled`.

## Left out

Unspecified on purpose (H8): the exact unit of depth; `ns` at the head of a list; what
`definitions` holds for a `def` that was refused or whose init raised, beyond the name having no
value.

Still not decided:

- which refusal wins between two defects of the shape of one form, such as `(let* [if 1 b] 2)`;
- whether these are shape, checked before the parts: the position of a `recur` (tail, target,
  `try`), a `def`, `catch` or `finally` out of place, two `catch` clauses of one category;
- which refusal comes first between two values of one metadata map.
