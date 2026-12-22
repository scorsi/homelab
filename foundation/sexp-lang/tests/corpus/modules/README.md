# Module corpus

Cases for modules, native interfaces, opaque values and capabilities, run by `tests/module_test.ml`.
Every expectation is derived from the specification of milestone M0004, step 4, and its clarifications
(`§` refers to the first, `A1` to `F2` to the second, which win), the
language reference, SEXP-LANG-ADR-0001 and SEXP-LANG-ADR-0002, never from the output of an
implementation.

| File | Theme |
|---|---|
| `01-ns.cases` | the accepted shapes of the `ns` form, its name (§1) |
| `02-resolution.cases` | unqualified, referred and qualified names, the root namespace, modules without `sexp-lang.core`, private names, names that cannot be defined, syntax-quote (§2, A4, B15 to B17, C1 to C3) |
| `03-loading.cases` | order, sharing, refusals before evaluation, visibility, sources read, failures (§3, §5, criterion 10) |
| `04-interfaces.cases` | native namespaces, declared arities, the kernel (§4) |
| `05-macros.cases` | macros and generated symbols across modules (§2, §3, criterion 6) |
| `06-errors.cases` | locations, traces and expansion chains through modules (criterion 5) |
| `07-limits.cases` | limits and cancellation during a load |
| `08-values.cases` | opaque values and capabilities seen from the language (§6, §7, E1 to E4) |
| `09-ns-refusals.cases` | malformed `ns` forms, namespaces that cannot be required, `ns` elsewhere (A1, A2, B1 to B14) |

## Format

A line that starts with `#` is a comment, and blank lines are ignored. A case is, in this order:

1. `case ID`: letters `a-z`, digits and `-`, unique in the directory.
2. Optional limits: `max-depth N`, `time-ms N`, `memory-bytes N`, and `clock-step-ms N`, which the fake
   clock adds at each reading. Otherwise 10,000 levels, 60 s, 1 GiB and a clock that stands still.
3. What the host serves:

   | Line | Meaning |
   |---|---|
   | `module NAME` | the resolver finds a source for `NAME`: the `in` lines that follow |
   | `core` | it finds the small `sexp-lang.core` below |
   | `missing NAME REASON` | it finds nothing for `NAME`, with that reason |
   | `hidden NAME from OTHER REASON` | `OTHER` may not require `NAME`, with that reason |
   | `native test.host` | the host provides the second native namespace below |
   | `no-kernel` | the host does not provide `sexp-lang.kernel` |

4. The steps, in order: `load NAME`, a request of the host; `run`, forms evaluated in the root namespace
   `test.user`, in the `in` lines that follow. Every step but the last must end with a value.
5. One expectation, the outcome of the last step:

   | Expectation | Outcome |
   |---|---|
   | `value TEXT` | the canonical printing of the value; `nil` for a load |
   | `error :CATEGORY MESSAGE` | an uncaught error |
   | `refused PLACE MESSAGE` | an analysis refusal |
   | `reader PLACE MESSAGE` | a refusal of the reader |
   | `load-refused PLACE MESSAGE` | a load refusal; `-` when it has no location |
   | `cancelled` | the evaluation was cancelled |
   | `limit KIND` | a limit failure: `time`, `memory`, `depth` or `grace` |

6. After an `error`, `at PLACE`, its location. After an `error` or a `refused`, `trace FRAME…`, innermost
   first: a frame is `LABEL` or `LABEL@PLACE`, with a `^` before the label of a macro expansion. Without
   `at` or `trace`, the driver checks nothing about it for an error; a `refused` without `trace` comes
   from no expansion.
7. `log TEXT`, once per value recorded by `record!`, in order. It is always checked: without a `log`
   line, nothing was recorded, so nothing of any module ran up to a `record!`.
8. Optionally, after the last step:

   | Line | Checked |
   |---|---|
   | `sources NAME…` | the sources read, in first-read order |
   | `namespaces NAME…` | `Sexp_eval.namespaces` after the root namespace |
   | `defs NAMESPACE NAME…` | its definitions, in order; `:macro`, `:private` and `:declared` follow a name |
   | `expansion TEXT` | the printed expansions of the last forms of the last `run`, one per line |

A `PLACE` is `SOURCE:LINE:COLUMN`. The resolver names the source of `NAME` `NAME.src`, and root forms are
in `root.src`; a place, and the `sources` line, leave the `.src` out. An `in` line is one piece of text;
the pieces are joined as they are, with the escapes `\n` `\t` `\r` `\s` `\\` `\xHH`.

The driver runs each case in a fresh evaluation, again with the root forms one at a time through
`Sexp_eval.eval_expanded`, and, when the case states no limit and has a kernel, once more after loading an
unrelated module that generates symbols. The outcome, location, trace, log and expansions must be the same.

## The test host

The natives are fixtures, not the kernel of the language. A wrong kind of argument is a `:type` error
that no case relies on.

`sexp-lang.kernel`:

| Native | What it does |
|---|---|
| `(+ a b)` `(- a b)` `(* a b)` `(/ a b)` | `Sexp_number` arithmetic; an exact division by zero raises `:arithmetic`, `division by zero` |
| `(< a b)` `(= a b)` | order of numbers, equality of values |
| `(list x…)` `(vector x…)` `(conj coll x)` `(first c)` `(rest c)` `(count c)` `(nth c i)` `(get m k)` | collections |
| `(apply f args)` | calls `f` through `Sexp_eval.apply` |
| `(ex-info message data)` `(ex-info message data cause)` | an error value of category `:user` |
| `(ex-message e)` `(ex-category e)` | parts of an error |
| `(ex-location e)` `(ex-trace e)` | `[source line column]` or `nil`; the vector of the labels of the trace |
| `(symbol text)` `(gensym)` `(gensym base)` `(meta x)` `(with-meta x m)` | symbols and metadata |
| `(record! x)` | records the printed `x` in the log, and returns it |
| `(cancel! ms)` | asks for a cancellation with that grace period |
| `(advance-clock! ms)` `(spin n)` | moves the fake clock; counts `n` units of work |
| `(escape-defect)` | raises an OCaml exception that is a defect |

`test.host`:

| Native | What it does |
|---|---|
| `(double n)` | twice `n` |
| `(probe x)` `(probe x y z…)` | the list of its arguments; it accepts 1, or 3 and more |
| `(list x…)` | the vector of its arguments: a name that the kernel has too |
| `(none)` | `:none`; it accepts no argument |
| `(point n)` | an opaque `test.host/point`, printed `#<test.host/point N>`, ordered by `n` |
| `(token)` | an opaque `test.host/token`, printed `#<test.host/token>`, without an order |
| `(door)` | a capability named `door`. A real host never gives one this way: it lets a case try to keep it |
| `(open c)` | checks the capability `c` and returns its name |

The small `sexp-lang.core` defines `(inc x)`, the macro `(when1 test body…)`, the private `core-secret`
and `(core-reveal)`, which returns its value `:core-secret`.

## What the driver checks beyond the corpus

- **host interface**: arguments that `create` refuses; how often `find` and `visible` are called, and with
  what; `sources`, `namespaces`, `definitions` and `definition`; names that the host refers.
- **opaque values**: equality, order, printing, use as keys, from OCaml.
- **capabilities**: `check`, `revoke`, functions and closures given one by the host (criterion 11).
- **generated symbols**: macros of two namespaces in one form, unrelated modules loaded before
  (criterion 6).
- **limits of a load**: limits and cancellation, asked for by a module or by the resolver.

## Left out

The specification does not decide these points, so no case states them:

- which refusal comes first when a load has several, or a form breaks two rules;
- the text for a keyword other than `:all` as the value of `:refer`;
- whether `namespaces` lists a module that is refused at one of its `:refer` names.
