# Planning

What the test command does between a request and its first test run (TEST-ADR-0002,
"Planning", "Contents", "Runner"; TEST-ADR-0001, "One resolution"): it evaluates the test files,
loads the scenario namespaces, asks `hlab-build` for the artifacts and `hlab-package` for the
candidates, and knows, for each run, everything that the run takes in. Then, for a run that is
made, it [materializes](#materialization) that into the run directory.

**Planning starts nothing of a test.** It makes no run directory, no holder and no environment;
the processes that it starts are `hlab-build` and `hlab-package`. A request whose planning is
refused has run nothing.

The module is [`Test_plan`](../src/test_plan.mli), with
[`Test_artifact_report`](../src/test_artifact_report.mli) for the engine's report. The request
as a whole is in the [command reference](../../test-cli/docs/cli.md#a-request).

## The runner's side

`test-engine` does not contain the runner: the runner is a test program like another to it. What
planning must know of the runner is given by whoever assembles the test command, as a value
(`Test_plan.runner`):

| Field | Is | The test command gives |
|---|---|---|
| `interface` | The native namespace that scenario namespaces are loaded with. | `Test_native.interface` |
| `handed` | The parameter names that the runner hands itself. | `log`, `clock` |
| `backends` | The name and the host capability of each backend of the runner. | those of its `Test_backend.t` values |
| `declaration` | The bytes of `declaration.sexp` for a declaration. | `Test_declaration.print` |
| `host_paths` | The bytes of `host-paths` for a list of paths. | `Test_declaration.print_host_paths` |
| `module_path` | The path, under the inputs, of the source of a namespace. | `Test_declaration.module_path` |

The test command and the runner come from one revision (TEST-ADR-0002): the command is linked
with the library of the runner that it asks the engine to build.

## Sequence

| # | Step | Refusals |
|---|---|---|
| P1 | Build the [index of projects](test-files.md#projects-and-the-index). | `index` |
| P2 | **With labels**: for each label, in bytewise order: find its project and its test file, [evaluate](test-files.md#test-file) the file, once for the request, check its scenarios, find the scenario. **Without a label**: [evaluate every test file](#a-request-without-a-label) of the index, check its scenarios, and take those that are `:asked :with-workspace`. | `test`, `evaluation-…` |
| P3 | For each scenario asked: check its backend and the statement of its host capability. | `test`, `config` |
| P4 | [Load the namespace](#loading-a-scenario-namespace) of every scenario asked; then check each scenario; then check that every test is held. | `evaluation-…`, `test` |
| P5 | For each project that has a scenario asked: [ask the build engine](#asking-the-build-engine) for its labels, and check what it reports. | `build`, `test` |
| P6 | For each candidate that a scenario asked needs: [ask the package manager](#asking-the-package-manager). | `package` |
| P7 | For each scenario asked, and each of its tests: the [run](test-files.md#from-a-scenario-to-its-runs), its inputs and, for a scenario `:with-workspace`, its [key](reuse.md#the-key-of-a-run). A run of a scenario `:by-name` has none. | |

- The first refusal ends the request, with exit status 1, or 2 for `config`. Each step is done
  for every scenario asked before the next step begins: a mistake that P2 to P4 find, in any
  scenario of a request, is found before anything is built for any of them. One that P5 or P6
  finds comes after builds, whose results stay.
- The scenarios are taken in bytewise order of their labels; a label given twice is one.
- What `hlab-build` built and indexed at P5 and P6 stays when a later step refuses: those are
  build results, valid on their own.

A refusal of the code `test` is written `error test TEXT`, on one line; a located one starts
with `FILE:LINE:COLUMN: `, `FILE` being the absolute path of the file.

### Finding a scenario

| Case | Text after `error test ` |
|---|---|
| no project of the workspace has the name, and no directory with a test file | `unknown project PROJECT in LABEL` |
| the project has no test file | `project PROJECT has no test file` |
| the test file defines no such scenario | `unknown scenario LABEL` |

A label names a scenario whatever its `:asked`: a scenario `:by-name` is asked so, and so
alone.

### A request without a label

- **Every test file of the index is evaluated**, in bytewise order of the names of their
  directories, each once, and the scenarios of each are
  [checked](test-files.md#checks): a `defscenario` that is refused in any test file of the
  workspace, one without `:asked` for one, refuses the request, located.
- **The scenarios asked are those that are `:asked :with-workspace`**, of every test file. The
  command writes [one line for each other scenario](../../test-cli/docs/cli.md#the-scenarios-left-out),
  and nothing more is done for one: its namespace is not loaded, its labels are not asked of
  the engine, and [check 8](#loading-a-scenario-namespace) still counts it as a scenario that
  holds its tests.
- **A workspace without any scenario to ask** is refused, unlocated:
  `error test the workspace holds no scenario that is asked with the workspace`.
- No list of scenarios is kept beside the test files: a scenario is asked because its
  declaration says so (TEST-ADR-0002, "Rejected alternatives").

### Backend and capability

| Case | Diagnostic |
|---|---|
| the runner has no backend of that name | `error test FILE:LINE:COLUMN: scenario NAME: unknown backend "BACKEND"`, at the `defscenario` |
| the configuration does not state the host capability of the backend | `error config FILE: missing capability CAPABILITY, which backend BACKEND requires`, `FILE` being the configuration |

A capability that is stated absent refuses nothing here: its runs are
[unavailable](../../test-cli/docs/cli.md#a-request) unless a pass is recorded.

**The request gives planning the path of the configuration** (`Test_plan.request`,
`configuration`): the `config` diagnostic is whole when `plan` returns it, with that path as
its file, and whoever calls has nothing to add.

## Loading a scenario namespace

The namespace of each scenario asked is loaded with `Sexp_eval.load`, in an
[evaluation](test-files.md#evaluations) whose natives are the kernel and the `interface` of the
runner's side, under the limits of the configuration, with the
[resolver](test-files.md#resolver) of a scenario of its project. A namespace that several
scenarios of one project name is loaded once for the request, for the first of them in the
order of their labels.

- **Loading applies nothing.** The language reads, analyses and evaluates the top-level forms of
  each namespace of the import closure: definitions. No capability exists, so no operation can
  do anything: a namespace that calls one at top level gets the `:type` error of its argument.
  No procedure of a test is called.
- Analysis refuses, at their form, a name that does not resolve, an operation that the
  interface lacks included, and a call of a definition or of a native with a count of arguments
  that no arity accepts.
- **The sources that the load read are the import closure**: each namespace with the bytes that
  the resolver gave. They are what the run is given and what its key covers.

A load that does not end with a value is a [diagnostic of an
evaluation](test-files.md#diagnostics), with two differences:

- the last line of its chain is `loading NAMESPACE for the scenario LABEL`, where a test file
  has `evaluating TEST-FILE`;
- **a refusal, an error or a limit that has no location of its own is located at the
  `defscenario`**, and so has that line: a namespace that cannot be found is
  `error evaluation-load SCENARIO: namespace N cannot be found: REASON`, and a limit
  `error evaluation-KIND-limit SCENARIO: evaluation exceeded its KIND limit`.

**P4 goes in three rounds**, each over the scenarios asked in bytewise order of their labels:
every namespace is loaded; then checks 1 to 7 are made for each scenario; then check 8 for
each. A mistake in the `:tests` of any scenario asked is so reported as what it is, by check 3,
before check 8 could report the test that it leaves unheld.

`DEFINED` is the place of the definition of the test; `SCENARIO` is the place of the
`defscenario`; `NS` is the place of the `ns` form of the namespace. Each is one line: a
diagnostic of the code `test` has no chain, located or not.

| # | Check | Text after `error test `, and its place |
|---|---|---|
| 1 | The namespace is one that `tests/modules/` of the project of the scenario holds (TEST-ADR-0002, "Tests"). | `SCENARIO: scenario NAME: NAMESPACE is not under tests/modules of PROJECT` |
| 2 | It states no `:export`. | `NS: NAMESPACE is under tests/modules and states an :export` |
| 3 | Each test of `:tests`, in order, is a definition of the namespace. | `SCENARIO: scenario NAME: NAMESPACE defines no test TEST` |
| 4 | It is marked `:test true`. | `DEFINED: NAMESPACE/TEST is not a test` |
| 5 | Its value is a function. | `DEFINED: NAMESPACE/TEST is not a function` |
| 6 | Each of its [parameters](../../test-runner/docs/runner.md#what-a-test-is-handed), in order, is an environment of the scenario or a name of `handed`. | `DEFINED: NAMESPACE/TEST: the parameter PARAMETER is neither an environment of the scenario NAME nor one of log, clock` |
| 7 | Each namespace of the import closure, in the order in which the load found them, has a name that the [formats of the runner](../../test-runner/docs/formats.md#names) have. | `SCENARIO: scenario NAME: NAMESPACE is not a namespace name` |
| 8 | Each definition of the namespace that is marked `:test true`, in definition order, is held by a scenario of the project. | `DEFINED: NAMESPACE/TEST is a test that no scenario of PROJECT holds` |

- **Checks 1 and 2 are what no require covers**: the language asks the resolver about the
  requires that are written, and the host names this namespace itself. A namespace under
  `tests/modules/` that another one requires is checked [as a
  require](test-files.md#visibility-and-layers).
- **Each of checks 3 to 6 covers every test of `:tests`, in order, before the next begins**:
  a test that is no function is reported before a parameter of an earlier test.
- For check 6, the parameters are read [as the runner reads
  them](../../test-runner/docs/runner.md#what-a-test-is-handed): the items of the first item of
  `:arglists` when that item is a vector, and none otherwise.
- Check 7 is why a file that the resolver finds may still be refused: `kit.a_b` is a file of
  the workspace and no namespace name of the formats, and the run could not be given it.
- Check 8 looks at every scenario of the test file, asked or not, whose `:namespace` is this
  one: a test is held when one of them names it in `:tests`.
- The names after `one of` are those of `handed`, in their order.
- What planning reads of a loaded namespace, its definitions, their parameters and its `ns`
  form, is read once, under the budget of its load, and serves every scenario that names it.
- **The budget of a load ends there**, with a last look at its limits. Checks 1 to 8 are made
  in the second and third rounds, when every namespace is loaded: they compare what was read,
  call nothing of the language, and no limit is looked at in them. Their work is bounded by
  what was read, the tests of a scenario, their parameters and the namespaces of a closure,
  which the memory limit bounded. A budget that covered them would count, for the first
  namespace, the loading of every other.

## Asking the build engine

The engine resolves the labels of a project's scenarios **for that project, as a file of the
system that lies in it** (HOMELAB-ADR-0010): exports and visibility are those of the
project, and the layers that a label may be of are those that a test file may require,
`foundation`, `system`, and the layer of the project or a lower one. **A scenario of a
`foundation` project names the runner, a tool of a testkit of `system` and what it tests**:
the layer of its project is not the layer of what tests it. The engine checks all of it,
once; the test product checks none, resolves no label and reads no source.

For each project that has a scenario asked, in bytewise order of project names, the command
runs:

```
HLAB-BUILD artifacts --config BUILD-CONFIG --workspace WORKSPACE --store STORE --index INDEX
           --scratch SCRATCH --trace TRACE --system-consumer PROJECT --emit REPORT LABEL...
```

- **For [a test file without a build file](test-files.md#a-test-file-needs-no-build-file)**,
  the consumer is `--outside-consumer NAME`, the name of its directory: it sees public
  exports alone, and `REPORT` is `WORK/requests/NAME.report`. Such a directory is taken with
  the projects, in the order of names. "Project", in what follows, is the directory of a
  test file, with or without a build file.
- The arguments are exactly these, in this order. `HLAB-BUILD`, `BUILD-CONFIG`, `STORE`,
  `INDEX` and `SCRATCH` are the values of [the lines of the
  configuration](../../test-cli/docs/cli.md#the-nine-lines), unchanged; `WORKSPACE` is [the
  working directory](../../test-cli/docs/cli.md#the-workspace); `TRACE` is `WORK/trace`.
  `WORK` is not the value of its line as given: it is the path that the work directory
  [resolved to](../../test-cli/docs/cli.md#a-request) when it was taken, here and for
  `hlab-package`.
- The `LABEL`s are, each once and in bytewise order: the `:runner` of each scenario asked of the
  project, and the `:target` of each content of their environments.
- `REPORT` is `WORK/requests/PROJECT.report`. The command removes `WORK/requests`, with what it
  holds, and creates it empty before the first run of the engine. It is left when the request
  ends. **A request that copies a workspace makes it so twice**: before the copy, for [the
  file that the copy is read through](#what-the-request-gives), and again before the engine.
  - The removal follows no symbolic link and reads every directory to its end, as [that of a
    run directory](runs.md#removal) does, but it keeps one directory open for each level: the
    directory holds reports and nothing deep, and `Test_work` gives no removal of another
    directory.
  - A failure to remove or to create it, an entry of that name that is no directory included,
    is `error system PATH: ` and the system's message; so is a failure to create
    `WORK/package`. **An entry that is no directory is `Not a directory` at both names**,
    whatever call met it: `error system WORK/package: Not a directory`.
- The program is started by its path, which is also its first argument, with an **empty
  environment**; its standard input is `/dev/null`; it inherits the standard output and the
  standard error of the command, where its own lines and diagnostics appear unchanged.
- The runs are sequential. **The test command opens neither `INDEX` nor `SCRATCH`**: they are
  the engine's, and it only passes their paths on.
- **The engine is waited for in every case**, as [the package
  manager](#asking-the-package-manager) is, and never killed. When an exception leaves the
  wait, a handler of the caller that raised, the wait is made again with every signal blocked,
  then the mask is given back and the exception raised again: no program of planning is left
  without a wait by an exception. A signal that came during that second wait is delivered
  when the mask is given back: a handler of the caller may raise once more, just after the
  first exception, and the caller sees the later one.
- **The limit**: a handler that raises between the start of a program and the return of its
  number leaves a program that nothing waits for, the engine or the package manager, which
  goes on to its end by itself. The runtime runs a handler between the return of a call and
  the instruction that keeps its result, and the start of a program gives no way to close that
  window. The test command has no handler that raises; the limit is for another caller of
  `Test_request.run`.

Refusals, code `build`: those of the package manager when it [runs the
engine](../../package-manager/docs/candidates.md#running-the-engine), with the same texts, but
for an exit with status 1.

**A reference whose size is above [the largest of the product](formats.md#conventions) is
refused where it comes in**, so that no key is ever asked for one: in a report it is a report
that does not decode, `artifact report for project PROJECT: number too large`, and in the
output of `hlab-package` it is [`unexpected output`](#asking-the-package-manager).
`Test_key.encode` raises `Invalid_argument` for one, which planning therefore never meets.
**In a report the size is judged last of a reference**: one whose kind is wrong too is
`invalid reference`, as the decoder of the package manager says it, and `number too large` is
only for a reference that that decoder accepts. The order of [a key](reuse.md#reading-a-run),
whose table is its own, is the other one.

**An exit with status 1 is located at a `defscenario`** (TEST-ADR-0002, "Planning"). A label
that the project may not consume, or that does not exist, is the engine's `graph` error; a
target that does not build is its `execution` error. The engine has written its diagnostic on
standard error, which the command does not read: the command finds the scenario.

1. When one scenario of the project is asked, it is that one.
2. Otherwise the command runs the engine again for each scenario asked of the project, in
   bytewise order of their labels, with the labels of that scenario alone and
   `WORK/requests/PROJECT.SCENARIO.report` as `REPORT`, until one run exits with a status other
   than 0: it is the scenario of that run. The engine writes its diagnostic once more.
3. The refusal is `error test SCENARIO: scenario NAME: hlab-build refused its labels or could
   not build them`, `SCENARIO` being the place of the `defscenario`.
4. When no run of step 2 fails, the refusal is the package manager's, unlocated:
   `error build hlab-build artifacts for project PROJECT exited with status 1`.
5. A run of step 2 that cannot be started, or that a signal ends, ends the search: it is the
   refusal of that case, unlocated, of the code `build`.

**Whatever makes the engine exit with status 1 is reported so.** A failure of its own that is
no fault of a label, as a standard output that it cannot write, comes under the same text,
after the engine's own diagnostic, which says what it was: the command reads none of it and
cannot tell them apart.

### Checks

Once the reports are read, for each scenario asked, in this order:

| # | Check | Text after `error test SCENARIO: scenario NAME: ` |
|---|---|---|
| 1 | [The runner's artifacts](#the-runners-artifacts) have exactly one executable. | `runner LABEL exports N artifacts of the kind executable, not one` |
| 2 | Each file content names an artifact of its target; the environments in bytewise order, their contents in order. | `environment "E": content N: target LABEL exports no artifact "ARTIFACT"` |
| 3 | In each environment, no two contents place something at one path, and none places a file where another needs a directory. | `environment "E": "PATH" is placed twice` or `environment "E": "PATH" is both a file and a directory` |

- For check 1, an executable is an artifact of the kind `executable` whose executable flag is
  set: `N` counts those, **whatever the report says built the target**. A `files` target
  exports none, whatever its files are, because its rule gives no artifact that kind: the
  report does not name a rule, and a target without toolchain is counted like another.
- For check 3, a root holds every path under its directory, and its directory must not hold
  anything else: a root in `installed` and a file at `installed/note` meet. The paths are
  looked at in bytewise order, and for one path `placed twice` comes first:

  | At one path | Text |
  |---|---|
  | two files, two roots, or anything below the directory of a root | `"PATH" is placed twice` |
  | a file where a root is installed, or where another content needs a directory | `"PATH" is both a file and a directory` |

- `PATH` is the bytewise first path at fault. `"PATH"`, `"ARTIFACT"` and `"E"` are the strings
  in their canonical printing.
- A directory content whose target exports no artifact places nothing: no directory is made
  for it.

### The runner's artifacts

The target of `:runner` exports the runner: one artifact of the kind `executable` with its
executable flag, the program, and whatever must lie beside it, as a relocatable distribution
has. **Every artifact of the
target is an input of the run, at `runner/NAME`** with its executable flag, and the program of
the run is `runner/` followed by the name of the one that is of the kind `executable`. A runtime
requirement of an artifact that names a capability of the platform is not looked at.

## Asking the package manager

A root is installed from a candidate, which the package manager prepares; the test product
contains no package manager and reads no package file. For each different pair of a set of
packages and a platform among the roots of the scenarios asked, in bytewise order of the
platform, then of the labels, the command runs:

```
HLAB-PACKAGE candidate --config PACKAGE-CONFIG --workspace WORKSPACE --revision workspace
             --platform PLATFORM --hlab-build HLAB-BUILD --build-config BUILD-CONFIG
             --store STORE --index INDEX --scratch SCRATCH --trace TRACE --work WORK/package
             LABEL...
```

- The arguments are exactly these, in this order; the labels are those of `:packages`, each
  once, in bytewise order. `WORK/package` is created when it is absent.
- The program is started as the engine is, but that **its standard output is read by the
  command**, which writes each line on its own standard output, unchanged, as it comes, and
  keeps those that start with `package` or `candidate` and one space
  ([standard output of `candidate`](../../package-cli/docs/cli.md#candidate)).
- The candidate of the pair is the reference of the `candidate` line; its **package nodes** are
  the references of the `package` lines, in their order, which is the bytewise order of their
  labels.
- **The revision is the word `workspace`**, which the command states itself (TEST-ADR-0002,
  "Contents"): the candidate is prepared from the workspace as it is, which may be no
  revision. It is [the word of a candidate that is never
  delivered](../../package-manager/docs/candidates.md#the-source-revision). A request states
  no revision, and the word is in no key: a key holds the package nodes, which hold none.

Refusals, code `package`, by the first case that applies:

| Case | Text |
|---|---|
| the program cannot be started | `cannot run HLAB-PACKAGE: ` and the system's message |
| its output cannot be read | `hlab-package candidate: ` and the system's message |
| it is ended by a signal | `hlab-package candidate was killed by signal N` |
| it exits with a status other than 0 | `hlab-package candidate exited with status N` |
| its output has no `candidate` line, more than one, or no `package` line; a `package` line that is not `package LABEL REF`, a label and the reference of a node; a `candidate` line that is not `candidate REF`, the reference of a node; a reference whose size is above the largest | `hlab-package candidate: unexpected output` |

- The program is waited for in every case; a failure to read its output is reported before
  how it ended.
- **A last line without its line feed** is passed on as it is. When it starts with `package` or
  `candidate` and one space it is `unexpected output`: a line that was cut is not trusted.
- A failure to write a line on the standard output of the command is `error system ` and the
  system's message, without a path.

A package is named on the command line of `hlab-package`, which checks no visibility for a
named package: a scenario may name any package of the workspace.

## Materialization

What a run takes in, written under [`Test_work.inputs`](runs.md#the-run-directory) between
`prepare` and `run`, for a run that is made. The inputs of the run, with their paths there:

| Path | Executable | Content | In the key as |
|---|---|---|---|
| `runner/NAME` | as the artifact | each artifact of the runner's target | a file, by its reference |
| `declaration.sexp` | no | the declaration of the run | a file, by the reference of its bytes |
| `host-paths` | no | the host paths | **nothing** |
| `modules/…` | no | the source of each namespace of the import closure, at the path that `module_path` gives | a file, by the reference of its bytes |
| `environments/E/PATH` | as the artifact | a file content of the environment `E` | a file, by its reference |
| `environments/E/DIRECTORY/NAME` | as the artifact | each artifact of the target of a directory content | a file, by its reference |
| `environments/E/DIRECTORY/…` | as installed | the files of a root | a root, by the references of its package nodes |
| `environments/E/DIRECTORY/PATH` | as the file | each file of [the copy of the workspace](#what-the-request-gives) | a file, by its reference |
| `environments/E/DIRECTORY/toolchains.sexp`, `environments/E/DIRECTORY/bootstrap/pins/PIN/MANIFEST.sha256` | no | [the toolchains of the workspace](#what-the-request-gives): the catalog and each pin | a file, by its reference |
| `environments/E/PATH` | no | [the build configuration of the request](#what-the-request-gives) | a file that the request gives, by the reference of its bytes |

"In the key" is of a run of a scenario `:with-workspace`: a run of a scenario `:by-name` is
given the same inputs and has no key.

- **An artifact is written from the store**, by the reference that the report gives, with
  `Store.materialize`, which verifies its bytes as it writes them. The store is the instance of
  the request. It is opened for the runs, once; a request that copies a workspace has opened
  it before, [while it planned](#what-the-request-gives), and closed it.
- **Bytes that the command read are written as it read them**: the sources of the closure are
  those that the load of P4 read, not the files of the workspace read again. The reference of
  such bytes is that of a blob that would hold them (`Store.hash_bytes`); nothing is put in the
  store for them.
- **A root is installed by the package manager**: the command creates the directories that lead
  to it and runs `HLAB-PACKAGE install --store STORE --candidate REF --root ROOT`, with `ROOT`
  the absolute path `…/environments/E/DIRECTORY`, started as for `candidate`, its lines being
  read and not written. The command then walks the root, reading each directory to its end, and
  takes each regular file with its owner-execute bit as an input of the run; an entry that is
  neither a directory nor a regular file is the failure `ROOT holds PATH, which is neither a
  file nor a directory`, of the code `package`, `PATH` being relative to `ROOT`.
  - The lines of `install` are read and not looked at: its exit status is its answer. A root
    that is not there after a status 0 is `error system ROOT: ` and the system's message.
  - **A root that holds no file, or an empty directory, gives no input for it**: the run is
    then the infrastructure error by which [`Test_run`](runs.md#inputs) refuses a directory
    that no input needs, and the request goes on. `hlab-package` installs no empty directory
    but the root of a candidate whose packages have no file.
- **What the command writes itself**: the directories are created as needed, with mode `0700`;
  a file that is not executable has the mode `0644`, an executable one `0755`, a file of bytes
  `0644`. **What `hlab-package` installed keeps the modes that it gave**, directories and
  files: "as installed", in the table.
- <a id="the-host-paths"></a>**The host paths** are, each resolved with its symbolic links
  followed, and in bytewise order without repetition:

  | Path | From |
  |---|---|
  | the workspace | the working directory of the command |
  | the store, the engine's index, the index of passes, the scratch directory | the lines `store`, `index`, `passes`, `scratch` |
  | the work directory, which holds the output and the trace | the line `work` |
  | each path to hide | the lines `hidden-path` |

  - **These are the paths of the request and those that the configuration states as paths to
    hide** (TEST-ADR-0001, "Host paths", "Configuration"): what a request writes or reads
    for itself, and what the host's file names for the purpose. **No other path that the
    file states is hidden by the command itself**; but [a configuration is refused unless its
    own `hidden-path` lines cover its file, the two files of `build-config` and of
    `package-config`, and the directories of its two
    executables](../../test-cli/docs/cli.md#a-configuration-hides-its-own-files). So those
    are always among the host paths, by a line that states them. The external projects of the
    index are not: they are seen where the host has them, read-only, as the rest of the host.
  - **The roots of the toolchains are not among them** (TEST-ADR-0002, "Toolchains"): the
    command does not know them, and hides them only if a `hidden-path` says so.
  - **The bytes of the build configuration that a run is given are the placed ones**, which
    its key holds; the host's file is another path, which no content gives a scenario.
  - They are resolved once for a request, when planning has ended and before the first run. A
    path that does not exist then, or that leads through something that is no directory, is
    left out: there is nothing to hide. Another failure to resolve one is
    `error system PATH: ` and the system's message. **One that leads to `/` is
    [refused](../../test-cli/docs/cli.md#errors-and-exit-status)**: no file of host paths can
    hold the root. The paths are resolved and looked at one at a time, in the order of the
    table: the first at fault is reported, whichever of the two its fault is.
  - They depend on where the request runs: they are an input of the run and **no part of its
    key**. A list whose file would be longer than the
    [format](../../test-runner/docs/formats.md#host-paths) allows ends the request before any
    run: `error config FILE: the host paths are longer than 1048576 bytes`, `FILE` being the
    configuration. **The request owes `materialize` a list that the format takes**: absolute
    paths of the format, in strictly ascending order, within that bound. It checks them once,
    when it resolves them; `materialize` checks nothing of them.

### What the request gives

Three contents come from the request itself, for a scenario that makes a tool of the homelab work
on a workspace (TEST-ADR-0002, "Contents").

**The copy of the workspace**, `:request :workspace`:

- **It holds what [the content names](test-files.md#what-a-copy-names), and no other file of
  the workspace**: each regular file under a project, under an entry of the root or under a
  fixture that is named, at its path from the root of the workspace, with its owner-execute
  bit, and the directories that lead to one. An entry of the root that is a file is that file.
  **An entry named `.git` is left out, whatever it is and at any depth**: a directory, or the
  file that a worktree of Git has there. An empty directory is not copied.
- <a id="what-a-copy-reads"></a>**Nothing that a content does not name is opened, listed
  below its entry of the root, hashed or placed for a copy.** That is the whole of the
  claim, and it is of the copy: [the index of projects](test-files.md#projects-and-the-index)
  lists the workspace by its own rule, and so do the engine and the package manager that the
  request starts.
- <a id="how-a-copy-is-read"></a>**A copy is read component by component, from the open root
  of the workspace, and no symbolic link is followed at any of them.** Each component is
  reached from the directory before it, which is open:
  - **Its kind is looked at before anything of it is read**, twice: by its name, without
    following a link (`newfstatat`), and, once it is opened, on what was opened (`fstat`),
    which must be what the name showed, by its device and its file number. **An entry that
    is seen to be neither a directory nor a regular file is never opened.** What replaced an
    entry since its first look may be opened, as below, and is refused before a byte of it
    is read: a file is read only after the second look, and a directory listed only after it.
  - It is opened with `openat2`, `RESOLVE_BENEATH` and `RESOLVE_NO_SYMLINKS`: a directory
    with `O_DIRECTORY`, a file to read and without blocking, `O_NONBLOCK`, so that a pipe put
    at its name since the first look is opened, found to be no regular file by the second,
    and never waited for. **The call is the copy's own**: it does not ask `RESOLVE_NO_XDEV`,
    which [a removal](runs.md#links-and-replaced-entries) asks and keeps.
  - <a id="the-root-that-is-read"></a>**The root is one directory for the whole request**: the
    workspace is opened once, as a directory alone, its last component not followed, and every
    content of the request is read from it.
  - a project is reached by the two components that the index has for it, `LAYER` then
    `NAME`; an entry of the root by its one name; a fixture by the components of the directory
    of its test file, then `fixtures`, then its name;
  - **each component that leads to what is named is a real directory**, `fixtures` included,
    and what is named is a real directory or a regular file;
  - below what is named, each directory is opened from its parent, which stays open, and
    listed to its end. **An entry that is replaced between its first look and its opening**
    is the failure of the opening, "Too many levels of symbolic links" for a link, or of the
    second look, `error system PATH: changed while the workspace was read`: never a read
    elsewhere.
  - **What the claim does not cover**: a mount under what is named is entered, and a file with
    several names is read by the one that was listed. Whoever keeps a workspace keeps those
    out of what scenarios name.
- **A scenario fails on a file that it reads without copying it**: a path of the workspace
  that no content names is not in the copy, and the workspace of the request is [a host
  path](#the-host-paths), which a backend hides. No scenario passes on a file of the
  workspace that its key does not hold. The same bytes may reach a run by another input,
  which its key holds too: a namespace of its closure, an artifact that was built from
  them. What of the host an environment sees beside that is [the host paths](#the-host-paths)'
  to say.
- **The command reads what the copies name once for a request, as the first act of P5, before
  the engine is run for any project**, when a scenario asked has such a content: it opens the
  store, puts each file in it (`Store.put_file`, of [a file of its
  own](#the-file-that-the-store-is-given)), keeps its reference, and closes the store. A file
  that several contents hold is read once. The copy is materialized from the store, as an
  artifact is: what a run gets is what was read then, whatever the workspace has become.
- **Each file is an input of the run, in its key by its reference**: such a run is made again
  when a file of what its content names changes, **whatever named it**: a copy that names a
  layer holds the fixtures and the scenario namespaces of every project of the layer, and is
  made again when one of them changes.
- For [check 3](#checks), a copy holds the path of each of its files and nothing else: another
  content may place a file inside its directory, at a path that the copy does not hold.
- Refusals, of the code `test`, located at the `defscenario`, `SCENARIO`. The scenarios are
  taken in bytewise order of their labels, their environments in bytewise order of names,
  the contents of one in their order, `N` counting them from 1; in a content, `:projects`,
  then `:entries`, then `:fixtures`, each in the order written. `PATH` and `WHERE` are paths
  from the root of the workspace; `WHERE` is the directory of the test file.

  **First, each name is looked up, from the root down, and the first component at fault
  refuses**:

  | # | For | The component | Text after `SCENARIO: scenario NAME: environment "E": content N: ` |
  |---|---|---|---|
  | 1 | a project | no project of the index has the name | `the workspace has no project "NAME"` |
  | 2 | a project | `LAYER`, or the directory of the project, is not there any more | `the workspace has no directory PATH` |
  | 3 | an entry of the root | the root does not hold the name | `the root of the workspace has no entry "NAME"` |
  | 4 | a fixture | a component of `WHERE` is not there any more | `the workspace has no directory PATH` |
  | 5 | a fixture | `WHERE` holds no entry `fixtures` | `WHERE has no fixtures directory` |
  | 6 | a fixture | `WHERE/fixtures` is there and is no directory: a regular file, a link, anything else | `WHERE/fixtures is not a directory` |
  | 7 | a fixture | `WHERE/fixtures`, a directory, empty or not, does not hold the name | `WHERE/fixtures has no entry "NAME"` |
  | 8 | any | a component that leads to what is named is there and is no directory: `LAYER`, a component of `WHERE`; or the directory of a project is there and is a regular file | `PATH is not a directory` |
  | 9 | any | what is named is neither a directory nor a regular file: a link, a pipe, a socket, a device | `the workspace holds PATH, which is neither a file nor a directory` |

  **Then, once every name of every scenario asked is found:**

  | # | Case | Text after the same prefix |
  |---|---|---|
  | 10 | a project that lies in a named entry; a fixture that lies in a named project or in a named entry, of the same content | `"NAME" lies in "OTHER", which the content names too` |
  | 11 | under what is named, an entry that is neither a directory nor a regular file, a symbolic link included: the first in bytewise order of paths | `the workspace holds PATH, which is neither a file nor a directory` |
  | 12 | a file whose path is no [environment path](../../test-runner/docs/formats.md#names) once under the directory of the content: the first in bytewise order of paths | `the workspace holds PATH, which is no path of an environment` |

  - **Rows 1 to 9 are looked for over every scenario asked before row 10, row 10 over every
    scenario before row 11, and row 11 before row 12.** For one name the components are taken
    from the root down: a `LAYER` that is a link is row 8, whatever lies behind it.
  - **A fixture that is named and is a directory without a file gives the copy nothing, and
    is no refusal**, as an empty directory under what is named. A name that is asked of an
    empty `fixtures` is row 7. A `fixtures` that no content of the request asks anything of
    is not looked at.
  - Rows 2 and 4 are of a workspace that changed since the index was built: a project, or
    the directory of a test file, that planning found and that is gone when it is copied.
  - A name is looked up without following a link. A failure of a look, or of a listing, for
    another reason than an entry that is not there is `error system PATH: ` and the system's
    message, `PATH` under the root as `getcwd` gave it.
  - **That the directories of a host lie outside the workspace is checked [before the
    request](../../test-cli/docs/cli.md#the-paths-of-a-request)**: no copy can take a store,
    an index or a scratch directory.
  - **A file that cannot be read is `error system PATH: ` and the system's message.** Another
    failure of the system while the workspace is read is the same line.
  - <a id="the-file-that-the-store-is-given"></a>**The command reads each file itself, into
    `WORK/requests/workspace-file`, and gives that file to the store.** The store's own
    message names no path, and does not tell a file that it could not read from a failure of
    its own: so every read of the workspace is the command's, whichever call fails, and
    what the store hashes is what the command read, without following a link. The file is
    written again for each file of the workspace, one at a time, and removed when the read
    ends, however it ends: the cost is that the bytes of a file are written twice, not a
    second workspace on the disk. It is written and removed [by its
    pathname](../../test-cli/docs/cli.md#what-a-request-relies-on). A failure to write it or to
    remove it is `error system` with
    its path; after another failure, that one alone is told.
  - A failure of the store is `error store` and its message, a failure to read the command's
    own file included: `error store put file: ` and what follows. **`store-corrupt` is what
    the opening of the store gives**, when the instance itself is damaged; a put finds none,
    since the store writes again a blob that it holds damaged. No case of a corrupt store at
    planning is asked of the tests beyond that.
  - **After a failure the files already put stay in the store**, as what the engine built
    stays; nothing else of the copy is left.

<a id="the-toolchains-of-the-workspace"></a>**The toolchains of the workspace**, `:request :toolchains`:

- It holds [the catalog and the pins](test-files.md#the-toolchains-of-a-workspace):
  `toolchains.sexp` of the root, and each regular file `bootstrap/pins/PIN/MANIFEST.sha256`,
  at those paths under the directory of the content. **The two paths are a convention that
  the command holds until toolchains are packages**, and the one place of its code that
  knows a name under the root.
- **It is read as [a copy is](#how-a-copy-is-read)**, component by component, with no link
  followed, with the files of the copies, once for a request; its files are put in the
  store and are inputs of the run, each in its key by its reference.
- **Of `bootstrap/` the command opens `pins`, and nothing else**: it lists `bootstrap/pins`
  and each directory in it, and opens there the regular files whose name ends with `.sha256`
  and is longer than that. An entry of another name is not opened; an entry of
  `bootstrap/pins` that is no directory, or that is gone when it is looked at, is passed
  over, and a directory is read whatever its name, `.git` included, as the catalog may name
  it; no other entry of `bootstrap` is looked at.
- Refusals, of the code `test`, located as [those of a copy](#what-the-request-gives), looked
  for with its rows 1 to 9, from the root down:

  | Case | Text after `SCENARIO: scenario NAME: environment "E": content N: ` |
  |---|---|
  | the root holds no `toolchains.sexp` | `the workspace has no toolchains.sexp` |
  | `toolchains.sexp` is no regular file | `the workspace holds toolchains.sexp, which is not a regular file` |
  | the root holds no `bootstrap`, or `bootstrap` no `pins` | `the workspace has no directory bootstrap/pins` |
  | `bootstrap`, `bootstrap/pins` is there and is no directory | `PATH is not a directory` |
  | an entry `MANIFEST.sha256` of a directory of `bootstrap/pins` is no regular file | `the workspace holds PATH, which is not a regular file` |

- **A workspace whose `bootstrap/pins` holds no pin is no refusal of the command**: the
  catalog is placed alone, and the engine refuses what it names. That a pin is the one that
  the catalog names, that it is well formed and that the root has its copy are the engine's
  to say, in its words.

**The build configuration**, `:request :build-config`:

- It is the bytes of the file that the line `build-config` names, read once for a request, at
  P5, and written as they were read. A failure to read it is `error system PATH: ` and the
  system's message.
- **Its bytes are in the key of a run that is given it**, by their reference
  (`Store.hash_bytes`): an input of [the third kind](reuse.md#the-key-of-a-run). Nothing is
  put in the store for them. A run that is given the configuration is made again when one line
  of it changes: a pass of such a run is of the hosts that have that configuration
  (TEST-ADR-0001, "Reuse").
- **A run that is not given it is made again only if the change reaches one of its inputs.**
  The same file is given to `hlab-build` and, through it, to `hlab-package`: a line that
  changes what they produce, a `toolchain-root` or an `environment` line that leaves an
  artifact or a package node with another reference, changes the key of every run that takes
  that artifact in. A line that leaves every reference as it was, a limit of the evaluation
  for one, changes the keys of the runs that are given the file, and no other when no copy
  names the file.
- **What the lines name is not in the key**: what a toolchain root holds, and what the
  directories of an `environment PATH` hold. The first is its installer's to keep, as for a
  build; a scenario whose verdict depends on the second beyond the base system is
  [`:by-name`](test-files.md#how-a-scenario-is-asked).
- **A build configuration that lies under what a copy names is also a file of that copy**,
  which keys it as any other. Kept there, a change of it runs again every scenario that has
  the copy, given the configuration or not.
- **That a run has it, and at which path, is in the key too.** A scenario that loses the
  content, or places it elsewhere, is another run.
- It names paths of the host: the roots of the toolchains, and what its `environment` lines
  hold. [They are visible in an environment](../../test-backend-process/docs/process.md#a-command),
  read-only, unless a `hidden-path` of the test configuration covers them.

**The toolchains themselves are in no content.** They are the host's, as for a build: the
configuration above locates them, an environment sees them where the host has them, and no
key holds anything of them but what the content `:request :toolchains` carries, the catalog
and the pins, which the engine that builds there checks against the roots.

A failure of materialization ends the request, after the run directory is removed:

| Case | Diagnostic |
|---|---|
| an object that the store lacks | `error store` and the store's message, which ends with `missing REF` |
| an object that the store finds corrupt | `error store-corrupt` and the store's message |
| another failure of the store | `error store` and the store's message |
| `hlab-package install` cannot be run, fails or is killed | `error package`, with the texts of `candidate` and `install` for `candidate` |
| a call of the system fails | `error system PATH: ` and the system's message |
| `Test_run.make` refuses the run, for a file of a root whose path is no [input path](runs.md#the-test-run) | `error test LABEL TEST: ` and [its refusal](runs.md#the-test-run) |

**A missing object is an error, never a miss**: the report said that the store holds it.

## Order in a run that is made

| # | Step | By |
|---|---|---|
| 1 | Make the run directory. | `Test_work.prepare` |
| 2 | Materialize the inputs. | this document |
| 3 | Run the program under supervision. | `Test_run.run` |
| 4 | Take the streams, the statement and the result files. | the [request](../../test-cli/docs/cli.md#a-request) |
| 5 | Remove the run directory. | `Test_work.remove` |

`Test_work.acquire` is done once, before planning, and `Test_work.release` once, when the
request ends: the work directory is the command's for the whole request.

## Checks

What the tests of this part show. Each line names what it serves: a criterion of the milestone
M0007 (`M0007 n`) or a line of the Verification of TEST-ADR-0001 (`ADR-1`) or TEST-ADR-0002
(`ADR-2`).

- a request with a scenario that names an unknown target, a target that its project may not
  consume, an undefined test, a `deftest` that no scenario holds, a parameter that names
  nothing, an unknown operation or a call with a wrong count is refused with the text and the
  place of the tables; a listing that shares nothing with the product finds no run directory
  and no process of a run, and the output directory holds no run (`M0007 1`, `ADR-2` "refused,
  located");
- a scenario whose namespace cannot be found, or exhausts a limit when it is loaded, is refused
  at its `defscenario`, with the line of the load; one whose namespace lies under `modules/`,
  or under `tests/modules/` with an `:export`, is refused by checks 1 and 2 (`ADR-2` "Tests");
- with two scenarios asked of which the second is at fault at each step in turn, nothing is
  built or run for the first when the fault is of P2 to P4, and nothing is run when it is of P5
  or P6 (`M0007 1`);
- loading for planning calls no procedure and starts nothing, traced by the calls of the
  command: it starts no process before `hlab-build` (`M0007 8`);
- the engine is run once for each project, with exactly the arguments of this document, an
  empty environment and the labels in order; a second request runs it again and it executes
  nothing (`ADR-1` "One resolution");
- **the test command opens no file under the engine's index and none under its scratch
  directory**, traced by its system calls over a request that plans, runs and hits (`ADR-1` "The
  test command reads the engine's index in no case");
- each refusal of the code `build`, with a program that stands for `hlab-build` and writes each
  bad report in turn;
- a candidate is prepared once for each pair of packages and platform, its lines are passed on
  and read, and each refusal of the code `package` is given by a program that stands for
  `hlab-package`;
- the run directory of a run holds exactly the inputs of the table: the runner's artifacts with
  their flags, the sources as planning read them, also when a source is edited between planning
  and the run, the contents at their paths, and a root that is the one `hlab-package` installs
  (`M0007 2`, `M0007 5`);
- an artifact removed from the store between planning and the run, and a corrupt one, end the
  request with their error and leave no run directory (`ADR-1` "corruption is an error");
- the host paths of a run are those of the list, resolved, and a path that does not exist is
  left out (`M0007 2`);
- a request without a label evaluates every test file, asks the scenarios `:with-workspace`
  and no other, loads no namespace and asks the engine for no label of a scenario `:by-name`,
  and is refused where a test file of the workspace has a scenario that a check refuses
  (`M0017 1`, `M0017 3`, `M0017 7`);
- a copy holds the files of what its content names and no other, on a tree that the test
  makes and throws away: with a sentinel file planted beside what is named, in a directory of
  the root that nothing names and in a project that is not named, the run directory holds no
  sentinel, the store holds no blob of one, the key is the key without them, and a trace of
  the command between the first and the last call of the copy shows no call on a path that is
  not under what is named or on the way to it (`M0017 12`, `M0017 13`);
- **a link that is there when the request starts**, at each place where planning does not
  meet it before the copy: an entry of the root that is named, `fixtures`, a fixture, an
  entry below what is named, each a link to a tree that holds a sentinel; and `fixtures` as a
  regular file. Each is refused by its row, with its text, and no sentinel is opened;
- **a component that is replaced after planning found it**: `LAYER`, the directory of a
  project and the directory of a test file are met by the index and by the evaluation of
  the test file before any copy, so the test replaces each by a link, and removes each,
  between the reading of the test file and the first call of the copy: on the function that
  reads the workspace, given an index that was built before, and through the command under a
  tracer that stops it there. Rows 2, 4 and 8, and no sentinel is opened;
- **an entry that is replaced between its first look and its opening**, by a tracer that
  stops the command between the two: a directory by a link, a file by a pipe and by a
  device. The opening or the second look fails, `error system`, nothing is read of what was
  put there, and the command does not wait on the pipe;
- a mount under what is named is entered and copied, while a removal still refuses one;
- each row of the refusals of a copy, located at its `defscenario`, in the order of the two
  tables: a name of an empty `fixtures` is row 7, and a fixture that is an empty directory is
  no refusal;
- an edit of one file of a named project, of a named entry and of a named fixture changes the
  keys of the runs whose content names it, and of no other run (`M0017 4`, `M0017 12`);
- the candidate of a root is asked with `--revision workspace`, in a workspace with changes
  that are not committed as in one without;
- with two scenarios of one project asked, of which the second names a label that the engine
  refuses, the refusal is located at the second `defscenario`, after the engine's own
  diagnostic (`ADR-2` "refused, located").
