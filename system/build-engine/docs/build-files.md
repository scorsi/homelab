# Build files in the common language

This is the reference of build files written in the common language and of the build host, the
part of the engine that evaluates them (BUILD-ADR-0001). It applies HOMELAB-ADR-0003,
HOMELAB-ADR-0010, SEXP-LANG-ADR-0001 and SEXP-LANG-ADR-0002. The language itself is specified by
the [language reference](../../../foundation/sexp-lang/docs/language.md); what that reference
fixes is linked, not repeated.

It replaces the [version 3 reference](../../build-lang/docs/language.md) when the engine stops
reading version 3. Until then it specifies the host that is built beside version 3.

Message texts, error categories and locations are the contract. In them, upper-case words stand
for the offending text, name or path; values are printed with the
[canonical printer](../../../foundation/sexp-lang/docs/language.md#canonical-printing-of-data).
A location is `SOURCE:LINE:COLUMN`, as the language counts them.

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
   [declaration set](formats.md#declaration-set). The normalization and the bytes are those of
   version 3: targets sorted by name, exports by target, fields by name, sets sorted.

The first refusal, error or limit ends the command: no bundle, summary, plan or action is
produced. A failed evaluation contributes no declaration.

## Build file

A package is a directory that holds a regular file named exactly `build.sexp`, discovered as in
version 3. The file is a module of the language named `build`:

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
  label may name it.
- The layer and directory rules of HOMELAB-ADR-0004 apply to every project: the directory is
  named after the project and its parent directory after a layer, which is the project's layer.
  For a workspace project the package path is exactly `LAYER/NAME`.
- The language library is of the product `sexp-lang` and holds the regular file
  `modules/core.sexp`.

A `--declarations` run evaluates nothing: it builds no index of first forms and reads neither
the language library nor a namespace project.

Refusals, all `graph` errors, checked after every first form is read. `WHERE` is the package
path of a workspace project and the absolute directory of an external one; the index order is
the workspace packages in bytewise order, then the external language library, then the namespace
projects in configuration order.

| Case | Message |
|---|---|
| project outside `LAYER/NAME` | `WHERE/build.sexp: project NAME must be at <layer>/NAME` |
| two projects of one name, an external one and a workspace one included | `duplicate project NAME at WHERE and WHERE`, in index order |
| product in two layers | `product PRODUCT spans layers: WHERE and WHERE` |
| relative `language-library` that is not a package of the workspace | `language-library PATH: not a project of the workspace` |
| language library of another product | `language-library PATH: project NAME is of product PRODUCT, not sexp-lang` |
| language library without the file | `language-library PATH: no regular file modules/core.sexp` |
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
  [configuration](../../build-cli/docs/cli.md#configuration-version-3). One budget covers the
  build file and every namespace loaded for it: reading, expansion, evaluation and the natives.
  The time limit is counted on the monotonic clock from the start of the evaluation. The first
  form read for the index has a budget of its own with the same limits.
- **File size**: the engine reads at most the memory limit plus one byte of a build file or a
  module. A longer file is a memory limit failure of the evaluation that reads it.
- **Sources**: a file is read once per command and workspace. The bytes that the index read are
  the bytes evaluated, and a module required by several build files is read once. A source is
  named in locations by its absolute path.
- **Determinism**: a build file yields the same declarations whatever files sit beside it,
  given the same modules.

### The build namespace

Every evaluation loads `build` as the host's own request, so a `:require` of `build`, written in
a build file or in a module, is always the language's refusal `cyclic require: build -> … ->
build`. No file is ever resolved for `build` but the build file being evaluated.

A `:require` of `hlab-build` is the language's refusal `hlab-build is the root namespace`.
