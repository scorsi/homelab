# The cases of the package manager's command line

The scenarios that take the place of `system/package-cli/tests/acceptance/run.sh`. **The
script is one run from top to bottom**, in which checks can use what the checks before them
left: many share the candidate of the engine, built once. A scenario's test
starts from nothing, so the cut is by **what a check needs before it**, not by the order of
the script:

| Group | Needs | Checks of the script | Specified |
|---|---|---|---|
| 1 | no build: objects that the tool writes | the refusals of an installation; the vectors | here |
| 2 | no build of the engine: an engine that stands in | what `candidate` asks of the engine and how it takes its answers, with the private directory: `engine-handoff`, here. The package files, an output that fails, the configuration and the work directory: to come |
| 3 | the candidate of the engine, built in the environment, once for a test | the real candidate and its nodes; an installation from its closure; the installed engine; the vocabulary | to come |
| 4 | the tracer | the injection matrix, `install-faults` | to come |

The script keeps a check until its scenario [fails where the script
fails](../../build-systemtest/docs/cases.md#when-a-group-leaves-the-script), by the same
rule as the engine's cases. A check has no name in the script: a removal names the `pass`
lines that go.

**The three rules of every case hold here**, as [the engine's cases have
them](../../build-systemtest/docs/cases.md#three-rules):
no assertion counts or looks for a marker in a text that holds a path, a key or a digest,
and a new scenario is run once under a directory whose name holds its markers; every judge
has a control; a row fails in its own words.

## What a case is given

One environment, `case`, the same for every scenario of groups 1 and 2.

| At | Content | From |
|---|---|---|
| `packager/` | the command under test, as it is built: `packager/hlab-package` | the target `package-cli:hlab-package` |
| `tool/` | [the tool](../../package-testkit/README.md): `tool/tool` | `package-testkit:tool` |
| `box/` | [the box](../../test-testkit/docs/box.md): `box/box` | `test-testkit:box` |
| `tracer/` | [the tracer](../../test-testkit/docs/tracer.md#in-an-environment): `tracer/tracer` | `test-testkit:tracer` |
| `store-tool/cas-test-tool` | the store's test tool | `content-addressed-store-testkit:tool` |
| `repo/` | the workspace of the request | `:request :workspace` |

Groups 3 and 4 add the engine and the build configuration of the request, as [the engine's
cases](../../build-systemtest/docs/cases.md#what-a-case-is-given) have them.

## The support namespace

`tests/modules/cases.sexp`, the namespace `package.cases`. It has one owner. Where a
definition is the same thing as one of `build.cases`, it has the same name and the same
contract: a namespace of tests is private to its project, so it is written again, not
shared. `e` is a started environment; `ROOT` is its root.

| Definition | Gives, or does |
|---|---|
| `(root e)`, `(box e arguments)`, `(listing e paths)` | As in [`build.cases`](../../build-systemtest/docs/cases.md#the-support-namespace). |
| `(keep-tree e path)`, `(kept? e path)` | As there: a tree copied, then compared with what it has become. |
| `(relative case path)`, `operation-timeout-ms` | As there: a path from the root, for `read-file`; and the time of a command that builds nothing. |
| `(traced e case tag arguments timeout)` | A program under the tracer, with `--output ROOT/NAME/TAG.trace` and the calls of [the judge of writes](#the-judge-of-writes), which are the same for every trace of these cases: `{:run RESULT :lines LINES}`. **It fails for a trace that is not whole**: one without its first line, `tracer 1`, or without the `end` of the root. A trace that was cut does not pass for a command that wrote nothing. |
| `(start-case e name)` | Creates `ROOT/NAME/` with `destination/`, and gives the case: a map of the absolute paths `:dir`, `:store`, `:destination`. No store is created. |
| `(create-store e case)` | `cas-test-tool create STORE 1 b3 none`. |
| `(store-tool e arguments)` | The result of the test tool with these arguments, which must have exited with status 0. |
| `(tool e arguments)` | The result of `tool/tool` with `ROOT/store-tool/cas-test-tool` and these arguments after its verb, which must have exited with status 0. |
| `(import e case directory)` | The reference of the tree of a directory, put in the store of the case: `cas-test-tool import`. |
| `(object-path case ref)` | The path of an object in the store of the case, from its reference: `STORE/objects/KIND/HH/b3:HEX`. |
| `(packager e arguments timeout)` | The result of `packager/hlab-package` with these arguments, an empty environment and no input. It asserts nothing. |
| `(traced-packager e case tag arguments timeout)` | The same under the tracer, with `--output ROOT/NAME/TAG.trace` and the calls of [the judge of writes](#the-judge-of-writes); it gives `{:run RESULT :calls CALLS}`, `CALLS` being the calls that the judge counts, each as `[NAME LINE]`, the line of its entry. The lines of the trace are given too, as they are: a test pairs a call that failed with its `exit`. |
| `(counted lines)` | The judge itself, on the lines of a trace: the calls that it counts. A test gives it [lines written by hand](#install-refusals). |
| `(install-refused e case tag candidate traced)` | [An installation that is refused](#an-installation-that-is-refused), and its result. |

### The judge of writes

"Before it writes anything" is shown by the calls of the command and of everything that it
starts. The tracer records, with `--calls`: `creat`, `mkdir`, `mkdirat`, `mknod`, `mknodat`,
`link`, `linkat`, `symlink`, `symlinkat`, `rename`, `renameat`, `renameat2`, `unlink`,
`unlinkat`, `rmdir`, `truncate`, `chmod`, `fchmod`, `fchmodat`, `fchmodat2`, `open`, `openat`
and `openat2`, with [`--writing-opens`](../../test-testkit/docs/tracer.md#writing-opens): the
openings that only read are not in the trace, which is then small enough to be read back
whole, whatever the command read. A name of this list that the tracer's table lacks is
asked of the tracer's author, not left out.

- **A call of the first twenty counts, whatever it returned.**
- **The judge judges an opening itself, and does not rest on the tracer's choice**: the same
  rule is in both, and a trace made without the option is judged the same.
- **An opening counts when its flags ask to write, to create or to truncate**: one of
  `O_WRONLY`, `O_RDWR`, `O_CREAT`, `O_TRUNC`, `O_APPEND`, `O_TMPFILE`; for `openat2`, in the
  first of [its three numbers](../../test-testkit/docs/tracer.md#output), and when they are
  not given.
- **One opening is not counted**: `/dev/tty`, by `openat`, with `O_RDWR` and `O_NONBLOCK`
  and no other of the flags above. The shell of a launcher opens its terminal so when it
  starts; it creates and changes nothing.
- **The access mode 3 asks to write**: the two low bits of the flags are judged as a
  number, and 0 alone is a reading.
- A call that [is entered
  again](../../test-testkit/docs/tracer.md#a-call-that-the-kernel-starts-again) is counted
  once.

### An installation that is refused

`install --store STORE --candidate CANDIDATE --root DESTINATION/root`, with the store kept
before it. It asserts:

1. the status is 1 and standard output is empty;
2. `DESTINATION` is empty: no root, and no staging directory left;
3. the store is the same tree as before;
4. when `traced`: the judge of writes counts no call. **The refusal comes before the first
   write**, a staging directory that would be made and removed included.

## Group 1: what was not built

Objects that the tool writes, and no engine. `LABEL` is `build-cli:hlab-build`.

### `install-refusals`

`F` is a directory of the test, with one file, `hlab-build`, executable; `T` is its tree in
the store. Four tests.

**`judge`**: the judge of writes, on a command that is known. One start of the box under the
tracer does `write ROOT/NAME/control x`, `append ROOT/NAME/control y 1` and `mkdir
ROOT/NAME/control.d`; a second does that `mkdir` again: the verb leaves a directory that is
there and exits with 0, and its call of the system fails; a third does `rename` of
the first into the second, `mode 700` of it there, `remove` of the directory; another does
`list ROOT/NAME`.

| Shows | By |
|---|---|
| the judge sees each kind of write | the traces have, among the calls counted, an opening that creates `control`, the `mkdir`, a rename to `control.d/control`, a change of mode, and the removals |
| **an opening that writes without creating counts** | the opening of `append`, on a file that is there: the script's `>> /dev/null` |
| **a call that failed counts** | the second `mkdir`, whose `exit` has an error |
| it counts nothing for a command that only looks | the trace of `list` has no call counted. **Nothing is asserted of the terminal**: a host whose `/bin/sh` does not open it has no such opening, and the test passes there too |

**The control of the judge: lines written by hand.** A judge that passes over what it must
count is seen by no command that only looks; and no command of an environment opens a
terminal in another form than its shell's. So the test gives the judge itself, `counted` of
the support, which it may call, lines of a trace that no program wrote, in the tracer's form:

| Line, of a process of its own | The judge |
|---|---|
| `openat` of `/x` with `O_WRONLY`; `open` of `/x` with `O_RDWR` | counts each: a write that creates nothing |
| `openat` of `/dev/tty` with `O_WRONLY` | counts it: not the form of the shell |
| `openat` of `/dev/tty` with `O_RDWR`, `O_CREAT` and `O_NONBLOCK` | counts it: one flag more |
| `openat` of `/dev/tty2` with `O_RDWR` and `O_NONBLOCK`, which failed | counts it: another path |
| `unlinkat` of `/dev/tty`, which failed | counts it: another call |
| `openat` of `/dev/tty` with `O_RDWR` and `O_NONBLOCK`; `openat` of `/x` with `O_RDONLY` and `O_CLOEXEC` | counts neither: **the one form that is passed over, and a reading** |

- Six lines counted and two not: a judge that passed over every opening of the terminal
  counts four, and one that had no exemption counts seven. **The exemption is shown on a
  host whose `/bin/sh` opens no terminal too.**
- The lines are in the test, with the pid, the index and the fields that the tracer writes:
  a line that the support's reader of a trace does not take fails the test before the
  judge is asked.

**`invalid-node`**: for each problem, a new store, `T`, and `tool candidate` with that case;
the store verifies (`verify STORE check`); then an installation that is refused, traced.
`NODE` is the second line that the tool printed. For `beside`, the tree is that of a
directory with `bin/hlab-build`. **For `prefix`, the tree holds a second file, `build`,
executable**: without it the node would be refused for a command that is no file of its
tree, whatever the rule of the prefix did, and only the text of the line would tell.

| Problem | Standard error, one line |
|---|---|
| `version` | `error node NODE: unknown package format version 2` |
| `prefix` | `error node NODE: command build of a built package does not start with hlab-` |
| `beside` | `error node NODE: bin/hlab-build requires beside "runtime", and bin/runtime is not a file of the package` |
| `collision` | `error node packages build-cli:hlab-build and build-cli:other both provide hlab-build` |

**`entry-bound`**: a new store with the blob of a small file; `tool candidate
tree-entry-bound`; the store verifies. An installation that is refused, traced: standard
error is `error node NODE: the tree holds more than 1048576 entries`. **The count is judged
before anything is written**: the tree ends with a link, which a materialization would meet
last. The trace is that of the whole judge: the command opens some three thousand objects
to count, and none of those openings is recorded.

**`missing-or-corrupt`**: for each problem, a new store, `T`, and `tool candidate valid`,
which gives `CANDIDATE` and `PACKAGE`. An installation of it to another root succeeds first,
and its root is the same tree as `F`: the candidate is one that installs. Then one object of
the store is removed, or its sixth byte is changed, with [`patch` of the
box](../../test-testkit/docs/box.md#for-group-4-of-the-engines-cases-bytes-and-a-limit-of-data),
and the installation is refused.

| Problem | The object | Standard error: one line, `error CODE `, then anything, then | Traced |
|---|---|---|---|
| `blob` | the blob of `hlab-build`, removed | `store`; `missing REF at "hlab-build" of package LABEL` | no: the tree is read while the files are written, and what was written is removed |
| `tree` | `T`, removed | `store`; `missing T at "." of package LABEL` | yes |
| `node` | `PACKAGE`, removed | `store`; `missing PACKAGE as package LABEL of the candidate` | yes |
| `corrupt` | `PACKAGE`, changed | `store-corrupt`; `corrupt PACKAGE as package LABEL of the candidate` | yes |
| `corrupt-tree` | `T`, changed | `store-corrupt`; `corrupt T at "." of package LABEL` | yes |

- The script made these five on the closure of the engine's own candidate. The contract is
  the same on a package of one file, and the test builds nothing.


### `vectors`

One test. `tool vectors` writes the two files in a directory of the test; each is read back
and is, byte for byte, the file of the same name under
`repo/system/package-manager/tests/vectors/`. The first has 15 lines and the second 53.

### `tool`

The checks of [the tool](../../package-testkit/README.md#checks): three tests, `node`,
`candidate` and `wrong-command-lines`, on the objects that `candidate` writes and on the
fixtures of `fixtures/tool/`, nodes written by hand, one for each refusal of `node`. It is
the tool's own test, as the scenario `inspector` of `build-systemtest` is the inspector's.

## Group 2: an engine that stands in

No engine is built: `--hlab-build` names [the tool as an
engine](../../package-testkit/README.md#an-engine-that-stands-in), whose plan the test
writes. The workspace is `repo/`, whose package files are evaluated as they are, unless the
test says otherwise.

`package.cases` gains, by its owner:

| Definition | Gives, or does |
|---|---|
| `(stand-in-engine e case lines)` | Makes `DIR/engine/`, with the launcher of the tool as `hlab-build`, its four other files and the plan of these lines; called again, it writes the plan again. It gives the path of `hlab-build`. |
| `(write-configs e case)` | Writes the configuration of the package manager, with its three limits and `language-library foundation/sexp-lang`, and a file that stands for a build configuration: the stand-in does not read it. |
| `(candidate-arguments case engine revision work labels)` | The arguments of `candidate`, after `packager/hlab-package`: the two configurations, `--workspace ROOT/repo`, the revision, `--platform x86_64-unknown-linux-gnu`, `--hlab-build`, the store, the index, the scratch and the trace of the case, `--work`, and the labels. |

`LABEL` is `build-cli:hlab-build`, the package of the repository. `start-case` creates, for
this group, an empty `private/` beside `destination/`, and the case has `:private`, with
`:index`, `:scratch` and `:trace`, the paths that a command of the case is given.

### `engine-handoff`

Five tests. Each creates a store.

**`protocol`**: `repo/system/build-cli/package.sexp` is replaced by one package,
`hlab-build`, that builds `second` and `hlab-build`, each flat. The plan is `record
DIR/seen`, `say-output engine probe stdout`, `say-error engine probe stderr`, `exit 9`. The
command is started with an input of one line and one variable in its environment, and asked
for `LABEL` twice.

| Shows | By |
|---|---|
| **what the engine is given** | the lines of `DIR/seen`: `artifacts`; the build configuration, after `--config`, the one configuration that an engine is given; the workspace, the store, the index, the scratch and the trace of the command, each after its option, in that order; `--consumer build-cli`; `--emit` and a path `PRIVATE/hlab-package.XXXXXX/build-cli.report`, six characters for the `X`; then the labels `build-cli:hlab-build` and `build-cli:second`: sorted, each once |
| **it is given an empty environment, and no input** | `input 0`; and the names of the `environment` lines of `DIR/seen` are those of `DIR/baseline`, no more: the caller's variable is not among them, nor one that the command would make up, `LC_ALL` or a `PATH` of its own. **`DIR/baseline` is the control**: the stand-in started by the test itself, as `hlab-build artifacts`, with an empty environment and the plan `record DIR/baseline`, `exit 0`. It has what the shell of the launcher adds on this host, `PWD` and `SHLVL` here, and the test names none of them |
| the directory of the report is the command's own | `report-directory 700` |
| the streams of the engine are those of the command | standard output is `engine probe stdout`; standard error is `engine probe stderr`, then `error build hlab-build artifacts for project build-cli exited with status 9`; status 1 |
| nothing is left | `PRIVATE` is empty; the store is the same tree |

**`private-mode`**: the same plan, the command started by the box after `mask 777`. The same
two lines of standard error, and `report-directory 700`: **the mode of the private directory
does not come from the mask of the caller**.

**`replaced-directory`**, for an engine that exits with 0 and for one that exits with 9: the
plan is `replace-private DIR/aside`, `report empty-outputs`, `exit` and the status; the work
directory is one that the case makes for it, and the revision names the case. **The package
file of `repo/system/build-cli` is replaced, as in `protocol`**, by one package without
command: the one of the repository asks for the command `hlab-build`, which a report without
artifact cannot give.

| Shows | By |
|---|---|
| the command empties what it created and leaves what took its name | `DIR/aside` is empty; the work directory holds one `hlab-package.XXXXXX`, with `sentinel`, whose content is `foreign`, and the report |
| it says so | status 1; standard output is empty; standard error is `error system cannot remove DIRECTORY: it is no longer the directory that was created`, after `error build hlab-build artifacts for project build-cli exited with status 9` when the engine failed |
| the candidate is in the store when the engine succeeded, and nothing is when it failed | the store has changed, or is the same tree |
| preparing it again finds everything | with the plan `report empty-outputs`, `exit 0` and the revision of the first: status 0, and the store is the same tree |

**`wrong-report`**: for each problem, the plan is `report` of that case and `exit 0`, or
`signal SIGTERM` and `exit 0` for the last: a plan ends with `exit`, which is not reached.
The package file is that of `protocol`.

| Problem | Standard error, one line |
|---|---|
| `consumer` | `error build artifact report for project build-cli: consumer is other` |
| `different-labels`, `more-labels` | `error build artifact report for project build-cli: targets differ from those asked` |
| `no-target` | `error build artifact report for project build-cli: no target` |
| the signal | `error build hlab-build artifacts for project build-cli was killed by signal 15` |

Each: status 1; standard output is empty; the store is the same tree; `PRIVATE` is empty;
**the trace of the case is not there**: the stand-in writes none, and the command has none
of its own to write.

**`absent-work`**: the package file is one package without build and without command, so
that no engine is needed; the plan is `record DIR/seen`, `exit 0`; `--work` is
`DIR/absent-work`, where nothing is.

| Shows | By |
|---|---|
| **a private directory is required, also when no engine runs** | status 1 |
| the failure is the system's, with its reason | standard error is one line, which starts with `error system ` and ends with `: No such file or directory` |
| nothing was started, and nothing written | standard output is empty; `DIR/seen` is not there; the trace of the case is not there; `DIR/absent-work` is not there; the store is the same tree |

**What of the group is not specified yet**: the three checks of package files (a target that
is not exported, `defpackage` at the place of its call, its own mark); the order of the
references of a package; an installation of empty packages; a standard output that is full
or closed, for which the box has `start-full` and `start-closed`; each line of the
configuration; the work directory against the four protected directories.

## Removed shell checks

| Checks | Verified revision | Both | Shell alone | Scenario alone | Neither | Shell `PASS` lines removed |
|---|---|---:|---:|---|---:|---:|
| [Group 1](#group-1-what-was-not-built): missing or corrupt objects, invalid nodes, tree entry bound, vectors and the write judge's hand-written samples | Control and prefix rerun on `d026b8bc` | 50 | 0 | 1: `J-link` | 0 | 10; the separate vector script also went |
| [Engine handoff](#engine-handoff): absent work directory, process protocol, private mode, replaced directory and bad reports | Missing rows rerun on `d026b8bc` | 68, including the stdout variant | 0 | 0 | 0 | 9 |

The handoff scenario compares environment variable names with a control. It does not distinguish
values supplied by the caller for names that the launcher would add itself.

The shell keeps the checks not yet specified for group 2, the remaining real-candidate and
installation checks, and the injection matrix. It still traces a real control command for its
own write judge, which the remaining preflight checks use.
