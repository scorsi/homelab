# Package files

This is the reference of package files and of the package host, the part of `hlab-package` that
evaluates them (PACKAGE-ADR-0001). It applies HOMELAB-ADR-0003, HOMELAB-ADR-0010,
SEXP-LANG-ADR-0001 and SEXP-LANG-ADR-0002. The language is specified by the
[language reference](../../../foundation/sexp-lang/docs/language.md); what that reference fixes
is linked, not repeated. The package host follows the build host of the engine wherever the two
do the same thing: the [build file reference](../../build-engine/docs/build-files.md) is cited
for the rules that are the same, and this document states every difference.

Message texts, error categories and locations are the contract. In them, upper-case words stand
for the offending text, name or path; values are printed with the
[canonical printer](../../../foundation/sexp-lang/docs/language.md#canonical-printing-of-data).
A string refused as a name, a label or a path is written as it is, without quotes. A location
is `SOURCE:LINE:COLUMN`, as the language counts them; in a diagnostic, `SOURCE` is the absolute
path of the file.

## Names

- A **name** (project, product, target or package) matches `[a-z][a-z0-9-]{0,63}`.
- A **label** is `PROJECT:NAME`, two names: `PROJECT:TARGET` names a build target, and
  `PROJECT:PACKAGE` a package. A path is never an identity (HOMELAB-ADR-0003).
- An **entry name** is what one entry of a tree of the store is named: 1 to 255 bytes of valid
  UTF-8, without NUL and without `/`, and neither `.` nor `..`.
- A **tree path** is one or more entry names joined by `/`, at most 4,095 bytes long. It is
  relative to the root of a package tree. Its **leaf** is its last entry name, and its
  **directory** what precedes the last `/`, or the root of the tree when it has no `/`.
- A **platform** is 1 to 64 bytes among the ASCII letters, the digits, `_`, `-` and `.`, such
  as `x86_64-unknown-linux-gnu`: what a candidate is asked for and what a node records. A
  toolchain declares its `target` in the
  [toolchain catalog](../../build-engine/docs/formats.md#toolchain-catalog) as a token of the
  same characters, whose length the engine does not bound: a longer one is a valid token, and
  the platform of no candidate.
- A **command name of a built package** is a name that starts with `hlab-` and is longer than
  that prefix (HOMELAB-ADR-0003).
- A **path**, in the configuration and for a project directory, is relative: non-empty UTF-8
  components separated by `/`, none of which is `.` or `..`, without NUL.
- The **layers** are `foundation`, `system`, `infrastructure` and `applications`, lowest first.

## What a package is

A package says what is installed together. Where its files come from is exactly one of two
origins:

| Origin | Field | Files | Declared | Commands |
|---|---|---|---|---|
| built | `:build` | The exports of build targets of the homelab, built by `hlab-build`. | In the project that builds them, in its package file. | Start with `hlab-`. |
| fetched | `:fetch` | Remote software, fetched and pinned, never built here. | Under `packages/`. | Keep their own names. |

**Only built packages exist.** A declaration with `:fetch` is refused as not implemented
([`package`](#package)), and how a fetched package is declared, fetched and laid out is not
designed. Nothing below describes one.

A package is not a target: it never enters the build graph, and `hlab-build` never reads a
package file.

## Package file

A project that builds something to install holds one package file: a regular file named exactly
`package.sexp`, in the project's directory, beside its `build.sexp`. A project with nothing to
install holds none.

The file is a module of the language named `package`:

```
(ns package DOCSTRING? {ATTRIBUTE*}? (:require SPEC*)*)
FORM*
```

- The project is named once, by its build file: the package file states neither its project
  nor its product.
- The attribute map may hold `:doc` and `:sexp-lang/core`, which the language reads, and
  nothing else. A package file states no `:export`: [it cannot be
  required](#the-package-namespace).
- Everything else about the `ns` form is the language's
  ([modules](../../../foundation/sexp-lang/docs/language.md#modules-and-the-ns-form)) and is
  checked when the file is evaluated.
- A file named `package.sexp` anywhere else than beside a build file is not a package file and
  is never read: a directory without `build.sexp` is not a project. `packages/` is not read.
- `hlab-build` gives the name no meaning: for the build engine a `package.sexp` is an ordinary
  file of its project, which no build file of the repository selects as a source.

The repository holds two package files. That of the `hlab-build` command,
`system/build-cli/package.sexp`:

```clojure
(ns package
  (:require [package.core :refer [defpackage flat]]))

; TODO: requires the packages `sh`, `ocaml`, `rust`, `zig`: not declared yet, assumed present.
(defpackage ^{:export :public} hlab-build
  {:build    [(flat "hlab-build")]
   :commands ["hlab-build"]
   :requires []})
```

`"hlab-build"` in `:build` is the target `hlab-build` of the file's own project, `build-cli`.
The package requires no package: those that it really needs are not declared yet, nothing
stands in for them, and the comment names them.

That of the `hlab-package` command, `system/package-cli/package.sexp`:

```clojure
(ns package
  (:require [package.core :refer [defpackage]]))

; TODO: requires the package `sh`, for the launcher: not declared yet, assumed present. The
; toolchains are needed by `hlab-build`, which this package requires, and not by it.
; TODO: the directory `hlab-package` exists only to keep two relocatable OCaml distributions
; apart: each carries `ld-linux-x86-64.so.2`, `libc.so.6` and `libm.so.6`. With this one at the
; root as that of `hlab-build` is, two packages would provide these three paths, which is refused
; even when the bytes are equal. The directory goes away once the C runtime is a package that both
; require and the OCaml build no longer delivers these files (ADR backlog).
(defpackage ^{:export :public} hlab-package
  {:build    [{:target "hlab-package" :outputs :all :directory "hlab-package"}]
   :commands ["hlab-package"]
   :requires ["build-cli:hlab-build"]})
```

- It writes its [placement](#placements) in full, since [`flat`](#vocabulary) places at the root
  of the tree: every export of the target `hlab-package` goes to the directory `hlab-package`, so
  that the path of the command is `hlab-package/hlab-package`.
- The directory answers to the [collisions](candidates.md#the-candidate) between two packages of
  one candidate, which `hlab-package` and the package that it requires always are.
- `"build-cli:hlab-build"` is a package of another project, named by its label. It is exported,
  as another project may require it only then.

## Projects and the index

The index is built before any evaluation, from the first form of every build file, without
evaluating anything. It holds, for each project, its name, product, layer and directory, and
whether it has a package file. It is the index of the build engine
([projects and the index](../../build-engine/docs/build-files.md#projects-and-the-index)),
built by the same rules from the same files, with the differences that this section states.

| Kind | Named by | Packages |
|---|---|---|
| workspace project | a directory of the workspace that holds a regular file `build.sexp` | those of its package file, if it has one |
| language library | the configuration line `language-library PATH` | as a workspace project when `PATH` is relative; none when it is absolute |
| namespace project | each configuration line `namespace-project ABSOLUTE_PATH` | none |

- **Discovery**: a project directory of the workspace is a directory that holds a regular file
  named exactly `build.sexp`. Discovery excludes entries named `.git` and follows no symbolic
  link. An entry named `build.sexp` that is not a regular file is refused. A directory is read to
  its end: an error of the system in between is a directory that cannot be read, not its end.
- **First form**: the index reads the first form of each build file with the reader's code
  profile, one form only, and takes the keys `:project` and `:product` of its attribute map as
  they are read. It reads no other key and checks none: the build engine owns the form of a
  build file and refuses what it does not accept when it is run.
- **Layout** (HOMELAB-ADR-0004): a workspace project is at `LAYER/NAME`, exactly two
  components, the directory named after the project and its parent after a layer, which is the
  project's layer. An external project's directory, as the configuration writes it, ends with
  the same two components.
- **External projects**: an absolute `language-library` path and every `namespace-project`
  path name a directory outside the workspace that holds a regular file `build.sexp`. The host
  reads its first form and serves the modules under its `modules/`. It has no package: a
  `package.sexp` in it is not read, and no label may name it. The directory is resolved once,
  with its symbolic links followed, and everything of the project is read under the resolved
  directory; its `build.sexp` is opened without following a link. Whether it lies outside the
  workspace is decided on resolved paths.
- **Language library**: it is of the product `sexp-lang` and holds the regular file
  `modules/core.sexp`.
- **Package files**: a workspace project has a package file when its directory holds an entry
  named `package.sexp`. The entry is looked at when the index is built; it is read only when a
  package of the project is asked for ([which files are evaluated](#evaluation)).
- **Index order**: the workspace projects in bytewise order of their directories, then the
  external language library, then the namespace projects in configuration order.

Refusals. All have the code `index`, but a limit exceeded while a first form is read, which is
the [limit failure](#diagnostics) of that build file. Those of one build file end the reading;
the others are checked once every first form is read, in the order of the table, each in index
order. `WHERE` is the directory of a workspace project relative to the workspace root, and the
absolute directory of an external one, as the configuration writes it. `BUILD-FILE` is the
absolute path of a build file, under the directory that an external one resolved to; the other
paths of an external project are written as the configuration writes its directory. A directory
named twice has its build file read once.

| Case | Text after `error index ` |
|---|---|
| the workspace root is not a directory, or does not exist | `ROOT is not a directory` |
| a directory or a build file cannot be read | `PATH: ` and the system's message |
| a workspace entry named `build.sexp` that is not a regular file | `PATH: build file is not a regular file` |
| an external directory inside the workspace that is not one of its project directories | `PATH: external project inside the workspace` |
| an external directory whose `build.sexp` is not a regular file | `PATH/build.sexp: build file is not a regular file` |
| a reader refusal of a first form, invalid UTF-8 in the file included | `BUILD-FILE:LINE:COLUMN: MESSAGE`, the reader's |
| no form, or a first form that is not a list starting with the symbols `ns` and `build` | `BUILD-FILE: a build file starts with (ns build {:project "NAME" :product "NAME"} ...)` |
| no `:project`, or one that is not a string holding a name | `BUILD-FILE: attribute :project must be a name` |
| no `:product`, or one that is not a string holding a name | `BUILD-FILE: attribute :product must be a name` |
| project outside `LAYER/NAME` | `WHERE/build.sexp: project NAME must be at <layer>/NAME` |
| two projects of one name, or one directory named twice | `duplicate project NAME at WHERE and WHERE`, in index order |
| relative `language-library` that is not a project directory of the workspace | `language-library PATH: not a project of the workspace` |
| language library of another product | `language-library PATH: project NAME is of product PRODUCT, not sexp-lang` |
| language library without the file | `language-library PATH: no regular file modules/core.sexp` |

Differences from the index of the build engine:

- The code is `index` where the engine's is `graph`, `evaluation-syntax` or
  `evaluation-invalid`, and a refusal of a first form has no location and no chain, a reader
  refusal excepted.
- Only `:project` and `:product` are read. An attribute that the engine refuses, a product that
  spans two layers and everything else that the engine checks of a workspace are refused by
  `hlab-build` when [`candidate` runs it](candidates.md#running-the-engine), before anything is
  written for the candidate.
- No watch coverage is established and nothing is measured twice: the package host describes
  the files as it read them. The build engine validates its own actions as it always does.

## Evaluation

`candidate` evaluates the package file of each project that has a package of the candidate: the
projects of the named packages, then those of the packages they require, as the
[package graph](candidates.md#the-package-graph) reaches them. A package file that no package
of the candidate lies in is not read, even when it is invalid. Each package file has one
evaluation of its own (`Sexp_eval`): nothing is shared between two files but source bytes.

- **Root namespace**: `hlab-package`. It defines nothing and is not a module.
- **Interfaces**: the kernel `sexp-lang.kernel` and the [native interface](#the-native-interface)
  `package.native`. There is no capability: an evaluation has no effect.
- **Request**: the host loads the namespace `package`, for which its resolver gives the bytes
  of the package file. The modules it requires are found by the [resolver](#resolver).
- **First form**: before the load, the host reads the first form of the package file with the
  code profile, one form, under a budget of its own with the same limits, and refuses a file
  that does not start as a package file ([refusals](#refusals-of-the-first-form)).
- **Limits**: time, memory and nesting depth come from the
  [configuration](../../package-cli/docs/cli.md#configuration). One budget covers the package file
  and every namespace loaded for it: reading, expansion, evaluation, the natives and the collection.
  The time limit is counted on the monotonic clock from the start of the evaluation. The limits are
  checked once more when the load ends with a value and when the collection ends.
- **Texts**: a native asks the budget before it handles a text (a name, a label, a path), for
  40 bytes for each byte of the text, so that a text too long for what the limits leave is a
  limit failure and not an error that a `catch` could see.
- **File size**: the host reads at most the memory limit plus one byte of a build file, a
  package file or a module. A longer file is a memory limit failure of the evaluation, or of
  the reading of the first form, that reads it.
- **Sources**: a file is read once per command. The bytes of which the first form was read are
  the bytes evaluated, and a module required by several package files is read once.
- **Source names**: the language knows a source by a name that does not say where its project
  lies: `LAYER/PROJECT/package.sexp` for a package file and `LAYER/PROJECT/modules/a/b.sexp`
  for a module. It is the `:source` that a program reads in a location. A diagnostic names the
  file instead: in every location that the host prints, `SOURCE` is the absolute path.
- **Determinism**: a package file yields the same declarations whatever files sit beside it,
  given the same modules, and wherever the workspace and the external projects lie.

### Refusals of the first form

A reader refusal is reported as the reader refusal it is (`evaluation-syntax`). The others are
`evaluation-invalid`, checked in this order, and their chain is the line
`evaluating PACKAGE-FILE` alone:

| Case | Message | Located at |
|---|---|---|
| no form in the file | `a package file starts with (ns package (:require ...))` | line 1, column 1 |
| first form that is not a list starting with the symbols `ns` and `package` | the same message | the first form |
| attribute key other than `:doc` and `:sexp-lang/core`, the first in canonical order | `unknown attribute KEY of a package file` | the attribute map |

A project whose `package.sexp` is not a regular file is the `index` error
`PATH: package file is not a regular file`, reported when a package of that project is asked
for; one that cannot be read is `PATH: ` and the system's message.

### The package namespace

Every evaluation loads `package` as the host's own request, so a `:require` of `package`,
written in a package file or in a module, is always the language's refusal
`cyclic require: package -> … -> package`. No file is ever resolved for `package` but the
package file being evaluated. A `:require` of `hlab-package` is the language's refusal
`hlab-package is the root namespace`.

## The native interface

`package.native` is the native namespace of the package host. It has no version
(SEXP-LANG-ADR-0002): its behaviour is this section, checked by the
[conformance tests](#conformance-tests). It has one native. Package files use it through
[`package.core`](#vocabulary).

| Native | Arity | Returns |
|---|---|---|
| `package` | 2 | a [package value](#package-values) |

- A wrong count of arguments is reported by the language, as for any native
  ([calls](../../../foundation/sexp-lang/docs/language.md#calls)).
- An argument of the wrong kind is a `:type` error `package: argument N: expected WHAT, got
  TYPE`, as for the [kernel](../../../foundation/sexp-lang/docs/kernel.md#argument-errors).
  Every other refusal of the interface is an error of category `:package/invalid`.
- The native is pure. An error it raises is located at the call, as the language locates the
  errors of natives.
- The interface is made for one evaluation and knows the project of the package file: it is
  what a target without a project and a package value belong to.

### `package`

`(package NAME FIELDS)` checks `FIELDS` and returns the package value named `NAME`. It declares
nothing. Package files do not call it: [`defpackage`](#defpackage) expands to it.

`FIELDS` is a map with exactly three keys, keywords without namespace: one origin, `:build` or
`:fetch`, then `:commands` and `:requires`. Every field is required; an empty list is written
`[]`. A **list** below is a vector or a list of the language, never a set.

| Field | Value |
|---|---|
| `:build` | A list of [placements](#placements), in any order, without two equal ones. It may be empty: the package then has an empty tree. |
| `:fetch` | Refused: [fetched packages](#what-a-package-is) are not implemented. |
| `:commands` | A list of distinct strings, in any order: the names of the commands of the package, each a command name of a built package. Each is the leaf of exactly one executable file of the package tree, which [`candidate` finds](candidates.md#checks). |
| `:requires` | A list, in any order and without repetition, of the packages that this one requires: a [package value](#package-values) for a package of the same file, a label string `"PROJECT:PACKAGE"` for one of another project. |

#### Placements

A placement puts exports of one build target into one directory of the package tree, each under
its output name. It is a map with exactly three keys:

| Key | Value |
|---|---|
| `:target` | A string: `"TARGET"`, a name, for a target of the package file's own project, exported or not; `"PROJECT:TARGET"`, a label, for a target of another project, which that project must export to this one. |
| `:outputs` | The keyword `:all`, for every export of the target, or a non-empty list of distinct strings, each the output name of one export, an entry name. |
| `:directory` | A string: `"."` for the root of the package tree, or a tree path. |

- A package states where each file goes: nothing places an export that no placement selects,
  and no directory is implied.
- The output names of a target are those that its rule backend promises
  ([rule backends](../../build-engine/docs/rules.md)). With `:all`, a declaration names none of
  them, and follows the backend when it adds or removes one. Whether a named output exists is
  checked when the candidate is prepared, against the artifact report.
- A file keeps its output name: a placement renames nothing.
- What an export needs beside it is not declared: the rule backend states it with the artifact,
  and [`candidate` checks](candidates.md#checks) the layout against it.

#### Checks

In this order; the first that fails is reported. `NAME` in a message is the first argument.

1. `NAME` is a string, else the `:type` error `package: argument 1: expected a string, got
   TYPE`. `FIELDS` is a map, else `package: argument 2: expected a map, got TYPE`.
2. The budget is [asked](#evaluation) for `NAME`; then `NAME` is a name.
3. For each entry of `FIELDS`, in the canonical order of the keys: the key is a keyword without
   namespace, then it is one of `:build`, `:fetch`, `:commands` and `:requires`.
4. The origin: `:build` and `:fetch` are not both given; one of them is given; it is not
   `:fetch`.
5. `:build`: it is a list; then each placement, in the order written, numbered from 1:
   1. it is a map;
   2. each key, in canonical order, is one of `:directory`, `:outputs` and `:target`;
   3. `:directory`, `:outputs` and `:target` are given, in that order;
   4. `:directory`: its type, then its validity;
   5. `:outputs`: its type (a keyword, or a list whose items are strings), then its validity
      (`:all`; a list that is not empty and whose items are entry names), then a repeated item;
   6. `:target`: its type, then its validity (a name or a label), then a label that names the
      package file's own project;

   then two equal placements, compared once normalized.
6. `:commands`: it is given; it is a list; then each item in order: it is a string; it starts
   with `hlab-`; it is a command name of a built package. Then a repeated item.
7. `:requires`: it is given; it is a list; then each item in order: it is a package value or a
   string; a string is a label; the label does not name the package file's own project. Then a
   repeated item, a package value and a label being compared as the labels they stand for.

| Check | Message |
|---|---|
| 2 | `package: invalid package name NAME` |
| 3, the key | `NAME: a field name is a keyword without namespace, not KEY` |
| 3, the field | `NAME: unknown field :KEY` |
| 4, both origins | `NAME: a package has one origin, :build or :fetch, not both` |
| 4, no origin | `NAME: missing origin, :build or :fetch` |
| 4, `:fetch` | `NAME: origin :fetch is not implemented` |
| 5, 6, 7, a value that is not a list | `NAME: field :KEY: expected a list` |
| 5.1 | `NAME: field :build: placement N: expected a map` |
| 5.2 | `NAME: field :build: placement N: unknown key KEY` |
| 5.3 | `NAME: field :build: placement N: missing :KEY` |
| 5.4, 5.5, 5.6, the type | `NAME: field :build: placement N: :KEY: wrong type` |
| 5.4, 5.5, 5.6, the validity | `NAME: field :build: placement N: :KEY: invalid value` |
| 5.5, a repeated item | `NAME: field :build: placement N: :outputs: duplicate item` |
| 5.6, the own project | `NAME: field :build: placement N: :target: a target of this project is named without its project` |
| 5, two equal placements | `NAME: field :build: duplicate placement` |
| 6 and 7, the field is absent | `NAME: missing field :KEY` |
| 6 and 7, an item of the wrong type | `NAME: field :KEY: wrong type` |
| 6, the prefix | `NAME: field :commands: command COMMAND of a built package does not start with hlab-` |
| 6 and 7, a string that is refused | `NAME: field :KEY: invalid value` |
| 7, the own project | `NAME: field :requires: a package of this file is referenced by value` |
| 6 and 7, a repeated item | `NAME: field :KEY: duplicate item` |

`:fetch` is refused whatever its value and whatever the other fields hold, once the keys of the
map are accepted: a fetched package is never silently read as something else.

### Package values

A package value is an opaque value of the type `package/package`: `(type x)` is
`:package/package`. It holds its name and the checked and normalized fields.

- **Printing**: `#<package/package NAME>`.
- **Equality**: two package values are `=` when they have the same name and equal normalized
  fields. Two calls of `package` with the same name and equal fields give equal values.
- **Order**: package values are not orderable: they are neither map keys nor set items.
- A package value is not data: it cannot be read, iterated or taken apart, and no native
  returns its fields.

### Normalized declarations

What `package` keeps, and what two declarations are compared by:

| Part | Normalized as |
|---|---|
| name | the name |
| `:build` | placements sorted by target label, then directory, then outputs, bytewise, `:all` before a list; each with its target as a full label `PROJECT:TARGET`, its outputs as `:all` or the names sorted bytewise, and its directory as written |
| `:commands` | the names sorted bytewise |
| `:requires` | full labels `PROJECT:PACKAGE`, sorted bytewise; a package value stands for the label of the file's project and its name |

- The order in which a file writes the items of a list, the spelling of a target of its own
  project and how a value was computed leave no trace: two files that normalize alike declare
  the same packages.
- **Declarations are equal** when the projects have the same name and product and the same
  packages, each with the same name, the same normalized fields and the same export. Nothing
  else of a package file reaches a candidate: an edit of a package file or of a `package.*`
  namespace that leaves the declarations equal changes no candidate
  ([what a candidate depends on](candidates.md#what-a-candidate-depends-on)).
- Declarations have no encoded form: they are not stored, and they are compared as values
  (`Package_declaration.equal`). What is stored is the [package node](formats.md#package-node),
  which also depends on the artifacts.

## `defpackage`

`defpackage` is a macro of `package.core`:

```
(defpackage NAME FIELDS)
(defpackage ^{:export :public} NAME FIELDS)
```

It expands to `(def NAME (package.native/package "NAME" FIELDS))`, in which `NAME` keeps its
metadata and gains `:package/package true`, the mark of a package.

- `:export` on the name exports the package: `:product` to the projects of its product,
  `:public` to every project that may depend on its layer (HOMELAB-ADR-0003). Without it the
  package is private to its project: no package of another project may
  [require](candidates.md#the-package-graph) it. As any metadata of a definition, the value is
  evaluated. An export concerns requirements between packages, not a request on the command
  line.
- The forms of the expansion carry no location of `package.core`: an error of `package` is
  located at the `defpackage` call, and a name that `def` refuses at the name when it is a
  symbol, at the `defpackage` call otherwise.
- `defpackage` sets the mark last: a `:package/package` written on the name is replaced.
- The name is the package's name. A name that is not a symbol without namespace, a special
  form name, a second definition of a name and a name that the namespace refers are the
  language's refusals of `def`.
- `defpackage` is a `def`: it is allowed at top level only, and a package is defined after the
  packages that it requires by value. Two packages of one file can therefore not require each
  other.
- A wrong count of arguments is the `:arity` error of the macro.

### Collection

After a successful evaluation the host reads the definitions of the namespace `package`, in
definition order (`Sexp_eval.definitions`), and nothing else: loading a namespace registers
nothing.

- A definition is **marked** when its metadata has the key `:package/package`. Each marked
  definition declares one package, named by the definition.
- A definition without the mark declares nothing, whatever its value. A package value bound by
  a plain `def` is only a value; it may be required when it stands for a package that a marked
  definition declares.
- The mark and the value are what is read, not the macro that wrote them.
- Only the namespace `package` is collected: a library declares nothing.
- A requirement by value is valid when a marked definition of `package` binds, under the
  required value's name, a value `=` to it.
- Two packages with equal fields are two packages: their names differ.

Refusals, `evaluation-invalid`, located at the name of the definition. The definitions are
checked in definition order, each for the first three cases; then the requirements of each
collected package, in definition order; then the last case, which has no location: its first
line is `PACKAGE-FILE: MESSAGE` and it has no chain.

| Case | Message |
|---|---|
| `:package/package` other than `true` | `NAME: :package/package must be true` |
| value absent, not a package value, or named otherwise | `NAME is marked as a package but its value is not a package value named NAME` |
| `:export` other than `:product` or `:public` | `NAME: :export must be :product or :public` |
| requirement of a package value that no marked definition of `package` binds | `NAME requires the package value OTHER, which no defpackage of this package file binds` |
| no marked definition | `a package file declares at least one package` |

The result of one file is its project's declarations: the project's name, product and layer,
its packages sorted by name, and its exports (`Package_declaration.project`).

## Vocabulary

The package vocabulary is the library namespaces of the product `package`, under
`system/package-manager/modules/`. They are modules over `package.native`, read from source: no
library code is in the binary.

| Namespace | File | Public names |
|---|---|---|
| `package.core` | `system/package-manager/modules/core.sexp` | `defpackage` (macro), `flat` |

- `(flat TARGET)` is the placement `{:target TARGET :outputs :all :directory "."}`: every
  export of the target at the root of the package tree. It is where the repository states that
  convention once; a package file that wants another layout writes its placements.
- A `package.*` namespace requires `package.native` or nothing, and no other namespace: it is
  the rule of the engine's own `build.*` namespaces, which may depend on `build.native` only.
  A package file composes vocabularies itself, by requiring each namespace that it uses. The
  host's tests read the `ns` form of every module under `modules/` and refuse another require.
- Each `package.*` namespace states `{:export :public}`.
- A value shared by several package files is a public definition of a namespace, required and
  referenced explicitly: a field is never filled in by default.
- A package file may require any namespace that the [resolver](#resolver) finds and lets it
  see. A namespace over a native interface that the package host does not provide, such as
  `build.core` over `build.native`, cannot be loaded: its require of that interface is the
  language's refusal `namespace build.native cannot be found: …`.

## Resolver

The resolver maps a namespace name to a module file through the index (HOMELAB-ADR-0003). It is
the resolver of the build engine ([resolver](../../build-engine/docs/build-files.md#resolver)),
with `package` where the engine has `build`.

### Finding a module

`PRODUCT.a.b` is the file `modules/a/b.sexp` of exactly one project of the product `PRODUCT`,
among all the projects of the index. Nothing is declared: a project provides a namespace by
holding the file. Each component of the path under the project directory is a real directory
and the file a regular file: a symbolic link is refused. The file is opened without following a
link.

A namespace that cannot be found is the language's refusal
`namespace N cannot be found: REASON`, located at the requiring spec. `REASON`, by the first
case that applies:

| Case | `REASON` |
|---|---|
| `N` has no `.` | `a namespace is PRODUCT.NAME` |
| no project of the index has the product | `no project of product PRODUCT` |
| a component that exists is not a directory, or the file is not a regular file, in a project of the product, the first in bytewise order of project names | `PATH is not a directory`, `PATH is not a regular file`, `PATH` absolute |
| a component cannot be looked at, or the file cannot be read | `PATH: ` and the system's message |
| no project of the product holds the file | `no project of product PRODUCT has modules/a/b.sexp` |
| two projects hold it | `modules/a/b.sexp is in projects P and Q of product PRODUCT`, the first two in bytewise order |

- A package file, a build file, the toolchain catalog and any file outside a `modules/`
  directory are never modules: no namespace name maps to them.
- A module file whose namespace is the native namespace of the host, `modules/native.sexp` of
  a project of the product `package`, is never read: the native namespace wins.
- The language then refuses a file whose `ns` form declares another name.

### Visibility and layers

A namespace belongs to the project that holds its file; `package` belongs to the project of
the package file. A namespace states who may require it under `:export` in the attribute map of
its `ns` form: `{:export :product}` or `{:export :public}`. Without `:export` it is private to
its project.

A refused require is the language's refusal
`namespace N cannot be required from R: REASON`, located at the requiring spec. With `P` the
project of the required namespace `N` and `Q` that of the requirer `R`, the checks are, in
order:

| Check | `REASON` when it fails |
|---|---|
| the `:export` of `N`, when stated, is `:product` or `:public` | `N states an :export that is neither :product nor :public` |
| the layer of `P` is `foundation`, `system`, or the layer of `Q` or a lower one | `N is in layer LAYER, above what project Q in LAYER may require` |
| `P` is `Q`, or `N` states an `:export` | `N is private to project P` |
| `P` is `Q`, or `N` is `:public`, or both projects have one product | `N has product visibility (PRODUCT, not PRODUCT)`, the product of `P` then that of `Q` |

- A package file and every namespace loaded for it belong to the build system
  (HOMELAB-ADR-0010): a `foundation` package file may require a `system` namespace, and nothing
  reaches above `system` but the files of a higher layer themselves.
- The implicit require of `sexp-lang.core` is checked for its layer as a written require is,
  and for nothing else, as [the engine does](../../build-engine/docs/build-files.md#visibility-and-layers),
  with the same two refusals.
- An import carries no artifact and creates no requirement between packages: a package file
  that requires a namespace of another project does not thereby require a package of it.

## Diagnostics

An evaluation that does not end with a value fails the command with exit status 1 and one
diagnostic on standard error. `PACKAGE-FILE` is the absolute path of the package file being
evaluated.

| Outcome | Code | First line after `error CODE ` |
|---|---|---|
| reader refusal | `evaluation-syntax` | `LOCATION: MESSAGE` |
| analysis refusal | `evaluation-analysis` | `LOCATION: MESSAGE` |
| load refusal | `evaluation-load` | `LOCATION: MESSAGE` |
| uncaught error of category `:package/invalid` | `evaluation-invalid` | `LOCATION: MESSAGE` |
| any other uncaught error | `evaluation-runtime` | `LOCATION: MESSAGE` |
| refusal of the first form or of the collection | `evaluation-invalid` | `LOCATION: MESSAGE` |
| time limit | `evaluation-time-limit` | `FILE: evaluation exceeded its time limit` |
| memory limit | `evaluation-memory-limit` | `FILE: evaluation exceeded its memory limit` |
| depth limit | `evaluation-depth-limit` | `FILE: evaluation exceeded its depth limit` |

- `MESSAGE` is the language's or the host's text, on one line: a line feed in it is written
  `\n`, in the first line as in a line of the chain.
- `LOCATION` is where the refusal or the error is, which may be in a module. A refusal or an
  error without location is written `PACKAGE-FILE: MESSAGE`.
- For a limit, `FILE` is the package file being evaluated, or the build file or package file
  whose first form was being read.
- The host asks for no cancellation. A defect of a native is a defect of the host, not a
  diagnostic of the package file.

A diagnostic with a `LOCATION` is followed by its chain, one line each, indented by two spaces:
the frames of the error's trace or of the refusal's expansions, innermost first; each cause,
outermost first; the requires that lead to the failing module, from it back to `package`; then
`evaluating PACKAGE-FILE`, always. The lines, their order and the budget under which they are
built are those of [the engine's chain](../../build-engine/docs/build-files.md#the-chain), with
the package file where it has the build file and `package` where it has `build`. A limit
failure and an `index` refusal have no location and no chain.

```
error evaluation-invalid /w/system/build-cli/package.sexp:5:1: hlab-build: field :commands: command build of a built package does not start with hlab-
  in package (/w/system/build-cli/package.sexp:5:1)
  expanding defpackage (/w/system/build-cli/package.sexp:5:1)
  evaluating /w/system/build-cli/package.sexp
```

## Conformance tests

The behaviour of `package.native` is defined by this reference and checked by conformance tests
that are written from it, not from the implementation (SEXP-LANG-ADR-0002).

- **Cases**: the format of the language's [kernel
  corpus](../../../foundation/sexp-lang/tests/corpus/kernel/README.md), under
  `tests/corpus/native/*.cases`. Each case is the body of a module, after the line
  `(ns package (:require [package.native :as n]))`, loaded as `package` with the kernel and
  `package.native` as the only interfaces, for a package file of the project `case` of the
  product `case`. Its value is that of its definition `result`. A case expects `value TEXT`,
  `error :CATEGORY MESSAGE` with `at LINE:COLUMN`, or `refused LINE:COLUMN MESSAGE`.
- **Coverage**: the interface described (`Sexp_describe.interface`): `package` with the arity
  2, and nothing else; the wrong counts of arguments; each check of [`package`](#checks) with its
  message, and their order with two faults in one call; `:fetch` refused with and without the
  other fields; lists given as vectors, as lists from `concat` and as sets; normalization (two
  orders and two computations giving `=` values); a target and a package of the own project
  written in full; printing, equality and the refusal to order a package value; purity (each
  case evaluated twice, in fresh evaluations, with the same outcome).

The other behaviours of the host (the index, the resolver, visibility and layers, the first
form, the collection, the declarations of package files, diagnostics and their chain) are
checked on workspaces that the host's test suite writes; the command line is checked by the
[scenarios of `package-systemtest`](../../package-systemtest/docs/cases.md).
