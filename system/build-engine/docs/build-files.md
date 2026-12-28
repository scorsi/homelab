# Build files in the common language

This is the reference of build files written in the common language and of the build host, the
part of the engine that evaluates them (BUILD-ADR-0001). It applies HOMELAB-ADR-0003,
HOMELAB-ADR-0010, SEXP-LANG-ADR-0001 and SEXP-LANG-ADR-0002. The language itself is specified by
the [language reference](../../../foundation/sexp-lang/docs/language.md); what that reference
fixes is linked, not repeated.

It is the only language of build files: the engine no longer reads version 3, whose reference
and interpreter are removed. [Converting from version 3](#converting-from-version-3) keeps the
correspondence between the two.

Message texts, error categories and locations are the contract. In them, upper-case words stand
for the offending text, name or path; values are printed with the
[canonical printer](../../../foundation/sexp-lang/docs/language.md#canonical-printing-of-data).
A string refused as a name or a pattern is such a text: it is written as it is, without quotes.
A location is `SOURCE:LINE:COLUMN`, as the language counts them; in a diagnostic, `SOURCE` is the
absolute path of the file ([source names](#evaluation)).

- A **name** (project, product or target) matches `[a-z][a-z0-9-]{0,63}`.
- A **label** is `PROJECT:TARGET`, two names.
- A **path** is relative: non-empty UTF-8 components separated by `/`, none of which is `.` or
  `..`, without NUL.
- A **glob pattern** is a path whose components may contain `*` (any bytes except `/`, within
  one component); a component that is exactly `**` matches zero or more components. `**` inside
  a longer component, `?`, `[` and `{` are invalid.
- The **layers** are `foundation`, `system`, `infrastructure` and `applications`, lowest first.

## From a workspace to declarations

1. **Index**: the engine reads the first form of every build file, without evaluating anything,
   and indexes the [projects](#projects-and-the-index).
2. **Evaluation**: each build file of the workspace is [evaluated](#evaluation) alone, in the
   bytewise order of package paths, as the module `build`.
3. **Collection**: the engine reads the definitions of `build` and
   [collects](#collection) the targets that `deftarget` declared.
4. The result of one file is its project: name, product, targets and exports, which encodes as a
   [declaration set](formats.md#declaration-set), normalized: targets sorted by name, exports by
   target, fields by name, sets sorted.
5. The engine [resolves](#resolution-by-the-core) the declarations against the workspace,
   outside the evaluation.

The first refusal, error or limit ends the command: no bundle, summary, plan or action is
produced. A failed evaluation contributes no declaration.

## Build file

A package is a directory that holds a regular file named exactly `build.sexp`
([packages](#resolution-by-the-core)). The file is a module of the language named `build`:

```
(ns build DOCSTRING? {:project "NAME" :product "NAME"} (:require SPEC*)*)
FORM*
```

- `:project` is the project's name and `:product` its product, stated even when the project is
  the product's only member. Both are strings.
- The attribute map may also hold `:doc` and `:sexp-lang/core`, which the language reads. A build
  file states no `:export`: [it cannot be required](#the-build-namespace).
- The first form is read by the index with the reader's code profile, one form only. The keys and
  values of the attribute map are taken as read: nothing is evaluated.
- Everything else about the `ns` form is the language's
  ([modules](../../../foundation/sexp-lang/docs/language.md#modules-and-the-ns-form)) and is
  checked when the file is evaluated.

Refusals of the index, for each build file. A reader refusal of the first form is reported as the
reader refusal it is (`evaluation-syntax`); invalid UTF-8 anywhere in the file is one. The others
are `evaluation-invalid`, checked in this order:

| Case | Message | Located at |
|---|---|---|
| no form in the file | `a build file starts with (ns build {:project "NAME" :product "NAME"} ...)` | line 1, column 1 |
| first form that is not a list starting with the symbols `ns` and `build` | the same message | the first form |
| attribute key other than `:project`, `:product`, `:doc` and `:sexp-lang/core`, the first in canonical order | `unknown attribute KEY of a build file` | the attribute map |
| no `:project` | `missing attribute :project` | the attribute map; the `ns` list when there is none |
| `:project` that is not a string holding a name | `attribute :project must be a name` | the attribute map |
| no `:product` | `missing attribute :product` | the attribute map; the `ns` list when there is none |
| `:product` that is not a string holding a name | `attribute :product must be a name` | the attribute map |

The attribute map is where the language looks for it: after the name and an optional docstring.

## Projects and the index

The index is built before any evaluation, from first forms only. It holds, for each project, its
name, product, layer and directory. Three kinds of projects enter it:

| Kind | Named by | Targets |
|---|---|---|
| workspace project | a package of the workspace | evaluated, in the graph |
| language library | the configuration line `language-library PATH` | as a workspace project when `PATH` is relative; none when it is absolute |
| namespace project | each configuration line `namespace-project ABSOLUTE_PATH` | none |

- A relative `language-library` path names a package of the workspace, resolved in each
  workspace on its own: `affected` resolves it in the base and in the head.
- An absolute `language-library` path and every `namespace-project` path name an **external
  project**: a directory outside the workspace that holds a regular file `build.sexp`. The engine
  reads its first form, under the same [refusals](#build-file), and serves the modules under its
  `modules/`. Its build file is never evaluated, none of its targets exists in the graph and no
  label may name it. The directory itself may be reached through symbolic links; its
  `build.sexp` may not be one, and is opened without following a link.
- The engine resolves the path of an external project once, when it indexes the project, and
  looks at and reads everything of the project under the resolved directory only: its
  `build.sexp`, its `modules/` and the candidates of the resolver. A link that is redirected
  afterwards changes nothing of what the command reads. A diagnostic names a file of an external
  project under the resolved directory; the refusals of the index below name the directory as
  the configuration writes it, and it is that written path which is named after the project and
  its layer.
- Whether an external project lies outside the workspace is decided on resolved paths: the
  workspace root and the directory, each with its symbolic links followed, so that a link
  outside the workspace that leads into it is a directory of the workspace. Such a directory is
  refused, unless it is a package of the workspace, which is a project found twice.
- A build file is read once: an external path that resolves to a package of the workspace, or to
  an external directory that was already read, is a project found twice before its build file
  is opened again.
- The layer and directory rules of HOMELAB-ADR-0004 apply to every project: the directory is
  named after the project and its parent directory after a layer, which is the project's layer.
  For a workspace project the package path is exactly `LAYER/NAME`.
- The language library is of the product `sexp-lang` and holds the regular file
  `modules/core.sexp`.

A `--declarations` run evaluates nothing: it builds no index of first forms and reads neither
the language library nor a namespace project.

Refusals, all `graph` errors. The last three are found while the first forms are read, in index
order, and end the reading as a refused first form does, and so is a directory named twice.
For one external directory the checks are, in order: it is resolved; it is not a package of the
workspace, which is a duplicate project; it lies outside the workspace; it is not an external
directory already read, which is a duplicate project; it is a directory; `build` and `plan`
[cover](#provenance-watch-coverage-and-effects) it; its `build.sexp` is a regular file; the
file is read. A directory that cannot be resolved, or that is not one, is a directory that
cannot be read.
The others are checked after every first form is read, in the order of the table, each in index
order. `WHERE` is the package
path of a workspace project and the absolute directory of an external one; the index order is
the workspace packages in bytewise order, then the external language library, then the namespace
projects in configuration order.

| Case | Message |
|---|---|
| project outside `LAYER/NAME` | `WHERE/build.sexp: project NAME must be at <layer>/NAME` |
| two projects of one name, an external one and a workspace one included; one directory named twice, `NAME` being the project that its build file stated when it was read | `duplicate project NAME at WHERE and WHERE`, in index order |
| product in two layers | `product PRODUCT spans layers: WHERE and WHERE`, the first project of the product and the first in another layer, in index order |
| relative `language-library` that is not a package of the workspace | `language-library PATH: not a project of the workspace` |
| language library of another product | `language-library PATH: project NAME is of product PRODUCT, not sexp-lang` |
| language library without the file | `language-library PATH: no regular file modules/core.sexp` |
| external directory inside the workspace that is not one of its packages | `PATH: external project inside the workspace` |
| external directory whose `build.sexp` is not a regular file | `PATH/build.sexp: build file is not a regular file` |
| external directory or `build.sexp` that cannot be read | `PATH: ` or `PATH/build.sexp: `, and the system's message |

## Evaluation

Each build file has one evaluation of its own (`Sexp_eval`): nothing is shared between two
files but source bytes.

- **Root namespace**: `hlab-build`. It defines nothing and is not a module.
- **Interfaces**: the kernel `sexp-lang.kernel` and the engine's [native
  interface](#the-native-interface) `build.native`. There is no capability: an evaluation has no
  effect.
- **Request**: the engine loads the namespace `build`, for which its resolver gives the bytes of
  the build file. The modules it requires are found by the [resolver](#resolver).
- **Limits**: time, memory and nesting depth come from the
  [configuration](../../build-cli/docs/cli.md#configuration). One budget covers the
  build file and every namespace loaded for it: reading, expansion, evaluation and the natives.
  The time limit is counted on the monotonic clock from the start of the evaluation. The first
  form read for the index has a budget of its own with the same limits.
- **Natives and the end of an evaluation**: a native asks the budget before it handles a text, a
  path, a pattern, a label or the name given to `target`, for 40 bytes for each byte of the
  text, so that a text too long for what the limits leave is a limit failure and not an error
  that a `catch` could see. The
  collection runs under the budget of the evaluation. The limits are checked once more when the
  load of `build` ends with a value and when the collection ends: an evaluation that is then over
  its time or memory limit is that limit failure and declares nothing.
- **File size**: the engine reads at most the memory limit plus one byte of a build file or a
  module. A longer file is a memory limit failure of the evaluation that reads it.
- **Sources**: a file is read once per command and workspace. The bytes that the index read are
  the bytes evaluated, and a module required by several build files is read once. A file that
  was read and cannot be closed is a file that cannot be read, with the system's message.
- **Source names**: the language knows a source by a name that does not say where its project
  lies: `LAYER/PROJECT/build.sexp` for a build file and `LAYER/PROJECT/modules/a/b.sexp` for a
  module, with the layer and the name of its project, in the workspace or external. For a
  workspace project this is the path from the workspace root. Project names are distinct, and so
  are these names. It is the `:source` that a program reads in a location (`ex-location`).
  A diagnostic names the file instead: in every location that the engine prints, on the first
  line and in the chain, `SOURCE` is the absolute path of the file. A text that a program made
  from a location is its own.
- **Determinism**: a build file yields the same declarations whatever files sit beside it,
  given the same modules, and wherever the workspace and the external projects lie.

### The build namespace

Every evaluation loads `build` as the host's own request, so a `:require` of `build`, written in
a build file or in a module, is always the language's refusal `cyclic require: build -> … ->
build`. No file is ever resolved for `build` but the build file being evaluated.
[`describe`](../../build-cli/docs/cli.md#describe) alone loads a module as the host's own
request, without a build file: `build` is then a namespace that cannot be found, as any name
without a `.`.

A `:require` of `hlab-build` is the language's refusal `hlab-build is the root namespace`.

## The native interface

`build.native` is the native namespace of the engine. It has no version (SEXP-LANG-ADR-0002):
its behaviour is this section, checked by the [conformance tests](#conformance-tests). A module
requires it as any namespace, `[build.native :as native]`; the language asks no visibility for a
native namespace, so any namespace may require it. Build files use it through the
[`build.*` namespaces](#vocabulary).

| Native | Arity | Returns |
|---|---|---|
| `RULE`, one for each rule of the schemas that the binary registers | 1 | an unnamed [target value](#target-values) |
| `glob` | 1 | a [glob value](#glob-values) |
| `target` | 2 | a named target value |

- A rule function has exactly the name of its rule: `rust-library` for the rule `rust-library`.
  A schema whose rule is named `glob` or `target` is refused when the rules are registered, and
  so is one whose rule bears a name that the language accepts for no native
  (`Sexp_eval.native_name`): a special form name, `nil`, `true` or `false`. The refusal is
  `reserved rule name RULE: the language accepts no native of that name`.
- The binary `hlab-build` registers `files`, `c-test`, `rust-library`, `rust-staticlib`,
  `rust-binary`, `rust-test`, `ocaml-library`, `ocaml-binary` and `ocaml-test`.
- A rule function or a native namespace that the binary does not register does not exist: its
  use is the language's refusal, located, before anything of the file is evaluated:
  `unresolved symbol: …` for a name, `namespace … cannot be found: REASON` for a namespace.
- A wrong count of arguments is reported by the language, as for any native
  ([calls](../../../foundation/sexp-lang/docs/language.md#calls)).
- An argument of the wrong kind is a `:type` error `NAME: argument N: expected WHAT, got TYPE`,
  as for the [kernel](../../../foundation/sexp-lang/docs/kernel.md#argument-errors). Every other
  refusal of the interface is an error of category `:build/invalid`.
- The natives are pure. An error they raise is located at the call, as the language locates the
  errors of natives.

### Rule functions

`(RULE FIELDS)` checks `FIELDS` against the schema of the rule and returns an unnamed target
value. It declares nothing. `FIELDS` is a map whose keys are the field names as keywords without
namespace (`:run-srcs`) and whose values map to declaration values:

| Language value | Declaration value |
|---|---|
| string | a string |
| keyword without namespace | an atom, the keyword's name (`:c-header` is `c-header`) |
| [glob value](#glob-values) | a pattern, as an item of a list of sources only |
| named [target value](#target-values) | the label `:NAME`, as an item of a list of dependencies only |
| vector or list | the items, in order |
| set | the items, for a field whose schema is a set only |

- A label string `"PROJECT:TARGET"` names a target of a project, the build file's own included.
  A target of the build file itself is referenced by value: the string `":NAME"` is refused.
- Every field of the schema is required. An empty list is written `[]`.
- Lists are not nested: an item is a single value. `concat` joins lists.
- `nil`, booleans, numbers, symbols, keywords with a namespace, maps, functions, errors and
  collections as items are values of the wrong type.
- The schema says whether a list is a set or a sequence, and whether a sequence may repeat an
  item. A set ignores the written order and is sorted; a sequence keeps it.

Checks, in this order; the first that fails is reported:

1. `FIELDS` is a map, else the `:type` error `RULE: argument 1: expected a map, got TYPE`.
2. For each entry in the canonical order of the keys:
   1. the key is a keyword without namespace;
   2. it names a field of the rule;
   3. the checks of the language value: a set given for a sequence; then, in a list of
      dependencies, each item in order (a target value without a name, a string that starts
      with `:`).
3. For each field of the schema, in bytewise order of names:
   1. the field is given;
   2. the schema's checks of its value: the type of the value, then each item in order (its
      type, then its validity), then duplicates.

| Check | Message |
|---|---|
| 2.1 | `RULE: a field name is a keyword without namespace, not KEY` |
| 2.2 | `RULE: unknown field :KEY` |
| 2.3, a set given for a sequence | `RULE: field :KEY: a set has no order, write a vector` |
| 2.3, an unnamed target value | `RULE: field :KEY: a target value that deftarget has not named cannot be referenced` |
| 2.3, a string that starts with `:` | `RULE: field :KEY: a target of this build file is referenced by value` |
| 3.1 | `RULE: missing field :KEY` |
| 3.2, a glob value where the schema takes none, alone or as an item | `RULE: field :KEY: a glob is only valid in a list of sources` |
| 3.2, any other value or item of the wrong type | `RULE: field :KEY: wrong type` |
| 3.2, a string or keyword name that the schema refuses, an invalid label included | `RULE: field :KEY: invalid value` |
| 3.2, an item twice in a set or in a sequence without repetition | `RULE: field :KEY: duplicate item` |

The checks of step 3 are the schema's own, made by the one checker that also checks the fields
of a declaration [bundle](formats.md#declaration-bundle): a fault of step 3 is refused through a
build file, through a library and through a bundle, each in its own words. A bundle has no
language value, so the checks of step 2.3 have no counterpart there, and a label `:NAME` is
valid in it.

### `glob`

`(glob PATTERN)` returns a glob value. The engine core resolves it within the package after
evaluation; it is never a list of paths.

| Case | Category | Message |
|---|---|---|
| `PATTERN` is not a string | `:type` | `glob: argument 1: expected a string, got TYPE` |
| invalid pattern | `:build/invalid` | `glob: invalid pattern PATTERN` |

### `target`

`(target NAME VALUE)` returns the target value `VALUE` named `NAME`. `VALUE` itself is unchanged
and stays unnamed. Build files do not call it: [`deftarget`](#deftarget) expands to it.

| Case | Category | Message |
|---|---|---|
| `NAME` is not a string | `:type` | `target: argument 1: expected a string, got TYPE` |
| `VALUE` is not a target value | `:type` | `target: argument 2: expected a target value, got TYPE` |
| `NAME` is not a name | `:build/invalid` | `target: invalid target name NAME` |
| `VALUE` is already named | `:build/invalid` | `target: the value is already named OTHER` |

The kinds of both arguments are checked first, left to right. The budget is then
[asked](#evaluation) for `NAME`, before the name is checked: a name too long for what the limits
leave is a limit failure, not the `:build/invalid` error.

## Host values

### Target values

A target value is an opaque value of the type `build/target`: `(type x)` is `:build/target`. It
holds the rule, the checked and normalized fields, and a name once `target` gave it one.

- **Printing**: `#<build/target RULE>` unnamed, `#<build/target RULE NAME>` named.
- **Equality**: two target values are `=` when they have the same rule, equal normalized fields
  and the same name or none. Two calls of a rule function with equal fields give equal values;
  naming one value twice gives two different values. The fields hold the label `:NAME` of a target
  value that they reference, so what that value holds takes no part in the equality.
- **Order**: target values are orderable, so they can be map keys and set items: by rule, in
  bytes; then an unnamed value before a named one; then by name, in bytes; then by the bytes of
  the fields as a [declaration set](formats.md#declaration-set) encodes them.
- A target value is not data: it cannot be read, iterated or taken apart, and no native returns
  its fields.

### Glob values

A glob value is an opaque value of the type `build/glob`, printed `#<build/glob PATTERN>`. Two
are `=` when their patterns are equal; they are ordered by the bytes of the pattern. It is not a
list: `count`, `first` and the other natives of the language refuse it with their own `:type`
error.

## `deftarget`

`deftarget` is a macro of `build.core`:

```
(deftarget NAME VALUE)
(deftarget ^{:export :product} NAME VALUE)
```

It expands to `(def NAME (build.native/target "NAME" VALUE))`, in which `NAME` keeps its
metadata and gains `:build/target true`, the mark of a target.

- `:export` on the name exports the target: `:product` to the projects of its product, `:public`
  to every project that may depend on its layer (HOMELAB-ADR-0003). Without it the target is
  private to its project. As any metadata of a definition, the value is evaluated.
- The forms of the expansion carry no location of `build.core`: an error of `target` is located
  at the `deftarget` call, and a name that `def` refuses at the name when it is a symbol, at the
  `deftarget` call otherwise.
- `deftarget` sets the mark last: a `:build/target` written on the name is replaced.
- The name is the target's name. A name that is not a symbol without namespace, a special form
  name, a second definition of a name and a name that the namespace refers (a name of the kernel
  or of `sexp-lang.core`, or one that the build file refers explicitly) are the language's
  refusals of `def`: `malformed def: the name must be a symbol without namespace`,
  `… is a special form and cannot be defined or bound`,
  `… is already defined in this namespace`, `… is already referred from … in this namespace`.
- `deftarget` is a `def`: it is allowed at top level only, and a target is defined after the
  targets that it references by value.
- A wrong count of arguments is the `:arity` error of the macro.

### Collection

After a successful evaluation the engine reads the definitions of the namespace `build`, in
definition order (`Sexp_eval.definitions`), and nothing else: loading a namespace registers
nothing.

- A definition is **marked** when its metadata has the key `:build/target`. Each marked
  definition declares one target, named by the definition.
- A definition without the mark declares nothing, whatever its value: a target value bound by a
  plain `def`, named or not, is only a value. A named one may be referenced: it stands for the
  target that `deftarget` declared.
- The mark and the value are what is read, not the macro that wrote them: the definition
  `(def ^{:build/target true} x (build.native/target "x" …))` written by hand declares the same
  target as `(deftarget x …)`, and is checked as it is.
- Only the namespace `build` is collected. Marked definitions of other namespaces are not read:
  a library declares nothing.
- A reference by value is valid when a marked definition of `build` binds, under the referenced
  value's name, a value `=` to it.

Refusals, `evaluation-invalid`, located at the name of the definition. The definitions are
checked in definition order, each for the first three cases; then the references of each
collected target, in definition order.

| Case | Message |
|---|---|
| `:build/target` other than `true` | `NAME: :build/target must be true` |
| value absent, not a target value, unnamed or named otherwise | `NAME is marked as a target but its value is not a target value named NAME` |
| `:export` other than `:product` or `:public` | `NAME: :export must be :product or :public` |
| reference to a named target value that no marked definition of `build` binds | `NAME references the target value OTHER, which no deftarget of this build file binds` |

Two targets with equal fields are two targets: their names differ.

## Vocabulary

The build vocabulary is library namespaces of the product `build`, each in the project that it
describes. They are modules over `build.native`, read from source.

| Namespace | File | Public names |
|---|---|---|
| `build.core` | `system/build-engine/modules/core.sexp` | `deftarget` (macro), `glob` |
| `build.files` | `system/build-engine/modules/files.sexp` | `files` |
| `build.engine` | `system/build-engine/modules/engine.sexp` | `toolchain-libraries`, `backend-links`, `program-links` |
| `build.rust` | `system/build-rules-rust/modules/rust.sexp` | `rust-library`, `rust-staticlib`, `rust-binary`, `rust-test`; `optimized-fields`, `test-fields`, `archive-link-flags` |
| `build.ocaml` | `system/build-rules-ocaml/modules/ocaml.sexp` | `ocaml-library`, `ocaml-binary`, `ocaml-test`; `compile-flags`, `src-modules`, `library-fields`, `pure-library-fields`, `test-fields` |
| `build.c` | `system/build-rules-c/modules/c.sexp` | `c-test`; `strict-flags` |

- A `build.*` namespace of a rules project may depend on `build.native` or on a `build.*`
  namespace of `build-engine`, and on nothing else: never on a namespace of another rules project.
  A `build.*` namespace of `build-engine` may depend on `build.native` only. Composition across
  vocabularies is written in the build files, which require each of them.
- `build.engine` holds what the engine, the rule backends and the programs that contain the engine
  link. It states `{:export :product}` and requires no namespace. Each of the others states
  `{:export :public}` and requires `build.native` only.
- `glob` and each rule function are the native of the same name, bound by a `def` whose metadata
  gives `:doc` and `:arglists`: a call is a call of the native, and its errors are located at the
  call in the build file.
- A rule function keeps the name of its rule, so that no name of the vocabulary is a name that a
  module refers implicitly, and a target may be named `library` or `test`.
- Values shared by the targets of several build files are public definitions of the namespace of
  what they describe, required and referenced explicitly: a field is never filled in by default.
  A map of several fields is named `…-fields`: a target merges it with its own fields, and the
  rule function still requires every field of its schema.
- The standard library namespaces `sexp-lang.string`, `sexp-lang.set`, `sexp-lang.walk` and
  `sexp-lang.test` state `{:export :public}`. `sexp-lang.core` is referred implicitly and needs
  no visibility.

The shared values, whose texts are in the modules:

| Name | Value | For |
|---|---|---|
| `build.rust/optimized-fields` | `:edition` `:features` `:cfgs` `:optimize` | an optimized Rust target |
| `build.rust/test-fields` | `:edition` `:features` `:cfgs` `:optimize` `:flags` | `rust-test` |
| `build.rust/archive-link-flags` | a value of `:c-link-flags` | what links a Rust static archive |
| `build.c/strict-flags` | a value of `:flags` or `:c-flags` | `c-test`, the stubs of an OCaml target |
| `build.ocaml/compile-flags` | a value of `:flags` | every OCaml target |
| `build.ocaml/src-modules` | a value of `:srcs` | a library or an executable whose code is in `src/` |
| `build.ocaml/library-fields` | `:srcs` `:flags` | `ocaml-library` |
| `build.ocaml/pure-library-fields` | those of `library-fields`, and `:c-stubs` `:c-flags` `:stdlib-libraries` | an `ocaml-library` with no stubs and no toolchain library but `stdlib` |
| `build.ocaml/test-fields` | `:flags` `:c-stubs` `:c-flags` `:wrap-symbols` | an `ocaml-test` with no stubs and no wrapped function |
| `build.engine/toolchain-libraries` | a value of `:stdlib-libraries` | the engine and what contains it |
| `build.engine/backend-links` | a value of `:links` | the `ocaml-library` of a rule backend |
| `(build.engine/program-links ENGINE HEADERS)` | the value of `:links`: `ENGINE` is the target value or the label of the engine, `HEADERS` the C headers of the stubs | an executable or a test that contains the engine |

A build file requires what it uses:

```
(ns build
  {:project "kit-lib" :product "kit"}
  (:require [build.core :refer [deftarget glob]]
            [build.rust :refer [rust-library]]))
```

### Rules and fields

Rules select the toolchain: `rust-*` uses `rust`, `ocaml-*` uses `ocaml`, `c-test` uses `c` and
`files` none. Build files name neither the toolchain nor the platform.

| Rule | Fields |
|---|---|
| `files` | `:kind` `:role` `:srcs` |
| `c-test` | `:srcs` `:flags` `:links` `:c-link-flags` |
| `rust-library`, `rust-staticlib` | `:edition` `:optimize` `:crate` `:flags` `:features` `:cfgs` `:root` `:srcs` `:links` |
| `rust-binary` | those of `rust-library`, and `:output` |
| `rust-test` | those of `rust-library`, and `:run-srcs` |
| `ocaml-library` | `:srcs` `:links` `:flags` `:stdlib-libraries` `:archive` `:c-stubs` `:c-flags` |
| `ocaml-binary` | `:srcs` `:links` `:flags` `:stdlib-libraries` `:c-link-flags` `:output` `:distribution` |
| `ocaml-test` | `:srcs` `:links` `:flags` `:stdlib-libraries` `:c-link-flags` `:c-stubs` `:c-flags` `:run-srcs` `:wrap-symbols` `:executable` |

| Field | Value |
|---|---|
| `:kind` | Keyword: the artifact kind, `:c-header` for C headers or `:data` for plain files. |
| `:role` | String: a leaf name for the dependency mount directory. |
| `:edition` | String: `"2015"`, `"2018"`, `"2021"` or `"2024"`. |
| `:optimize` | String: `"0"`, `"1"`, `"2"`, `"3"`, `"s"` or `"z"`. |
| `:crate` | String: the crate name, `[a-z_][a-z0-9_]{0,63}`. |
| `:flags` | Sequence of strings without repetition. Rust: `"-Cdebuginfo=0"`, `"-Cdebuginfo=1"`, `"-Cdebuginfo=2"`, `"-Cpanic=abort"`, `"-Cpanic=unwind"`, `"-Cdebug-assertions=on"`, `"-Cdebug-assertions=off"`, `"-Coverflow-checks=on"`, `"-Coverflow-checks=off"`, `"-Crelocation-model=pic"`, `"-Ccodegen-units=1"`. OCaml: `"-g"`, `"-opaque"`, `"-no-keep-locs"`; these compilation flags do not affect syntactic discovery. With an empty list, OCaml uses native cross-module optimisation; `"-opaque"` prevents consumers from using this target's CMXs for optimisation. C: `"-O0"`, `"-O2"`, `"-g0"`, `"-fPIC"`, `"-Wall"`, `"-Wextra"`, `"-Werror"`. |
| `:features` | Set of strings: feature names, `[A-Za-z0-9_][A-Za-z0-9_.+-]{0,63}`. |
| `:cfgs` | Set of strings `NAME` or `NAME="VALUE"`. Names match `[A-Za-z_][A-Za-z0-9_]{0,63}`; `_` and `feature` are reserved. Values are literal UTF-8 without NUL, CR, LF and double quote. |
| `:root` | String: the path of the crate root, which resolution requires among the sources. |
| `:srcs` | Rust and OCaml: set of paths and glob values, the compile-time sources. OCaml requires `.ml` and `.mli` paths and at least one `.ml`; a paired implementation and interface share one stem, directory included. The basename begins with an ASCII letter and contains only letters, digits, `_` or `'`; directories may also use `.` and `-`. `files` and `c-test`: non-empty set of paths with distinct basenames; C sources end in `.c`. |
| `:run-srcs` | Set of paths and glob values selected for the test run, apart from `:srcs`: an input that both actions read is in both sets. |
| `:archive` | String: the leaf name shared by the `.cmxa` and `.a` outputs before their extensions. |
| `:c-stubs` | Set of paths and glob values selecting `.c` sources with distinct basenames. |
| `:c-flags` | Sequence of strings without repetition: the C flags of `c-test`'s `:flags`. |
| `:stdlib-libraries` | Sequence of strings without repetition: the additional libraries of the pinned toolchain, currently only `"unix"`. `stdlib` is always available. The [toolchain catalog](formats.md#toolchain-catalog) declares the module names of both. An executable declares every toolchain library that its final link needs. |
| `:c-link-flags` | Sequence of strings without repetition: `"-lunwind"`, `"-lutil"`, `"-lrt"`, `"-pthread"`, `"-lm"`, `"-ldl"`. |
| `:wrap-symbols` | Sequence of strings without repetition: C function names, `[A-Za-z_][A-Za-z0-9_]{0,254}`. |
| `:executable` | Keyword: `:internal` for an executable used only by the test run, or `:restorable` to export it for black-box use after the test passes. |
| `:distribution` | Keyword: `:none` for a single executable bound to the toolchain runtime, or `:relocatable` for an executable launcher and sibling runtime files. |
| `:links` | Sequence without repetition of the targets whose outputs this target consumes: target values and label strings. The order is the native link order. |
| `:output` | String: the executable's file name, a single path component. |

- The schemas are those that the rule backends register; `hlab-build describe` prints them from
  the binary. What each rule does with its fields is the contract of the
  [rule backends](rules.md); what it may link is [resolved by the core](#resolution-by-the-core).
- The selected entry's `target` in the [toolchain catalog](formats.md#toolchain-catalog) supplies
  the action platform.
- A set of features or cfgs is passed only to the target that declares it. It neither selects
  dependencies nor runs probes or build scripts.
- `files` exports each selected file under its basename as a non-executable artifact of the
  declared kind and role. It has no dependencies, actions, toolchain or platform. A consumer that
  accepts the artifact kind uses its resolved dependency mount, not the provider's source
  directory.
- `:kind :data` is for files that no rule interprets, such as the fixtures of a test. No rule may
  link them: they are asked for by label, through
  [`artifacts`](../../build-cli/docs/cli.md#artifacts), which describes them, or
  [`build`](../../build-cli/docs/cli.md#build), which restores them. A source that is
  executable in the workspace is exported as a file that is not.

## Resolution by the core

The engine resolves the declarations against the workspace, outside the evaluation. It resolves
alike the declarations that it evaluated and those of a
[declaration bundle](formats.md#declaration-bundle).

- **Packages**: a package is a directory containing a regular file named exactly `build.sexp`.
  Discovery excludes entries named `.git` and does not follow symbolic links. An entry named
  `build.sexp` that is a symbolic link, directory or any other non-regular file is a `graph`
  error naming the path. Other names, including case variants, are ordinary entries and do not
  mark packages. A project name declared twice is an error. A `modules/` directory is discovered
  as any other: a `build.sexp` under it marks a package, which the layout then refuses.
- **Listing a directory**: a directory is read to its end. An error of the system before the end
  is a directory that cannot be read, not its end: the command fails with exit status 1 and one
  diagnostic, and nothing that depends on the listing is evaluated, executed or published.
  `DIRECTORY` is the absolute path of the directory and the text ends with the system's message:

  | While the command | Diagnostic |
  |---|---|
  | sets the [watch](#provenance-watch-coverage-and-effects) of the workspace or of the `modules/` tree of an external project (`build`, `artifacts`, `plan`) | `error watch-coverage-lost DIRECTORY: MESSAGE` |
  | discovers the packages and the files of a workspace, or lists the namespaces of `describe` | `error graph DIRECTORY: MESSAGE` |

  A change that the watch has seen by then is reported instead, as for any other failure. The
  listing of the scratch directory has [its own rule](execution.md#scratch-reservation-and-cleanup).
- **Layout** (HOMELAB-ADR-0004): every project lives at `<layer>/<project>`, with exactly those
  two path components and the directory name equal to the declared name. In ascending order, the
  layers are `foundation`, `system`, `infrastructure` and `applications`. There is no workspace
  mode that relaxes the layout. All members of a product must share a layer, and no dependency
  may point to a higher layer. No layer exceptions are currently implemented.
- **Identity** (HOMELAB-ADR-0003): the engine indexes projects, products, targets and exports
  from the declarations in each snapshot, not from a central registry. Project names, not
  directory paths, identify both ends of a resolved edge. A move between layers that leaves the
  layout, product membership and dependency rules valid does not require changing any labels.
  This does not permit a project directory to be renamed independently of its logical name.
- **Labels**: a dependency is the label `:TARGET`, which a [target value](#target-values) of the
  build file encodes, or `PROJECT:TARGET`, a label string. A reference within the project names
  a target directly, whether or not it is exported. A reference to another project requires an
  export visible to the consumer. If different spellings resolve to one target, the first
  occurrence determines its place in the resolved list.
- **Visibility**: an unexported target is private to its project. A `:product` export can be
  consumed by projects in its product; a `:public` export is also visible outside the product,
  subject to layer rules: `^{:export :public}` on `archive` in `content-addressed-store` allows
  a consumer in the same or a higher layer to link `"content-addressed-store:archive"`. The
  engine checks the original producer of each artifact forwarded by a backend against the
  receiving target's project; forwarding cannot widen visibility. A forwarded artifact is an
  implicit dependency, not a new source label or a direct link.
- **Inputs**: each literal path must name a regular file of the package. Each glob is matched
  against the package's regular files. Matching nothing is allowed. A symbolic link or special
  file selected by a path or pattern is an error. Package boundaries are never crossed; the
  project layout also rejects nested project declarations.
- **Graph**: dependency cycles, unknown projects or targets, duplicate project names, and
  references that violate layer or visibility rules are `graph` errors. A Rust target's `:root`
  must be a resolved compile input. A package-relative input whose first component is `_outputs`
  is an error (reserved for consumed outputs). What a target may link depends on its rule;
  anything else is an error:

  | Rule | May link |
  |---|---|
  | `rust-library` | `rust-library` |
  | `rust-staticlib` | `rust-library` |
  | `rust-binary`, `rust-test` | `rust-library`, `rust-staticlib` |
  | `c-test` | `files` exporting `c-header`, `rust-staticlib` |
  | `ocaml-library` | `ocaml-library`, `files` exporting `c-header` for its stubs |
  | `ocaml-binary` | `ocaml-library`, `rust-staticlib` |
  | `ocaml-test` | `ocaml-library`, `rust-staticlib`, `files` exporting `c-header` for its stubs |

  `files` has no `:links`. No rule may link a `files` target exporting `data`.

  A Rust library carries its Rust library dependencies transitively. Only a direct link makes a
  crate name available as an extern, using the producer's `:crate` name without renaming.
  Reaching one output through multiple edges is allowed, but different outputs with the same
  linked crate name are a graph error, before any action runs. OCaml links supply compiled
  modules by artifact role; they do not supply undeclared source paths to discovery. List the
  OCaml archives needed by a binary or test in initialisation order in `:links`, even when they
  are also dependencies of a linked library. Interface forwarding does not position native
  archives on the link line. See
  [OCaml discovery and compilation](rules.md#ocaml-discovery-and-compilation).

## Resolver

The resolver maps a namespace name to a module file through the index (HOMELAB-ADR-0003). The
language asks it for every namespace that is not native.

### Finding a module

`PRODUCT.a.b` is the file `modules/a/b.sexp` of exactly one project of the product `PRODUCT`,
among all the projects of the index. `PRODUCT` is the name before the first `.`; each `.` after
it separates a directory. Nothing is declared: a project provides a namespace by holding the
file. Each component of the path under the project directory is a real directory, and the file a
regular file: a symbolic link is refused. The refusal holds for a tree that does not change
during the command: the directories are looked at by name, one after the other, before the file
is opened, and a directory that becomes a link in between is followed. The file itself is
opened without following a link, as a build file is.

A namespace that cannot be found is the language's refusal
`namespace N cannot be found: REASON`, located at the requiring spec. `REASON`, by the first case
that applies:

| Case | `REASON` |
|---|---|
| `N` has no `.` | `a namespace is PRODUCT.NAME` |
| no project of the index has the product | `no project of product PRODUCT` |
| a component that exists is not a directory, or the file is not a regular file, in a project of the product, the first in bytewise order of project names | `PATH is not a directory`, `PATH is not a regular file`, `PATH` absolute |
| no project of the product holds the file | `no project of product PRODUCT has modules/a/b.sexp` |
| two projects hold it | `modules/a/b.sexp is in projects P and Q of product PRODUCT`, the first two in bytewise order |
| the file cannot be read | `PATH: ` and the system's message |

- A component that cannot be looked at is a file that cannot be read, `PATH` being the component.
  This case comes before `no project of product PRODUCT has …`: that project may hold the file.
- The engine keeps, for each namespace looked for, the paths of its candidates: in each project
  of the product, the file and every directory down to it. It asks the budget of the evaluation
  for them before it builds them. A namespace of so many names that these paths exceed what the
  memory limit leaves is a memory limit failure of that evaluation, and nothing is kept.
- The toolchain catalog, a build file and any file outside a `modules/` directory are never
  modules: no namespace name maps to them.
- A module file whose namespace is a native namespace of the engine, `modules/native.sexp` of a
  project of the product `build`, is never read: the native namespace wins.
- The language then refuses a file whose `ns` form declares another name:
  `the source resolved for … declares namespace …`.

### Visibility and layers

A namespace belongs to the project that holds its file; `build` belongs to the project of the
build file. The language asks the resolver about every `:require` written in a module, the
build file included, once both `ns` forms are read and before anything is evaluated. It does not
ask about the implicit `sexp-lang.core` nor about a native namespace.

A namespace states who may require it under `:export` in the attribute map of its `ns` form,
with the values of targets: `{:export :product}` or `{:export :public}`. Without `:export` it is
private to its project. The other attributes are not the engine's and are ignored.

A refused require is the language's refusal
`namespace N cannot be required from R: REASON`, located at the requiring spec. With `P` the
project of the required namespace `N` and `Q` that of the requirer `R`, the checks are, in order:

| Check | `REASON` when it fails |
|---|---|
| the `:export` of `N`, when stated, is `:product` or `:public` | `N states an :export that is neither :product nor :public` |
| the layer of `P` is `foundation`, `system`, or the layer of `Q` or a lower one | `N is in layer LAYER, above what project Q in LAYER may require` |
| `P` is `Q`, or `N` states an `:export` | `N is private to project P` |
| `P` is `Q`, or `N` is `:public`, or both projects have one product | `N has product visibility (PRODUCT, not PRODUCT)`, the product of `P` then that of `Q` |

- The layer rule is that of declaration files (HOMELAB-ADR-0010): a build file and every
  namespace loaded for it belong to the build system, so a `foundation` build file may require a
  `system` namespace, and nothing reaches above `system` but the files of a higher layer
  themselves. The rule is checked on each require, for the two projects it links.
- The implicit require of `sexp-lang.core` is checked for its layer as a written require is, and
  for nothing else: the language library needs no visibility. The language does not ask the
  resolver about it, so the engine applies the layer rule itself, with the language library as
  `P` and, as `Q`, the project of the namespace that implies the core. `REASON` is
  `sexp-lang.core is in layer LAYER, above what project Q in LAYER may require`:
  - for `build`, the core is not served: the language's refusal
    `namespace sexp-lang.core cannot be found: REASON`, located at the `ns` list of the build
    file;
  - for a module `N` that implies the core, the require of `N` is refused, after the four checks
    of the table: `namespace N cannot be required from R: REASON`, located at the requiring
    spec, `Q` being the project of `N`. A namespace that states `{:sexp-lang/core false}`
    implies no core and is not concerned.
- A definition that is private to its namespace is the language's refusal `… is private to …`,
  on a use as on a `:refer`.

### Imports and artifact edges

The two graphs of HOMELAB-ADR-0010 are checked apart, each by its owner:

- An import cycle is the language's load refusal `cyclic require: a -> b -> a`, reported as
  `evaluation-load` before anything is evaluated.
- An artifact cycle is the graph's `graph` error `cycle in target graph`, found when the graph is
  ordered. Within one build file references by value cannot form a cycle; label strings can.
- A require creates no artifact edge, and an artifact edge needs no require. The layer and
  visibility rules of artifact edges are those of the graph, unchanged.

## Diagnostics

An evaluation that does not end with a value fails the command with exit status 1 and one
diagnostic on standard error ([CLI errors](../../build-cli/docs/cli.md#errors-and-exit-status)).
`BUILD-FILE` is the absolute path of the build file being indexed or evaluated. For a module that
[`describe`](../../build-cli/docs/cli.md#describe) loads, the module file takes its place, and the
namespace of the module that of `build` in [the chain](#the-chain).

| Outcome | Code | First line after `error CODE ` |
|---|---|---|
| reader refusal | `evaluation-syntax` | `LOCATION: MESSAGE` |
| analysis refusal | `evaluation-analysis` | `LOCATION: MESSAGE` |
| load refusal | `evaluation-load` | `LOCATION: MESSAGE` |
| uncaught error of category `:build/invalid` | `evaluation-invalid` | `LOCATION: MESSAGE` |
| any other uncaught error | `evaluation-runtime` | `LOCATION: MESSAGE` |
| refusal of the index or of the collection | `evaluation-invalid` | `LOCATION: MESSAGE` |
| time limit | `evaluation-time-limit` | `BUILD-FILE: evaluation exceeded its time limit` |
| memory limit | `evaluation-memory-limit` | `BUILD-FILE: evaluation exceeded its memory limit` |
| depth limit | `evaluation-depth-limit` | `BUILD-FILE: evaluation exceeded its depth limit` |
| a limit missing from the configuration | `evaluation-limit-missing` | `configuration requires every evaluation limit` |

- `MESSAGE` is the language's or the engine's text, on one line: a line feed in it is written
  `\n`, in the first line as in a line of the chain.
- `LOCATION` is where the refusal or the error is, which may be in a module. A refusal or an
  error without location is written `BUILD-FILE: MESSAGE`.
- A name outside the language is an analysis refusal: the code `evaluation-prohibited` of
  version 3 no longer exists.
- The engine asks for no cancellation, so no evaluation ends cancelled or on a grace period.
- A defect of a native is a defect of the engine, not a diagnostic of the build file.

### The chain

A diagnostic with a `LOCATION` is followed by its chain, one line each, indented by two spaces,
in this order:

1. The frames of the error's trace or of the refusal's expansions, innermost first:
   `in LABEL (LOCATION)` for a call, `in LABEL` when the call has no site, and
   `expanding LABEL (LOCATION)` for an expansion.
2. Each cause of the error, outermost first: `caused by LOCATION: MESSAGE`, or
   `caused by MESSAGE` without location.
3. The requires that lead to the failing module, from it back to `build`:
   `required by NAMESPACE (LOCATION)`, the location being the spec that requires it, or
   `required implicitly by NAMESPACE (LOCATION)`, the location being the `ns` form, for
   `sexp-lang.core`. The path is the one by which the load first reached the module: depth
   first, `sexp-lang.core` before the specs, the specs in order.
4. `evaluating BUILD-FILE`, always.

The failing module is the one being evaluated for an analysis refusal or an error; for a load
refusal and a reader refusal, the module whose source holds the location. When it is `build`,
step 3 gives no line.

A refusal of the index or of the collection has no frame, no cause and no require: its chain is
the line `evaluating BUILD-FILE` alone, also for the build file of an external project, which is
indexed and never evaluated. A limit failure and a `graph` refusal have no location and no chain.

The chain is built once the evaluation has ended, under a budget of its own with the limits of the
evaluation, which covers its frames, its causes and the `ns` forms read again for its requires.
Exceeding one of these limits is that limit failure, reported instead of the diagnostic. The
number of lines has no other bound, and the command line writes them one at a time.

```
error evaluation-runtime /w/system/build-rules-rust/modules/rust.sexp:14:5: first: argument 1: expected a sequence, got string
  in first (/w/system/build-rules-rust/modules/rust.sexp:14:5)
  expanding defn (/w/system/build-rules-rust/modules/rust.sexp:13:1)
  in release-flags (/w/foundation/p/build.sexp:9:12)
  evaluating /w/foundation/p/build.sexp
```

## Provenance, watch coverage and effects

- **Files read**: evaluating a workspace opens the directories that discovery lists, the build
  files of the workspace and of the external projects, and the module files that the resolver
  finds. It looks for a module file in the projects of its product without opening anything
  else, and starts no process. The catalog is read only by the commands that plan actions.
- **Provenance**: the sources of an evaluation are those that the language reports
  (`Sexp_eval.sources`): the build file and every module read for it, those of a refused load
  included.
- **Watch coverage**: `build` and `plan` cover every source before reading it, until the
  results that depend on it are validated (BUILD-ADR-0002). A covered change is
  `inputs-changed`, and lost coverage `watch-coverage-lost`. Covered are:
  - the bytes of each build file and module read, in the workspace or in an external project,
    and of each candidate that the resolver finds to be a regular file;
  - for each namespace resolved, the candidate file `modules/a/b.sexp` and its directories in
    every project of the product, so that a module that appears, disappears or moves is seen:
    the workspace watch covers every directory of the workspace, and a candidate that is absent
    is covered by the nearest directory that exists;
  - each external project: the entries of its directory, its `build.sexp` and its `modules`
    among them, and every directory of its `modules/` tree. The engine covers the directory when
    the index has resolved its path and before it looks at anything in it, and nothing of the
    project is read under another path: an external project is read covered or not read at all,
    whether its directory exists when the command starts or appears while it runs. A directory
    that cannot be covered then is `watch-coverage-lost`. A symbolic link that leads to the
    directory is not covered, no more than one that leads to the workspace root: once resolved,
    it is not followed again.
  `evaluate`, `summarize`, `affected` and `describe` establish no coverage: they describe the
  files as they read them.
- **Second measurement**: a watch does not see a write through a shared mapping that exists
  already. `build` therefore keeps the reference of the bytes that it read from each build file
  and each module, the build files of the external projects included, and from the catalog, and
  measures these files again each time it validates an action, as it measures the sources of
  that action again ([build](../../build-cli/docs/cli.md#build)). A file that no longer has the
  bytes read is `inputs-changed`, `PATH changed after it was read`, for the first such file in
  the order of reading; the attempt is rejected and nothing is published. The files are
  measured once for each validation, whatever the number of targets they declared. `plan`
  publishes nothing and measures nothing again.
- **Declaration bundle**: with `--declarations`, the bundle takes the place of the build files
  and of the modules in the second measurement. `build` reads the bundle once, through the path
  that it was given, and measures that path again at each validation against the bytes that it
  decoded. A bundle that changes during the build is `inputs-changed`,
  `PATH changed after it was read`, with the path as it was given, whatever the change: the
  file is written in place or through a mapping, another file is renamed over it, it is
  removed or moved, or a link of the path is redirected. In each case the path no longer leads
  to the bytes that were decoded.
  - No watch is set on the bundle: the watch of a file that is replaced is lost, which would be
    reported as `watch-coverage-lost` and not as the change that it is. The second measurement
    alone decides, when an action is validated; a build that validates no action publishes
    nothing.
  - A bundle that lies in the workspace is also covered by the watch of the workspace, as every
    file there is: a change of it that the watch sees is reported first, as
    `ROOT changed during the build`, which is `inputs-changed` too.
  - `plan` reads the bundle once and does not look at it again.
- **Keys**: the bytes of a build file or module never enter an action key as what was
  evaluated. A build file or a module is an input of an action only when a target selects it as
  a source, as any other file of its package: its bytes are then hashed as a source is. Reuse
  follows the normalized declarations: an edit that leaves them equal executes nothing.

## Toolchain catalog

`toolchains.sexp` is a data file (SEXP-LANG-ADR-0001): the engine reads it with the reader's
data profile, all forms at once, and evaluates nothing. Its text, its
[forms](formats.md#toolchain-catalog) and the [toolchain
identities](formats.md#toolchain-identity) are unchanged.

- **Limits**: the catalog is read under a budget of its own with the three evaluation limits of
  the [configuration](../../build-cli/docs/cli.md#configuration), as a first form is: no limit
  is fixed here. The engine reads at most the memory limit plus one byte of the file. Exceeding
  a limit is the `toolchain` error `PATH: reading the catalog exceeded its KIND limit`, `KIND`
  being `time`, `memory` or `depth`. A command that reads the catalog needs the three limits,
  with `--declarations` too: one that is missing is `evaluation-limit-missing`, before the
  catalog is read.
- **Work under the limits**: the checks of the catalog's own forms run under the budget of the
  reading. Before it handles a path, the engine asks the budget for 40 bytes for each byte of
  the path, as a [native](#evaluation) does for a text; it asks it again for a member whose
  ancestors it compares with the other members, and for each ancestor before it builds it, for
  the bytes of that ancestor. A limit that this work exceeds is the limit failure, even when a
  later form of the catalog is invalid: the limits are checked before a refusal of the
  catalog's own forms is reported.
- The first form is the list `(toolchain-catalog 2)`; names, component references and location
  tags are symbols; hosts, targets and paths are strings. Comments are `;` to the end of the
  line and `#_`.
- **Refusals**, `toolchain` errors `PATH:LINE:COLUMN: MESSAGE`:
  - any reader refusal of the data profile, a code notation among them
    (`not a data value: quote`): the whole file is validated first, so an invalid last form
    refuses the catalog even when the forms before it are valid;
  - a first form that is not `(toolchain-catalog 2)`, or no form:
    `expected (toolchain-catalog 2) as the first form`, located at the first form, or at line 1,
    column 1 of an empty file;
  - the refusals of the catalog's own forms, whose texts did not change with the reader, located
    at the offending form when it carries a location, which a symbol and a collection do. A
    string, a number, a keyword, a boolean and `nil` carry none
    ([profiles](../../../foundation/sexp-lang/docs/language.md#profiles),
    [analysis refusals](../../../foundation/sexp-lang/docs/language.md#analysis-refusals)): a
    refusal of one of them is located at the list that holds it.
- A build file cannot require the catalog: no namespace name maps to a file at the workspace
  root.

## Converting from version 3

A build file is converted form by form. The converted file declares the same project: its
declaration set is byte for byte the one of the version 3 file, but for the name of a target
that cannot keep it (**Collisions**).

| Version 3 | Common language |
|---|---|
| `(build-language 3)` and `(project "P" #:product "Q")` | `(ns build {:project "P" :product "Q"} (:require …))` |
| `(RULE "name" #:key value …)` | `(deftarget name (RULE {:key value …}))`, with `RULE` referred from its namespace |
| `(export #:target ":name" #:visibility 'product)` | `^{:export :product}` on the name of that `deftarget`; `'public` is `:public` |
| `#:key` | `:key` |
| `'()`, `null`, `(list)` | `[]` |
| `'("a" "b")`, `(list "a" "b")` | `["a" "b"]` |
| `(glob "p")` | `(glob "p")`, with `glob` referred from `build.core` |
| quoted symbol as a field value: `'c-header`, `'internal`, `'none` | keyword: `:c-header`, `:internal`, `:none` |
| `":name"` in `#:links` | `name`, the target value |
| `"project:name"` in `#:links` | `"project:name"`, unchanged, the build file's own project included |
| `(define x value)` | `(def x value)` |
| `(define (f a b) body)` | `(defn f [a b] body)` |
| `(lambda (a) body)` | `(fn [a] body)` |
| `let*`, `letrec` | `let`, which binds in order; a recursive function is a `defn` |
| `(let ((a x) (b y)) body)` | `(let [a x b y] body)` when no init uses a name that an earlier binding of the same `let` binds; otherwise as **Parallel `let`** says |
| `(cond (t e) … (else e))` | `(cond t e … :else e)` |
| `when`, `unless`, `begin` | `when`, `when-not`, `do` |
| `and`, `or`, `not`, `if`, `map`, `filter`, `reverse`, `cons` | the same names |
| `car`, `cdr`, `length`, `append` | `first`, `rest`, `count`, `concat` |
| `(pair? x)` | `(and (sequential? x) (not (empty? x)))`; `(seq x)` only as a condition on a value that is always a list (**`pair?` and `null?`**) |
| `(null? x)` | `(and (sequential? x) (empty? x))`; `(empty? x)` only on a value that is always a list |
| `(foldl f init l)` | `(reduce (fn [acc x] (f x acc)) init l)` |
| `string-append`, `string=?`, `equal?` | `str`, `=`, `=` |
| `symbol->string`, `number->string` | `name`, `str` |
| `#t`, `#f` | `true`, `false` |
| `;` comment, `#;` before a datum, `#\| \|#` | `;` comment, `#_` before a form, `;` on each line |

What to watch:

- **Order**: a name is used after its definition. A target comes after the targets that it
  references by value, and a `def` after the targets it lists: the forms of a file may have to
  be reordered. The declaration set does not depend on the order of the file.
- **Labels**: `":name"` becomes the value, which the engine encodes as the label `:name`: the
  bytes are those of version 3. A label that names the build file's own project in full
  (`"vectors:stat"`) stays the string it was: `:stat` and `vectors:stat` are different bytes.
- **Sequences**: the items of `:links`, `:flags` and the other sequences keep their written
  order, the value that replaces `":name"` at the place of the string.
- **Empty lists**: every field stays required. `[]` is the empty list; `nil` and a missing field
  are refused.
- **Atoms**: a quoted symbol is no longer an atom; a keyword is. A string is not a keyword.
- **Exports**: the export moves to the `deftarget` of its target. The exports of the encoded
  project are sorted by target, whatever the order of the file.
- **Fields**: a field written twice is the reader's refusal
  `duplicate key in a map literal: …`. Field order is free.
- **Names**: a target takes its name from a symbol, so a name is never computed. A helper that
  took the name as an argument returns the unnamed value, and each use gets its `deftarget`.
- **Parallel `let`**: the `let` of version 3 evaluates every init outside of it: a binding does
  not see the others. The `let` of the language binds in order: an init sees the bindings
  written before it. With an outer `a`, `(let ((a "inner") (b a)) b)` is the outer `a` in
  version 3, and `(let [a "inner" b a] b)` is `"inner"`: converted as it is, the file still
  evaluates and may declare something else. When an init uses a name that an earlier binding of
  the same `let` binds, the scope is kept in one of three ways: the binding that shadows is
  written after the inits that use the outer name (`(let [b a a "inner"] b)`); it is renamed,
  with its uses in the body (`(let [a2 "inner" b a] b)`); or, when two bindings use each
  other's outer name, the inits are bound first under new names
  (`(let ((a b) (b a)) …)` is `(let [a2 b b2 a a a2 b b2] …)`). `let*` and `letrec` bind in
  order in version 3 too and convert as they are.
- **`pair?` and `null?`**: both accept any value and return a boolean: `(pair? "abc")` and
  `(null? "abc")` are `#f`. `seq` returns a sequence or `nil`, never `true`: `(= (seq x) true)`
  is always `false`, where `(equal? (pair? x) #t)` was not. `seq` and `empty?` raise
  `seq: argument 1: expected a sequence, got TYPE` for a string, a number or a keyword.
  `(and (sequential? x) (not (empty? x)))` and `(and (sequential? x) (empty? x))` accept any
  value and return a boolean, as `pair?` and `null?` do. `(seq x)` and `(empty? x)` are enough
  as the condition of an `if`, a `when` or a `cond` on a value that is always a list.
- **Collisions**: a target takes its name from its definition, and the language refuses some
  definitions that version 3 accepted as target names ([`deftarget`](#deftarget)):
  - a special form name (`if`, `def`, `do`), and `nil`, `true` and `false`, which are not
    symbols: no definition can bear one;
  - a public name of the kernel (`count`), which every namespace refers;
  - a public name of `sexp-lang.core` (`map`), in a build file that refers the core, as every
    build file that requires the build vocabulary does: `build.core` uses the core;
  - a name that the build file refers explicitly: a rule function, `glob`, `deftarget`.

  In the first three cases the target cannot keep its name: it is renamed, with the labels that
  name it, and its declaration set differs from the one of version 3 by that name. In the
  last, the name is kept by requiring the namespace through an alias instead of referring the
  name (`[build.files :as f]`, then `(f/files …)`). No target of the repository, of its
  fixtures and of its tests has a name of the first three kinds.
- **Helpers**: a `define`d list becomes a vector; a vector of target values is defined after
  them.

The two examples are the build files of `main` at `e7c8dad`, converted. They are examples of the
conversion, not the current files.

`foundation/content-addressed-store/build.sexp`:

```
(ns build
  {:project "content-addressed-store" :product "content-addressed-store"}
  (:require [build.core :refer [deftarget glob]]
            [build.files :refer [files]]
            [build.rust :refer [rust-library rust-staticlib rust-binary rust-test]]
            [build.c :refer [c-test]]))

(deftarget ^{:export :public} header
  (files
    {:kind :c-header
     :role "content_addressed_store"
     :srcs ["include/hlab-cas.h"]}))

(deftarget lib
  (rust-library
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "2"
     :crate "content_addressed_store"
     :flags ["-Cpanic=unwind"]
     :root "src/lib.rs"
     :srcs [(glob "src/*.rs")]
     :links []}))

(deftarget ^{:export :public} archive
  (rust-staticlib
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "2"
     :crate "content_addressed_store"
     :flags ["-Cpanic=unwind" "-Crelocation-model=pic"]
     :root "src/lib.rs"
     :srcs [(glob "src/*.rs")]
     :links []}))

(deftarget ^{:export :public} test-tool
  (rust-binary
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "2"
     :crate "cas_test_tool"
     :flags ["-Cpanic=abort"]
     :root "tests/tool.rs"
     :srcs ["tests/tool.rs"]
     :links [lib]
     :output "cas-test-tool"}))

(deftarget test
  (rust-test
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "0"
     :crate "content_addressed_store"
     :flags []
     :root "src/lib.rs"
     :srcs [(glob "src/*.rs") "tests/unit.rs" "tests/canonical.rs" "tests/import.rs"
            "tests/canonical.tsv" "tests/blake3-official.tsv"]
     :run-srcs []
     :links []}))

(deftarget caller
  (c-test
    {:srcs ["tests/caller.c"]
     :flags ["-O2" "-Wall" "-Wextra" "-Werror"]
     :links [header archive]
     :c-link-flags ["-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"]}))
```

`system/build-engine/build.sexp`:

```
(ns build
  {:project "build-engine" :product "build"}
  (:require [build.core :refer [deftarget glob]]
            [build.ocaml :refer [ocaml-library ocaml-test]]))

(def c-flags ["-O2" "-Wall" "-Wextra" "-Werror"])

(deftarget ^{:export :product} library
  (ocaml-library
    {:archive "build_engine"
     :c-stubs [(glob "src/*_stubs.c")]
     :c-flags c-flags
     :stdlib-libraries ["unix"]
     :srcs [(glob "src/*.ml") (glob "src/*.mli")]
     :flags []
     :links ["build-lang:library" "content-addressed-store:header"]}))

(deftarget boundary
  (ocaml-test
    {:executable :restorable
     :srcs ["tests/boundary.ml"]
     :c-stubs ["tests/ownership.c"]
     :c-flags c-flags
     :flags []
     :links ["build-lang:library" library "build-rules-rust:library" "build-rules-ocaml:library"
             "build-rules-c:library" "content-addressed-store:header"
             "content-addressed-store:archive"]
     :stdlib-libraries ["unix"]
     :c-link-flags ["-lunwind" "-lutil" "-lrt" "-pthread" "-lm" "-ldl"]
     :wrap-symbols ["hlab_cas_store_open" "hlab_cas_store_close" "hlab_cas_hash_file"
                    "hlab_cas_put_file" "hlab_cas_contains" "hlab_cas_materialize_blob"
                    "hlab_cas_error_free" "hlab_cas_blake3"]
     :run-srcs ["tests/fixtures/ocaml-discovery.sexp.in" "tests/vectors/config.in"
                "tests/vectors/driver.sh" "tests/vectors/expected.tsv"
                "tests/vectors/launcher.sh" (glob "tests/vectors/workspace/**")]}))
```

## Conformance tests

The behaviour of `build.native` is defined by this reference and checked by conformance tests
that are written from it, not from the implementation (SEXP-LANG-ADR-0002).

- **Where**: the corpus `system/build-engine/tests/corpus/native/*.cases`, run by
  `system/build-engine/tests/native_test.ml`, the OCaml test target `build-engine:native`. The
  program registers the backends that `hlab-build` registers and creates the interface as the
  engine does.
- **Cases**: the format of the language's [kernel
  corpus](../../../foundation/sexp-lang/tests/corpus/kernel/README.md). Each case is the body of
  a module, after the line `(ns build {:project "case" :product "case"} (:require [build.native
  :as n]))`, loaded as `build` with the kernel and `build.native` as the only interfaces. Its
  value is that of its definition `result`. A case expects `value TEXT`,
  `error :CATEGORY MESSAGE` with `at LINE:COLUMN`, or `refused LINE:COLUMN MESSAGE`.
- **Coverage**: the program lists the natives of the interface from its description
  (`Sexp_describe.interface`) and the fields of each registered schema, and fails when a native
  or a field has no case. A case names what it covers in its identifier: `RULE`, `RULE/FIELD`,
  `glob`, `target`.

What the corpus checks:

- the interface described: one native for each registered rule, under the rule's name, with the
  arity 1; `glob` with 1 and `target` with 2; nothing else;
- for each rule function: a call without argument and one with two, reported as a wrong count; an
  argument that is not a map; a key that is not a keyword without namespace; an unknown field; each
  field missing in turn; a complete call, which returns `#<build/target RULE>`;
- for each field of each rule: a value of the wrong type and a `nil`; an invalid value for each
  kind of text that the schema takes (an enumeration, a path, a leaf name, an identifier, a
  setting); a glob where none is valid; for a set, a duplicate, and equal values from a vector
  in another order and from a set; for a sequence, a duplicate when the schema refuses it, a set
  given, and two orders giving values that are not `=`; for dependencies, a named target value,
  an unnamed one, a label string, `":name"` and an invalid label;
- the order of the checks, with two faults in one call;
- lists: a vector, a list from `concat` and a nested vector;
- `glob`: valid patterns, each invalid construct, an argument that is not a string, equality,
  order and printing, and the kernel's refusal to count or iterate it;
- `target`: naming, each refusal, the unnamed value left unchanged, equality of two values
  named alike and inequality of two names, printing, and target values as set items in their
  order;
- purity: each case is evaluated twice, in fresh evaluations, with the same outcome.

The other behaviours of the host (the index, the resolver, visibility and layers, collection,
the declaration sets of build files, diagnostics and their chain, provenance) are checked by
`system/build-engine/tests/host_test.ml`, the target `build-engine:host`, on workspaces that it
writes; the command line is checked by the [scenarios of
`build-systemtest`](../../build-systemtest/docs/cases.md).
