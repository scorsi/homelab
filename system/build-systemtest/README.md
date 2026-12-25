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
| `fixtures/…` | The files that the scenarios place in their environments. |

- A scenario reaches a fixture as an artifact of a `files` target, placed by a
  [content](../test-engine/docs/test-files.md#contents) of its environment: a file content gives
  it the name it has there, a directory content places every file of a target under one
  directory.
- **A fixture cannot be named `build.sexp`, `package.sexp` or `test.sexp`**: a file of that name
  marks a project, or is read as one of its files. The build files of a fixture workspace are
  kept under other names and placed under theirs by file contents.
- The `files` rule exports each file under its base name, which must differ within a target:
  the files of one directory of a fixture are one target, and a fixture tree is one target for
  each of its directories.
- **A fixture is a file of a `files` target of the kind `:data`**: an artifact that is a plain
  file, with no ABI, which no target can link. The rule takes no glob: `:srcs` lists each file
  by its path, and is not empty.
- The scenarios name the runner `test-cli:runner`, the backend `process`, and their limits and
  deadlines explicitly; values that several share are definitions of the test file.
- **The test file and a scenario namespace are two evaluations and share no definition.** What
  the scenarios state is defined once in `test.sexp`: the runner, the backend, the two
  deadlines, the limits and the memory of the runner. What the procedures use is defined once
  in `tests/modules/scenario-support.sexp`, the namespace `build.scenario-support`, which has
  no `deftest`: the timeout of an operation.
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

## The scenarios

### `installed-evaluates`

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
  naming a file that does not exist. [`evaluate` opens neither the toolchain catalog nor a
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

Criterion 11. **The shell case `distribution` of the acceptance suite of `hlab-build` is
removed**: nothing of it stays in shell there, and its Perl helper leaves with it. Each of its
checks has one home, the one that can show it:

| Check of the shell case | Shown by |
|---|---|
| the bundle runs from a path with spaces and separators, with the build paths masked | **this scenario**: an environment `moved` with one directory content, `build-testkit:witness` at `moved bundle :;`; the host paths hide the checkout, the toolchains and the stores |
| it receives its arguments unchanged and prints the path it was started by | **this scenario**: the command `moved bundle :;/witness`, `two words` and an empty argument, at the root; `:stdout` is the three lines that the [witness](../build-testkit/README.md#the-witness) prints for them, and `:exit` is 0 |
| the loader initializes the bundled `libc.so.6` and `libm.so.6`, not the host's | **this scenario**: `LD_DEBUG` set to `libs` in the environment of that command; `:stderr` has complete `calling init: ` records for the witness process with the two library paths in the moved directory, and none for either library outside that directory |
| without its `libm.so.6`, the launcher refuses and names the missing file | **this scenario**: an environment `incomplete` with four file contents, `witness`, `witness-real`, `ld-linux-x86-64.so.2` and `libc.so.6` of the target, under `bundle/`; the command `bundle/witness` has `:exit` 1, an empty `:stdout`, and `:stderr` that is `bundle/witness: missing distribution file: libm.so.6` and a line feed |
| the bundle holds exactly the five named files, with their executable flags | **this scenario**, for what the target exports: [the five lines](#what-the-bundle-holds) of the bundle directory. **The handoff replay**, for what the engine restores: the names, the types and the flags of the files of its output directories |
| each file is a regular file and no link | [**the handoff replay**](../../bootstrap/README.md#the-relocatable-distributions): in an environment the files are those that the test command placed, regular whatever the engine restores |
| the three runtime files are those of the pinned toolchain, byte for byte | **the handoff replay**, which has the toolchains: a procedure knows no path of the host, and a copy of their digests in the repository would be a second statement of the pins |
| the program is a stripped ELF with dynamic dependencies and no interpreter, search path or symbol table | **the handoff replay**, with the Perl check that moves beside it. The moved run does not show it: started by the bundled loader, a program runs whatever interpreter or search path it names |
| no file embeds a scratch, workspace, toolchain or checkout path | **the handoff replay**, which knows those paths |
| two cold builds on different scratch roots, stores and indexes succeed, execute the link under different keys, and give the same five files | **the handoff replay**: its two generations, and a build of the witness on another scratch root and another workspace. That the scratch root is in the key of an action is also a [known-answer vector of the engine](../build-engine/docs/formats.md#action-key) |
| a fresh output directory is restored without an execution request | **the handoff replay**: its warm build, all hits, restores the same files and requests nothing |
| a missing `:distribution` is refused before any execution | **the native corpus of the rule**: the case `ocaml-binary/distribution.missing` of `build-engine/tests/corpus/native/03-ocaml.cases`. That a refusal of a build file comes before any execution request is the engine's for every field, and the case `ocaml-native` of its acceptance suite shows it |
| the report, the trace and the count of launches of each build agree | the acceptance suite of `hlab-build`, for every build that it makes, and the handoff replay for its own: an invariant of the harnesses, of no case in particular |

**This is a divergence from the words of the criterion**, which has the scenario fail on each
fault that the shell case detects: the faults of the last eight rows are found by the replay,
by the corpus of the rule or by the engine's vectors, not by the scenario. A scenario could
find them only by making the engine build inside an environment, with a toolchain, which
TEST-ADR-0002 leaves open; and the replay is where the reproducibility of the build is
already shown, on the engine itself and not on a fixture.

#### What the bundle holds

In `moved`, one command of `/bin/sh` prints a line for each entry of `moved bundle :;`, hidden
ones included, in bytewise order: its name, then `file`, `link` or `other`, then `executable`
or `plain`. The test asserts that its standard output is:

```
ld-linux-x86-64.so.2 file executable
libc.so.6 file plain
libm.so.6 file plain
witness file executable
witness-real file plain
```

- **A fault of the build that it finds**: an export of the rule added, missing or renamed, and
  an executable flag that the artifact report gives wrong. A directory content places every
  artifact of its target, each with the flag of the report.
- **What it does not find**: a link or a file that is not regular in what the engine restores.
  The word `file` is always true here; it is asserted so that the listing is whole.

- **The subject is `build-testkit:witness`**, the relocatable program of
  [`build-testkit`](../build-testkit/README.md), which says what it prints and what its
  launcher says. The scenario names the target and builds nothing itself.
- The loader writes the library paths absolute. The test obtains the environment root from
  `/bin/sh` and compares the paths against that root and the bundle directory. The loader's
  `transferring control` record identifies the witness process. The launcher's `/bin/sh` can
  initialize host libraries before it executes the loader; those earlier records describe the
  shell, even when it has the same process number as the witness.
- The acceptance documentation of `hlab-build` lists the scenario where the shell case was,
  with the other homes of its checks.
- **The scenario is written so that a fault can be put in it from outside**, one for [each
  assertion](../test-cli/docs/verification.md#a-fault-for-each-assertion):
  - each `is` of the test has a message of its own, which the report gives with the failure;
  - the arguments and the environment of the moved run, and those of the incomplete one, are
    in `moved-command` and `incomplete-command` respectively, each a form of its own that an
    edit replaces whole;
  - the environment `moved` holds, beside the bundle, a copy of each library apart from it:
    two file contents of the target, `apart-c/libc.so.6` and `apart-m/libm.so.6`. The test
    that passes does not use them; the fault of a library from elsewhere does.

## The known-bad corpus

The scenarios that must not pass are not here: a request for every scenario of this project
passes. They are fixtures of the [acceptance suite of the test
command](../test-cli/docs/verification.md#the-known-bad-corpus).
