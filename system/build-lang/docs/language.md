# Build language, version 2

This is the build file contract of BUILD-ADR-0001. The build engine reads and interprets each
package's `build.sexp` file itself, with explicit limits.
Evaluation produces one project, its product membership, targets and aliases, or an error. An
error contributes no declarations. The project can be encoded as a [declaration set](../../build-engine/docs/formats.md#declaration-set).

## Source

- The first line is exactly `(build-language 2)`. Any other first line, including version 1, is a
  `syntax` error.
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
(project NAME #:product PRODUCT)
(alias NAME #:target ":TARGET")
(files          NAME #:visibility V #:kind KIND #:role ROLE #:srcs PATHS)
(c-test         NAME #:visibility V #:toolchain T #:platform P #:srcs PATHS #:flags C-FLAGS
                     #:links LINKS #:c-link-flags FLAGS)
(rust-library   NAME #:visibility V #:toolchain T #:platform P #:edition E #:optimize O
                     #:crate C #:flags FLAGS #:features FEATURES #:cfgs CFGS
                     #:root PATH #:srcs SRCS #:links LINKS)
(rust-staticlib NAME ... same keywords as rust-library ...)
(rust-binary    NAME ... same keywords as rust-library ... #:output FILE)
(rust-test      NAME ... same keywords as rust-library ... #:run-srcs SRCS)
(ocaml-library  NAME #:visibility V #:toolchain T #:platform P #:srcs SRCS #:links LINKS
                     #:flags OCAML-FLAGS #:stdlib-libraries LIBRARIES #:archive STEM
                     #:c-stubs SRCS #:c-flags C-FLAGS)
(ocaml-binary   NAME ... same keywords as ocaml-library, except #:archive, #:c-stubs and #:c-flags ...
                     #:c-link-flags FLAGS #:output FILE #:distribution MODE)
(ocaml-test     NAME ... same keywords as ocaml-binary, with #:run-srcs SRCS, #:wrap-symbols SYMBOLS,
                         #:c-stubs SRCS, #:c-flags C-FLAGS
                         and #:executable MODE instead of #:output and #:distribution ...)
(glob PATTERN)           ; value used in #:srcs, #:run-srcs or #:c-stubs
```

The engine supplies the rule registry; a build file cannot define a rule schema. Every keyword
shown is required; a missing, duplicated or unknown keyword is `invalid`. Empty lists are written
explicitly (`'()`). The same schema checks these fields when decoding a declaration bundle.

| Field | Value |
|---|---|
| `project` | Called exactly once per file, before any alias or target. The workspace-wide logical project name. |
| `#:product` | A product name, explicitly declared even if the project is its only member. |
| `alias` | An exported name for a target in the same project. An alias may precede the target. |
| `NAME` | Alias or target name, unique across both kinds except for an alias that explicitly exports the target of the same name. |
| `#:target` | A local target reference of the form `":TARGET"`. It resolves to a target, never through an alias. |
| `#:visibility` | Required for every target: `'project`, `'product` or `'public`. Named policies are not supported. |
| `#:toolchain` | A token symbol naming a toolchain of the [configuration](../../build-cli/docs/cli.md#configuration). No version. `c-test` requires `'c`. |
| `#:platform` | A token string giving the target triple, e.g. `"x86_64-unknown-linux-gnu"`. |
| `#:edition` | `"2015"`, `"2018"`, `"2021"` or `"2024"`. |
| `#:optimize` | `"0"`, `"1"`, `"2"`, `"3"`, `"s"` or `"z"` (the optimisation level). |
| `#:crate` | The crate name: `[a-z_][a-z0-9_]{0,63}`. |
| `#:flags` | Ordered list without duplicates. Rust: `"-Cdebuginfo=0"`, `"-Cdebuginfo=1"`, `"-Cdebuginfo=2"`, `"-Cpanic=abort"`, `"-Cpanic=unwind"`, `"-Cdebug-assertions=on"`, `"-Cdebug-assertions=off"`, `"-Coverflow-checks=on"`, `"-Coverflow-checks=off"`, `"-Crelocation-model=pic"`, `"-Ccodegen-units=1"`. OCaml: `"-g"`, `"-opaque"`, `"-no-keep-locs"`; these compilation flags do not affect syntactic discovery. With an explicit empty list, OCaml uses native cross-module optimisation. `"-opaque"` prevents consumers from using this target's CMXs for optimisation. C: `"-O0"`, `"-O2"`, `"-g0"`, `"-fPIC"`, `"-Wall"`, `"-Wextra"`, `"-Werror"`. |
| `#:features` | Set of feature names, e.g. `'("std" "pure")`. Names match `[A-Za-z0-9_][A-Za-z0-9_.+-]{0,63}`. |
| `#:cfgs` | Set of `NAME` or `NAME="VALUE"` strings, e.g. `'("blake3_sse2_rust" "mode=\"portable\"")`. Names match `[A-Za-z_][A-Za-z0-9_]{0,63}`; `_` and `feature` are reserved. Values are literal UTF-8, excluding NUL, CR, LF and double quote. |
| `#:root` | Path of the crate root. Resolution requires it among the inputs. |
| `#:kind` | `files` only: artifact kind, currently `'c-header`. |
| `#:role` | `files` only: a leaf name for the dependency mount directory. |
| `#:srcs` | For Rust and OCaml, compile-time paths and `glob` values, without duplicates, e.g. `(list "src/main.ml" (glob "src/lib/*.ml*"))`. A quoted list may contain literal paths only. OCaml requires `.ml` and `.mli` paths and at least one `.ml`; paired implementations and interfaces share the same stem, including any directory. The basename begins with an ASCII letter and contains only letters, digits, `_` or `'`. Directories may also use `.` and `-`. For `files` and `c-test`, a non-empty set of literal paths with distinct basenames; C sources must end in `.c`. |
| `#:run-srcs` | Rust and OCaml test rules only: paths and `glob` values selected separately for runtime. Use `'()` if there is no runtime data. An input read by both actions must be in both sets. |
| `#:archive` | `ocaml-library` only: the leaf name shared by the `.cmxa` and `.a` outputs before their extensions. |
| `#:c-stubs` | `ocaml-library` and `ocaml-test` only: paths and `glob` values selecting `.c` sources with distinct basenames. Use `'()` if there are no stubs. |
| `#:c-flags` | `ocaml-library` and `ocaml-test` only: ordered C compile flags, with the same allow-list as `c-test`'s `#:flags`. Use `'()` when no flags are needed or when there are no stubs. |
| `#:stdlib-libraries` | OCaml rules only: ordered list of additional libraries from the pinned toolchain, without duplicates. Currently the only permitted entry is `"unix"`; otherwise use `'()`. `stdlib` is always available. The [toolchain catalog](../../build-engine/docs/formats.md#toolchain-catalog) declares the module names of both libraries. Executables declare all toolchain libraries needed for their final link. |
| `#:c-link-flags` | `c-test`, `ocaml-binary` and `ocaml-test` only: explicit ordered list of C linker flags, without duplicates. Allowed: `"-lunwind"`, `"-lutil"`, `"-lrt"`, `"-pthread"`, `"-lm"`, `"-ldl"`. |
| `#:wrap-symbols` | `ocaml-test` only: explicit ordered list of C function names to wrap at link time, without duplicates. Each string matches `[A-Za-z_][A-Za-z0-9_]{0,254}`. Use `'()` when no wrapping is needed. |
| `#:executable` | `ocaml-test` only: `'internal` for an executable used only by the test run, or `'restorable` to export it for black-box use after the test passes. |
| `#:distribution` | `ocaml-binary` only: `'none` for a single executable bound to the toolchain runtime, or `'relocatable` for an executable launcher and sibling runtime files. There is no default. |
| `#:links` | Ordered list of labels whose outputs this target consumes, without duplicate labels. The declared order sets native static archive link order. |
| `#:output` | Binary rules only: the executable's file name, a single path component. |

- A **name** (project, product, target or alias) matches `[a-z][a-z0-9-]{0,63}`.
- A **token** is non-empty UTF-8 without NUL or Unicode whitespace (the same whitespace as the
  reader uses between datums).
- A **path** is package-relative: non-empty UTF-8 components separated by `/`, none of which is
  `.` or `..`, without NUL, leading or trailing `/`.
- A dependency **label** is `:TARGET` (same project) or `PROJECT:NAME`. If `PROJECT` is the
  declaring project, `NAME` must be a target. Otherwise `NAME` must be an alias exported by
  the named project. For example, an alias `(alias "archive" #:target ":build")` declared in
  `content-addressed-store` makes `"content-addressed-store:archive"` addressable to its
  consumers; it does not permit them to use `"content-addressed-store:build"` directly.
  If different label spellings resolve to the same target, the first occurrence determines
  its place in the resolved list.
- Feature and cfg sets reject duplicate strings and ignore input order. They are passed only to
  the target that declares them. They neither select dependencies nor run probes or build scripts.
- A **glob pattern** is a path whose components may contain `*` (any bytes except `/`, within one
  component); a component that is exactly `**` matches zero or more components. `**` inside a
  longer component, `?`, `[` and `{` are `invalid`.

A `glob` value is opaque. It is not a list: it cannot be iterated, measured, compared or
converted. Consuming it except as a direct item of a sources list (`#:srcs` for Rust and OCaml,
`#:run-srcs` for their tests or `#:c-stubs`) is a
`runtime` error.

`files` exports each selected file under its basename as a non-executable artifact of the declared
kind and role. It has no dependencies, actions, toolchain or platform. A consumer that accepts the
artifact kind uses its resolved dependency mount, not the provider's source directory.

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
- **Layout** (HOMELAB-ADR-0004): every project lives at `<layer>/<project>`, with exactly those
  two path components and the directory name equal to the declared name. In ascending order, the
  layers are `foundation`, `system`, `infrastructure` and `applications`. There is no workspace
  mode that relaxes the layout. All members of a product must share a layer, and no dependency may
  point to a higher layer. No layer exceptions are currently implemented.
- **Identity** (HOMELAB-ADR-0003): the engine indexes projects, products, targets and aliases
  from the declarations in each snapshot, not from a central registry. Project names, not directory
  paths, identify both ends of a resolved edge. A move between layers that leaves the layout,
  product membership and dependency rules valid does not require changing any labels. This does
  not permit a project directory to be renamed independently of its logical name.
- **Visibility**: the engine checks the resolved target, not the alias spelling. A `'project`
  target can be consumed only within its project; a `'product` target only by a project in its
  product (including itself); and a `'public` target by any project, subject to layer and alias
  rules. Exporting an alias grants no visibility. Artifacts forwarded by a backend are also
  checked against the receiving target's project; forwarding cannot widen visibility. A forwarded
  artifact is an implicit dependency, not a new source label or a direct link.
- **Inputs**: each literal path must name a regular file of the package. Each glob is matched
  against the package's regular files. Matching nothing is allowed. A symbolic link or special
  file selected by a path or pattern is an error. Package boundaries are never crossed; the project
  layout also rejects nested project declarations.
- **Graph**: dependency cycles, unknown projects, unknown targets and aliases, aliases to unknown
  targets, chained or cyclic aliases, and duplicate project, alias or target names are `graph`
  errors. A Rust target's `#:root` must be a resolved compile input. A package-relative input whose first
  component is `_outputs` is an error (reserved for consumed outputs). What a target may link
  depends on its rule; anything else is an error:

  | Rule | May link |
  |---|---|
  | `rust-library` | `rust-library` |
  | `rust-staticlib` | `rust-library` |
  | `rust-binary`, `rust-test` | `rust-library`, `rust-staticlib` |
  | `c-test` | `files` exporting `c-header`, `rust-staticlib` |
  | `ocaml-library` | `ocaml-library`, `files` exporting `c-header` for its stubs |
  | `ocaml-binary` | `ocaml-library`, `rust-staticlib` |
  | `ocaml-test` | `ocaml-library`, `rust-staticlib`, `files` exporting `c-header` for its stubs |

  A Rust library carries its Rust library dependencies transitively. Only a direct link makes
  a crate name available as an extern, using the producer's `#:crate` name without renaming.
  Reaching one output through multiple edges is allowed, but different outputs with the same
  linked crate name are a graph error, before any action runs.
  OCaml links supply compiled modules by artifact role; they do not supply undeclared
  source paths to discovery. List the OCaml archives needed by a binary or test in
  initialisation order in `#:links`, even when they are also dependencies of a linked
  library. Interface forwarding does not position native archives on the link line.
  See [OCaml discovery and compilation](../../build-engine/docs/rules.md#ocaml-discovery-and-compilation).
