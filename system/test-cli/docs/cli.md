# Command line

The test command runs the scenarios of a workspace (TEST-ADR-0001, TEST-ADR-0002). It is the
executable `hlab-test`, which `test-cli` builds and [its package](../README.md#the-package)
installs. **It is started at the root of a workspace, which is the workspace that it tests, as
it is, committed or not.** A request states no source revision.

```
hlab-test run --config FILE [LABEL...]
```

- `run` is the only command, and `--config` the only option. It is required: nothing has a
  default, and no file is looked for at a fixed place.
- `FILE` is an absolute path without NUL: the [configuration](#configuration), which states
  every choice of a host.
- A `LABEL` is `PROJECT:SCENARIO`, two [names](../../test-engine/docs/test-files.md#names);
  `PROJECT` is the name of the directory of a test file, [which needs no build
  file](../../test-engine/docs/test-files.md#a-test-file-needs-no-build-file): a project of
  any layer, or a directory of the root, as `bootstrap`. A label given several times is one
  request.
- **Without a label, the command asks for every scenario of the workspace that is [`:asked
  :with-workspace`](../../test-engine/docs/test-files.md#how-a-scenario-is-asked).** With
  labels, for those, whatever their `:asked`.
- An option is never the value of another: a value that starts with `--` is a `usage` error.

## The workspace

**The workspace is the working directory of the command**, as the system gives it (`getcwd`):
an absolute path in which no symbolic link is left. A message names what lies under it with
that path.

- **A directory is the root of a workspace when it holds a directory named after a layer**:
  `foundation`, `system`, `infrastructure` or `applications`, looked at by name without
  following a link (`newfstatat`, four times at most). Nothing else is asked of it, and no file
  marks it.
- **`/` is no workspace, whatever it holds**: no file of host paths can hold the root. It is
  refused first, before a layer is looked for, by a text of its own: the `usage` error
  `the working directory is /, which is no workspace`.
- A working directory that holds no layer is refused before the configuration is read: the
  `usage` error `the working directory DIR is no workspace: it holds no layer`. A project
  directory, and the directory above a checkout, are refused so.
- A failure of `getcwd`, or of a look for another reason than an entry that is not there, is
  `error system ` and the system's message, with the path of the look.
- **What the command reads of the workspace** is what [the index of
  projects](../../test-engine/docs/test-files.md#projects-and-the-index) reads, the test files
  and the namespaces that it evaluates, and what [a copy
  names](../../test-engine/docs/planning.md#what-a-copy-reads).
- <a id="what-is-listed"></a>**The index lists every directory of the workspace that it
  reaches, and so do `hlab-build` and `hlab-package`, which the command starts on it**: each
  real directory under the root, to any depth, but those named `.git`, until a refusal ends
  the listing; no link is followed. Each looks for build files there. **For that discovery**
  no file is opened but a build file, a test file, a package file and a module; a build then
  reads the inputs of its actions, which its build files select. A name under any directory
  that is listed can reach a diagnostic.
  - **While it builds, the engine watches each of those directories**
    ([watch coverage](../../build-engine/docs/build-files.md#provenance-watch-coverage-and-effects)):
    a file that is written, created, removed or renamed in one of them, whatever it is,
    ends the build, `error inputs-changed ROOT changed during the build`, and a watched
    directory that is itself removed or moved ends it as `watch-coverage-lost`. An event on
    an entry named `.git` is not counted, and nothing under `.git` is watched. **A request
    whose build is so ended fails, and is asked again**: nothing wrong was kept.
  - **A workspace therefore holds nothing that must not be listed.** What must not be read
    into a store, a key or an environment is kept out by another rule, which is the copy's:
    nothing that a content does not name is opened, listed below its entry of the root,
    hashed or placed.
  - **A directory that is kept outside the workspace is out of the discovery and out of
    every copy; it is not thereby unseen by what is tested**, which sees the host read-only
    but [the host paths](../../test-engine/docs/planning.md#the-host-paths): a `hidden-path`
    hides it.

## Configuration

A text file of lines `KEYWORD SP ARGUMENTS LF`, in any order, with no comment or blank line.
It holds the paths of one host: it is the host's, outside every workspace, and serves each
workspace of the host.

```
test-config 2
eval-time-limit-ms MILLISECONDS
eval-memory-limit-bytes BYTES
eval-depth-limit DEPTH
language-library PATH
namespace-project ABSOLUTE_PATH
capability NAME present
capability NAME absent
hidden-path ABSOLUTE_PATH
hlab-build ABSOLUTE_PATH
build-config ABSOLUTE_PATH
hlab-package ABSOLUTE_PATH
package-config ABSOLUTE_PATH
store ABSOLUTE_PATH
index ABSOLUTE_PATH
passes ABSOLUTE_PATH
scratch ABSOLUTE_PATH
work ABSOLUTE_PATH
```

- `test-config 2` appears exactly once. Another version is a malformed line: a file of
  version 1 is refused.
- The three limits bound each evaluation of a test file, each reading of a first form and each
  [load of a scenario namespace](../../test-engine/docs/planning.md#loading-a-scenario-namespace)
  while planning. Each appears exactly once, with the forms and the ranges of the [package
  manager's](../../package-cli/docs/cli.md#configuration). They are not the limits of a test,
  which its scenario states.
- `language-library` appears exactly once and `namespace-project` any number of times, each path
  once: they name the projects that the
  [index](../../test-engine/docs/test-files.md#projects-and-the-index) reads, as in the engine's
  configuration. A relative `language-library` is a project directory of the workspace.
- **`capability NAME present` and `capability NAME absent` state a host capability**
  (TEST-ADR-0001, "Host capabilities"). `NAME` is a name. A capability is stated at most once.
  A request whose scenarios need a capability that no line states is refused: nothing is
  implied, and nothing probes the host.
- `hidden-path ABSOLUTE_PATH` may appear any number of times, each path once. It names a path
  of the host that what is tested must not see, beside [those of the
  request](../../test-engine/docs/planning.md#materialization): the home of the user, for
  example. It is a path as the [format of the host
  paths](../../test-runner/docs/formats.md#host-paths) has them. A backend may be unable to
  hide a path, and then refuses the run when it is opened, an infrastructure error:
  [`process`](../../test-backend-process/docs/process.md#the-backends-directory) refuses
  `/proc` and what lies under it.
- <a id="the-nine-lines"></a>**The nine lines that follow appear exactly once each.** The
  path is the rest of the line, absolute and without NUL; it may hold spaces.

  | Line | Names |
  |---|---|
  | `hlab-build` | The executable `hlab-build` to run: the installed engine. |
  | `build-config` | The configuration of the build engine, given to `hlab-build` as its `--config`. It names each toolchain root. |
  | `hlab-package` | The executable `hlab-package` to run. |
  | `package-config` | The configuration of the package manager, given to `hlab-package` as its `--config`. |
  | `store` | An existing store instance: `hlab-build` publishes the build outputs there, `hlab-package` its nodes, and the test command the files of a copy and of the passes. It is never created. |
  | `index` | The action index of the build engine. The test command only passes it on. |
  | `passes` | The [index of passes](../../test-engine/docs/reuse.md#the-index-of-passes). It is created when nothing is there, by a request that has a run whose pass is kept; its parent directory must exist. |
  | `scratch` | The scratch directory of the build engine. The test command only passes it on. |
  | `work` | An existing directory, the [work directory](#the-work-directory). |

- **`store`, `index`, `passes` and `scratch` are kept between requests**: what a request finds
  there is what makes it run again only what changed. Losing one costs builds or runs, never a
  wrong result.
- <a id="toolchains"></a>**No line states a toolchain.** The toolchains of the host are part of
  what an environment has (TEST-ADR-0002, "Toolchains"): the build configuration locates them,
  as it does for `hlab-build` and for `hlab-package`, and an environment sees them at their
  paths, read-only. Nothing states them present or absent, and nothing probes: a scenario that
  needs one on a host that lacks it fails where its build does.
  - **A `hidden-path` that covers a toolchain root hides it from every scenario of the
    request**, and a scenario that makes the engine build then fails. A scenario whose verdict
    depends on what is hidden is [`:by-name`](../../test-engine/docs/test-files.md#how-a-scenario-is-asked),
    and is asked with a configuration of its own.
  - A scenario gets the build configuration, and so the roots, by [a content of the
    request](../../test-engine/docs/test-files.md#contents).
- The file is not the configuration of the build engine nor that of the package manager: no
  line of one file is read by another program.

`config` errors, the first that applies:

| Case | Text |
|---|---|
| the file cannot be read | the message of the failure, as `hlab-package` writes it: `FILE: ` and the system's message when the file cannot be opened, the system's message alone when it is opened and cannot be read, `Is a directory` for one |
| the file does not end with LF | `FILE: missing final LF` |
| a line with NUL, with invalid UTF-8, with an unknown keyword, a malformed number or one out of range, a capability whose name is no name or whose state is neither word, a path that is not of its form, or a line that repeats a limit, the header, `language-library`, a `namespace-project` path, a capability, a `hidden-path` or one of the nine lines | `FILE: malformed or duplicate line N`, `N` counting from 1 |
| no header | `FILE: missing test-config 2` |
| a limit is missing, the first of the three in their order above | `FILE: missing KEYWORD` |
| no `language-library` | `FILE: missing language-library` |
| one of the nine lines is missing, the first in their order above | `FILE: missing KEYWORD` |
| a fault of [the paths](#the-paths-of-a-request), found by the command once every line is read, and by the request again | the text of its rule, the first of the six |
| the work directory holds what the command did not make | `FILE: work PATH holds NAME, which the test command did not make` |
| a scenario asked needs a capability that is not stated | `FILE: missing capability CAPABILITY, which backend BACKEND requires`, found while [planning](../../test-engine/docs/planning.md#backend-and-capability) |
| the host paths do not fit their file | `FILE: the host paths are longer than 1048576 bytes`, found [before the first run](../../test-engine/docs/planning.md#materialization) |
| a path to hide leads to one that [their file](../../test-runner/docs/formats.md#host-paths) cannot hold | `FILE: KEYWORD PATH leads to a path that the host paths cannot hold`, `hidden path` being the keyword of a `hidden-path`, found with the host paths |
| a `hidden-path` leads to `/` | `FILE: hidden path PATH leads to /`, `PATH` as the line writes it, found with the host paths |

[Where each is found](#errors-and-exit-status), and by what, is with the errors.

### The paths of a request

Six directories are of a request: the workspace, and those of the lines `store`, `index`,
`passes`, `scratch` and `work`. **The command removes what it finds at `WORK/run` and at
`WORK/out`, and creates the index of passes**: before it does either, it shows that none of
that can be in a directory which is another's, and that nothing which the configuration
names can be removed with them. This, like the rest of what the rules show, holds under
[what a request relies on](#what-a-request-relies-on).

| # | Rule | Text of the `config` error |
|---|---|---|
| 1 | None of the five lines leads to `/`: `store`, `index`, `passes`, `scratch`, `work`, in that order. | `FILE: KEYWORD PATH leads to /` |
| 2 | None of the five is the workspace or lies inside it, in the same order: a workspace is a checkout, and what a host keeps is no part of it. | `FILE: KEYWORD PATH is inside the workspace DIR` |
| 3 | **`work` is apart from the workspace and from each of the four others**: neither is the other, and neither lies inside the other. In the order `store`, `index`, `passes`, `scratch`, then the workspace; for each, `work` inside it first. | `FILE: work PATH is inside KEYWORD DIR`; `FILE: KEYWORD PATH is inside work DIR`; `FILE: the workspace DIR is inside work DIR` |
| 4 | `passes` is apart from `store`, `index` and `scratch` in the same way, in that order, and the workspace does not lie inside it. | `FILE: passes PATH is inside KEYWORD DIR`; `FILE: KEYWORD PATH is inside passes DIR`; `FILE: the workspace DIR is inside passes DIR` |
| 5 | **Nothing that the configuration names to be read or run lies inside `work`**: the configuration itself, then the files of `build-config` and `package-config`, then the executables of `hlab-build` and `hlab-package`. | `FILE is inside work DIR`; `FILE: KEYWORD PATH is inside work DIR` |
| 6 | <a id="a-configuration-hides-its-own-files"></a>**A configuration hides its own files.** Each of these is covered by a line `hidden-path`, which names it or a directory above it: the configuration itself; the files of `build-config` and of `package-config`; the directory of the executable of `hlab-build`, then that of `hlab-package`. In that order. | `FILE is not hidden: no hidden-path line covers it`; `FILE: KEYWORD PATH is not hidden: no hidden-path line covers it` |

- The rules are looked at in their order, and the first fault is the error: status 2. Both
  paths of a text are as they were given, the workspace as `getcwd` gave it. "Inside" counts
  the directory itself: two lines that lead to one directory are refused by the first text of
  their rule.
- <a id="when-the-paths-are-checked"></a>**The six rules are checked three times, and the
  third is the one that a removal rests on**:

  | When | By | For |
  |---|---|---|
  | once the configuration is read, before the request begins | the command | a fault of the file is reported with nothing locked, created or written |
  | before the lock is taken | the request, `Test_request.run`, whoever calls it | the same, for another caller |
  | **once the lock is held, on the path that `work` resolved to then, before anything is removed or created** | the request | a wait for the lock may be long, and a link may have turned since |

- <a id="how-a-path-is-resolved"></a>**How a path of a line is resolved, for the rules and
  for whoever writes there**: its symbolic links are followed in the longest part of it that
  exists; the rest follows as it is written, a `..` taking away the component before it.
  **A component that is a link which leads nowhere is refused**, the last or another, `FILE: KEYWORD PATH is
  a link that leads nowhere`, a `config` error found with rule 1: the engine would follow it
  and the index of passes would not, so no one place is the line's. No path is compared as
  it was given.
  - **The command writes where the rules looked**: the index of passes is opened, and made,
    at the path that `passes` resolved to, and the work directory is the path that `work`
    resolved to under the lock. Part of what is written there goes [by
    pathname](#what-a-request-relies-on).
  - `store`, `index` and `scratch` are given to `hlab-build` and to `hlab-package` as the
    lines write them: with no link that leads nowhere, the engine resolves them to where the
    rules looked. The constraints between them are the two programs', which report them when
    they are run.
- <a id="a-name-in-the-work-directory"></a>**What is removed in `work` takes a name away as well
  as a file.** For rule 5, and for a line that rule 3 asks to be outside `work`, a path that
  goes through a symbolic link which lies inside `work` is inside `work`, wherever it leads: a
  link kept in `WORK/out` would be gone when the line is used. Rule 4 treats a link kept in
  `passes` the same way, for the three lines that it asks to be outside it. **A limit**: a
  directory in `work` that a path enters and leaves again by `..` is not seen, although
  removing it breaks the path.
- **The things of rule 5 are looked at one at a time**, in the order of the rule, and rule 6 comes
  once every one is outside `work`. A `hidden-path` that cannot be resolved covers nothing for
  rule 6; what is wrong with it is told with [the host
  paths](../../test-engine/docs/planning.md#the-host-paths), in its turn.
- A path that cannot be resolved for another reason than a part that does not exist is
  `error system PATH: ` and the system's message, with status 1.
- Paths are compared by their components. An empty one, from `//` or from a final `/`, counts
  for nothing.
- **Rule 6 is why nothing rests on a line that was forgotten** (TEST-ADR-0001, "Host paths"):
  what is tested sees the host read-only but [the host
  paths](../../test-engine/docs/planning.md#the-host-paths), and the command hides, of what
  the file states, the directories of a request and what a `hidden-path` line names, nothing
  more. A configuration that would leave its own files, or the commands that it runs, in
  sight is refused instead of being completed: **nothing is hidden that the file does not
  state**.
  - "Covers" is on resolved paths: the path of a line `hidden-path`, with its links followed,
    is the thing or a directory that holds it. For an executable it is its directory that is
    covered, since a command is one file of a distribution whose other files lie beside it.
  - A `hidden-path` that leads nowhere covers nothing.
  - <a id="what-was-verified-stays-so"></a>**What was verified is what is hidden from the runs.**
    The file that `--config` names must still be the one that was read, by its device and its
    number, when the rule is looked at: otherwise `FILE changed since it was read`. Once planning
    has ended, before the first run, each of the five that was there when the rules looked must
    still lead to the same file, one that was not must still be absent [where it led
    then](#what-a-request-relies-on), and each must be covered by the very list of [host
    paths](../../test-engine/docs/planning.md#the-host-paths)
    that the runs are given: otherwise `FILE changed since it was checked`, `FILE: KEYWORD PATH
    changed since it was checked`, or the text of rule 6. Each is a `config` error, and the
    list is never made longer. **A limit**: another name of one of those files, a hard link or a
    mount, is seen where it is, unless a line covers it.
  - **It asks nothing of a toolchain root, of the directory of an `environment PATH`, or of a
    project that `language-library` or `namespace-project` names**: a build inside an
    environment needs the first two seen, and the third reaches a run by its closure, in its
    key.

### The work directory

**It is the test command's alone.** The command holds its lock for the whole request and makes
there:

| Entry | Is |
|---|---|
| `WORK/run` | The [run directory](../../test-engine/docs/runs.md#the-run-directory) of the run that is being made. |
| `WORK/requests` | The reports of the engine, and the file through which a copy is read. |
| `WORK/package` | The private directories of `hlab-package`. |
| `WORK/out` | [The output](#the-output-directory) of the request. |
| `WORK/trace` | The execution trace that the build engine appends to, given to `hlab-build` and to `hlab-package` as their `--trace`. |

- **The output and the trace are those of the last request that took the directory.** A
  request removes `WORK/out`, with what it holds, and `WORK/trace`, and creates `WORK/out`
  empty: nothing of an earlier request is mixed with its own. They are left when the request
  ends, however it ends. `WORK/trace` is there only if a program wrote it.
- A request **removes whatever directory is at `WORK/run`**, as the run directory that a
  killed command left, and whatever is at `WORK/out`. On the wrong directory that is a loss.
  So a request does three things in this order, and **removes nothing before the third**:

  | # | Step | A fault |
  |---|---|---|
  | 1 | **Look**, with nothing locked: [the six rules](#the-paths-of-a-request); then what the work directory holds. | a `config` error; nothing was locked |
  | 2 | **Take the lock**, `Test_work.acquire`, which waits while another command holds it. **Look again**, on the path that the work directory resolved to: the six rules, then what it holds. The look is [the request's check, which `acquire` makes once the lock is held and before it removes anything](../../test-engine/docs/runs.md#the-callers-check). | a `config` error; the lock is released, and **`run`, `out` and `trace` are as they were found**: no removal is tried, when the request ends either |
  | 3 | **Clear**: `acquire` removes the run directory that a killed command left, and looks a third time when it had to wait for a supervisor; then the request removes `WORK/out` and `WORK/trace`. **`run`, `out`, `trace` and `requests` are removed from the open directory that is locked**, and not by their path. The path of `WORK` is looked at again before some later uses of it, `error work WORK changed while its lock was held` when it no longer leads there; [what those looks leave](#what-a-request-relies-on). | the text of [a removal](../../test-engine/docs/runs.md#removal), code `work`, or `error system` |

  What the work directory may hold is the five entries of the table: another, the first in
  bytewise order, is `FILE: work PATH holds NAME, which the test command did not make`.
- For what it holds, a failure to read the directory is `error system PATH: ` and the
  system's message, and a work directory that does not exist is left to the lock to refuse.
  **A `work` that is no directory, a regular file for one, is that failure**:
  `error system PATH: Not a directory`, with status 1, `PATH` as given.
- Nothing is locked for the first look: another command may hold the directory, and what it
  makes there has one of the five names.
- A work directory is therefore a directory made for the purpose, empty the first time.
- **What the removals may reach is shown apart from everything else by rules 3 and 5, under
  the lock**: no directory of a host, no workspace, and nothing that the configuration names
  is `WORK`, lies in it, or, for a directory, holds it, [but for the limit
  stated](#a-name-in-the-work-directory).

#### What a request relies on

**The work directory, its entries and the paths that the configuration names belong to the
request while it runs.** The command checks them when it takes the lock, again after it waited,
and before it first removes or hands them over. **A change that another process makes between
such a check and a later use is not seen.** It leaves this:

- A run directory of a killed command that is moved out of `WORK` while the request waits for
  its supervisor is still emptied, where it is then: the look after the wait is at `WORK`, not
  at `run`. `run` may also have been given mode `0700` when that look refuses.
- The file through which a copy is read, `WORK/requests/workspace-file`, is truncated, written
  and removed by its pathname. The output of a run, its directories and its files, is written
  by pathname too, and a directory that is already there above that of a run is used as it is.
- A file of rule 5 that did not exist when the rules looked is looked for again only where it
  led then: one that a change makes reachable elsewhere may be read while no hidden path
  covers it.
- The paths under `WORK` that are given to `hlab-build` and `hlab-package` are not checked at
  each start. The path of `WORK` is looked at before the first run of the engine, before the
  first `candidate`, and before each run is materialized, not before a further start of the
  engine or before each `install`. `WORK/package` is looked at before the first `candidate`
  only, and `WORK/trace` and `WORK/requests` are not looked at again.

#### Two commands at once

| Two commands may share | Because |
|---|---|
| the store | the store's own guarantee (CONTENT-ADDRESSED-STORE-ADR-0002) |
| the action index and the scratch | the engine's: an action takes the scratch for its execution alone (BUILD-ADR-0003) |
| the index of passes | nothing in it is locked, and every change is one `rename` ([reuse](../../test-engine/docs/reuse.md#the-index-of-passes)) |
| the configuration file, and the workspace | they are only read |

**They never share a work directory at once.** A second command on a work directory that is
held [waits](../../test-engine/docs/runs.md#the-work-directory) for the first to end: it does
not fail and it is not told. It then removes the output of the first.

- **Whoever reads `WORK/out` owns the work directory until then**: a person, or an agent, that
  shares one with another has no claim on what it holds.
- **Two workspaces tested at once are two configuration files that differ by their line
  `work`**, and by nothing else when both are kept where [each hides the
  other](host.md#every-configuration-hides-the-configurations). A run of the one is a hit of the other when it takes in the
  same bytes and its pass is there: a key holds no path of a request. Two requests that miss
  the same pass at once both make the run.

## A request

1. Read the command line; find [the workspace](#the-workspace); read the configuration; check
   [the paths](#the-paths-of-a-request).
2. [Look](#the-work-directory) at the paths and at what the work directory holds; take the
   lock, `Test_work.acquire`, which waits while another command holds it.
   **`WORK` is from here on the path that the work directory resolved to**: it is that path
   which planning uses and gives to `hlab-package`. Look again, on that path, before `acquire`
   removes the run directory that a killed command left: a fault ends
   the request with the lock released and nothing removed.
3. Remove `WORK/out` and
   `WORK/trace`; create `WORK/out`.
4. [Plan](../../test-engine/docs/planning.md#sequence): every scenario asked, down to each of
   its runs, with its key when its pass is kept. A refusal ends the request here: **nothing of
   a test was started**. Write [the line `planned N`](#the-line-planned).
5. Open the store; open the index of passes, **when a run asked is of a scenario
   `:with-workspace`**; resolve the [host
   paths](../../test-engine/docs/planning.md#the-host-paths). Planning has opened the store
   before, and closed it, when a scenario asked places [a copy of the
   workspace](../../test-engine/docs/planning.md#what-the-request-gives).
6. Make each [run](#a-run), in order: the scenarios in bytewise order of their labels, the tests
   of a scenario in the order in which it holds them. Runs are never made at once.
7. Release the work directory.

- **Step 1 is the command's; steps 2 to 7 are the request's** (`Test_request.run`), which
  writes every line and every diagnostic of theirs and gives the exit status. What needs the
  lock, planning or the resolved paths is refused by the request, with the status of its code:
  a capability that is not stated at step 4, the host paths at step 5.
- **A request whose every run is of a scenario `:by-name` neither opens nor creates the index
  of passes**: a `passes` at which nothing is stays so. A request that has a run of each kind
  opens it for the others.
- **Step 3 removes as [`WORK/requests` is
  removed](../../test-engine/docs/planning.md#asking-the-build-engine)**: no symbolic link is
  followed and every directory is read to its end. `WORK/trace` is removed by its name,
  whatever it is but a directory. A failure of step 3, an entry `out` that is no directory or
  an entry `trace` that is one included, is `error system PATH: ` and the system's message.
  `WORK/out` is created with one `mkdir`.
- **A request without a label** asks for the scenarios `:asked :with-workspace` of every test
  file of the workspace, and prints [one line for each scenario that it leaves
  out](#standard-output-and-standard-error). One that finds no scenario to ask is refused:
  `error test the workspace holds no scenario that is asked with the workspace`, with status 1.
  A request passes on what it ran, never on nothing.
- A request goes on after a run that did not pass: every run asked is made or looked up.
- A failure of the command itself, at any step, ends the request: a store that cannot be
  opened, an object that is missing or corrupt, an index of passes that cannot be written, a
  directory that cannot be created or removed. The run directory, if one exists, is removed and
  the work directory released first; when that fails too, its diagnostic follows.
- **A run directory that cannot be removed ends the request**, code `work`: after a run, or
  in a `Test_work.prepare` that failed part way and could not remove what it had made.
- **A request that ends at step 2 removes nothing**: the lock is released, and what was at
  `WORK/run`, `WORK/out` and `WORK/trace` is as it was found. The three bullets that follow
  are of a request that passed step 2.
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
- The command never opens the engine's index or its scratch directory, and reads nothing of
  the trace.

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

`OUT` is `WORK/out`.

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
by-name LABEL
(the lines of hlab-build and of hlab-package, as they write them)
(an empty line)
planned N
VERB LABEL TEST KEY
unavailable LABEL TEST KEY CAPABILITY
```

- <a id="the-scenarios-left-out"></a>**`by-name LABEL`, for a request without a label only**:
  one line for each scenario of the workspace that is `:asked :by-name`, in bytewise order of
  the labels, written once every test file is evaluated and before the engine is run. Such a
  scenario is not asked; the line says that it exists and was left out. A request with labels
  writes none.
- <a id="the-line-planned"></a>**An empty line, then `planned N`, once, when planning has
  ended without a refusal**: the command writes one line feed, then `planned N` and a line
  feed, `N` being the number of runs that it is about to make or look up, in decimal.
  - **The line feed is the separator**: the two programs write on the standard output of the
    command while it plans, and not after, and one of them may have left a last line without
    its end. The line feed ends that line; otherwise it makes an empty line. `planned N` is
    therefore always a whole line, and **every byte after it is the command's own**: lines
    of runs.
  - **`N` is the number expected, not a promise**: a request that goes to its end writes `N`
    lines of runs. One that ends before, on a failure of the command at step 5 or in a run,
    a store that cannot be opened, a host path that leads to `/`, a materialization that
    fails, writes fewer, none included, and its diagnostic on standard error says why. A
    reader that counts fewer than `N` has a request that failed, with status 1 or 2.
  - A request that planning refuses writes no such line, and no line of a run.
  - **A reader takes the first line that is `planned`, a space and decimal digits, after an
    empty line or after a line that a program left without its end.** Neither program writes
    that line; a reader that needs more than that reads the status of the command.
- One line for each run, written when the run is done, in the order of the runs. `VERB` is
  `hit`, `pass`, `failure`, `infrastructure-error` or `timeout`.
- **`KEY` is the 64 hexadecimal digits of the key of the run, or the word `by-name`** for a
  run of a scenario `:by-name`, which has no key. Such a run is never a `hit`.
- The fields are separated by one space. A label and a key hold none; a test name that holds a
  space, a line feed or a backslash is written with `\ `, `\n` and `\\` for them.
- Every line that the command writes, on either stream, ends with a line feed.
- **The lines of the two programs are theirs, and one may have the form of a run**: the engine
  writes `hit LABEL ACTION KEY` for an action that it reuses, and nothing stops a target and
  an action from having the names of a scenario and a test. **A reader tells them by their
  place**, before the line `planned`, and by nothing in them.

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

**The same inputs include the same `scratch`, by the path that it resolves to.** The engine
[keys the scratch root](../../build-engine/docs/formats.md#action) of its actions, because
what an action writes may hold it: with another scratch directory it executes them again.

- **An artifact whose bytes do not hold that path has the same reference**, and a run that
  names such artifacts alone is a hit all the same: the key of a run holds references and
  no path. A scenario that names the runner alone is one.
- **An artifact of Rust holds it**: the debug information of an executable, and of the
  library that it links, has the path of the directory of its action,
  `SCRATCH/action/work`. `content-addressed-store-testkit:tool` is one: with another
  scratch directory its reference changes, and every run that names it is made again, with
  a new key. The test command is right to make it: the bytes differ. That an output of
  Rust depends on where it was built is a finding for the build product, which the owner
  put to later on 2026-12-27. A host keeps one scratch directory.

Each row is of one change, **with every other input of every run as it was**: a file that a
row says changes nothing is also a file of a copy that names its project or its layer, and
the runs of that copy are then made again by the row of the copy.

The table is of the runs of scenarios `:with-workspace` whose passes are still there; a run of
a scenario `:by-name` that is named is made each time, whatever changed.

| Change between two requests | Runs that are made again |
|---|---|
| none | none of a scenario `:with-workspace`; every run of a scenario `:by-name` that is named |
| a comment in a test file, or anything that leaves the values of its scenarios equal | none for that; the runs of the scenarios whose copy holds the test file, by its project or its layer |
| a namespace that a scenario's import closure holds: a helper, `test.scenario`, `sexp-lang.core` | the runs of the scenarios whose closure holds it, and no other |
| a field of a scenario, but `:asked` | the runs of that scenario |
| `:asked` of a scenario, from `:by-name` to `:with-workspace` | its runs, once: no pass of it was kept while it was by name. A pass that was kept for the same key before, and is still in the index, is a hit |
| a source of an artifact that a scenario places, or of a package of its candidate, that changes its bytes | the runs of the scenarios that place it |
| a source that leaves every artifact as it was, in a project that no copy names | none |
| a file of a project, of an entry of the root or of a fixture that [a copy names](../../test-engine/docs/planning.md#what-the-request-gives): a source, a native test, a document, a file that Git ignores | the runs of the scenarios whose copy names it, and no other; a comment in a source is enough, even when every artifact keeps its bytes |
| the code of the store | nearly every run: the engine, the package manager and the store's test tool link the store, and nearly every scenario places one of them. A change that leaves the engine with the same bytes may still change the tool |
| a file of the workspace that no copy names, no closure holds and no artifact is built from: a document of the root | none |
| a byte of the build configuration | the runs that are [given it](../../test-engine/docs/planning.md#what-the-request-gives); and no other when no copy holds the file and the change leaves every artifact and every package node with its reference, as a limit of the evaluation does |
| the runner rebuilt to other bytes | every run |
| the work directory, a hidden path, a capability stated present again, the configuration file at another path, another workspace with the same bytes | none |
| the installed `hlab-test`, `hlab-build` or `hlab-package`, whose artifacts and whose runs are the same bytes | none: [they are in no key](../../test-engine/docs/reuse.md#what-a-key-holds-and-what-it-does-not) |
| what a toolchain root holds | none: [a run from nothing](#a-run-from-nothing) follows such a change |
| an entry of the index of passes removed, or one of its blobs | that run |
| a run that did not pass | that run |

### A run from nothing

An act for a doubt, not the routine (HOMELAB-ADR-0011): the same command, with a
configuration whose `passes`, `store` and `index` name directories that are new, the store
[created](../../build-cli/docs/cli.md#store-creation) empty. Nothing else is special about
it. It is for:

- a doubt about a key: a pass that should not be one;
- a change of the host that no key holds: a kernel, a base utility, what a toolchain root
  holds;
- a new `hlab-test`, `hlab-build` or `hlab-package` whose correction changes verdicts;
- the evidence of a milestone, on its reference revision, in a clean worktree.

## Errors and exit status

A failure is written to standard error as `error CODE TEXT`, on one line: a line feed in the
text is written as the two characters `\n`. A diagnostic of an evaluation has more lines
([diagnostics](../../test-engine/docs/test-files.md#diagnostics)).

| Exit status | When |
|---|---|
| `0` | Every run asked is a hit or a pass, and one run at least was asked. |
| `1` | A run is of another class or unavailable; planning was refused; or the command failed. |
| `2` | A `usage` or `config` error, whoever finds it: the command, before the request, or the request. |

| Code | When |
|---|---|
| `usage` | The command line, or the working directory. |
| `config` | The configuration, and what its lines name. |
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
| an option other than `--config`, or `--config` given twice | `unknown or duplicate option --NAME` |
| `--config` without a value, or whose value starts with `--` | `missing value for --config` |
| no `--config` | `missing --config` |
| a value of `--config` that is not absolute or holds NUL | `expected absolute path for --config` |
| an argument that is not a label | `unexpected argument VALUE` |
| a working directory that is `/` | `the working directory is /, which is no workspace` |
| a working directory that holds no layer | `the working directory DIR is no workspace: it holds no layer` |

**Where each error of the command line and of the configuration is found**, in this order;
the first ends the command:

| # | Found | Errors | By |
|---|---|---|---|
| 1 | as the arguments are read, left to right; a missing `--config` once every argument is read | `usage`, the first six rows above | the command |
| 2 | once the command line is read | `usage`: the working directory, `/` before a layer is looked for | the command |
| 3 | as the file is read; then, once every line is read, what is missing, in the order of [the table](#configuration) | `config`: the file, a line, a missing line | the command |
| 4 | once the configuration is read | `config`: [the paths](#the-paths-of-a-request), rules 1 to 6 | the command |
| 5 | before the lock, and again once it is held | `config`: the paths, rules 1 to 6; then what the work directory holds | the request |
| 6 | while the request is planned | `config`: a capability that is not stated | the request |
| 7 | when the host paths are resolved, before the first run | `config`: a `hidden-path` that leads to `/`; then [what was verified and is so no more](#what-was-verified-stays-so); then a path that their file cannot hold; then the host paths that do not fit it | the request |

**An option that is refused, a directory that is no workspace and a line that is missing each
end the command with nothing read further, nothing created and nothing started.**

- **A host path that leads to `/` is refused at row 7**: nothing hides the root, and a request
  that names it would run what is tested with the host in full view. The paths are resolved
  and looked at in the order of [their
  table](../../test-engine/docs/planning.md#the-host-paths), each in its turn, and the first
  at fault is reported whichever its fault is: one that leads to `/`, or one that cannot be
  resolved (`error system PATH: ` and the system's message). **For a line of the five that
  came to lead to `/` since row 5, the text is that of rule 1**, `FILE: KEYWORD PATH leads to
  /`; for a `hidden-path`, `FILE: hidden path PATH leads to /`, `PATH` as the line writes it.
  The workspace cannot: `/` is no workspace.

## Checks

What the tests of the command show, with the real `hlab-build` and `hlab-package`. Each line
names what it serves: a criterion of the milestone M0017 (`M0017 n`), a criterion of M0007
that still holds (`M0007 n`) or a line of the Verification of TEST-ADR-0001 (`ADR-1`) or
TEST-ADR-0002 (`ADR-2`). The scenarios are those of
[`build-systemtest`](../../build-systemtest/README.md) and of the [fixture workspaces of the
suite](verification.md).

- each `usage` and `config` error, with its text and status 2: an option other than
  `--config`; a working directory that holds no layer; each of the nine
  lines missing in turn; each of the six rules of the paths, in both directions where a rule
  has two, on a path that exists, on one that is yet to be made and through a link; a last
  component that is a link which leads nowhere; nothing is created
  (`M0017 2`, `ADR-1` "Omit a line of the configuration");
- **a configuration that does not hide its own files is refused, for each of the five things
  in turn**: the file itself, the two files, the directory of each executable, each with its
  text and status 2; a line that names the
  directory of an executable, a line that names a directory above a thing and a line that
  reaches one through a link each cover it; a line that leads nowhere does not. With every one
  covered, a probe inside an
  environment finds each of them empty (`ADR-1` "finds the host paths empty");
- a request without a label asks every scenario `:with-workspace` and no other, prints one
  line `by-name` for each other scenario, and is refused in a workspace that has none to ask
  (`M0017 1`, `M0017 7`, `ADR-2` "A request without a label");
- a scenario `:by-name`, named twice, runs twice, its lines have `by-name` where a key is, and
  the index of passes holds what it held and the store no file that the runs wrote; a request whose every run is by name leaves a `passes` at which nothing is as it was (`M0017 8`, `ADR-2` "named twice");
- `WORK/out` of a request holds no file that the request before left, and `WORK/trace` none of
  its bytes; an index of the engine placed at `WORK/out/index`, and a configuration file under
  `WORK/out`, are refused and not removed;
- **with a run directory and an output left by a killed command, and a link of the
  configuration turned while the request waits for the lock**: the second look refuses, the
  lock is released, and `run`, `out` and `trace` hold what they held, byte for byte; a work
  directory that is replaced before the removal: neither the one nor the other is emptied;
- the line `planned N` is a whole line after an engine that ended its last line and after a
  stand-in that did not; it comes after every byte of the two programs and before the lines
  of the runs, which are `N` for a request that goes to its end and fewer, with its
  diagnostic and its status, for one that a failure of step 5 or of a materialization ends;
  a second command on a held work directory waits;
- `installed-evaluates` passes; a second request executes no action, starts no process of a
  test and prints `hit` (`M0017 1`, `M0007 2`);
- the steps of `ordered-steps` are in its report in the order in which they ran (`M0007 3`);
- each row of [what a second request does](#what-a-second-request-does): the runs that are made
  again are exactly those of the row, and no OCaml target is rebuilt for a change of a
  namespace (`M0017 4`, `M0017 6`, `M0017 12`, `ADR-1` "Change a line of a build
  configuration", `ADR-2` "Edit a helper");
- `fresh-environments` passes (`M0007 5`);
- with the capability of `process` stated absent and an empty index of passes: every run is
  `unavailable`, names the capability, starts nothing, makes no run directory, records nothing,
  and the request fails; stated present: the runs are made; not stated: a `config` error;
  stated absent after a pass: `hit` (`M0007 6`, `ADR-1` "State a required capability absent");
- the [known-bad corpus](verification.md#the-known-bad-corpus) gives its classes, read by a
  harness that links nothing of the product from the lines of the command, the statements and
  the reports (`M0007 7`, `ADR-1` "A known-bad corpus");
- a request whose planning is refused, a `defscenario` without `:asked` among the refusals,
  prints no line of a run, makes no run directory and starts no process of a test (`M0017 3`,
  `M0007 1`);
- the command killed during a run, then the same request: the run directory of the first is
  removed, the run is made and no process of the first is left (`M0007 9`, `ADR-1` "Kill the
  test command");
- the command opens no file of the engine's index and of its scratch directory, traced over a
  request that builds, runs, publishes and hits (`ADR-1` "reads the engine's index in no case");
- the output directory of a pass and of a later hit hold the same bytes; that of each other
  class holds what the run left;
- `distribution` passes, and fails on each fault of the shell case that [moved to
  it](../../build-systemtest/README.md#distribution) (`M0007 11`).
