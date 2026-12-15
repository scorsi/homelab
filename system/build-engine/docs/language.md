# Build language, version 1

This is the build file contract of BUILD-ADR-0001. The build engine reads and interprets each
package's `build.sexp` file itself, with explicit limits.
Evaluation produces one project and its typed target declarations, or an error. An error contributes
no declarations. The project can be encoded as a [declaration set](formats.md#declaration-set).

## Source

- The first line is exactly `(build-language 1)`. Any other first line is a `syntax` error.
- The rest is a sequence of data: lists in parentheses, strings in double quotes with the
  escapes `\"`, `\\`, `\n` and `\t`, symbols, keywords (`#:name`), booleans `#t` and `#f`, and
  numbers: decimal integers, fractions `N/D` and decimal reals. `'`, `` ` `` and `,` abbreviate
  `quote`, `quasiquote` and `unquote`. Comments are `;` to end of line, `#;` before a datum and
  `#| |#`. Any other syntax, including `#reader` and `#lang` directives, radix or exactness
  prefixes, vectors and graph notation, is a `syntax` error. Evaluation does not read other files.
- Top-level forms are evaluated in order in a fresh namespace that contains only the bindings
  below. Every other identifier is `prohibited`, which leaves no way to reach I/O, the clock,
  randomness, other files or the build engine's own interfaces.

### Bindings available to computation

Exactly: `define`, `lambda`, `let`, `let*`, `letrec`, `if`, `cond`, `else`, `when`, `unless`,
`and`, `or`, `not`, `begin`, `quote`, `quasiquote`, `unquote`, `list`, `cons`, `car`, `cdr`,
`null`, `null?`, `pair?`, `append`, `reverse`, `length`, `map`, `filter`, `foldl`,
`string-append`, `string=?`, `symbol->string`, `number->string`, `+`, `-`, `*`, `<`, `>`, `=`,
`equal?`. None has an effect outside the evaluation.

### Declaration forms

```
(project NAME)
(rust-library   NAME #:visibility V #:toolchain T #:platform P #:edition E #:optimize O
                     #:crate C #:flags FLAGS #:features FEATURES #:cfgs CFGS
                     #:root PATH #:srcs SRCS #:links LINKS)
(rust-staticlib NAME ... same keywords as rust-library ...)
(rust-binary    NAME ... same keywords as rust-library ... #:output FILE)
(rust-test      NAME ... same keywords as rust-library ... #:run-srcs SRCS)
(glob PATTERN)           ; value used in #:srcs or #:run-srcs
```

The engine supplies the rule registry; a build file cannot define a rule schema. Every keyword
shown is required; a missing, duplicated or unknown keyword is `invalid`. Empty lists are written
explicitly (`'()`). The same schema checks these fields when decoding a declaration bundle.

| Field | Value |
|---|---|
| `project` | Called exactly once per file, before any target. A name. |
| `NAME` | Target name, unique in the file. |
| `#:visibility` | `'public` or `'project`. |
| `#:toolchain` | A token symbol naming a toolchain of the [configuration](cli.md#configuration). No version. |
| `#:platform` | A token string giving the Rust target triple, e.g. `"x86_64-unknown-linux-gnu"`. |
| `#:edition` | `"2015"`, `"2018"`, `"2021"` or `"2024"`. |
| `#:optimize` | `"0"`, `"1"`, `"2"`, `"3"`, `"s"` or `"z"` (the optimisation level). |
| `#:crate` | The crate name: `[a-z_][a-z0-9_]{0,63}`. |
| `#:flags` | List of strings, each one of `"-Cdebuginfo=0"`, `"-Cdebuginfo=1"`, `"-Cdebuginfo=2"`, `"-Cpanic=abort"`, `"-Cpanic=unwind"`, `"-Cdebug-assertions=on"`, `"-Cdebug-assertions=off"`, `"-Coverflow-checks=on"`, `"-Coverflow-checks=off"`, `"-Crelocation-model=pic"`, `"-Ccodegen-units=1"`; no duplicates. |
| `#:features` | Set of feature names, e.g. `'("std" "pure")`. Names match `[A-Za-z0-9_][A-Za-z0-9_.+-]{0,63}`. |
| `#:cfgs` | Set of `NAME` or `NAME="VALUE"` strings, e.g. `'("blake3_sse2_rust" "mode=\"portable\"")`. Names match `[A-Za-z_][A-Za-z0-9_]{0,63}`; `_` and `feature` are reserved. Values are literal UTF-8, excluding NUL, CR, LF and double quote. |
| `#:root` | Path of the crate root. Resolution requires it among the inputs. |
| `#:srcs` | List of compile-time paths and `glob` values, without duplicates. |
| `#:run-srcs` | `rust-test` only: paths and `glob` values selected separately for runtime. Use `'()` if there is no runtime data. An input read by both actions must be in both sets. |
| `#:links` | List of labels whose outputs this target consumes. |
| `#:output` | `rust-binary` only: the executable's file name, a single path component. |

- A **name** (project or target) matches `[a-z][a-z0-9-]{0,63}`.
- A **token** is non-empty UTF-8 without NUL or Unicode whitespace (the same whitespace as the
  reader uses between datums).
- A **path** is package-relative: non-empty UTF-8 components separated by `/`, none of which is
  `.` or `..`, without NUL, leading or trailing `/`.
- A **label** is `:NAME` (same project) or `PROJECT:NAME`. The core rejects a label naming
  another project: there is no alias mechanism in M0003.
- Feature and cfg sets reject duplicate strings and ignore input order. They are passed only to
  the target that declares them. They neither select dependencies nor run probes or build scripts.
- A **glob pattern** is a path whose components may contain `*` (any bytes except `/`, within one
  component); a component that is exactly `**` matches zero or more components. `**` inside a
  longer component, `?`, `[` and `{` are `invalid`.

A `glob` value is opaque. It is not a list: it cannot be iterated, measured, compared or
converted. Consuming it except as a direct item of a sources list (`#:srcs` or `#:run-srcs` for Rust) is a
`runtime` error.

## Evaluation

`evaluate(registry, monotonic-clock, read-source, time-limit, memory-limit)` returns a typed
project or an error code with a message and an optional source position. Encoding a declaration
bundle is separate from evaluation.

- Both limits are required for every call: time in milliseconds and memory in bytes, each a
  positive integer. If either is absent, evaluation does not start (`limit-missing`); a
  supplied value that is not a positive integer is `invalid`.
- The monotonic time limit starts before the first read and covers reading, parsing and
  evaluation, including schema validation. The evaluator checks the deadline before and after
  each chunk read and reports `time-limit` if it expires. It does not interrupt a read already
  in progress.
- The memory limit bounds the bytes the evaluation retains at any time, not their cumulative
  allocation. It includes the source and the buffers used to assemble it. An oversized
  manifest gives `memory-limit`; the evaluator reads at most the memory limit plus one byte,
  even if the file grows during reading. Buffering and other retained data can exhaust the
  memory budget sooner. Source positions count towards retained evaluation memory. Any error
  discards all declarations from that file.
- Successful evaluations of the same bytes produce the same declaration set. Comments do not
  affect the declaration set, but their bytes count towards the limits. Positions are not
  included in declarations, bundles, actions or keys.

The CLI prints a located error as `error evaluation-CODE PATH:LINE:COLUMN: message`.
Positions start at the offending token, datum or operation (for example an application
that misuses a `glob`, or an invalid target keyword). A missing project points to EOF;
an invalid header points to the start of the file. Lines and columns start at 1;
only LF starts a new line, and columns count UTF-8 bytes, not characters or screen cells.
An error without a position uses `error evaluation-CODE PATH: message` if it belongs to
a file (`time-limit`, `memory-limit`, or an invalid evaluation limit). If a required
configuration limit is missing, neither a file nor a position is available: the CLI
prints `error evaluation-limit-missing configuration requires both evaluation limits`.

| Code | Meaning |
|---|---|
| `limit-missing` | A time or memory limit was not supplied. |
| `time-limit` | The time limit was exceeded. |
| `memory-limit` | The memory limit was exceeded. |
| `syntax` | Wrong first line, unreadable data or a rejected reader feature. |
| `prohibited` | An identifier or form outside the language. |
| `invalid` | A declaration with a missing, unknown or malformed field, or a duplicate. |
| `runtime` | Any other error raised while evaluating, including misuse of a `glob` value. |

## Resolution by the core

The build engine resolves the declarations against the workspace, outside the evaluation:

- **Packages**: a package is a directory containing a regular file named exactly `build.sexp`.
  Discovery excludes entries named `.git` and does not follow symbolic links. An entry named
  `build.sexp` that is a symbolic link, directory or any other non-regular file is a `graph` error
  naming the path. Other names, including case variants, are ordinary entries and do not mark
  packages. A project name declared twice is an error.
- **Inputs**: each literal path must name a regular file of the package. Each glob is matched
  against the package's regular files, excluding every subdirectory that is itself a package.
  Matching nothing is allowed. A symbolic link or special file selected by a path or pattern is
  an error. A literal path inside a nested package is an error.
- **Graph**: labels resolve within the project; cycles, unknown targets and unknown toolchains
  are errors; `#:root` must be a resolved compile input. A package-relative input whose first
  component is `_outputs` is an error (reserved for consumed outputs). What a target may link
  depends on its rule; anything else is an error:

  | Rule | May link |
  |---|---|
  | `rust-library` | `rust-library` |
  | `rust-staticlib` | `rust-library` |
  | `rust-binary`, `rust-test` | `rust-library`, `rust-staticlib` |

  A Rust library carries its Rust library dependencies transitively. Only a direct link makes
  a crate name available as an extern, using the producer's `#:crate` name without renaming.
  Reaching one output through multiple edges is allowed, but different outputs with the same
  linked crate name are a graph error, before any action runs.
