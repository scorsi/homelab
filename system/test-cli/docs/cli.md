# Command line

The test command runs the scenarios that a request names (TEST-ADR-0001, TEST-ADR-0002). It is
the executable `test-command`, which `test-cli` builds and nothing installs. Every option shown
is required: nothing has a default. An option given twice, an unknown option, a missing option
or a relative path is a `usage` error.

```
test-command run --config FILE --workspace DIR --revision REVISION
                 --hlab-build FILE --build-config FILE
                 --hlab-package FILE --package-config FILE
                 --store DIR --index DIR --passes DIR --scratch DIR --trace FILE
                 --work DIR --out DIR LABEL...
```

- Every `FILE` and `DIR` is an absolute path without NUL.
- A `LABEL` is `PROJECT:SCENARIO`, two [names](../../test-engine/docs/test-files.md#names);
  `PROJECT` is the name of the directory of a test file, [which needs no build
  file](../../test-engine/docs/test-files.md#a-test-file-needs-no-build-file): a project of
  any layer, or a directory of the root, as `bootstrap`. The
  command takes at least one; a label given several times is one request.
- An option is never the value of another: a value that starts with `--` is a `usage` error.
- `run` is the only command.

| Option | Meaning |
|---|---|
| `--config FILE` | The [configuration](#configuration) of the test command. |
| `--workspace DIR` | The workspace root: the test files, the build files and the sources. |
| `--revision REVISION` | The [source revision](../../package-manager/docs/candidates.md#the-source-revision) that the candidates of the request record. Nothing verifies it. |
| `--hlab-build FILE` | The executable `hlab-build` to run. |
| `--build-config FILE` | The configuration of the build engine, given to `hlab-build` as its `--config`. |
| `--hlab-package FILE` | The executable `hlab-package` to run. |
| `--package-config FILE` | The configuration of the package manager, given to `hlab-package` as its `--config`. |
| `--store DIR` | An existing store instance: `hlab-build` publishes the build outputs there, `hlab-package` its nodes, and the test command the files of the passes. It is never created. |
| `--index DIR` | The action index of the build engine. The test command only passes it on. |
| `--passes DIR` | The [index of passes](../../test-engine/docs/reuse.md#the-index-of-passes). A request that has a run of a scenario `:with-workspace` opens it, and creates it when nothing is there; its parent directory must then exist. [A request whose every run is by name](#a-request) does neither. |
| `--scratch DIR` | The scratch directory of the build engine. The test command only passes it on. |
| `--trace FILE` | The execution trace that the build engine appends to. |
| `--work DIR` | An existing directory, the [work directory](../../test-engine/docs/runs.md#the-work-directory): the command holds its lock for the whole request, makes its run directories there, the reports of the engine in `WORK/requests` and the private directories of `hlab-package` under `WORK/package`. **It is the test command's alone, and [holds nothing else](#the-work-directory-is-the-commands-alone)**: whatever is at `WORK/run` is removed. |
| `--out DIR` | A directory that must not exist, whose parent does: it is created and receives [what each run wrote](#the-output-directory). |

### The paths of a request

- `--work`, `--passes` and `--out` may each be neither the directory of `--workspace`,
  `--store`, `--index` or `--scratch` nor a directory inside it, and none of the three may be
  another of the three or lie inside it.
- This is checked by the command once the command line and the configuration are read, and
  before the request begins: nothing was locked, created or written. The order is `--work`,
  `--passes`, `--out`, and for each against `--workspace`, `--store`, `--index`, `--scratch`,
  then the two others, on paths whose symbolic links are followed. The refusal is a `usage`
  error: `--NAME PATH is inside --OPTION DIR`, both as given.
- **A path that does not exist is resolved by its parent directory**, with its last component
  after it: `--out`, which must not exist, and a `--passes` that is yet to be created are
  compared where they will be made, also when a link leads there. A path whose parent does not
  resolve either is compared as it is given; the request then refuses it for what it lacks.
- Paths are compared by their components. An empty one, from `//` or from a final `/`, counts
  for nothing. `.` and `..` mean something to the resolution only: in a path that is compared
  as given they are components like any other.
- `--store`, `--index`, `--scratch` and `--trace` are given to `hlab-build` and to
  `hlab-package` unchanged. The constraints between them are theirs, and they report them when
  they are run.

#### The work directory is the command's alone

A request locks its work directory and **removes whatever directory is at `WORK/run`**, as the
run directory that a killed command left. On the wrong directory that is a loss: `/run` of a
host holds the files of its user. So, **before the lock is taken and before anything is
created or removed**, the request looks, in this order, and refuses with a `usage` error:

| # | Case | Text |
|---|---|---|
| 1 | `--work`, `--passes` or `--out` leads to `/`, in that order, with its symbolic links followed | `--NAME PATH leads to /` |
| 2 | the work directory holds an entry other than `run`, `requests` and `package`: the first in bytewise order | `--work PATH holds NAME, which the test command did not make` |

- These are the request's own, `Test_request.run`, whoever calls it: it is the request that
  removes. The command adds no check of its own for them, and they come after its checks of
  step 1.
- For case 1 a path that does not exist, or cannot be resolved, leads nowhere and is not
  refused here. For case 2 a failure to read the directory is `error system PATH: ` and the
  system's message, and a work directory that does not exist is left to step 2 to refuse.
  **A `--work` that is no directory, a regular file for one, is that failure**:
  `error system PATH: Not a directory`, with status 1, `PATH` as given.
- **Case 1 is not seen through the command.** Its check of step 1 counts every path as inside
  `/`: `--work /` is refused there as `--passes PATH is inside --work /`, and `--passes /` and
  `--out /` as `--work PATH is inside --passes /` and `--work PATH is inside --out /`. The
  status is 2 either way. Case 1 is what another caller of `Test_request.run` gets, and what
  the tests of the request show.
- Nothing is locked for the look: another command may hold the directory, and what it makes
  there has one of the three names.
- A work directory is therefore a directory made for the purpose, empty the first time.

## Configuration

A text file of lines `KEYWORD SP ARGUMENTS LF`, in any order, with no comment or blank line.

```
test-config 1
eval-time-limit-ms MILLISECONDS
eval-memory-limit-bytes BYTES
eval-depth-limit DEPTH
language-library PATH
namespace-project ABSOLUTE_PATH
capability NAME present
capability NAME absent
hidden-path ABSOLUTE_PATH
```

- `test-config 1` appears exactly once. Another version is a malformed line.
- The three limits bound each evaluation of a test file, each reading of a first form and each
  [load of a scenario namespace](../../test-engine/docs/planning.md#loading-a-scenario-namespace)
  while planning. Each appears exactly once, with the forms and the ranges of the [package
  manager's](../../package-cli/docs/cli.md#configuration). They are not the limits of a test,
  which its scenario states.
- `language-library` appears exactly once and `namespace-project` any number of times, each path
  once: they name the projects that the
  [index](../../test-engine/docs/test-files.md#projects-and-the-index) reads, as in the engine's
  configuration.
- **`capability NAME present` and `capability NAME absent` state a host capability**
  (TEST-ADR-0001, "Host capabilities"). `NAME` is a name. A capability is stated at most once.
  A request whose scenarios need a capability that no line states is refused: nothing is
  implied, and nothing probes the host.
- `hidden-path ABSOLUTE_PATH` may appear any number of times, each path once; the path is the
  rest of the line. It names a path of the host that what is tested must not see, beside [those
  of the request](../../test-engine/docs/planning.md#materialization): the home of the user,
  for example. It is a path as the [format of the host
  paths](../../test-runner/docs/formats.md#host-paths) has them. A backend may be unable to
  hide a path, and then refuses the run when it is opened, an infrastructure error:
  [`process`](../../test-backend-process/docs/process.md#the-backends-directory) refuses
  `/proc` and what lies under it.
- <a id="toolchains"></a>**No line states a toolchain.** The toolchains of the host are part of
  what an environment has (TEST-ADR-0002, "Toolchains"): the build configuration of the
  request locates them, as it does for `hlab-build` and for `hlab-package`, and an environment
  sees them at their paths, read-only. Nothing states them present or absent, and nothing
  probes: a scenario that needs one on a host that lacks it fails where its build does.
  - **A `hidden-path` that covers a toolchain root hides it from every scenario of the
    request**, and a scenario that makes the engine build then fails. Whoever writes the
    configuration chooses: hidden, to show that what is tested runs without them; or seen.
  - A scenario gets the build configuration, and so the roots, by [a content of the
    request](../../test-engine/docs/test-files.md#contents).
- The file is not the configuration of the build engine nor that of the package manager: no
  line of one file is read by another program.

`config` errors, the first that applies:

| Case | Text |
|---|---|
| the file cannot be read | the message of the failure, as `hlab-package` writes it: `FILE: ` and the system's message when the file cannot be opened, the system's message alone when it is opened and cannot be read, `Is a directory` for one |
| the file does not end with LF | `FILE: missing final LF` |
| a line with NUL, with invalid UTF-8, with an unknown keyword, a malformed number or one out of range, a capability whose name is no name or whose state is neither word, a path that is not of its form, or a line that repeats a limit, the header, `language-library`, a `namespace-project` path, a capability or a `hidden-path` | `FILE: malformed or duplicate line N`, `N` counting from 1 |
| no header | `FILE: missing test-config 1` |
| a limit is missing, the first of the three in their order above | `FILE: missing KEYWORD` |
| no `language-library` | `FILE: missing language-library` |
| a scenario asked needs a capability that is not stated | `FILE: missing capability CAPABILITY, which backend BACKEND requires`, found while [planning](../../test-engine/docs/planning.md#backend-and-capability) |
| the host paths do not fit their file | `FILE: the host paths are longer than 1048576 bytes`, found [before the first run](../../test-engine/docs/planning.md#materialization) |
| a `hidden-path` leads to `/` | `FILE: hidden path PATH leads to /`, `PATH` as the line writes it, found with the host paths |

## A request

1. Read the command line and the configuration; check [the paths](#the-paths-of-a-request).
2. Check that [the work directory is the command's
   alone](#the-work-directory-is-the-commands-alone), then take it: `Test_work.acquire`. It
   waits while another command holds it, and removes the run directory that a killed command
   left. **`WORK` is from here on the path
   that the work directory resolved to**: it is that path which planning uses and gives to
   `hlab-package`.
3. Create `--out`, with one `mkdir`, which is also the check that it does not exist.
4. [Plan](../../test-engine/docs/planning.md#sequence): every scenario asked, down to each of
   its runs, with its key when its pass is kept. A refusal ends the request here: **nothing of
   a test was started**.
5. Open the store; open the index of passes, **when a run asked is of a scenario
   `:with-workspace`**; resolve the [host
   paths](../../test-engine/docs/planning.md#materialization). Planning has opened the store
   before, and closed it, when a scenario asked places [a copy of the
   workspace](../../test-engine/docs/planning.md#what-the-request-gives).
6. Make each [run](#a-run), in order: the scenarios in bytewise order of their labels, the tests
   of a scenario in the order in which it holds them. Runs are never made at once.
7. Release the work directory.

- **Step 1 is the command's; steps 2 to 7 are the request's** (`Test_request.run`), which
  writes every line and every diagnostic of theirs and gives the exit status. What needs the
  lock, planning or the resolved paths is refused by the request, with the status of its code:
  `--out` at step 3, a capability that is not stated at step 4, the host paths at step 5.
- **A request whose every run is of a scenario `:by-name` neither opens nor creates the index
  of passes**: a `--passes` at which nothing is stays so. A request that has a run of each kind
  opens it for the others.
- A request goes on after a run that did not pass: every run asked is made or looked up.
- A failure of the command itself, at any step, ends the request: a store that cannot be
  opened, an object that is missing or corrupt, an index of passes that cannot be written, a
  directory that cannot be created or removed. The run directory, if one exists, is removed and
  the work directory released first; when that fails too, its diagnostic follows.
- **A run directory that cannot be removed ends the request**, code `work`: after a run, or
  in a `Test_work.prepare` that failed part way and could not remove what it had made.
- **When a request ends, whatever ended it, the run directory that is left is removed: one
  try.** After a removal that failed and so ended the request, it is a second try, and a cause
  that lasts gives the `work` line a second time. After another failure, a store error for
  one, it is the first try and the only one: its diagnostic follows that of the failure, once.
- **The work directory is released only when nothing is at `WORK/run`**: after that removal
  the request looks (`newfstatat`), and keeps the lock when something is there or when the
  look fails. The lock then lasts until the command exits, and the next command on the work
  directory removes the run directory first.
- A failure to write a line of a run, on either stream, ends the request: `error system ` and
  the system's message, without a path.
- **The command gives `SIGCHLD` its default action when it starts**: one that it inherited
  ignored would make every wait fail, for the two programs as for a run. A wait that fails all
  the same is `error system ` and the system's message.
- **The command handles `SIGPIPE` with a handler that does nothing**: a write to a pipe that
  was closed is then the failure of that write, `error system Broken pipe`, and not the end of
  the command. It does not ignore the signal: `hlab-build` and `hlab-package` would inherit it
  ignored, where a handler is reset when they are executed. With a standard output that is
  closed, the first of the two programs to write there is ended by the signal, which the
  request reports as that program's end: `… was killed by signal 13`.
- **An exception that nothing of the command expects** is `error system TEXT`, `TEXT` being
  the exception as the runtime prints it, with status 1, as in `hlab-package`: it is a defect
  of the command, and no `usage` error.
- The command never opens the engine's index, its scratch directory or its trace.

### A run

For a planned run:

| # | Step | Then |
|---|---|---|
| 1 | **Of a scenario `:with-workspace`**: [look the key up](../../test-engine/docs/reuse.md#the-index-of-passes) in the index of passes. **Of a scenario `:by-name`**: nothing is looked up. | a hit: step 2; a miss, or a scenario by name: step 3 |
| 2 | **Hit.** Create the directory of the run in the output and restore the files of the pass into it. Write the line `hit`. | done: nothing was started |
| 3 | Look at the statement of the host capability of the scenario's backend. Absent: write the line `unavailable`; nothing is materialized or started. | done, or step 4 |
| 4 | Make the run directory, [materialize](../../test-engine/docs/planning.md#materialization) what the run takes in, and run the program under supervision. | the [class](../../test-engine/docs/runs.md#classification) of the run |
| 5 | **A pass of a scenario `:with-workspace`**: [publish](../../test-engine/docs/reuse.md#the-index-of-passes) it, then create the directory of the run in the output and restore its files from the store, as a hit does. | step 7 |
| 6 | **Another class, and every run of a scenario `:by-name`**: create the directory of the run in the output and copy into it what the run left. | step 7 |
| 7 | Remove the run directory. Write the line of the class. | done |

- **A recorded pass is reused whatever the capability is stated**: step 1 comes before step 3.
- <a id="a-run-by-name"></a>**A run of a scenario `:by-name` is made each time it is asked**
  (TEST-ADR-0001, "Reuse"). No key is computed for it, and no entry of the index of passes is
  looked up or written for it. **Nothing that it wrote is put in the store**: its streams,
  its statement and its result files are in the output as the run left them. **What it takes
  in may be**: the files of a copy, the nodes of a candidate and what the engine builds are
  put in the store while the request is planned, for a run by name as for another.
- A pass that is kept is in the output only as the store gives it back: what is restored is
  what a later hit restores. **A restoration that fails ends the request**, `store` or
  `store-corrupt`, and the files that it had written stay in the output directory, which is
  then not to be used.
- The statement of a run is `RUN/out/statement`. It is copied whole, also when it is longer
  than the 4,097 bytes that were read of it.

### The output directory

```
OUT/PROJECT/SCENARIO/TEST/stdout       the standard output of the program
OUT/PROJECT/SCENARIO/TEST/stderr       its standard error
OUT/PROJECT/SCENARIO/TEST/statement    its result statement
OUT/PROJECT/SCENARIO/TEST/NAME         each result file: for a scenario, `report`,
                                       `environment-E.stdout` and `environment-E.stderr`
```

- For a hit and for a pass that is kept, every file is there, restored from the store with
  mode `0644`.
- For another class, and for a run of a scenario `:by-name`, a file is there when the
  [result](../../test-engine/docs/runs.md#the-result) of the run gives it: a stream that was
  created, a statement that was read, whether it was well formed or not, a result file that is
  a regular file. Each is copied with mode `0644`.
- An unavailable run has a directory there, `OUT/PROJECT/SCENARIO/TEST`, and no file in it; it
  has no run directory, `WORK/run`, which is never made for it. A run that planning refused has
  nothing.
- `OUT` and the directories under it are created with mode `0700`, **exactly, whatever the
  file mode mask of the command**, as [the index of
  passes](../../test-engine/docs/reuse.md#directory) is: the mask is set to `077` and given
  back (`umask`, twice) around the `mkdir` of `OUT`, and around the three `mkdir` of the
  directory of each run.
- **The class of a run is in its line**, not in a file: the statement is what the program said,
  which the class of the run may differ from. The
  [report](../../test-runner/docs/formats.md#report) of a scenario run says what happened in it.

### Standard output and standard error

Standard output, in this order:

```
(the lines of hlab-build and of hlab-package, as they write them)
VERB LABEL TEST KEY
unavailable LABEL TEST KEY CAPABILITY
```

- One line for each run, written when the run is done, in the order of the runs. `VERB` is
  `hit`, `pass`, `failure`, `infrastructure-error` or `timeout`.
- **`KEY` is the 64 hexadecimal digits of the key of the run, or the word `by-name`** for a
  run of a scenario `:by-name`, which has no key. Such a run is never a `hit`.
- The fields are separated by one space. A label and a key hold none; a test name that holds a
  space, a line feed or a backslash is written with `\ `, `\n` and `\\` for them.
- Every line of both streams ends with a line feed.
- **The lines of the two programs are theirs, and one may have the form of a run**: the engine
  writes `hit LABEL ACTION KEY` for an action that it reuses. A reader tells a run by its
  label and its test, which are those that it asked for: a target is no scenario, and the
  engine's lines of a project come before the first run.

Standard error, for each run that is neither a hit nor a pass, before its line:

```
error test LABEL TEST: REASON
```

`REASON` is the reason of the [class](../../test-engine/docs/runs.md#classification), `no
reason` when it has none, or `host capability CAPABILITY is stated absent` for an unavailable
run; a line feed in it is written as the two characters `\n`. **`TEST` is written as on
standard output**, with `\ `, `\n` and `\\`, in every line of a run: the line of its outcome
and each `error test LABEL TEST: …`, that of a refused materialization included
(`Test_file.test_field`). **A refusal of planning is prose and names a test as it is**:
`NAMESPACE defines no test TEST` and the like escape nothing but the line feed that every
diagnostic writes `\n`.

- **A line `error test` of a run is told from one of planning by its form**: a label, a space,
  an escaped test and `:`. A refusal of planning has a place, or `scenario NAME:`, there.
- **`REASON` and the text of a diagnostic are for a person**: a line feed is written `\n` so
  that a diagnostic is one line, and a backslash is written as it is, so the text cannot be
  read back to what it was. A program reads the statement and the report of the run, which
  have a reader; not this line.

### What a second request does

In a request with the same inputs as one that passed, `hlab-build` executes no action, and
every run of a scenario `:with-workspace` whose pass is still in the index, with its blobs in
the store, is a hit: nothing of it is started, and its files in the output directory have the
same bytes. **Every run of a scenario `:by-name` is made again**, and what it writes may differ.

**The same inputs include the same `--scratch`, by the path that it resolves to.** The engine
[keys the scratch root](../../build-engine/docs/formats.md#action) of its actions, because
what an action writes may hold it: with another scratch directory it executes them again.

- **An artifact whose bytes do not hold that path has the same reference**, and a run that
  names such artifacts alone is a hit all the same: the key of a run holds references and
  no path. A scenario that names the runner alone is one.
- **An artifact of Rust holds it today**: the debug information of an executable, and of
  the library that it links, has the path of the directory of its action,
  `SCRATCH/action/work`. `content-addressed-store-testkit:tool` is one: with another
  scratch directory its reference changes, and every run that names it is made again, with
  a new key. The test command is right to make it: the bytes differ. That an output of
  Rust depends on where it was built is a finding for the build product. By the owner's
  decision of 2026-12-27 it is for later, outside the milestone M0007: nothing corrects it
  here, and the gate uses one scratch directory.

The table is of the runs of scenarios `:with-workspace` whose passes are still there; a run of
a scenario `:by-name` is made each time, whatever changed. Each row is of one change, with
every other input of every run as it was: **a file of the workspace is also an input of every
run that has [a copy of it](../../test-engine/docs/planning.md#what-the-request-gives)**, and
those runs are made again when it changes, whatever its row says.

| Change between two requests | Runs that are made again |
|---|---|
| none | none |
| a comment in a test file, or anything that leaves the values of its scenarios equal | none |
| a namespace that a scenario's import closure holds: a helper, `test.scenario`, `sexp-lang.core` | the runs of the scenarios whose closure holds it, and no other |
| a field of a scenario, but `:asked` | the runs of that scenario |
| a source of an artifact that a scenario places, or of a package of its candidate, that changes its bytes | the runs of the scenarios that place it |
| a source that leaves every artifact as it was | none |
| a byte of the build configuration | the runs that are [given it](../../test-engine/docs/planning.md#what-the-request-gives); and no other when the file is outside the workspace and the change leaves every artifact and every package node with its reference, as a limit of the evaluation does |
| the runner rebuilt to other bytes | every run |
| the work directory, the output directory, a hidden path, a capability stated present again | none |
| an entry of the index of passes removed, or one of its blobs | that run |
| a run that did not pass | that run |

## Errors and exit status

A failure is written to standard error as `error CODE TEXT`, on one line: a line feed in the
text is written as the two characters `\n`. A diagnostic of an evaluation has more lines
([diagnostics](../../test-engine/docs/test-files.md#diagnostics)).

| Exit status | When |
|---|---|
| `0` | Every run asked is a hit or a pass. |
| `1` | A run is of another class or unavailable; planning was refused; or the command failed. |
| `2` | A `usage` or `config` error, whoever finds it: the command, before the request, or the request. |

| Code | When |
|---|---|
| `usage`, `config` | Command line or configuration. |
| `index` | The [index of projects](../../test-engine/docs/test-files.md#projects-and-the-index) refuses the workspace or an external project. |
| `evaluation-syntax`, `evaluation-analysis`, `evaluation-load`, `evaluation-invalid`, `evaluation-runtime`, `evaluation-time-limit`, `evaluation-memory-limit`, `evaluation-depth-limit` | The evaluation of a test file, the reading of a first form, or the load of a scenario namespace. |
| `test` | A [check of planning](../../test-engine/docs/planning.md) fails, or a run is not a pass. |
| `build` | `hlab-build` could not be run, failed, or wrote a report that cannot be used. |
| `package` | `hlab-package` could not be run, failed, or wrote what cannot be used. |
| `work` | The work directory could not be taken, or a run directory made or removed: the text of [`Test_work`](../../test-engine/docs/runs.md#the-work-directory). |
| `pass-index`, `pass-index-corrupt` | The [index of passes](../../test-engine/docs/reuse.md#errors). |
| `store`, `store-corrupt` | A store operation failed; the store detected corruption. |
| `system` | A failure of the system that no other code covers: `PATH: ` and the system's message, or the message alone. |

The texts of the `usage` errors:

| Case | Text |
|---|---|
| no command, or another word | `expected run` |
| an option that the command does not take, or given twice | `unknown or duplicate option --NAME` |
| an option without a value, or whose value starts with `--` | `missing value for --NAME` |
| a required option that is absent, the first in the order of the synopsis | `missing --NAME` |
| a path option whose value is not absolute or holds NUL | `expected absolute path for --NAME` |
| `--revision` that is not a revision | `invalid revision` |
| an argument that is not a label | `unexpected argument VALUE` |
| no label | `expected a scenario label` |
| a path that [it must be outside of](#the-paths-of-a-request) | `--NAME PATH is inside --OPTION DIR` |
| `--out` that exists, or whose parent does not exist or is no directory | `--out PATH already exists`, `--out PATH: ` and the system's message |
| a path of the request that leads to `/` | `--NAME PATH leads to /`; for `--trace`, whose directory is what is hidden, `--trace PATH lies in /` |
| a work directory that holds what the command did not make | `--work PATH holds NAME, which the test command did not make` |

Options are read left to right: the first fault in that order is reported, and a missing option
is found once every argument is read. The path that must be outside another is checked by the
command, once the configuration is read. **The last three rows are the request's**:

- `--work`, `--passes` and `--out` that lead to `/`, and a work directory that holds something
  else, are refused [before the lock](#the-work-directory-is-the-commands-alone).

- `--out` is refused at step 3, by the `mkdir` that creates it, once the lock is held. Another
  failure of that `mkdir` is `error system PATH: ` and the system's message.
- **A host path that leads to `/` is refused at step 5, when the host paths are resolved**:
  nothing hides the root, and a request that names it would run what is tested with the host in
  full view. The first at fault is reported, in the order of [the
  list](../../test-engine/docs/planning.md#materialization), the paths of the request before
  those of the configuration, each named as it was given. **Each path is resolved and looked
  at in its turn**: the first at fault is reported whichever its fault is, a path that leads to
  `/` or one that cannot be resolved (`error system PATH: ` and the system's message). The
  three paths of the look before the lock are in the list too, and are found here only if they
  came to lead to `/` since.

## Checks

What the acceptance of the command shows, with the real `hlab-build` and `hlab-package`. Each
line names what it serves: a criterion of the milestone M0007 (`M0007 n`) or a line of the
Verification of TEST-ADR-0001 (`ADR-1`) or TEST-ADR-0002 (`ADR-2`). The scenarios are those of
[`build-systemtest`](../../build-systemtest/README.md) and of the [fixture workspaces of the
suite](verification.md).

- each `usage` and `config` error, with its text and status 2; each path that must be outside
  another;
- `installed-evaluates` passes; a second request with the same scratch directory executes no
  action, starts no process of a test and prints `hit`; one with another scratch directory
  starts no process of a test and prints `hit` (`M0007 2`);
- the steps of `ordered-steps` are in its report in the order in which they ran (`M0007 3`);
- a scenario `:by-name`, named twice, runs twice, its lines have `by-name` where a key is, and
  the index of passes holds what it held and the store no file that the runs wrote; a request
  whose every run is by name leaves a `--passes` at which nothing is as it was (`M0017 8`,
  `ADR-2` "named twice");
- a request that names a scenario of each kind keeps the pass of the one and not of the other;
- each row of [what a second request does](#what-a-second-request-does): the runs that are made
  again are exactly those of the row, and no OCaml target is rebuilt for a change of a
  namespace (`M0007 4`, `ADR-2` "Edit a helper");
- `fresh-environments` passes (`M0007 5`);
- with the capability of `process` stated absent and an empty index of passes: every run is
  `unavailable`, names the capability, starts nothing, makes no run directory, records nothing,
  and the request fails; stated present: the runs are made; not stated: a `config` error;
  stated absent after a pass: `hit` (`M0007 6`, `ADR-1` "State a required capability absent");
- the [known-bad corpus](verification.md#the-known-bad-corpus) gives its classes, read by a
  harness that links nothing of the product from the lines of the command, the statements and
  the reports (`M0007 7`, `ADR-1` "A known-bad corpus");
- a request whose planning is refused, for each refusal of criterion 1, prints no line of a
  run, makes no run directory and starts no process of a test (`M0007 1`);
- the command killed during a run, then the same request: the run directory of the first is
  removed, the run is made and no process of the first is left (`M0007 9`, `ADR-1` "Kill the
  test command");
- the command opens no file of the engine's index and of its scratch directory, traced over a
  request that builds, runs, publishes and hits (`ADR-1` "reads the engine's index in no case");
- the output directory of a pass and of a later hit hold the same bytes; that of each other
  class holds what the run left;
- `distribution` passes, and fails on each fault of the shell case that [moved to
  it](../../build-systemtest/README.md#distribution) (`M0007 11`).
