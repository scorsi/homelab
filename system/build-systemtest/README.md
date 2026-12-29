# build-systemtest

The system tests of the build product: scenarios that run what the product builds and installs,
in environments that hide the checkout, the toolchains and the stores.

The project is the system-test project of the product `build` (TEST-ADR-0001, "Projects of
tests"). It holds a test file, scenario namespaces and fixtures, and no compiled code.

## What the project holds

| Path | Is |
|---|---|
| `build.sexp` | The build file: the project is of the product `build`, and each set of fixtures is a `files` target. |
| `test.sexp` | The [test file](../test-engine/docs/test-files.md): one `defscenario` for each scenario below. |
| `tests/modules/…` | The scenario namespaces, `build.…`, private to the project. |
| `fixtures/…` | The files that the scenarios place in their environments, each fixture an entry of the directory, by whose name a scenario copies it. |

- **A scenario states what it copies of the workspace**, by the names of the projects and of
  the fixtures that it reads, and no more: [what a case
  copies](docs/cases.md#what-a-case-copies). Each scenario below and each case has a line
  **Copies**.
- A scenario reaches a fixture by its name, in a copy; or as an artifact of a `files` target,
  placed by a [content](../test-engine/docs/test-files.md#contents) of its environment: a file
  content gives it the name it has there, a directory content places every file of a target
  under one directory.
- **A fixture cannot be named `build.sexp`, `package.sexp` or `test.sexp`**: a file of that name
  marks a project, or is read as one of its files. The build files of a fixture workspace are
  kept under other names and placed under theirs by file contents.
- The `files` rule exports each file under its base name, which must differ within a target:
  the files of one directory of a fixture are one target, and a fixture tree is one target for
  each of its directories.
- **A fixture that no copy names is a file of a `files` target of the kind `:data`**: an
  artifact that is a plain file, with no ABI, which no target can link. The rule takes no glob:
  `:srcs` lists each file by its path, and is not empty.
- The scenarios name the runner `test-cli:runner`, the backend `process`, and their limits and
  deadlines explicitly; values that several share are definitions of the test file.
- **The test file and a scenario namespace are two evaluations and share no definition.** What
  the scenarios state is defined once in `test.sexp`: the deadlines, and, in the map
  `process-fields`, to which each scenario adds its own fields, the runner, the backend, the
  grace, the limits and the memory of the runner. What the procedures use is defined once in
  `tests/modules/scenario-support.sexp`, the namespace `build.scenario-support`, which has no
  `deftest`: the timeout of an operation.
- A command needs absolute paths where `hlab-build` asks for them. A procedure knows no path of
  the host: it runs `/bin/sh` with a command that uses `$PWD`, which the shell sets to the
  working directory of the command, the root of its environment.
- **An environment brings no tool, and the host promises one: `/bin/sh`.** The environment of a
  command is exactly what the scenario states, so there is no `PATH`. A command is `/bin/sh`
  with what the shell does by itself (`printf`, `test`, `read`, redirections, `$PWD`), or a
  program that the contents place, started by its path.
- **The scenario namespaces** are `build.NAME` or deeper, each a file under `tests/modules/`,
  and none has the name of a namespace that a project of the product holds under `modules/`
  (`build.core`, `build.engine`, `build.files`, `build.c`, `build.ocaml`, `build.rust`). A part
  of a name is a name: lowercase letters, digits and `-`. **Every `deftest` of a scenario
  namespace is held by a scenario**: what several namespaces share and is no test goes in a
  namespace without `deftest`.
- An assertion on a part of a stream uses `sexp-lang.string`: `includes?`, `starts-with?`,
  `ends-with?`.
- **The cases of the engine's command line have a document of their own**,
  [`docs/cases.md`](docs/cases.md): the scenarios that take the place of the acceptance
  script of `hlab-build`, one for each of its cases, with the environment that they share
  and the namespace `build.cases` that they use. A command of theirs is an argument vector,
  of the engine or of a tool, and never a line of `/bin/sh`: [the
  box](../test-testkit/docs/box.md) does what the shell was asked for.
- **A scenario states how it is asked**, in its `:asked`: with the workspace, or by its name
  alone ([test files](../test-engine/docs/test-files.md)). No list names it.

## The scenarios

### `installed-evaluates`

**Copies**: nothing: its workspace is made of artifacts.

Milestone M0007, criterion 2. One environment, `host`, whose contents are:

| Content | From |
|---|---|
| a root at `installed` | the candidate of the package `build-cli:hlab-build`, for the platform of the toolchain |
| a directory at `built` | the target `build-cli:hlab-build`: the engine as it is built, not installed |
| a fixture workspace at `workspace`, and a configuration of the engine at `config` | the targets of the table below |

The test runs the installed engine, then the built one, each with `evaluate` on the fixture
workspace, each writing its bundle in the environment; it reads both bundles back with
`read-bytes` and asserts that they are equal, and that each command exited with status 0.
**It then exports the bundle of the installed engine**, for whoever reads the run from
outside.

- **The scenario's own oracle is the engine as built**: the bundle that the build gives for
  the same workspace from the same sources. No digest is computed: the bytes are compared, in
  hexadecimal. A bundle of this fixture is far below the bound of a file that is read back.
- **The oracle of the criterion is the host's**, and is not the scenario's to hold: "the
  digest read back equals the host's oracle" is checked by the [acceptance suite of the test
  command](../test-cli/docs/verification.md#the-oracle-of-the-host), which evaluates the same
  fixture workspace on the host and compares. A run has no result file but its report and the
  streams of its environments, so the export is a stream: **the last command of the test is
  `/bin/sh -c 'printf "%s\n" "$1"' sh HEX`**, `HEX` being what `read-bytes` gave for
  `installed.bundle`. Its standard output, in `environment-host.stdout` at the offset and the
  length that the report gives its `done`, is the bundle in hexadecimal and a line feed. The
  command is the last `run` of the report, and nothing follows it in the environment.
- The comparison inside stays: a pass of the scenario must mean something to whoever asks for
  it without the harness, and a hit reuses that pass.
- **`build-cli:hlab-build` is exported to its product for it**, `^{:export :product}`: planning
  asks for the labels of a scenario as dependencies of this project, and a target that is not
  exported is refused there. The package of the same name needs no export, being of the
  project of its target.
- The two engines are `installed/hlab-build` and `built/hlab-build`: the package places every
  output of its target at the root of what it installs. The platform of the root is that of the
  pinned toolchains, `x86_64-unknown-linux-gnu`.
- Each is run as `hlab-build evaluate --config FILE --workspace DIR --emit FILE`, `--emit`
  naming a file that does not exist. **The two commands are fixed whole**, as the export
  above is, since whoever reads the run from outside compares their arguments in the report:
  `/bin/sh`, `-c`, and the line `exec "$PWD/installed/hlab-build" evaluate --config
  "$PWD/config" --workspace "$PWD/workspace" --emit "$PWD/installed.bundle"`, on one line with
  single spaces, for the installed engine; and the same line with `built` in the two places
  of `installed` for the other. [`evaluate` opens neither the toolchain catalog nor a
  toolchain root](../build-cli/docs/cli.md#configuration): the configuration states the three
  limits and the language library, and no toolchain.
- The environment hides the checkout, the toolchains and the stores: they are the host paths of
  the request and of its configuration. The installed engine starts through its launcher,
  `/bin/sh` and its own loader and libraries.

The fixture workspace, with the target that each of its parts comes from:

| Path under `workspace` | Content | Target |
|---|---|---|
| `foundation/sexp-lang/modules` | a directory: the five modules of the language library | `sexp-lang:library-modules`, `:public` |
| `foundation/sexp-lang/build.sexp` | a file: a build file that states the project and the product, and no target | a `files` target of this project |
| `system/build-engine/modules` | a directory: `build.core`, `build.engine` and `build.files` | `build-engine:vocabulary-modules`, `:product` |
| `system/build-engine/build.sexp` | a file: likewise, with no target | a `files` target of this project |
| `system/sample/build.sexp` and the files that it names | files: a project whose targets are `files` targets | `files` targets of this project |

- **The fixture workspace stays within what is exported**: its build files require `build.core`
  and `build.files` and nothing else. The vocabularies of the rule backends, `build.c`,
  `build.ocaml` and `build.rust`, are exported by no target and are not needed: a `files`
  target has no toolchain.
- The two build files that stand for `sexp-lang` and `build-engine` are fixtures of this
  project: those of the real projects declare targets of rules that the fixture does not have.
  The language library is named by a relative `language-library foundation/sexp-lang`, so that
  the configuration holds no path of the host.
- Should a later scenario need a rule vocabulary, the export to add is a `files` target of the
  kind `:data` in the project of that backend, as `build-engine:vocabulary-modules` is: a lot of
  its own on `main`.

### `ordered-steps`

**Copies**: nothing: it has no environment.

Criterion 3. A test with the parameter `log` and two steps, `zeta` then `alpha`, each of which
logs a line. Its report has `step-begin "zeta"`, `step-end "zeta" returned`,
`step-begin "alpha"`, `step-end "alpha" returned`, in that order. It needs no environment.

- **The scenario asserts nothing of the order, and cannot**: a procedure has no capability
  that reads its report, and with its steps swapped it passes all the same. The criterion is
  about what is reported: its check is made by whoever reads the report of the run, the
  [acceptance suite of the test command](../test-cli/docs/cli.md#checks), in the output
  directory of a request for this scenario.
- That reading asserts the four events and their order, `zeta` before `alpha`: the order in
  which the steps ran, which is not that of their names.

### `fresh-environments`

**Copies**: nothing: its one file is an artifact.

Criterion 5. One environment, `box`, with one fixture file.

- The test starts `box` twice. In the first it runs a command that writes a file and changes
  the fixture; it reads both back. In the second, it asserts that the file does not exist
  (`read-file` raises `:test/no-file`) and that the fixture is as its contents have it. It runs
  a command in the second start that writes another file, then checks that only that start
  sees it.
- It then starts `box` a third time with `(directory first "state")` passed at `received`, and
  reads the written file and changed fixture at `received/…`. It edits the received fixture
  and checks that the fixture in the first start still has its previous contents.
- **Each start says what it sees on its standard output**, so that the [harness decides
  it](../test-cli/docs/verification.md#what-a-command-sees) and not the assertions of the
  test alone. One command of `/bin/sh` in a start, at each instant of the table, prints one
  line for each file: `PATH: absent`, or `PATH: ` and the first line of the file.

  | Start | When | Prints |
  |---|---|---|
  | 1 | after it wrote | `state/written.txt: written in first`, `state/fixture.txt: changed fixture` |
  | 2 | before it writes | `state/written.txt: absent`, `state/fixture.txt: original fixture` |
  | 1 | after the second wrote `state/second.txt` | `state/second.txt: absent` |
  | 3 | before it writes | `received/written.txt: written in first`, `received/fixture.txt: changed fixture` |
  | 1 | after the third changed `received/fixture.txt` | `state/fixture.txt: changed fixture` |

  The commands that write print nothing, so that the standard output of the environment is
  these lines and no other.

### `distribution`

**Copies**: in each of `ws-1` and `ws-2`, the projects `sexp-lang`, `build-engine`,
`build-rules-c`, `build-rules-ocaml` and `build-rules-rust`, which evaluate the build files,
`content-addressed-store`, which `build-engine` links, and `build-testkit`, whose witness is
built; and the catalog and the pins, for the compiler. The test `distribution` reads none of
it.

Criterion 11: this scenario replaces the former `distribution` case and its Perl helper in the
acceptance suite of `hlab-build`.

- The test `distribution` covers the first four rows of the table and the
  [listing](#what-the-bundle-holds) of the five files in `moved`. The test `distribution-builds`
  uses the [contents of the request](../test-engine/docs/planning.md#what-the-request-gives)
  and the [inspector](../build-testkit/README.md#the-inspector) for the other rows.
  An environment has the toolchains of the host (TEST-ADR-0002, "Toolchains"), so the engine
  can build inside one.

The scenario has two tests: `distribution`, what a moved bundle does when it runs, and
`distribution-builds`, what the engine gives when it builds one.

| Check of the former shell case | Test | How |
|---|---|---|
| the bundle runs from a path with spaces and separators, with the build paths masked | `distribution` | an environment `moved` with one directory content, `build-testkit:witness` at `moved bundle :;`; the host paths hide the checkout and the stores |
| it receives its arguments unchanged and prints the path it was started by | `distribution` | the command `moved bundle :;/witness`, `two words` and an empty argument, at the root; `:stdout` is the three lines that the [witness](../build-testkit/README.md#the-witness) prints for them, and `:exit` is 0 |
| the loader initializes the bundled `libc.so.6` and `libm.so.6`, not the host's | `distribution` | `LD_DEBUG` set to `libs` in the environment of that command; `:stderr` has complete `calling init: ` records for the witness process with the two library paths in the moved directory, and none for either library outside that directory |
| without its `libm.so.6`, the launcher refuses and names the missing file | `distribution` | an environment `incomplete` with four file contents, `witness`, `witness-real`, `ld-linux-x86-64.so.2` and `libc.so.6` of the target, under `bundle/`; the command `bundle/witness` has `:exit` 1, an empty `:stdout`, and `:stderr` that is `bundle/witness: missing distribution file: libm.so.6` and a line feed |
| a missing `:distribution` is refused, without an execution request (2) | `distribution-builds` | [step 2](#the-builds) |
| both cold builds succeed and execute the link; the keys of the link differ between the scratch roots (5) | `distribution-builds` | steps 3 and 5 |
| a fresh output is restored without an execution request (2) | `distribution-builds` | step 4 |
| the report and the trace of each of the four builds agree (4) | `distribution-builds` | step 6 |
| each bundle holds exactly the five named files, each regular, no link, with its executable flag (32) | `distribution-builds` | step 7 |
| the five files are identical across the cold builds; the three runtime files are those of the pinned toolchain (8) | `distribution-builds` | step 8 |
| the program is a stripped x86-64 ELF with dynamic dependencies, and no interpreter, search path or symbol table (1) | `distribution-builds` | step 9 |
| no file embeds a scratch, workspace, toolchain or checkout path (6) | `distribution-builds` | step 10 |

#### The builds

One environment, `builds`:

| Content | From |
|---|---|
| a root at `installed` | the candidate of the package `build-cli:hlab-build`: the engine that builds |
| a workspace at `ws-1` and at `ws-2` | two contents `:request :workspace` of the same projects, each with a content `:request :toolchains`, that let the engine build from two different paths |
| `config` | the content `:request :build-config`: it locates the toolchains |
| `ws-1/system/distribution-field/build.sexp` and `ws-1/system/distribution-field/main.ml` | the `files` target `build-systemtest:distribution-field`: a project whose one target, `program`, is an `ocaml-binary` **with** `:distribution :none`, on a line of its own, and its source |
| `traces/README` | the `files` target `build-systemtest:traces`: one file, which is there so that the directory is |
| a directory at `tools` | `build-testkit:inspector`, the [checker](../build-testkit/README.md#the-inspector) |

Each step is one command, at the root; `ROOT` is `$PWD`, and every path that the engine is
given is absolute. `TOOLCHAINS` is the root that the line `toolchain-root ocaml` of `config`
names, which `/bin/sh` reads from the file.

**Where each build has its directories.** Nothing but a content makes a directory in an
environment, and `/bin/sh` makes none; the engine makes its scratch root, its index and its
output, and `store-create` its store, each in a parent that exists.

| Build | `--workspace` | `--store` | `--index` | `--scratch` | `--trace` | `--out` |
|---|---|---|---|---|---|---|
| `missing` | `ws-1` | `store-1` | `index-1` | `scratch-1` | `traces/missing` | `missing.out` |
| `cold-1` | `ws-1` | `store-1` | `index-1` | `scratch-1` | `traces/cold-1` | `cold-1.out` |
| `restored` | `ws-1` | `store-1` | `index-1` | `scratch-1` | `traces/restored` | `restored.out` |
| `cold-2` | `ws-2` | `store-2` | `index-2` | `scratch-2` | `traces/cold-2` | `cold-2.out` |

- **The traces have a directory of their own**, as [the engine
  asks](../build-cli/docs/cli.md#the-paths-of-build-and-artifacts): a scratch root may not lie
  in the directory that holds the trace, so a trace at the root of the environment refuses
  every build, a `usage` error with status 2. The directory is made by the one content that
  places a file in it.
- **No two paths of a build overlap**, by each rule of the engine, for the four builds: the
  output, the trace, the store and the index are distinct entries, none inside another; all
  lie outside `ws-1` and `ws-2`; a scratch root holds none of them and lies in none, nor in
  `traces`; each output directory is new.
- The three builds on `ws-1` share a store, an index and a scratch root: that is what makes
  `restored` a restoration.

**How the missing field is shown.** A build evaluates every build file of its workspace, so a
project without `:distribution` cannot stay where the other builds evaluate: the test takes
the field away for one build and puts it back.

| | The test | Asserts |
|---|---|---|
| 2a | reads `ws-1/system/distribution-field/build.sexp` and removes from its text the lines that hold `:distribution` | exactly one line is removed |
| 2b | writes that text over the file, with a command of `/bin/sh` that prints its argument | `:exit` 0 |
| 2 | makes the build `missing`, of `distribution-field:program` | the row of step 2 below |
| 2c | writes the text that it read over the file again | `:exit` 0; the file reads as at 2a |

- **The refusal is then of the field and of nothing else**: the build file that is refused and
  the one that every later build evaluates differ by that one line, by construction. The
  first build of the witness, which evaluates the project with its field, shows that it is
  accepted.
- It is what the shell case did with `sed`, on one fixture.
- What the other ways cost, and why not:

  | Way | Key | Time | Why not |
  |---|---|---|---|
  | a third copy of the workspace, with a project without the field placed in it | one more input for each file of the workspace, in both runs of the scenario | a third copy materialized for each run | nothing shows that the project is accepted with the field: the fixture could be refused for another fault |
  | an environment of its own | the same, and a second root of the engine | the same, and a second installation | the same |
  | a file that a step writes and the next removes | none | none | `/bin/sh` removes no file; and the same objection |

| # | Step | The test asserts | A fault that it finds |
|---|---|---|---|
| 1 | `installed/hlab-build store-create` for `store-1` and `store-2` | `:exit` 0 | |
| 2 | **`missing`**: build `distribution-field:program`, the field taken away | `:exit` 1; the first line of `:stderr` starts with `error evaluation-invalid ` and ends with `: ocaml-binary: missing field :distribution`; `traces/missing` is absent or has no line that starts with `request ` | a rule that takes a default for `:distribution`; an engine that refuses another field or executes before it has evaluated |
| 3 | **`cold-1`**: build `build-testkit:witness`, the field put back | `:exit` 0; `:stdout` has one line `executed build-testkit:witness link KEY`, beside those of the two other actions of the target, `discover` and `ml-witness` | a link that is not made, or fails |
| 4 | **`restored`**: the same build, to `restored.out` | `:exit` 0; `traces/restored` is absent or has no line that starts with `request `; `restored.out` has the bundle | a restoration that executes again |
| 5 | **`cold-2`**: build `build-testkit:witness` in the second workspace | `:exit` 0; one line `executed build-testkit:witness link KEY`, whose key is not that of step 3 | a scratch root that is not in the key of an action |
| 6 | for each of the four builds, its `:stdout` and its trace | the keys of the lines `executed`, `failed` and `rejected` of the report are those of the lines `request` of the trace, each once; no key of a line `hit` is requested | a report that says what the engine did not do |
| 7 | the [listing](#what-the-bundle-holds) of `restored.out/build-testkit/witness` and of `cold-2.out/build-testkit/witness` | the five lines for each, and neither bundle directory is a symbolic link | another set of files; a link or something that is no regular file in the bundle; a link in place of the bundle directory; a wrong executable flag |
| 8 | `tools/inspector same A B`, for each of the five files of the two bundles; and for `ld-linux-x86-64.so.2`, `libc.so.6` and `libm.so.6` of the first against `TOOLCHAINS/glibc-runtime/lib/NAME` | `:stdout` is `same` and a line feed, each time | a file that depends on the scratch root, the workspace's place, the store or the index; a runtime file that is the host's and not the pinned one |
| 9 | `tools/inspector elf restored.out/build-testkit/witness/witness-real` | the six lines of the [inspector](../build-testkit/README.md#the-inspector) for a stripped x86-64 ELF without interpreter, `RPATH`, `RUNPATH` or symbol table, with one dependency at least | a link that keeps its interpreter, a search path or its symbols |
| 10 | `tools/inspector find NEEDLE... -- FILE...`, over the ten files of the two bundles | `:stdout` is empty | a path of the build in a file |

- **The two workspaces differ by one project**, `distribution-field`, which `ws-2` lacks. It
  is no part of the witness: the two bundles must be identical all the same, which step 8
  asserts.
- A cold build of the witness in an environment takes a few seconds; the test gives each
  build 40 s and the scenario 110 s.
- **The needles of step 10** are `ROOT/scratch-1`, `ROOT/scratch-2`, `ROOT/ws-1`, `ROOT/ws-2`,
  `TOOLCHAINS`, and `ROOT` itself: the root of the environment stands where the checkout of the
  shell case stood, the place that the test runs from, and it holds the four others.
- **Step 7 is a check of the engine here**: the two directories are what `hlab-build` restored,
  inside the environment, not what the test command placed.
- **Step 8 compares bytes, not modes**: `libc.so.6` is executable in the toolchain and not in a
  bundle.
- **Cheap faults for step 9**: one field changed in the headers of a copy of `witness-real`
  gives it a symbol table, an interpreter, a search path or no dependency. They show that the
  inspector sees each; a fault of the engine is a link made without `-s`, or with its
  interpreter.
- **What step 6 leaves out, and why**: the shell suite also counted the launches at the
  launcher, with a toolchain root of its own that wraps the pinned one. An environment cannot
  wrap a toolchain that it sees read-only where the host has it. That count belongs to the
  tests of the engine's execution, which need a stand-in root for every build that they make;
  this scenario compares the report with the trace. **The count of launches is checked by
  the [cases of the command line](docs/cases.md)**, for the builds that they make behind a stand-in,
  [`handoff`](docs/cases.md#handoff) for those of the repository.
- Each `is` has a message of its own, and the arguments of each step are a definition of the
  namespace, as for the test `distribution`: a fault is put in one step from outside.
- **The two tests have one scenario**, the one that the criterion names: a request for
  `build-systemtest:distribution` runs both. Its deadline is that of the builds. Both runs
  take the three environments in their inputs, so both are made again when a file of the seven
  projects changes, though `distribution` reads none.
- **The configuration of the test command must not hide the toolchains** for a request that
  holds this scenario: [the choice is its writer's](../test-cli/docs/cli.md#toolchains).

The cold builds run with `/tmp` read-only. Any writable temporary directory a toolchain needs
must be supplied by the build configuration or the launcher under the scratch root.

#### What the bundle holds

One command of `/bin/sh` prints a line for each entry of a bundle directory, hidden ones
included, in bytewise order: its name, then `file`, `link` or `other`, then `executable` or
`plain`. The test asserts that its standard output is:

```
ld-linux-x86-64.so.2 file executable
libc.so.6 file plain
libm.so.6 file plain
witness file executable
witness-real file plain
```

- In `moved`, on `moved bundle :;`: what the target exports. It finds an export added, missing
  or renamed, and an executable flag that the artifact report gives wrong; the word `file` is
  always true there, the files being those that the test command placed.
- In `builds`, on the two output directories: what the engine restores, types included.

- **The subject is `build-testkit:witness`**, the relocatable program of
  [`build-testkit`](../build-testkit/README.md), which says what it prints and what its
  launcher says. The test `distribution` runs the restored target; `distribution-builds`
  builds it inside its own environment.
- The loader writes the library paths absolute. The test obtains the environment root from
  `/bin/sh` and compares the paths against that root and the bundle directory. The loader's
  `transferring control` record identifies the witness process. The launcher's `/bin/sh` can
  initialize host libraries before it executes the loader; those earlier records describe the
  shell, even when it has the same process number as the witness.
- **A limit**: the bundle of the witness that the first generation of
  [`handoff`](docs/cases.md#handoff) restores is compared with that of the second, byte for byte, and started by no test. The
  scenarios start bundles that are built for them, by the engine of the request.
- The incomplete bundle check observes the launcher's status and streams. These observations
  cannot exclude an otherwise silent launch of the program; that check needs to observe
  executions directly.
- **The scenario is written so that a fault can be put in it from outside**, one for [each
  assertion](../test-cli/docs/verification.md#a-fault-for-each-assertion):
  - each `is` of the test has a message of its own, which the report gives with the failure;
  - the arguments and the environment of the moved run, and those of the incomplete one, are
    in `moved-command` and `incomplete-command` respectively, each a form of its own that an
    edit replaces whole;
  - the environment `moved` holds, beside the bundle, a copy of each library apart from it:
    two file contents of the target, `apart-c/libc.so.6` and `apart-m/libm.so.6`. The test
    that passes does not use them; the fault of a library from elsewhere does.

### `witness-starts`

**Copies**: nothing: the witness is an artifact.

The companion of `distribution`, on its environment `moved` with the bundle alone. It reads the
launcher and checks that its first line names `/bin/sh`. It runs the witness by both a relative
and an absolute path, without loader diagnostics, with no argument, an empty argument, spaces, a
line feed, a double quote, a single non-UTF-8 byte, and six arguments. Each run checks status,
exact output, empty standard error, and the standard input left at the shared file offset after
the witness exits. With diagnostics enabled, both path forms must report each bundled library
exactly once.

### `inspector`

**Copies**: the projects `build-testkit`, for the specimens of `tests/inspector/`, and
`build-engine`, for `tests/vectors/`, which one test of the sixteen reads. No catalog: nothing is
built.

The `inspector-same`, `inspector-elf`, `inspector-elf-version`, `inspector-elf-section-offset`,
`inspector-elf-load-range`, `inspector-elf-symbol-range` and `inspector-find` tests exercise
`build-testkit:inspector` against the [committed byte fixtures](../build-testkit/tests/inspector/README.md).

## The known-bad corpus

The scenarios that must not pass are not here: a request for every scenario of this project
passes. They are fixtures of the [acceptance suite of the test
command](../test-cli/docs/verification.md#the-known-bad-corpus).
