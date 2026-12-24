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

The index is built before any evaluation, from the first form of every build file. **It is the
index of the build engine**, by the rules of its reference ([projects and the
index](../../build-engine/docs/build-files.md#projects-and-the-index)), from the same files and
with the same refusals, as the package manager's is
([its differences](../../package-manager/docs/package-files.md#projects-and-the-index), which
are this index's too). The test product adds:

- for each workspace project, whether it has a **test file**: a regular file named exactly
  `test.sexp` in the directory of the project, beside its build file. An entry of that name that
  is not a regular file is refused: `WHERE/test.sexp: test file is not a regular file`;
- nothing else. An external project has no test file, whatever its directory holds.

The configuration names the language library and the namespace projects with the lines
`language-library` and `namespace-project` of the [engine's
configuration](../../build-cli/docs/cli.md#configuration), which mean the same.

A refusal of the index is written `error index TEXT`.

## Resolver

A namespace name is mapped to a file through the index. **It is the resolver of the build
engine** ([resolver](../../build-engine/docs/build-files.md#resolver)): `PRODUCT.a.b` is
`modules/a/b.sexp` of exactly one project of the product, with the refusals and the texts of
that reference. The test product serves two kinds of evaluations and adds one place.

| Evaluation | `test` is | Also found |
|---|---|---|
| of a test file | the test file of the project; it can never be required | nothing |
| of a scenario of the project `Q` | no namespace | `tests/modules/a/b.sexp` of `Q`, for a namespace `PRODUCT.a.b` of the product of `Q` |

- **A namespace under `tests/modules/` belongs to its project alone.** It is found only for a
  scenario of that project, and only a namespace of that project may require it: it has no
  `:export`, and one that states an `:export` is refused, `N is under tests/modules and states an
  :export`, as a refused require.
- A namespace that `tests/modules/` of `Q` and `modules/` of a project of the product both hold
  is the engine's refusal of a file in two projects, with `tests/modules/a/b.sexp` named for
  `Q`: `modules/a/b.sexp is in projects P and Q of product PRODUCT`.
- **Layers** (HOMELAB-ADR-0010, "Test files belong to the test system"): a test file, a
  scenario and every namespace loaded for them may require a namespace of `foundation/`, of
  `system/`, and of the layer of the project of the test file or a lower one. The check and its
  text are the engine's for a build file, with the project of the test file where it has that
  of the build file.
- **Visibility** is the engine's, unchanged: a namespace of another project needs an `:export`
  that the requiring project may use.
- The files are read once for a command, with the bytes that are evaluated: a namespace that a
  test file and a scenario both load has one content for the whole request.

## Test file

`test.sexp` holds the scenarios of its project. Its first form is

```
(ns test (:require [test.core :refer [defscenario]] …))
```

- The namespace is `test`, with no attribute map and no docstring: the project is named by its
  build file. The refusals of the first form are those of a [package
  file](../../package-manager/docs/package-files.md#refusals-of-the-first-form), with `test`
  for `package`.
- **The host is the test command.** It evaluates the file under the limits of its
  [configuration](../../test-cli/docs/cli.md#configuration), with the kernel as its only native
  namespace and **no capability**. `test.native` does not exist there: a test file that
  requires a namespace that uses the operations of the runner, `test.scenario` or a scenario
  namespace, is refused before evaluation, `namespace test.native cannot be found: …`.
- The vocabulary is library code over data: the host reads the definitions and checks them
  once the evaluation has ended.

## Vocabulary

| Namespace | File | Visibility | Public names |
|---|---|---|---|
| `test.core` | `modules/core.sexp` of `test-engine` | `{:export :public}` | `defscenario` |

`(defscenario name fields)` defines `name` as a scenario: it binds the value of `fields` to a
definition whose metadata has `:scenario true`. The host collects the definitions so marked, in
definition order; nothing else declares.

- `name` is a symbol without namespace that is a name; `fields` is one form, evaluated. Anything
  else is a `:syntax` error, `defscenario: expected (defscenario name fields)`, whose data is
  `{:form FORM}`.
- The label of the scenario is `PROJECT:NAME`, `PROJECT` being the project of the test file.
- A scenario states no visibility: nothing requires a scenario.
- A value that several scenarios share is a definition that each references: no field has a
  default, and none is filled in.

## Scenario

The value of a scenario is a map with exactly these keys. Every field is required.

| Key | Value | Is |
|---|---|---|
| `:backend` | a string, a name | The [backend](../../test-runner/docs/backends.md) that provides the environments. |
| `:environments` | a map from strings, environment names, to vectors of [contents](#contents) | The environments, and what each holds when it starts. A vector may be empty. |
| `:grace-ms` | an integer from 1 | The grace period. |
| `:limits` | a map of exactly `:depth`, `:memory-bytes` and `:processor-ms`, integers from 1, the depth at most 10,000 | The limits of the evaluation of a test. |
| `:namespace` | a string, a namespace name | The scenario namespace. |
| `:runner` | a string, a label | The target whose artifacts are the [runner](../../test-runner/docs/runner.md). |
| `:runner-memory-bytes` | an integer from 1 | The [memory bound](runs.md#the-memory-bound) of the runner's process. |
| `:soft-deadline-ms` | an integer from 1 | The soft deadline. |
| `:tests` | a vector of one or more strings, test names, each once | The tests of the namespace that the scenario holds, in the order in which they are run. |

An integer is at most 4,611,686,018,427,387,903, [the largest of the
formats](../../test-runner/docs/formats.md); the sum of `:soft-deadline-ms` and `:grace-ms`
too.

### Contents

A content is a map of one of three shapes. Its paths are environment paths, from the root of
the environment.

| Shape | Keys | Places |
|---|---|---|
| a file | `:path`, `:target`, `:artifact` | The artifact named `:artifact`, a string, of the target of the label `:target`, at `:path`, with the executable flag that the artifact has. |
| a directory | `:directory`, `:target` | Every artifact of the target of the label `:target`, in `:directory`, each under its own name with its own executable flag. |
| a root | `:directory`, `:packages`, `:platform` | The root that `hlab-package` installs from the candidate of the packages of `:packages`, a vector of one or more labels, each once, for `:platform`, as the directory `:directory`. |

- `:path` is never `.`. `:directory` may be `.`, the root of the environment; **a root at `.`
  is the only content of its environment**.
- A target is named by its whole label, also in the project of the test file. The artifacts of
  a target are what [`hlab-build`](planning.md#asking-the-build-engine) reports for it: its
  exports. A fixture is an export of a `files` target; compiled tooling for tests is an export
  of a target of a testkit.
- **A scenario names no path of the workspace**: what an environment holds comes from the build
  graph or from a candidate.

### Checks

The host checks each scenario of a test file when the file has been evaluated, in definition
order, and for one scenario in the order below. The first failure is the diagnostic
`evaluation-invalid`, located at the name of the `defscenario`:

```
error evaluation-invalid FILE:LINE:COLUMN: scenario NAME: TEXT
```

| # | Check | `TEXT` |
|---|---|---|
| 1 | The value is a map. | `expected a map of fields` |
| 2 | It has each of the nine keys. | `missing field KEY`, the first in the order of the table |
| 3 | It has no other key. | `unknown field KEY`, the first in canonical order |
| 4 | Each field is of its kind and in its range, in the order of the table. | `field KEY: TEXT`, see below |
| 5 | The sum of the two deadlines is an integer of the format. | `field :soft-deadline-ms: the deadline with its grace is out of range` |
| 6 | The [declaration](#from-a-scenario-to-its-runs) of each test, in the order of `:tests`, has at most 65,536 bytes. | `the declaration of the test "TEST" is longer than 65536 bytes` |

Two scenarios of one name in a file are the language's refusal of a second definition, during
the evaluation: no check is reached.

The texts of check 4. `"…"` is a string in its canonical printing; `N` counts the contents of
an environment from 1.

| Field | Case | `TEXT` after `field KEY: ` |
|---|---|---|
| `:backend`, `:namespace`, `:runner` | not a string of its form | `expected a name`, `expected a namespace name`, `expected a label` |
| `:grace-ms`, `:runner-memory-bytes`, `:soft-deadline-ms` | not an integer from 1 of the format | `expected an integer from 1` |
| `:limits` | not a map of exactly the three keys with integers in their ranges | `expected exactly :depth, :memory-bytes and :processor-ms, integers from 1, the depth at most 10000` |
| `:tests` | not a vector of one or more strings | `expected a vector of one or more names of tests` |
| `:tests` | a string that is no test name | `"NAME" is not the name of a test` |
| `:tests` | a name given twice | `"NAME" is given twice` |
| `:environments` | not a map whose keys are strings and whose values are vectors | `expected a map from names of environments to vectors of contents` |
| `:environments` | a key that is no name | `"NAME" is not the name of an environment` |
| `:environments` | the key `log` or `clock` | `"NAME" is a name that the runner hands itself` |
| `:environments` | a content that is not a map of one of the three shapes | `environment "NAME": content N: expected :path, :target and :artifact; or :directory and :target; or :directory, :packages and :platform` |
| `:environments` | a path that is no environment path, or `:path` that is `.` | `environment "NAME": content N: "PATH" is not a path of a file` or `… is not a path of a directory` |
| `:environments` | a label that is not one | `environment "NAME": content N: "TEXT" is not a label` |
| `:environments` | an artifact name that is empty, `.`, `..`, or holds `/` or NUL | `environment "NAME": content N: "TEXT" is not the name of an artifact` |
| `:environments` | `:packages` that is not a vector of one or more labels, each once | `environment "NAME": content N: expected one or more labels of packages, each once` |
| `:environments` | `:platform` that is not a platform | `environment "NAME": content N: "TEXT" is not a platform` |
| `:environments` | a root at `.` beside another content | `environment "NAME": content N: a root at "." is the only content of its environment` |

The environments are checked in canonical order of their names, and the contents of one in
their order. What needs the build graph is checked by [planning](planning.md#checks): that a
target exists and exports the artifact, that two contents do not meet at one path.

### Diagnostics

An evaluation of a test file that does not end with a value, and a scenario that a check
refuses, fail the command with exit status 1 and one diagnostic. The codes, the first line, the
chain that follows it and the limits are those of a [package
file](../../package-manager/docs/package-files.md#diagnostics), with the test file where it has
the package file, `test` where it has `package`, and `evaluating TEST-FILE` as the last line of
a chain. The uncaught error of category `:syntax` that `defscenario` raises is
`evaluation-invalid`.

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

- the index of the test product gives, for a set of workspaces, the projects and the refusals
  that the engine's gives, and knows which projects have a test file; a `test.sexp` that is a
  directory or a symbolic link is refused (`ADR-2` "Test files");
- a scenario of a `foundation/` project that loads a `system/` namespace is accepted; one whose
  closure holds a namespace of a higher layer, or one that another project does not export to
  it, is refused, located at the require (`ADR-2` "A scenario of a `foundation/` project");
- a namespace under `tests/modules/` is found for a scenario of its project and for no other
  project, cannot be required from a test file, and is refused in two places at once;
- a test file that requires `test.scenario` or a scenario namespace is refused before
  evaluation; so is a build file, by `hlab-build`, and a package file, by `hlab-package`
  (`M0007 8`, `ADR-2` "A build file that requires a namespace using the operations");
- a test file that requires a pure `test.*` namespace, and a build file that does, evaluate
  without effect (`M0007 8`);
- each row of the tables of checks, each located at its `defscenario`; the environment names
  `log` and `clock` (`M0007 1`);
- two test files that differ by comments, by the order of their definitions and by a shared
  value written out or referenced give equal runs and equal declarations (`ADR-2` "Edit a test
  file without changing a declaration");
- `hlab-build` evaluates, summarizes and builds a workspace identically with and without its
  test files (`ADR-1` "the engine builds a workspace identically with and without its test
  files").
