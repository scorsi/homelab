# Test files

How a project declares its scenarios (TEST-ADR-0002, "Test files", "Scenarios", "Contents",
"Namespaces"): the index of projects and the resolver of the test product, the host that
evaluates `test.sexp`, the vocabulary, every field of a scenario, and what a scenario becomes
for each of its tests. [Planning](planning.md) is what is done with them.

The modules are [`Test_projects`](../src/test_projects.mli), for the index and the resolver, and
[`Test_file`](../src/test_file.mli), for the host and the scenarios.

## Names

| Name | Is |
|---|---|
| a **name** | A lowercase letter, then lowercase letters, digits and `-`: 1 to 64 bytes. |
| a **label** | Two names separated by `:`: `PROJECT:TARGET`, `PROJECT:PACKAGE` or `PROJECT:SCENARIO`. |
| a **platform** | As the [package manager](../../package-manager/docs/package-files.md#names) has it. |
| an **environment name**, a **namespace name**, an **environment path** | As the [runner](../../test-runner/docs/formats.md#names) has them. |
| a **test name** | 1 to 255 bytes, none of them NUL or `/`, and neither `.` nor `..`: the name of a `deftest`, which also names a directory of the output. |

## Projects and the index

The index is built before any evaluation, from the first form of every build file, without
evaluating anything. It holds, for each project, its name, its product, its layer and its
directory, and whether it has a test file; and each directory that has [a test file and no
build file](#a-test-file-needs-no-build-file), with its name alone. **Its rules are written
here whole**: no other
document is needed to build it or to test it.

It equals the index of the [package
manager](../../package-manager/docs/package-files.md#projects-and-the-index), with a test file
where that one has a package file, but in two things, which are the build engine's: a directory
that is named twice is refused where it is met, and a refusal of the reader has its chain.

| Kind | Named by | Test file |
|---|---|---|
| workspace project | a directory of the workspace that holds a regular file `build.sexp` | its `test.sexp`, if it has one |
| language library | the configuration line `language-library PATH` | as a workspace project when `PATH` is relative; none when it is absolute |
| namespace project | each configuration line `namespace-project ABSOLUTE_PATH` | none |
| [directory with a test file and no build file](#a-test-file-needs-no-build-file) | its regular file `test.sexp`, at `LAYER/NAME/` or at `NAME/` of the root | that file |

- **The workspace root** is given as an absolute path. A message names what lies under it with
  the root as it was given. The test command gives [its working
  directory](../../test-cli/docs/cli.md#the-workspace).
- **Discovery**: a project directory of the workspace is a directory that holds an entry named
  exactly `build.sexp`, which must be a regular file. Discovery enters no directory named
  `.git` and follows no symbolic link. A directory is read to its end: an error of the system
  in between is a directory that cannot be read, not its end.
  - **Every other real directory of the workspace is listed**, at any depth, until a refusal
    ends the listing: a directory of the root that is no layer as a layer, so that a
    `build.sexp` under one is a project that the layout refuses. [A workspace holds nothing
    that must not be listed](../../test-cli/docs/cli.md#what-is-listed).
  - **An entry that is gone when it is looked at is no entry**, and a directory that is gone
    when it is opened, or while it is read, holds none: the workspace is read as it would have
    been an instant later, and a file that an editor removes while the workspace is listed
    refuses nothing. "Gone" is "No such file or directory", from the look, from the opening or
    from the reading, which gives it only for a directory that was removed; what had been read
    of that directory is dropped with it.
  - **But a `build.sexp` that was listed and is gone is refused**, `PATH: No such file or
    directory`: a project does not leave the index silently.
- **First form**: the index reads the first form of each build file with the reader's code
  profile, one form only, and takes the keys `:project` and `:product` of its attribute map as
  they are read: nothing is evaluated. The attribute map is where the language looks for it,
  after the name and an optional docstring. No other key is read and none is checked.
- **Test file**: a directory has a test file when it holds an entry named exactly
  `test.sexp`, which must be a regular file: [with or without a build file beside
  it](#a-test-file-needs-no-build-file). It is read when a scenario of its directory is
  asked for, and **every test file of the index is read for a request that names no label**.
  An external project has no test file, whatever its directory holds.
- <a id="a-test-file-needs-no-build-file"></a>**A test file needs no build file.** It is a
  file of the test system by itself (HOMELAB-ADR-0010), and not through a project that it
  would sit in. A test file is a regular file `test.sexp` in a directory `LAYER/NAME` of one
  of the four layers, or in a directory `NAME` of the root of the workspace that is no
  layer, as `bootstrap/test.sexp`. **It is identified by its directory: `NAME` is the first
  part of the labels of its scenarios**, `NAME:SCENARIO`, whether or not a build file lies
  beside it. No `test.sexp` is looked for elsewhere.
  - **When a build file lies beside it**, the directory is a project, whose name the layout
    makes `NAME`: the scenarios see what the project sees, its own targets and the exports
    that are visible to it.
  - **When none does**, no target of the workspace is its own: **the targets that its
    scenarios name are public**. Nothing else is narrower for it: its scenarios name the
    packages of the workspace and the three contents of the request [as every scenario
    does](planning.md#asking-the-package-manager), since a package that is named is
    checked for no visibility. What they place of their own directory comes from [a copy
    of the workspace](planning.md#what-the-request-gives) that names it: its fixtures, or,
    for a directory of the root, the entry that it is.
  - **Without a build file, `NAME` stands where the product does in a namespace**: the
    namespace `NAME.a.b` of its scenarios is `tests/modules/a/b.sexp` of its directory,
    private to it, and no other file. `NAME` is then the name of no product and of no
    project of the index: two `index` errors, below. Having no product, it requires the
    namespaces of others that are public, and no other.
  - **Its layer is never that of what it may name.** A test file, wherever it lies, may
    require and may name what is of `foundation` and of `system`; one under a higher layer,
    what is of that layer or lower too, when it has a build file.
  - Two directories that hold a test file have two names: `NAME` twice, under two layers or
    under a layer and at the root, is an `index` error, also when one of them is a project
    and the other is not.

  The refusals of a directory with a test file and no build file, after `error index `, the
  first when its directory is read and the others once the workspace is, in this order:

  | Case | Text |
  |---|---|
  | its `test.sexp` is not a regular file, or cannot be looked at | as [for a project](#projects-and-the-index): `WHERE/test.sexp: test file is not a regular file`; `PATH: ` and the system's message |
  | the name of the directory is no [name](#names) | `WHERE/test.sexp: directory name NAME is not a name` |
  | two directories with a test file have the name, with or without a build file | `NAME: two directories with a test file have this name` |
  | a project of the index has the name, and has no test file | `NAME: a directory with a test file and no build file has the name of a project` |
  | a product of the index has the name | `NAME: a directory with a test file and no build file has the name of a product` |
- **Layout** (HOMELAB-ADR-0004): a workspace project is at `LAYER/NAME`, exactly two
  components, the directory named after the project and its parent after a layer, which is the
  project's layer. The directory of an external project, as the configuration writes it, ends
  with the same two components. The layers are `foundation`, `system`, `infrastructure` and
  `applications`, from the lowest.
- **External projects**: an absolute `language-library` path and every `namespace-project` path
  name a directory outside the workspace that holds a regular file `build.sexp`. The index
  reads its first form, and the resolver serves the modules under its `modules/`. The directory
  is resolved once, with its symbolic links followed, and everything of the project is looked
  at and read under the resolved directory: a link that is redirected afterwards changes
  nothing. Its `build.sexp` is opened without following a link. Whether it lies outside the
  workspace is decided on resolved paths, of the root and of the directory.
- **A directory found twice**: an external path that resolves to a project directory of the
  workspace, or to an external directory that was read already, is refused where it is met,
  before its build file is opened again.
- **Language library**: it is of the product `sexp-lang` and holds the regular file
  `modules/core.sexp`.
- **Index order**: the workspace projects in bytewise order of their directories, then the
  external language library, then the namespace projects in configuration order.
- **Files**: a file is opened by its name in its directory, without following a symbolic link
  (`Test_linux.open_no_follow`). What it is mounted on is not looked at: no file of a workspace
  is refused for its mount.
- **No link is followed in a tree that does not change during the command, and no more is
  promised.** The directories that lead to a file are looked at by name, one after the other,
  and nothing holds them between the look and the opening: one that becomes a link in between
  is followed. Only the last name is opened without following a link. It is the limit that
  [the build engine states](../../build-engine/docs/build-files.md#finding-a-module), for
  discovery, for a build file, for a test file and for a module alike.

**What this index does not check is the build engine's to refuse.** An attribute of a build
file that the engine does not know, a product in two layers and everything else that the engine
asks of a workspace are refused by `hlab-build`, which [planning
runs](planning.md#asking-the-build-engine) for every request before anything of a test exists.

### Refusals of the index

All have the code `index`, but a limit that is exceeded while a first form is read, which is
`error evaluation-KIND-limit BUILD-FILE: evaluation exceeded its KIND limit`, `KIND` being
`time`, `memory` or `depth`. A build file that is longer than the memory limit is the memory
limit.

- **The reading** goes in index order, and its first refusal ends it. For one project the cases
  are looked at in the order of their table.
- **The checks** are made once every first form is read, in the order of their table, each in
  index order.
- `WHERE` is the directory of a workspace project relative to the root, and the directory of an
  external one as the configuration writes it. `BUILD-FILE` is the absolute path of a build
  file: under the root as it was given, or under the directory that an external one resolved
  to. The other paths of an external project are written as the configuration writes its
  directory.
- **Only a refusal of the reader has a location, and with it a chain**: the one line
  `evaluating BUILD-FILE`. Every other refusal of the index is one line.

The reading of the workspace:

| Case | Text after `error index ` |
|---|---|
| the root does not exist, or is not a directory | `ROOT is not a directory` |
| a directory cannot be read, or an entry of it looked at; "No such file or directory" only for an entry named `build.sexp` | `PATH: ` and the system's message |
| an entry named `build.sexp` that is not a regular file | `PATH: build file is not a regular file` |

The reading of one build file, of the workspace or of an external project:

| Case | Text after `error index ` |
|---|---|
| the file cannot be read | `PATH: ` and the system's message, `PATH` being `BUILD-FILE` for a workspace project and `WHERE/build.sexp` for an external one |
| a refusal of the reader, invalid UTF-8 in the file included | `BUILD-FILE:LINE:COLUMN: MESSAGE`, the reader's, then its chain |
| no form, or a first form that is not a list starting with the symbols `ns` and `build` | `BUILD-FILE: a build file starts with (ns build {:project "NAME" :product "NAME"} ...)` |
| no `:project`, or one that is not a string holding a name | `BUILD-FILE: attribute :project must be a name` |
| no `:product`, or one that is not a string holding a name | `BUILD-FILE: attribute :product must be a name` |
| for a workspace project: an entry `test.sexp` that is not a regular file | `WHERE/test.sexp: test file is not a regular file` |
| for a workspace project: an entry `test.sexp` that cannot be looked at | `PATH: ` and the system's message |

One external directory, before its build file is read, `PATH` being the directory as written:

| # | Case | Text after `error index ` |
|---|---|---|
| 1 | it cannot be resolved | `PATH: ` and the system's message |
| 2 | it resolves to a project directory of the workspace | `duplicate project NAME at WHERE and PATH` |
| 3 | it resolves to another directory inside the workspace | `PATH: external project inside the workspace` |
| 4 | it resolves to an external directory that was read already | `duplicate project NAME at WHERE and PATH` |
| 5 | it is not a directory, or cannot be looked at | `PATH: ` and the system's message, "Not a directory" for the first |
| 6 | its `build.sexp` is not a regular file | `PATH/build.sexp: build file is not a regular file` |

In cases 2 and 4, `NAME` is the name that the build file stated when it was read, and `WHERE`
that of the project that was read.

The checks:

| # | Case | Text after `error index ` |
|---|---|---|
| 1 | a project outside `LAYER/NAME` | `WHERE/build.sexp: project NAME must be at <layer>/NAME` |
| 2 | two projects of one name | `duplicate project NAME at WHERE and WHERE`, in index order |
| 3 | a relative `language-library` that is not a project directory of the workspace | `language-library PATH: not a project of the workspace` |
| 4 | a language library of another product | `language-library PATH: project NAME is of product PRODUCT, not sexp-lang` |
| 5 | a language library without the file: `modules` or `modules/core.sexp` is absent or of another type | `language-library PATH: no regular file modules/core.sexp` |
| 6 | a language library whose `modules` or `modules/core.sexp` cannot be looked at for another reason | `FILE: ` and the system's message, `FILE` being that entry, under the root as given or under the directory as written |

## Evaluations

The test product evaluates two things, each in an evaluation of its own (`Sexp_eval`): a test
file, and the namespace of a scenario, which [planning
loads](planning.md#loading-a-scenario-namespace).
Nothing is shared between two evaluations but source bytes.

| | Of a test file | Of the namespace of a scenario |
|---|---|---|
| Request | the host loads `test`, for which the resolver gives the bytes of the test file | the host loads the namespace that the scenario names |
| Native namespaces | the kernel, `sexp-lang.kernel` | the kernel, and the interface of the [runner's side](planning.md#the-runners-side), `test.native` |
| Capability | none | none |

- **Root namespace**: `test-command`. It defines nothing and is not a module.
- **Limits**: time, memory and nesting depth come from the
  [configuration](../../test-cli/docs/cli.md#configuration). One budget covers an evaluation:
  reading, expansion, evaluation and the checks that follow it. The time limit is counted on
  the monotonic clock from the start of the evaluation. The limits are checked once more when
  the load ends with a value and when the checks end. **For the namespace of a scenario the
  budget ends when planning has read what it needs of it**: the [checks that
  follow](planning.md#loading-a-scenario-namespace) are made on what was read, for every
  scenario of the request, and are of no evaluation.
- **File size**: the host reads at most the memory limit of the configuration and one byte of a
  build file, a test file or a module. A longer file is a memory limit failure of the
  evaluation, or of the reading of the first form, that reads it.
- **Sources**: a file is read once for a command. The bytes of which a first form was read are
  the bytes evaluated, and a namespace that a test file and a scenario both load has one
  content for the whole request.
- **Source names**: the language knows a source by a name that does not say where its project
  lies: `LAYER/PROJECT/test.sexp` for a test file, `LAYER/PROJECT/modules/a/b.sexp` and
  `LAYER/PROJECT/tests/modules/a/b.sexp` for a module. For a directory with a test file and
  no build file it is the path under the root of the workspace: `NAME/test.sexp` and
  `NAME/tests/modules/a/b.sexp`, or the same after `LAYER/`. It is the `:source` that a
  program reads
  in a location, and what a location of `Sexp_eval` holds. **A diagnostic names the file
  instead**: in every location that the test command prints, `SOURCE` is the absolute path,
  under the root as it was given or under the directory that an external project resolved to.
- **Determinism**: a test file yields the same scenarios, and a scenario the same runs,
  wherever the workspace and the external projects lie.

## Resolver

The resolver maps a namespace name to a module file through the index (HOMELAB-ADR-0003). The
language asks it for every namespace that is not native. It is the resolver of the build
engine with one place more, `tests/modules/`; its rules are written here whole.

### Finding a module

`PRODUCT.a.b` is the file `modules/a/b.sexp` of exactly one project of the product `PRODUCT`,
among all the projects of the index. `PRODUCT` is the name before the first `.`; each `.` after
it separates a directory. Nothing is declared: a project provides a namespace by holding the
file.

| Evaluation | `test` is | Also a candidate |
|---|---|---|
| of a test file | the test file of the project: the host's own request, which nothing can require | nothing |
| of the namespace of a scenario of the project `Q` | no namespace | `tests/modules/a/b.sexp` of `Q`, when `Q` is of the product `PRODUCT`, or when `Q` has [no build file](#a-test-file-needs-no-build-file) and `PRODUCT` is its name |

- **A test file requires no namespace of `tests/modules/`, its own directory's included**:
  those are the namespaces of scenarios, and what they require. It is so with a build file
  and without one. A test file of a project that requires `PRODUCT.a.b`, held under its
  `tests/modules/` alone, is refused by case 6; **one without a build file that requires
  `NAME.a.b` is refused by case 3, `no project of product NAME`**, whether or not
  `NAME/tests/modules/a/b.sexp` is there: it has no product, and so no `modules/` that a
  test file could require. What its scenarios share is a definition of the test file
  itself, or a namespace that their own namespaces require.
- The **candidates** of a namespace are `modules/a/b.sexp` in each project of the product, in
  bytewise order of project names, with `tests/modules/a/b.sexp` of `Q` right after
  `modules/a/b.sexp` of `Q`.
- Each component of a candidate under the project directory is a real directory, and the file
  a regular file: a symbolic link is refused. The directories are looked at by name, one after
  the other, then the file, which is opened without following a link.
- **`test.native` is reserved.** In the evaluation of a test file no namespace has that name:
  a file `modules/native.sexp` of a project of the product `test` is never read, there or in
  the evaluation of a scenario, where the native namespace is the one that has the name. The
  language asks no resolver for a native namespace: a host that serves the evaluation of a
  scenario without that interface gets, for the name, what the table gives a name without
  candidate: case 6, or **case 3 when no project of the index is of the product `test`**. The
  order of the table holds here as everywhere.
- A test file, a build file, a package file, the toolchain catalog and any file outside a
  `modules/` directory are never modules: no namespace name maps to them.
- The resolver keeps, for each namespace looked for, the paths of its candidates, and asks the
  budget of the evaluation for them before it builds them: a namespace of so many names that
  these paths exceed what the memory limit leaves is a memory limit failure of that evaluation.
- The language then refuses a file whose `ns` form declares another name:
  `the source resolved for … declares namespace …`.

A namespace that cannot be found is the language's refusal
`namespace N cannot be found: REASON`, located at the requiring spec; for the namespace that
the host loads, it has no location. `REASON`, by the first case that applies:

| # | Case | `REASON` |
|---|---|---|
| 1 | `N` is `test.native`, in the evaluation of a test file | `test.native is native to the runner: a test file has no such namespace` |
| 2 | `N` has no `.` | `a namespace is PRODUCT.NAME` |
| 3 | no project of the index has the product, and `N` is not `NAME.a.b` required for a scenario of the directory `NAME` of a test file without a build file | `no project of product PRODUCT` |
| 4 | in a candidate, a component that exists is not a directory, or the file is not a regular file: the first candidate in their order | `PATH is not a directory`, `PATH is not a regular file`, `PATH` absolute |
| 5 | in a candidate, a component cannot be looked at: the first in their order | `PATH: ` and the system's message, `PATH` being the component |
| 6 | no candidate is there | `no project of product PRODUCT has modules/a/b.sexp`; for `NAME.a.b` required for a scenario of the directory `NAME` of a test file without a build file, `NAME has no tests/modules/a/b.sexp` |
| 7 | two candidates or more are there, and the first two are both under `modules/` | `modules/a/b.sexp is in projects P and Q of product PRODUCT` |
| 8 | two candidates or more are there, and one of the first two is under `tests/modules/`, whichever comes first | `PRODUCT.a.b is both modules/a/b.sexp of project P and tests/modules/a/b.sexp of project Q`: `P` holds the one under `modules/`, and is `Q` when one project holds both |
| 9 | the file cannot be read | `PATH: ` and the system's message |

A requirer that is a test file gets case 1 through whatever it requires: a test file that
requires `test.scenario`, or a namespace of a scenario, is refused before anything is
evaluated, with the chain of the requires that led to `test.native`.

### Visibility and layers

A namespace belongs to the project that holds its file; `test` belongs to the project of the
test file. The language asks the resolver about every `:require` written in a module, the test
file included, once both `ns` forms are read and before anything is evaluated. It does not ask
about the implicit `sexp-lang.core`, about a native namespace, nor about the namespace that the
host loads.

A namespace states who may require it under `:export` in the attribute map of its `ns` form:
`{:export :product}` or `{:export :public}`. Without `:export` it is private to its project.

A refused require is the language's refusal
`namespace N cannot be required from R: REASON`, located at the requiring spec. With `P` the
project of the required namespace `N` and `Q` that of the requirer `R`, the checks are, in
order:

| # | Check | `REASON` when it fails |
|---|---|---|
| 1 | `N`, when it is under `tests/modules/`, states no `:export` | `N is under tests/modules and states an :export` |
| 2 | the `:export` of `N`, when stated, is `:product` or `:public` | `N states an :export that is neither :product nor :public` |
| 3 | the layer of `P` is `foundation`, `system`, or the layer of `Q` or a lower one | `N is in layer LAYER, above what project Q in LAYER may require` |
| 4 | `P` is `Q`, or `N` states an `:export` | `N is private to project P` |
| 5 | `P` is `Q`, or `N` is `:public`, or both projects have one product | `N has product visibility (PRODUCT, not PRODUCT)`, the product of `P` then that of `Q` |

- **When `Q` is the directory of a test file without a build file**, it is named as what it
  is, and it has no product to compare: check 3 fails with `N is in layer LAYER, above what
  directory Q may require`, for a layer above `system`; check 5 with `N has product
  visibility (PRODUCT)`, as [the engine says it](../../build-cli/docs/cli.md#the-consumer-check)
  of a consumer that is no project.
- **The layer rule is checked on each require, for the two projects that it links**
  (HOMELAB-ADR-0010): `Q` is the project of the namespace that requires, not that of the test
  file or of the scenario for which it is loaded. A test file, a scenario and every namespace
  loaded for them belong to the test system, so a `foundation` test file may require a `system`
  namespace; and nothing reaches above `system` but the files of a higher layer themselves: a
  `system` namespace that requires an `infrastructure` one is refused also when it is loaded
  for an `infrastructure` scenario, and the text names the `system` project.
- **What a scenario names as a runner and as contents has the same layer rule**: the layer
  of a target's project is `foundation`, `system`, or the layer of the scenario's project
  or a lower one. A scenario of a `foundation` project names `test-cli:runner` and the
  tools of a testkit of `system`. Its exports and its visibility are judged for its
  project, when its directory is one, and it sees public exports alone when it is not. [The
  engine checks it](planning.md#asking-the-build-engine), when it is asked as a consumer of
  the system.
- **A namespace under `tests/modules/` belongs to its project alone.** It is a candidate only
  in the evaluation of a scenario of that project, and it is private: check 4 refuses a require
  from another project. It states no `:export` (check 1).
- **The implicit require of `sexp-lang.core`** is checked for its layer as a written require
  is, and for nothing else: the language library needs no visibility. The language does not
  ask about it, so the resolver applies check 3 itself, with the language library as `P` and,
  as `Q`, the project of the namespace that implies the core. `REASON` is
  `sexp-lang.core is in layer LAYER, above what project Q in LAYER may require`:
  - for the namespace that the host loads, the core is not served: the language's refusal
    `namespace sexp-lang.core cannot be found: REASON`, located at its `ns` list;
  - for a module `N` that implies the core, the require of `N` is refused, after the five
    checks: `namespace N cannot be required from R: REASON`, located at the requiring spec, `Q`
    being the project of `N`. A namespace that states `{:sexp-lang/core false}` implies no core
    and is not concerned.
- [Planning](planning.md#loading-a-scenario-namespace) checks what no require covers of the
  namespace of a scenario: that it is under `tests/modules/` of the project of the scenario,
  and states no `:export`.
- A definition that is private to its namespace is the language's refusal `… is private to …`.
- An import cycle is the language's load refusal `cyclic require: a -> b -> a`.

## Test file

`test.sexp` holds the scenarios of its project:

```
(ns test DOCSTRING? {ATTRIBUTES}? (:require [test.core :refer [defscenario]] SPEC*)*)
FORM*
```

- The namespace is `test`. The project is named by its build file: a test file states neither.
  The attribute map may hold `:doc` and `:sexp-lang/core`, which the language reads, and
  nothing else: a test file states no `:export`, since nothing can require it.
- `{:sexp-lang/core false}` is the language's: such a test file may not require a namespace
  that uses the core, `test.core` among them, which is the language's refusal of the require.
  It declares its scenarios with `def` and the mark.
- **The host is the test command.** It [evaluates](#evaluations) the file with the kernel as
  its only native namespace and no capability: a test file that requires a namespace that uses
  the operations of the runner is [refused](#finding-a-module) before anything is evaluated.
- The vocabulary is library code over data: the host reads the definitions and checks them
  once the evaluation has ended.

Before the load, the host reads the first form of the test file with the code profile, one
form, under a budget of its own with the same limits. A refusal of the reader is reported as
the reader refusal it is (`evaluation-syntax`). The others are `evaluation-invalid`, checked in
this order, and their chain is the line `evaluating TEST-FILE` alone:

| Case | Message | Located at |
|---|---|---|
| no form in the file | `a test file starts with (ns test (:require ...))` | line 1, column 1 |
| a first form that is not a list starting with the symbols `ns` and `test` | the same message | the first form |
| an attribute key other than `:doc` and `:sexp-lang/core`, the first in canonical order | `unknown attribute KEY of a test file` | the attribute map |

A `test.sexp` that is no longer a regular file when it is read is the `index` error
`WHERE/test.sexp: test file is not a regular file`; one that cannot be read is `PATH: ` and the
system's message.

## Vocabulary

| Namespace | File | Visibility | Public names |
|---|---|---|---|
| `test.core` | `modules/core.sexp` of `test-engine` | `{:export :public}` | `defscenario` |

`defscenario` is a macro, as `defpackage` is:

```
(defscenario NAME FIELDS)
```

It expands to `(def NAME FIELDS)`, in which `NAME` keeps its metadata and gains
`:scenario true`, the mark of a scenario. The host collects the definitions of `test` so
marked, in definition order; nothing else declares.

- The forms of the expansion carry no location of `test.core`: what the language refuses of the
  `def` is located at the name when it is a symbol, at the `defscenario` call otherwise.
- `defscenario` sets the mark last: a `:scenario` written on the name is replaced.
- **The mark is `:scenario true`.** A `:scenario` of any other value is no mark: the definition
  is not a scenario, and nothing is checked of it.
- A name that is not a symbol without namespace, a special form name, a second definition of a
  name and a name that the namespace refers are the language's refusals of `def`. **That the
  name is a name is checked by the host**, for every definition that bears the mark, written
  with `defscenario` or by hand ([checks](#checks)).
- A wrong count of arguments is the `:arity` error of the macro.
- The label of the scenario is `PROJECT:NAME`, `PROJECT` being the project of the test file.
- A scenario states no visibility: nothing requires a scenario.
- A value that several scenarios share is a definition that each references: no field has a
  default, and none is filled in.

## Scenario

The value of a scenario is a map with exactly these keys. Every field is required.

| Key | Value | Is |
|---|---|---|
| `:asked` | the keyword `:with-workspace` or `:by-name` | [How the scenario is asked](#how-a-scenario-is-asked), and whether its passes are kept. |
| `:backend` | a string, a name | The [backend](../../test-runner/docs/backends.md) that provides the environments. |
| `:environments` | a map from strings, environment names, to vectors of [contents](#contents) | The environments, and what each holds when it starts. A vector may be empty. |
| `:grace-ms` | an integer from 1 | The grace period. |
| `:limits` | a map of exactly `:depth`, `:memory-bytes` and `:processor-ms`, integers from 1, the depth at most 10,000 | The limits of the evaluation of a test. |
| `:namespace` | a string, a namespace name | The scenario namespace. |
| `:runner` | a string, a label | The target whose artifacts are the [runner](../../test-runner/docs/runner.md). |
| `:runner-memory-bytes` | an integer from 1 | The [memory bound](runs.md#the-memory-bound) of the runner's process. |
| `:soft-deadline-ms` | an integer from 1 | The soft deadline. |
| `:tests` | a vector of one or more strings, test names, each once | The tests of the namespace that the scenario holds, in the order in which they are run. |

An integer is at most [the largest of the product](formats.md#conventions),
4,611,686,018,427,387,903; the sum of `:soft-deadline-ms` and `:grace-ms` too.

### How a scenario is asked

`:asked` has one of two values (TEST-ADR-0002, "How a scenario is asked"). Neither is implied:
a `defscenario` without the field is [refused](#checks), located, when its test file is
evaluated, which is when a request that names it, or that names no label, is planned.

| Value | Asked by | Its passes |
|---|---|---|
| `:with-workspace` | every request that names no label; and a request that names it | kept, and reused: a run whose key has a pass is a hit |
| `:by-name` | a request that names it, and no other | never kept: [each run is made each time](../../test-cli/docs/cli.md#a-run-by-name), with no key |

- **A scenario is `:by-name` when its verdict depends on what no key holds**: the network, a
  program or a setting of the host, what the configuration hides. A pass of it that were kept
  would be a hit where that has changed. Whoever writes the scenario states the value, with
  the reason in the document of its rows; a review checks the choice.
- **A request may name scenarios of both kinds**: each run follows the value of its own
  scenario.
- **`:asked` is no part of a run**: it is not in the
  [declaration](#from-a-scenario-to-its-runs) and not in a key. A scenario that becomes
  `:with-workspace` is run once when no pass of its key is in the index: none was kept while
  it was by name, and one that was kept before, for the same key, is a hit if it is still
  there. One that becomes `:by-name` leaves entries that nothing looks up.
- A scenario `:by-name` is asked by nothing unless a person asks: a request without a label
  [prints its label](../../test-cli/docs/cli.md#the-scenarios-left-out), so that it is seen.

### Contents

A content is a map of one of six shapes. Its paths are environment paths, from the root of
the environment.

| Shape | Keys | Places |
|---|---|---|
| a file | `:path`, `:target`, `:artifact` | The artifact named `:artifact`, a string, of the target of the label `:target`, at `:path`, with the executable flag that the artifact has. |
| a directory | `:directory`, `:target` | Every artifact of the target of the label `:target`, in `:directory`, each under its own name with its own executable flag. |
| a root | `:directory`, `:packages`, `:platform` | The root that `hlab-package` installs from the candidate of the packages of `:packages`, a vector of one or more labels, each once, for `:platform`, as the directory `:directory`. |
| the workspace | `:directory`, `:request`, `:projects`, `:entries`, `:fixtures` | With `:request` being `:workspace`: [a copy of what the content names of the workspace of the request](#what-a-copy-names), as the directory `:directory`: each regular file of it, at its path from the root of the workspace, with its owner-execute bit. |
| the toolchains | `:directory`, `:request` | With `:request` being `:toolchains`: [the toolchain declaration and the pins of the workspace of the request](#the-toolchains-of-a-workspace), at their paths from its root, under the directory `:directory`. |
| the build configuration | `:path`, `:request` | With `:request` being `:build-config`: the bytes of the [build configuration of the request](planning.md#what-the-request-gives), at `:path`. |

- `:path` is never `.`. `:directory` may be `.`, the root of the environment; **a root at `.`
  is the only content of its environment**.
- A target is named by its whole label, also in the project of the test file. The artifacts of
  a target are what [`hlab-build`](planning.md#asking-the-build-engine) reports for it: its
  exports. Compiled tooling for tests is an export of a target of a testkit. **A fixture
  reaches an environment in one of two ways**: as an export of a `files` target, placed as
  an artifact by a file or a directory content, each file under its base name; or under its
  name, a file or a tree, by [a copy](#what-a-copy-names).
- **A scenario names no path of the workspace**: what an environment holds comes from the build
  graph, from a candidate, or from the request, by names.
- **The three contents of the request** are for a scenario that makes a tool of the homelab
  work on a workspace, as one that makes the engine build (TEST-ADR-0002, "Contents",
  "Toolchains"). Other contents may place files inside the directory of a copy, at paths that
  the copy does not hold: a fixture project beside the real ones.

#### What a copy names

**A copy holds what its content names, and nothing else**: no word means the whole workspace,
and what is not named is never opened for a copy. The three lists are required; one that
names nothing is written `[]`, and a content whose three lists are empty is refused.

| Key | Value | Names |
|---|---|---|
| `:projects` | a vector of names, each once | Projects of the workspace, each by the name that [the index](#projects-and-the-index) has for it: its directory `LAYER/NAME`, whole. |
| `:entries` | a vector of entry names, each once | Entries of the root of the workspace, each by its name: a file, as `README.md`; or a directory, whole, as `third-party`. **A layer is an entry**: `system` is every project of the layer, and whatever else the directory holds. |
| `:fixtures` | a vector of entry names, each once | Fixtures of the directory of the test file, each by its name: `NAME` is the entry `fixtures/NAME` of that directory, a file or a directory, whole. |

- An **entry name** is 1 to 255 bytes, none of them NUL or `/`, and none of `.`, `..` and
  `.git`.
- **A fixture is named by convention, as a namespace is**: `fixtures/` of the directory of a
  test file holds its fixtures, as `tests/modules/` holds its scenario namespaces. A scenario
  names the fixtures of its own test file's directory alone; what it reads of another
  project comes with that project. `fixtures` is a real directory there: [a link, or a
  file, at that name is refused](planning.md#how-a-copy-is-read).
- **Each thing is named once in a content**: a project that lies in a layer which `:entries`
  names, and a fixture that lies in a project or in an entry which the content names, are
  refused by [planning](planning.md#what-the-request-gives), which reads the workspace.
- **A file is an input of every run whose copy holds it, whatever named it.** A fixture is
  held by the scenarios that name it, and by every scenario that names its project or its
  layer: an edit of it runs them all again.
- **A scenario that needs every project names the layers**, and says why in the document of
  its rows. It then holds the fixtures, the scenario namespaces and the documents of every
  project of them. A layer that is added, and an entry of the root that is added, is in no
  copy until a content names it.
- **A run that makes the engine build with the toolchains of the host is given the catalog
  and the pins by a content of their own**, `:request :toolchains`, below: a copy does not
  name them.
- <a id="the-seed-is-in-no-copy"></a>**No scenario that is asked with the workspace names
  the entry `bootstrap`.** The seed makes a first engine and is outside the test path
  (HOMELAB-ADR-0011): its scripts, its test file, its scenario namespaces and its fixtures
  are an input of no run whose pass is kept. A scenario that is about the seed itself is
  `:by-name`, and names it. A review holds a test file to this; nothing of the command knows
  the name.
- What is named is read as it is in the workspace: a file that the version control ignores,
  inside a project or an entry that is named, is copied with the rest.

#### The toolchains of a workspace

`{:directory DIR :request :toolchains}` places what the engine reads of a workspace to hold
the toolchains of the host to their pins (TEST-ADR-0002, "Toolchains"), and nothing else:

| Placed at | Is |
|---|---|
| `DIR/toolchains.sexp` | the toolchain declaration: the catalog, a regular file at the root of the workspace |
| `DIR/bootstrap/pins/PIN/MANIFEST.sha256` | each pin of the workspace: each regular file whose name ends with `.sha256`, in each directory of `bootstrap/pins/` |

- **Why a run needs them.** The engine that a scenario starts builds in `DIR` as its
  workspace, and it uses a toolchain only when the pins of that workspace vouch for the root
  that its configuration names: it reads the catalog there, and each pin that the catalog
  names for a toolchain that a target uses, and compares it with the copy that the installer
  left in the root (BUILD-ADR-0002). Without one of the files it refuses to build:
  `error toolchain PATH: No such file or directory`. The files are for the engine; that the
  key of the run holds them follows, and is why a change of a pin runs it again.
- **<a id="a-temporary-convention"></a>Temporary: the two paths are a convention that the
  test product holds only until toolchains are packages.** They are the paths that the
  engine's own format fixes
  ([toolchain catalog](../../build-engine/docs/formats.md#toolchain-catalog): the catalog at
  `toolchains.sexp`, "the form `bootstrap/pins/PIN/MANIFEST.sha256`"). The catalog is
  interim, and the pins are files that the package system owns and the seed only reads
  (HOMELAB-ADR-0011; register of decisions, 2026-12-14, 2026-12-15, 2026-12-29). When a
  toolchain is a package, a scenario states the toolchains that it needs and they reach an
  environment as a root does; this content, its two paths and the catalog leave together.
  The code that holds the two paths says so where it holds them.
- **Nothing else under `bootstrap/` is listed, opened or placed**: of `bootstrap/` the command
  opens `pins`, lists it and each directory in it, and reads the files of that one form. The
  seed's scripts, the files that name where an archive is fetched, a file of another name:
  none is read.
- No scenario names a path for it, and none names a toolchain: the content is the same for
  every scenario that has it. Its files are inputs of the run, each in its key by its
  reference, as [those of a copy](planning.md#what-the-request-gives) are.
- It may share its directory with a copy, which then names neither the entry
  `toolchains.sexp` nor the entry `bootstrap`: [a path that two contents place is
  refused](planning.md#checks).

### Checks

The host checks each definition of `test` that bears the mark, when the file has been
evaluated, in definition order, and for one scenario in the order below. The first failure is
the diagnostic `evaluation-invalid`, located where the name is defined, with the chain
`evaluating TEST-FILE` alone:

```
error evaluation-invalid FILE:LINE:COLUMN: scenario NAME: TEXT
```

| # | Check | `TEXT` |
|---|---|---|
| 0 | The name of the definition is a name. | `this is not the name of a scenario` |
| 1 | The value is a map. | `expected a map of fields` |
| 2 | It has each of the ten keys. | `missing field KEY`, the first in the order of the table: `missing field :asked` for a scenario that does not say how it is asked |
| 3 | It has no other key. | `unknown field KEY`, the first in canonical order |
| 4 | Each field is of its kind and in its range, in the order of the table. | `field KEY: TEXT`, see below |
| 5 | The sum of the two deadlines is an integer of the format. | `field :soft-deadline-ms: the deadline with its grace is out of range` |
| 6 | The [declaration](#from-a-scenario-to-its-runs) of each test, in the order of `:tests`, has at most 65,536 bytes. | `the declaration of the test "TEST" is longer than 65536 bytes` |

- Two scenarios of one name in a file are the language's refusal of a second definition,
  during the evaluation: no check is reached.
- A definition that bears the mark and has no value is checked as one whose value is no map.
- **Check 4 ends before check 5 begins**: a fault of `:tests`, the last field, is reported
  before a sum that is out of range.

The texts of check 4. `"…"` is a string in its canonical printing; `N` counts the contents of
an environment from 1.

| Field | Case | `TEXT` after `field KEY: ` |
|---|---|---|
| `:asked` | not one of the two keywords | `expected :with-workspace or :by-name` |
| `:backend`, `:namespace`, `:runner` | not a string of its form | `expected a name`, `expected a namespace name`, `expected a label` |
| `:grace-ms`, `:runner-memory-bytes`, `:soft-deadline-ms` | not an integer, or one below 1 | `expected an integer from 1` |
| `:grace-ms`, `:runner-memory-bytes`, `:soft-deadline-ms` | an integer above the largest | `N is above 4611686018427387903`, `N` in decimal |
| `:limits` | not a map of exactly the three keys with integers in their ranges | `expected exactly :depth, :memory-bytes and :processor-ms, integers from 1, the depth at most 10000` |
| `:tests` | not a vector of one or more strings | `expected a vector of one or more names of tests` |
| `:tests` | a string that is no test name, the first in the order written | `"NAME" is not the name of a test` |
| `:tests` | a name given twice, once every string is known to be a test name: the first second occurrence | `"NAME" is given twice` |
| `:environments` | not a map whose keys are strings and whose values are vectors | `expected a map from names of environments to vectors of contents` |
| `:environments` | a key that is no name | `"NAME" is not the name of an environment` |
| `:environments` | the key `log` or `clock` | `"NAME" is a name that the runner hands itself` |
| `:environments` | a content that is not a map of one of the six shapes | `environment "NAME": content N: expected :path, :target and :artifact; or :directory and :target; or :directory, :packages and :platform; or :directory, :request, :projects, :entries and :fixtures; or :directory and :request; or :path and :request` |
| `:environments` | `:request` that is not `:workspace` beside `:directory` and the three lists, not `:toolchains` beside `:directory` alone, or not `:build-config` beside `:path` | `environment "NAME": content N: expected :request :workspace with :directory and its three lists, :request :toolchains with :directory, or :request :build-config with :path` |
| `:environments` | `:projects`, `:entries` or `:fixtures`, in that order, that is not a vector of strings, each once | `environment "NAME": content N: KEY: expected a vector of names, each once` |
| `:environments` | a string of `:projects` that is no name; of `:entries` or of `:fixtures` that is no entry name: the first, the lists in that order | `environment "NAME": content N: "TEXT" is not the name of a project`, `… of an entry of the root`, `… of a fixture` |
| `:environments` | a copy whose three lists are empty | `environment "NAME": content N: a copy of the workspace names nothing` |
| `:environments` | a path that is no environment path, or `:path` that is `.` | `environment "NAME": content N: "PATH" is not a path of a file` or `… is not a path of a directory` |
| `:environments` | a label that is not one | `environment "NAME": content N: "TEXT" is not a label` |
| `:environments` | an artifact name that is empty, `.`, `..`, or holds `/` or NUL | `environment "NAME": content N: "TEXT" is not the name of an artifact` |
| `:environments` | `:packages` that is not a vector of one or more labels, each once | `environment "NAME": content N: expected one or more labels of packages, each once` |
| `:environments` | `:platform` that is not a platform | `environment "NAME": content N: "TEXT" is not a platform` |
| `:environments` | a root at `.` beside another content | `environment "NAME": content N: a root at "." is the only content of its environment` |

- The environments are checked in canonical order of their names, and the contents of one in
  their order.
- **A content whose `:path`, `:directory`, `:target`, `:artifact` or `:platform` is no string
  is of none of the six shapes**: `"TEXT"` shows a string only. For `:packages`, a value that
  is no vector of strings is the text of `:packages`.
- In `:limits`, an integer above the largest is not in its range: the one text of the field.
- What needs the build graph is checked by [planning](planning.md#checks): that a target
  exists and exports the artifact, that two contents do not meet at one path. What needs the
  workspace too: that [what a copy names](planning.md#what-the-request-gives) is there, each
  thing once.

### Diagnostics

An evaluation that does not end with a value, and a scenario that a check refuses, fail the
command with exit status 1 and one diagnostic on standard error. `TEST-FILE` is the absolute
path of the test file being evaluated.

| Outcome | Code | First line after `error CODE ` |
|---|---|---|
| reader refusal | `evaluation-syntax` | `LOCATION: MESSAGE` |
| analysis refusal | `evaluation-analysis` | `LOCATION: MESSAGE` |
| load refusal | `evaluation-load` | `LOCATION: MESSAGE` |
| uncaught error, of any category | `evaluation-runtime` | `LOCATION: MESSAGE` |
| refusal of the first form or of a check of a scenario | `evaluation-invalid` | `LOCATION: MESSAGE` |
| time limit | `evaluation-time-limit` | `FILE: evaluation exceeded its time limit` |
| memory limit | `evaluation-memory-limit` | `FILE: evaluation exceeded its memory limit` |
| depth limit | `evaluation-depth-limit` | `FILE: evaluation exceeded its depth limit` |

- `MESSAGE` is the language's or the host's text, on one line: a line feed in it is written
  `\n`, in the first line as in a line of the chain.
- `LOCATION` is where the refusal or the error is, which may be in a module, with the absolute
  path of its file. A refusal or an error without location is written `TEST-FILE: MESSAGE`.
- For a limit, `FILE` is the test file being evaluated, or the build file whose first form was
  being read.
- The test vocabulary raises no error of its own: there is no category that is
  `evaluation-invalid`.
- The host asks for no cancellation. A defect of a native is a defect of the host.

**The chain.** A diagnostic with a `LOCATION` is followed by its chain, one line each, indented
by two spaces, in this order:

1. The frames of the error's trace or of the refusal's expansions, innermost first:
   `in LABEL (LOCATION)` for a call, `in LABEL` when the call has no site, and
   `expanding LABEL (LOCATION)` for an expansion.
2. Each cause of the error, outermost first: `caused by LOCATION: MESSAGE`, or
   `caused by MESSAGE` without location.
3. The requires that lead to the failing module, from it back to the namespace that the host
   loaded: `required by NAMESPACE (LOCATION)`, the location being the spec that requires it,
   or `required implicitly by NAMESPACE (LOCATION)`, the location being the `ns` form, for
   `sexp-lang.core`. The path is the one by which the load first reached the module: depth
   first, `sexp-lang.core` before the specs, the specs in order.
4. `evaluating TEST-FILE`, always.

- The failing module is the one being evaluated for an analysis refusal or an error; for a
  load refusal and a reader refusal, the module whose source holds the location. When it is the
  namespace that the host loaded, step 3 gives no line.
- A refusal of the first form or of a check has no frame, no cause and no require: its chain is
  line 4 alone. A limit failure and a diagnostic without location have no chain.
- The chain is built once the evaluation has ended, under a budget of its own with the limits
  of the configuration, which covers its frames, its causes and the `ns` forms read again for
  its requires. Exceeding one of these limits is that limit failure, reported instead.
- The load of the namespace of a scenario has the same diagnostics, with [another last
  line](planning.md#loading-a-scenario-namespace).

## From a scenario to its runs

A scenario gives one [test run](runs.md#the-test-run) for each of its tests. The run of the
test `TEST` of the scenario `PROJECT:NAME`:

| Field of the run | Value |
|---|---|
| `program` | `runner/EXECUTABLE`: see [the runner's artifacts](planning.md#the-runners-artifacts) |
| `arguments` | none |
| `environment` | none |
| `deadline_ms` | `:soft-deadline-ms` plus `:grace-ms` |
| `memory_bytes` | `:runner-memory-bytes` |
| `states_class` | true |
| `result_files` | `report`, then `environment-E.stderr` and `environment-E.stdout` for each environment `E`, in bytewise order of these names |
| `inputs` | [what is materialized](planning.md#materialization) |

and the [declaration of the run](../../test-runner/docs/formats.md#declaration-of-a-run), the
bytes of `declaration.sexp`:

| Key of the declaration | Value |
|---|---|
| `:backend` | `:backend` of the scenario |
| `:environments` | the names of its environments, in bytewise order |
| `:grace-ms` | `:grace-ms` |
| `:limits` | `:limits` |
| `:namespace` | `:namespace` |
| `:scenario` | the label `PROJECT:NAME` |
| `:soft-deadline-ms` | `:soft-deadline-ms` |
| `:test` | `TEST` |

- The contents are not in the declaration: they are the files of the run directory.
- The declaration, the run and the inputs are a function of the value of the scenario, of the
  test and of what the build graph gives for its labels. **Two test files whose scenarios have
  equal values give equal runs**: a comment, a renamed helper or a field computed another way
  changes nothing.

## Checks

What the tests of this part show. Each line names what it serves: a criterion of the milestone
M0007 (`M0007 n`) or a line of the Verification of TEST-ADR-0002 (`ADR-2`).

- the index gives, for a set of workspaces, the projects of its rules and knows which have a
  test file; each row of the [tables of its refusals](#refusals-of-the-index), in the order of
  its table, with its one line, and the chain of a reader refusal; a `test.sexp` that is a
  directory or a symbolic link is refused (`ADR-2` "Test files");
- an external path that leads to a project directory of the workspace, and one named twice
  under two names, are `duplicate project` before any layout is looked at; a product in two
  layers and an unknown attribute of a build file are indexed, and refused by `hlab-build`;
- a location that `Sexp_eval` gives holds a source name, the same wherever the workspace lies,
  and the diagnostic of the same failure the absolute path;
- a file `modules/native.sexp` in a project of the product `test` is never read: a test file
  that requires `test.native`, directly or through `test.scenario`, gets the refusal of the
  reserved name;
- a scenario of a `foundation/` project that loads a `system/` namespace is accepted; one whose
  closure holds a namespace of a higher layer, or one that another project does not export to
  it, is refused, located at the require (`ADR-2` "A scenario of a `foundation/` project");
- a `system` namespace that requires an `infrastructure` one is refused when it is loaded for
  an `infrastructure` scenario, the text naming the `system` project; the implicit core is
  checked for the namespace that the host loads and for each module (HOMELAB-ADR-0010);
- a namespace under `tests/modules/` is found for a scenario of its project and for no other
  project, cannot be required from a test file, is refused with an `:export` when it is
  required, and is refused in two places at once, with the text of its case, for two projects
  and for one;
- a test file that requires `test.scenario` or a scenario namespace is refused before
  evaluation; so is a build file, by `hlab-build`, and a package file, by `hlab-package`
  (`M0007 8`, `ADR-2` "A build file that requires a namespace using the operations");
- a test file that requires a pure `test.*` namespace, and a build file that does, evaluate
  without effect (`M0007 8`);
- each row of the tables of checks, each located at its `defscenario`; the environment names
  `log` and `clock`; each integer at the largest, accepted, at one more, and a sum of the
  deadlines that is one more, with a fault of `:tests` reported before it (`M0007 1`);
- a `defscenario` without `:asked` is refused, located, `missing field :asked`, and one with
  another value by its text; two scenarios that differ by `:asked` alone give equal runs and
  equal declarations (`M0017 3`, `ADR-2` "A `defscenario` without `:asked`");
- a definition marked by hand is a scenario like another, and one whose name is no name is
  refused; `defscenario` with a wrong count of arguments, and with a name that `def` refuses,
  are the language's, located at the call; a test file with a docstring, with `:doc` and with
  `:sexp-lang/core` is accepted, and one with another attribute refused;
- two test files that differ by comments, by the order of their definitions and by a shared
  value written out or referenced give equal runs and equal declarations (`ADR-2` "Edit a test
  file without changing a declaration");
- `hlab-build` evaluates, summarizes and builds a workspace identically with and without its
  test files (`ADR-1` "the engine builds a workspace identically with and without its test
  files").
