# The cases of the package manager's command line

The scenarios that took the place of `system/package-cli/tests/acceptance/run.sh`, which [is
removed](#removed-shell-checks). **The script was one run from top to bottom**, in which checks
could use what the checks before them left: many shared the candidate of the engine, built once. A scenario's test
starts from nothing, so the cut is by **what a check needs before it**, not by the order of
the script:

| Group | Needs | Checks of the script | Specified |
|---|---|---|---|
| 1 | no build: objects that the tool writes | the refusals of an installation; the vectors | here |
| 2 | no build of the engine: an engine that stands in, or none | what `candidate` asks of the engine and how it takes its answers, with the private directory; the package files, an output that fails, the configuration, the work directory; where an installation goes | here |
| 3 | a real engine, installed from its public package, and [packages of a fixture](#group-3-a-real-engine-on-packages-of-a-fixture) that it builds in a test; a root installed from the repository's own packages | a real candidate and its nodes; an installation from its closure; the installed pair; the vocabulary | here |
| 4 | the tracer | the injection matrix, `install-faults` | here |

The script kept a check until its scenario [failed where the script
failed](../../build-systemtest/docs/cases.md#when-a-group-leaves-the-script), by the same
rule as the engine's cases. A check had no name in the script: a removal names the `pass`
lines that went.

**The three rules of every case hold here**, as [the engine's cases have
them](../../build-systemtest/docs/cases.md#three-rules):
no assertion counts or looks for a marker in a text that holds a path, a key or a digest,
and a new scenario is run once under a directory whose name holds its markers; every judge
has a control; a row fails in its own words.

## What a case is given

One environment, `case`, for every scenario of groups 1, 2 and 4. The tools are shared;
each scenario states what it copies.

| At | Content | From |
|---|---|---|
| `packager/` | the command under test, as it is built: `packager/hlab-package` | the target `package-cli:hlab-package` |
| `tool/` | [the tool](../../package-testkit/README.md): `tool/tool` | `package-testkit:tool` |
| `box/` | [the box](../../test-testkit/docs/box.md): `box/box` | `test-testkit:box` |
| `tracer/` | [the tracer](../../test-testkit/docs/tracer.md#in-an-environment): `tracer/tracer` | `test-testkit:tracer` |
| `store-tool/cas-test-tool` | the store's test tool | `content-addressed-store-testkit:tool` |
| `repo/` | the named projects and fixtures, if any | `:request :workspace` |
| `repo/toolchains.sexp`, `repo/bootstrap/pins/` | the catalog and pins for builds with the real engine in group 3 | `:request :toolchains` |

Group 3 adds an engine and the build configuration of the request: [its two
environments](#what-the-group-adds).

The **Copies** line of each scenario names its [workspace
inputs](../../test-engine/docs/test-files.md#what-a-copy-names). All entry lists are empty.
The scenarios copy no layer or root document. A change to a file of a copied project or fixture
can change the run key; the tools and the scenario's own import closure are inputs independently.

## The support namespace

`tests/modules/cases.sexp`, the namespace `package.cases`. It has one owner. Where a
definition is the same thing as one of `build.cases`, it has the same name and the same
contract: a namespace of tests is private to its project, so it is written again, not
shared. `e` is a started environment; `ROOT` is its root.

| Definition | Gives, or does |
|---|---|
| `(root e)`, `(box e arguments)`, `(listing e paths)` | As in [`build.cases`](../../build-systemtest/docs/cases.md#the-support-namespace): `root` refuses [a root that holds a space or punctuation](../../build-systemtest/docs/cases.md#what-a-case-is-given), at which `listing` would cut a line wrongly. |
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

**A test is not named `first` nor `empty`**, nor by another name that the language refers
from its core: the names of this document are those of the test file.

**"The store is the same tree"** compares what is there before and after a command. It does
not show that nothing was written and taken away between the two: where that is asked,
the row says that [the judge of writes](#the-judge-of-writes) counts no call.

## Group 1: what was not built

Objects that the tool writes, and no engine. `LABEL` is `build-cli:hlab-build`.

### `install-refusals`

**Copies:** None; the case writes the objects it asks the package manager to refuse.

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

**Copies:** `package-manager` for `tests/vectors/accepted.tsv` and `refused.tsv`; no fixtures or toolchains.

One test. `tool vectors` writes the two files in a directory of the test; each is read back
and is, byte for byte, the file of the same name under
`repo/system/package-manager/tests/vectors/`. The first has 15 lines and the second 53.

### `tool`

**Copies:** Fixture `tool` for the node specimens, references and hand-written engine reports;
no projects or toolchains.

The [tool's own checks](../../package-testkit/README.md#checks): `node`, `candidate`,
`wrong-command-lines` and `engine`. The fixture `fixtures/tool/` holds the hand-written
node specimens and the expected bytes of the stand-in engine's reports.

The `.obj` files are complete object files for a layout-1, `none`-encoded store.
Their first five bytes are `HOBJ 00`; the canonical bytes start immediately
after that. `references.txt` records the size and BLAKE3 id of those canonical
bytes (`tail -c +6 FILE | cas-test-tool hash-blob`). The `.bin` files are the
raw envelope bytes, without `HOBJ 00`. The test publishes those with
`cas-test-tool put-blob`, so the store verifies the bytes as a blob and the
tool under test reads the malformed envelope.

The byte layouts come from the [store's canonical format](../../../foundation/content-addressed-store/docs/canonical.md)
and the [package formats](../../package-manager/docs/formats.md). Fixed-width
integers are little-endian. In the descriptions below, `str` is a four-byte
length followed by exactly that many ASCII bytes, and every count is four bytes.

#### Accepted fixtures

The reference fields are deliberately synthetic: a read of one node does not
traverse its references. Each has algorithm `01` between its size and digest.
Their distinct sizes and digest bytes make a change of rank visible.

| Reference | Kind byte | Size (u64) | Digest bytes (hex) |
|---|---|---:|---|
| Tree | `02` | 10 | `00` through `1f` |
| Left | `03` | 64 | `20` through `3f` |
| Right | `03` | 65 | `40` through `5f` |

| Field | `candidate.obj` | `rich-package.obj` |
|---|---|---|
| Canonical header | `HCAS 03 01` | `HCAS 03 01` |
| Reference count and list | 2: Left, Right | 3: Tree, Left, Right |
| Payload length | `45 00 00 00` (69) | `c1 00 00 00` (193) |
| Payload header | `HPKG 02 01` | `HPKG 01 01` |
| Name and origin (package only) | absent | `str kit:rich` (8), origin `01` |
| Platform | `str x86_64-unknown-linux-gnu` (24) | same |
| Revision (candidate only) | `str r1` (2) | absent |
| Named/required packages | 2: `str kit:left` (8), `str kit:right` (9) | same |
| Commands (package only) | absent | 2: `str bin/hlab-a` (10), `str bin/hlab-b` (10) |
| Artifacts (package only) | absent | 2: `str bin/asset` (9), requirements below; `str bin/hlab-b` (10), requirements below |

For `bin/asset`, the requirement count is 1, followed by tag `01` and
`str runtime` (7). For `bin/hlab-b`, the count is 2, followed by the same
beside requirement, then tag `02`, `str kernel` (6), and `str /kernel` (7).

#### Refused fixtures

Fields are unchanged from the stated base except for the following edits.
In the small package base, keep Tree alone (reference count 1), keep the package
name, origin and platform, and use zero counts for requires, commands and
artifacts. Its payload length is 59 (`3b 00 00 00`).

| File | Base | Fields changed |
|---|---|---|
| `node-magic.bin` | candidate | `XCAS` in place of `HCAS`, no storage header. |
| `node-short.bin` | candidate | Keep only `HCAS 03` from the canonical bytes. |
| `payload-magic.obj` | candidate | `XPKG` in place of `HPKG`. |
| `payload-short.obj` | candidate | Reference count 0; payload length 5 and payload `HPKG 02` alone. |
| `kind.obj` | candidate | Payload kind `07`. |
| `kind-before-version.obj` | candidate | Payload kind `07` and version `02`; the kind is checked first. |
| `version.obj` | candidate | Payload version `02`. |
| `origin.obj` | small package | Origin `02`. |
| `truncated.obj` | candidate | Hand-remove the final `t` of `kit:right`, keep that string's length 9, and reduce the envelope payload length to 68. |
| `count.obj` | candidate | Named package count `ff ff ff ff`, still followed by the same two strings. |
| `payload-trailing.obj` | candidate | Append `00` and increase the payload length to 70. |
| `node-trailing.bin` | candidate | Append `00` outside the payload, leaving its length at 69; no storage header. |
| `requirement-tag.obj` | small package | Artifact count 1; `str bin/asset` (9); requirement count 1; tag `03`; `str runtime` (7). Payload length 88. |
| `empty-requirements.obj` | small package | Artifact count 1; `str bin/asset` (9); requirement count 0. Payload length 76. |
| `reference-kind.obj` | candidate | Tree in place of Left. Both are well-formed store references; the candidate position requires a node. |
| `reference-algorithm.bin` | candidate | Left's algorithm byte is `02`; no storage header. |
| `reference-count.obj` | candidate | Reference count 1, Right removed, both labels still present in the payload. |

#### Stand-in engine reports

`engine-reports.hex` has one hand-written byte string per `report` case, from
the [artifact report format](../../build-engine/docs/formats.md#artifact-report).
The first word is the plan case; the spaces between byte fields are not
part of the file the engine must write.

Each row begins with `HBLD 07 01`, followed by the consumer string (four-byte
little-endian length and ASCII `build-cli`, 9 bytes, or `other`, 5 bytes) and
a four-byte target count. Each target has its label string (`build-cli:alpha`,
15 bytes; `build-cli:unexpected`, 20; `build-cli:zulu`, 14), producer tag `01`,
toolchain string `ocaml` (5), platform string `x86_64-unknown-linux-gnu` (24),
and artifact count `00000000`. There are no artifact bytes or trailer.

| Case | Consumer | Target count and sorted target suffixes |
|---|---|---|
| `empty-outputs` | `build-cli` | 2: `alpha`, `zulu` |
| `consumer` | `other` | 2: `alpha`, `zulu` |
| `different-labels` | `build-cli` | 2: `alpha`, `unexpected` |
| `more-labels` | `build-cli` | 3: `alpha`, `unexpected`, `zulu` |
| `no-target` | `build-cli` | 0 |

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

**Copies:** `sexp-lang` and `package-manager` to evaluate declarations; `build-cli` for the
package declaration the case replaces; no fixtures or toolchains.

Five tests. Each creates a store.

**`protocol`**: `repo/system/build-cli/package.sexp` is replaced by one package,
`hlab-build`, that builds `second` and `hlab-build`, each flat. The plan is `record
DIR/seen`, `say-output engine probe stdout`, `say-error engine probe stderr`, `exit 9`. The
command is started with an input of one line and one variable in its environment, and asked
for `LABEL` twice.

| Shows | By |
|---|---|
| **what the engine is given** | the lines of `DIR/seen`: `artifacts`; the build configuration, after `--config`, the one configuration that an engine is given; the workspace, the store, the index, the scratch and the trace of the command, each after its option, in that order; `--consumer build-cli`; `--emit` and a path `PRIVATE/hlab-package.XXXXXX/build-cli.report`, six characters for the `X`; then the labels `build-cli:hlab-build` and `build-cli:second`: sorted, each once |
| **it is given an empty environment, and no input** | `input 0`; and **the `environment` lines of `DIR/seen` are those of `DIR/baseline`, each with its value**, no more: the caller's variable is not among them, nor one that the command would make up, `LC_ALL` or a `PATH` of its own, nor a `SHLVL` that it would set, which the shell would count from. `PWD` alone is compared by its name: its value is the directory in which the engine is started, and the shell writes it whatever it was given. **`DIR/baseline` is the control**: the stand-in started by the test itself, as `hlab-build artifacts`, with an empty environment and the plan `record DIR/baseline`, `exit 0`. It has what the shell of the launcher adds on this host, `PWD` and `SHLVL` here, and the test names no other. **A limit**: a `PWD` that the command would give its engine cannot be seen through a launcher that sets its own. And no document of the package manager says in which directory the engine is started: the command starts it in its own, which this row shows by the name of `PWD` alone |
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

### What the rest of the group adds

`package.cases` gains, by its owner:

| Definition | Gives, or does |
|---|---|
| `(candidate e case engine options labels timeout)` | `candidate` with [the arguments of the case](#group-2-an-engine-that-stands-in), `--work PRIVATE` and the revision `r1` unless `options` gives another `--config`, `--work` or `--revision`: the result. It asserts nothing. |
| `(references run)` | From the standard output of a `candidate` or of an `install`: `{:packages {LABEL REF} :candidate REF :lines LINES}`, `LINES` being its lines that start with `package `, `candidate ` or `installed `, in order. |
| `(untouched-engine e case)` | The stand-in engine with the plan `record DIR/seen`, `exit 0`; and **"the engine was not started"** is: `DIR/seen` is not there. |
| `(node e case ref)` | The lines of `tool node` for an object of the store of the case, each cut at its tabs. |
| `(closure e store ref)` | The lines of `cas-test-tool closure STORE REF`. |
| `(install e store candidate root timeout)` | `install --store STORE --candidate CANDIDATE --root ROOT`, by `packager`: the result. |
| `(installed? e case root tree)` | Whether `ROOT` is the tree `tree`: `cas-test-tool import` of it, into a store that the case keeps for that, gives that reference; **and its modes are the documented ones**, by `modes`: `0555` for the root, for a directory and for a file that is executable, `0444` for another file. It gives `nil`, or a text that names the first thing that is not so. |
| `(path-of-length base length)` | A path below `base` whose length is `length` bytes, by names of 199 `d` and a last name of `p`, from 1 to 200 of them: the script's `directory_at_length`. |
| `(small-workspace e case)` | `DIR/ws`, a workspace of one project without target, `fixture`, in `system/`, whose package file the test writes; and a configuration whose `language-library` is `ROOT/repo/foundation/sexp-lang` and which has `namespace-project ROOT/repo/system/package-manager`. |

- `installed?` is a judge: [`install`, `control`](#install).
- A `candidate` of this part of the group that needs no engine is given
  `untouched-engine`, and "the engine was not started" is a row: the script's `no_actions`
  read a trace that only an engine writes.
- <a id="after-a-refusal"></a>**After every `candidate` that is refused, the store is the same
  tree and `PRIVATE` is empty**: the store is kept before the command, and both are rows
  of every refusal of groups 2 and 3, whether its section repeats them or not. The script
  made the two checks after each. Two things are not refusals of this kind: [a standard
  output that fails](#package-declarations) comes after the publication, and leaves the
  candidate; and a run of [`install-faults`](#install-faults) may leave what it reports.
  A refusal of `work-directory` is held to more: no call that writes.

### `package-declarations`

**Copies:** `sexp-lang` and `package-manager` to evaluate declarations, `build-engine` for
declarations the case writes, and `build-cli` for the package with a missing command in the
stand-in's report; no fixtures or toolchains.

Five tests. Each creates a store; `B` is `repo/system/build-engine/package.sexp`, which the
repository does not have and the test writes; `P` is `(ns package (:require [package.core
:refer [defpackage]]))`, its first line.

**`macro-error`**: `B` is `P`, then `(defpackage witness` and `  {:build [] :commands
["witness"] :requires []})`. `candidate` of `build-engine:witness`: status 1; the engine
was not started; standard error is four lines: `error evaluation-invalid B:2:1: witness:
field :commands: command witness of a built package does not start with hlab-`; `  in
package (B:2:1)`; `  expanding defpackage (B:2:1)`; `  evaluating B`: **a refusal of the
native is reported at the call of the macro**; the store is the same tree, and `PRIVATE` is
empty.

**`own-mark`**: `B` is `P` and `(defpackage ^{:package/package false} witness {:build []
:commands [] :requires []})`. `candidate` of `build-engine:witness`: status 0; the engine
was not started; standard output has the line `package build-engine:witness ` and a
reference: the mark that `defpackage` sets comes after the metadata that was written.

**`reference-order`**: `B` is `P` and three packages without build and without command,
in this order: `zeta-runtime`, `alpha-runtime`, and `ref-order`, which requires
`[zeta-runtime alpha-runtime]`. `candidate` of `build-engine:ref-order`.

| Shows | By |
|---|---|
| a package without build needs no engine | status 0; the engine was not started |
| each required package has a node of its own | the references of `alpha-runtime` and of `zeta-runtime` are there and differ; the first line of each node is `package`, its label, `built`, `x86_64-unknown-linux-gnu` |
| **the references of a node follow the bytewise order of the labels, not that of the declaration** | the `requires` lines of the node of `ref-order` are two: `build-engine:alpha-runtime` with its reference, then `build-engine:zeta-runtime` with its own |

**`refused-plan`**: the package file of `build-cli` is the repository's; the plan of the
engine is `report empty-outputs`, `exit 0`; the store is new and [kept](#the-support-namespace).
`candidate` of `LABEL`: status 1; standard error is the line `error package
build-cli:hlab-build: command hlab-build is no executable file of the package tree`;
standard output is empty; the store is the same tree; `PRIVATE` is empty: **a report that
the handoff takes and the layout refuses publishes nothing**.

**`output`**: `B` as in `reference-order`. For `start-full`, then `start-closed`, each with
a revision of its own: the store is kept; one start of the box does that verb with
`candidate` of `build-engine:ref-order`, then `wait`.

| Shows | By |
|---|---|
| a standard output that fails is a failure | the program exited with status 1; standard error is `error system No space left on device`, then, for the closed pipe, `error system Broken pipe`, one line |
| **it fails after the candidate is in the store** | the store is not the same tree; `PRIVATE` is empty |
| preparing it again finds everything | the same command by `candidate`: status 0; a candidate reference; the store, kept after the failure, is the same tree |

### `configuration`

**Copies:** `sexp-lang` and `package-manager` to evaluate declarations, `build-engine` for the
witness declaration the case writes; no fixtures or toolchains.

`B` is a package without build, `witness`, as above; every command is `candidate` of
`build-engine:witness` with `untouched-engine` and `--config F`, `F` being the file of the
row. `C` is the configuration that `write-configs` writes: `package-manager-config 1`,
`eval-time-limit-ms 60000`, `eval-memory-limit-bytes 1073741824`, `eval-depth-limit 10000`,
`language-library foundation/sexp-lang`, in this order. Four tests.

**`missing`**: `C` without one line. Each: status 2; standard error is `error config F:
missing ` and the text; the engine was not started; standard output is empty.

| Line taken out | Text |
|---|---|
| `package-manager-config 1` | `package-manager-config 1` |
| each of the three limits, and `language-library` | its keyword |

**`malformed`**: each: status 2; standard error is `error config F: malformed or duplicate
line N`; the engine was not started; standard output is empty.

| Problem | `F` is `C`, with | `N` |
|---|---|---|
| `version` | `package-manager-config 2` as its first line | 1 |
| `time-zero` | a time limit of `0` | 2 |
| `memory-overflow` | a memory limit of `18446744073709551616` | 3 |
| `depth-overflow` | a depth limit of `10001` | 4 |
| `library-parent` | `language-library ../bad` | 5 |
| `duplicate` | a sixth line, `language-library foundation/sexp-lang` | 6 |
| `blank` | a sixth line that is empty | 6 |
| `namespace-relative` | a sixth line, `namespace-project system/package-manager` | 6 |
| `unknown` | a sixth line, `other value` | 6 |
| `nul`, `utf8` | a sixth line, `namespace-project /some`, the byte `00` or `ff`, `where`, by `append-bytes` | 6 |
| `final-lf` | nothing of `C`: the file is `package-manager-config 1` without line feed | the text is `missing final LF` instead |

**`unreadable`**: `F` is a path where nothing is: status 2; standard error is one line,
which starts with `error config ` and ends with `: No such file or directory`; the engine
was not started.

**`reordered`**: `candidate` with `C`, status 0. Then `F` is a first line `namespace-project
X`, `X` being `DIR/external space/system/extra-vocabulary`, a project of one form outside
the workspace, and the lines of `C` in the reverse of their bytewise order: status 0, and
**the same standard output**: the order of the lines is nothing, and a path may hold a
space. The script showed it on the candidate of the engine; a package without build has
the same reader.

### `work-directory`

**Copies:** `sexp-lang` and `package-manager` to evaluate the declaration in the small
workspace; no fixtures or toolchains.

The candidate is refused, or made, before any engine: `--hlab-build` is `/unused-engine`,
where nothing is. Three tests.

**`protected`**: a store; `INDEX` with a directory `entries`; `SCRATCH` with a directory
`occupied`, and a link `DIR/work-alias` to it. Each of the eight commands is `candidate` of
`LABEL`, traced, with `--work W`:

| `--OPTION` | `PROTECTED` | `W`, equal then inside |
|---|---|---|
| `workspace` | `ROOT/repo` | `ROOT/repo`; `ROOT/repo/system` |
| `store` | `STORE` | `STORE`; `STORE/objects` |
| `index` | `INDEX` | `INDEX`; `INDEX/entries` |
| `scratch` | `SCRATCH` | `SCRATCH`; `DIR/work-alias`, which leads into it |

Each: status 2; standard error is `error usage --work W is inside --OPTION PROTECTED`, the
paths as given; **the judge of writes counts no call**; the trace of the case is not
there. Eight commands, which an assertion counts. **`control`**: the verdict of such a refusal is a
definition that is given a status, a standard error and the calls of a trace; given the
status and the line of a refusal with the calls of a traced `box write DIR/x x`, it names
the call: a verdict that stopped asking the judge its answer would pass it.

**`first-option`**: where the work directory is inside two, the first option in the order
`workspace`, `store`, `index`, `scratch` is named. With `--index STORE/objects` and `--work
STORE/objects`: `error usage --work STORE/objects is inside --store STORE`. With `--scratch
INDEX` and `--work INDEX/entries`: `error usage --work INDEX/entries is inside --index
INDEX`. Each: status 2, traced, no call counted.

**`holds-all`**: [the small workspace](#what-the-rest-of-the-group-adds), whose package
file is a package without build, `witness`; the store, the index and the scratch are below
`DIR`, as the workspace is. `candidate` of `fixture:witness` with `--work PRIVATE`, then
with `--work DIR`: status 0, twice; the same standard output; no entry of `DIR` has a name
that starts with `hlab-package.`: **a work directory may hold the four; only its private
directory is written**.

### `install`

**Copies:** `sexp-lang` and `package-manager` to evaluate declarations, `build-engine` for the
empty-package declarations `empty-install` writes; no fixtures or toolchains.

No engine and no build: the candidate is [the tool's](../../package-testkit/README.md),
`valid`, on the tree `T` of a directory `F` of the test with two files, `first`, plain, and
`hlab-build`, executable. `S` is a store that holds it; `CANDIDATE` and `PACKAGE` are the
two references that the tool printed. Six tests.

**`modes`**: `install` to `DIR/destination/root`.

| Shows | By |
|---|---|
| the installation says what it installed | status 0; standard output is `package build-cli:hlab-build PACKAGE`, then `installed CANDIDATE` |
| the root is the tree, with the documented modes | `installed?` finds nothing: `0555` for the root and for `hlab-build`, `0444` for `first` |
| an installation reads the store and writes nothing there | the store, kept, is the same tree |
| `control` | Three wrong things, each under what is otherwise right: `installed?` asked for the tree of another directory; the root after `mode 644` of its `first`, then put back; the root after `mode 755` of its `hlab-build`, then put back: it names the reference; then the mode of `first`; then that of `hlab-build`: **a judge that looked at the root's mode alone, or took `0644` for a file that is not executable, passes none of the last two** |

**`empty-install`**: a candidate of packages without tree: `candidate` of `build-engine:ref-order`,
as in [`package-declarations`](#package-declarations), then `install` of it to
`DIR/empty-install/root`: status 0; `root` is a directory, no link, with no entry and the
mode `0555`; `DIR/empty-install` holds `root` and nothing else.

**`existing`**: `install` to a root, status 0; then again: status 1; standard error is
`error install ROOT exists`; the root is still `T`, by `installed?`.

**`output`**: one start of the box for each: `start-full`, then `start-closed`, of
`install`, each to a root of its own in `DIR/destination`, then `wait`.

| Verb | Shows |
|---|---|
| `start-full` | the program exited with status 1; standard error is one line, which starts with `error system ` and ends with `No space left on device`; **the root is whole**, by `installed?`, and `DIR/destination` holds it alone: the failure to say so follows the publication |
| `start-closed` | exited with status 1; standard error is `error system Broken pipe`; the root is whole |

**`inside-store`**: `DIR/destination-alias` is a link to `S/objects`, `DIR/store-alias` a
link to `S`; the store is kept. Three installations, traced:

| `--store` | `--root` |
|---|---|
| `S` | `S/root` |
| `S` | `DIR/destination-alias/root` |
| `DIR/store-alias` | `S/objects/root` |

Each: status 1; standard error is `error install ROOT is inside the store STORE`, the two
as given; no call counted; nothing is at `ROOT`, a link included. After the three the
store is the same tree.

**`long-paths`**: a staging directory is the root's name with a suffix, beside it; `L`
is `path-of-length`.

| Step | Does | Shows |
|---|---|---|
| `allowed` | `install` to `L(DIR/long-allowed, 4053)/root` | status 0; the root is whole: **the staging path has the 4,084 bytes that the bound allows** |
| `leaf` | `install` to `DIR/` and 229 `l` | status 0; the root is whole |
| `too-long` | traced: to `DIR/leaf-refused/` and 230 `l`; to `L(DIR/long-refused, 4054)/root` | each: status 1; standard error is `error install ROOT: File name too long`; no call counted; the parent of the root is empty |
| `resolved` | `DIR/long-link` is a link to the parent of 4,054 bytes; traced, to `DIR/long-link/root` | status 1; `error install DIR/long-link/root: File name too long`; no call counted; that parent is empty: the bound is of the path once its links are followed |
| `failure` | a copy of `S` without the blob of `hlab-build`, the last file of the tree; `install` from it to `L(DIR/long-failed, 4053)/root` | status 1; standard output is empty; standard error is one line, which starts with `error store ` and ends with `missing REF at "hlab-build" of package build-cli:hlab-build`; the parent is empty: **what was written before the failure is removed, under the longest parent too** |

The lengths are of the whole path, from `/`: `path-of-length` is given what `DIR` already
has. The directory of the request changes how many names pad a path, and nothing
else: the parents are of 4,053 and of 4,054 bytes wherever the request is made.

## Group 3: a real engine, on packages of a fixture

**The engine is a real one, installed from its package, and what it builds in a test is
small.**
The script made the candidate of `build-cli:hlab-build`, then that of
`package-cli:hlab-package`, once, cold, and forty checks used them: a test starts from
nothing, and each test that built those two would compile the engine and the package
manager again, some minutes each. So the group is cut in two:

| What is shown | On | Costs |
|---|---|---|
| what a candidate, its nodes, its closure and an installation of it are | [the packaged fixture](#the-packaged-fixture): two relocatable OCaml programs of one source each, and their two package files, which have the shapes of the repository's two | two small links for a test |
| that **the repository's own two packages** give the union of the two distributions, and that the installed pair works | an environment whose root is installed from the candidate of `package-cli:hlab-package`, which the test command makes for the request, from targets that other scenarios of the repository build already | nothing more |

**What is lost, and why it is accepted**: the nodes of the repository's two candidates are
not read. Their trees, their modes, their two commands and the requirement of one by the
other are seen in the installed root; the fields of a node are seen on the fixture, whose
package files differ from the repository's by their names alone.

### What the group adds

**The engine of these cases is the installed one**: a root that the test command installs
from the candidate of the package `build-cli:hlab-build`. A test file of this project, of
the product `package`, may not name the target `build-cli:hlab-build`, which is exported to
the product `build`: the test command refuses the environment, `dependency
build-cli:hlab-build has product visibility (build, not package)`. A package is named
without that check ([a scenario may name any package of the
workspace](../../test-engine/docs/planning.md#asking-the-package-manager)), and the package
of the engine is public: it is how another product has the engine. No export changes.

Two environments. `case-engine` has the shared case tools and adds:

| At | Content | From |
|---|---|---|
| `repo/` | language and vocabulary projects, fixture `packaged`, and the catalog and pins | the workspace and toolchains contents |
| `engine/` | the engine, installed: `engine/hlab-build`, with its four other files | a root: the packages `["build-cli:hlab-build"]`, for the platform of the toolchain, `x86_64-unknown-linux-gnu` |
| `host-config` | the build configuration of the request | `:request :build-config` |

`installed` is `case-engine` with:

| At | Content | From |
|---|---|---|
| `installed/` | a root | the packages `["package-cli:hlab-package"]`, for the same platform |

- **The two roots cost little more**: the candidate of the engine's package is
  the one that [`installed-evaluates`](../../build-systemtest/README.md#installed-evaluates)
  asks for, and that of `package-cli:hlab-package` holds the same engine and the
  distribution of `packager/`.
- **What the installed engine is, against the built one**, is not this project's to show:
  it cannot name the built one. `installed-evaluates` runs both; here every build of
  `candidate` is made by the installed engine.
- **A root in an environment has the modes of every content, not those of an installation**:
  [the backend copies what an environment holds](../../test-backend-process/docs/process.md#start),
  each directory as `0755`, each file as `0755` when its owner may execute it and `0644`
  otherwise. What stays of the installation is the owner-execute bit of each file. A test
  writes nothing under `engine/` nor under `installed/`.

`package.cases` gains, by its owner:

| Definition | Gives, or does |
|---|---|
| `(packaged e case)` | Overlays the fixture `packaged`, from `repo/system/package-systemtest/fixtures/packaged/`, on `DIR/ws`, its `build.sexp.in` renamed; copies `repo/toolchains.sexp` and `repo/bootstrap/pins` there; writes a build configuration with the limits of a pinned one, the namespaces of a fixture, `toolchain-root ocaml RUN` and the `PATH` of `host-config`, and a configuration of the package manager with the language library and `namespace-project` of `repo/system/package-manager`, by their absolute paths; creates the store. The case gains `:ws`, `:build-config`, `:config`. |
| `(real-candidate e case tag options labels timeout)` | `candidate` with `engine/hlab-build`, the paths of the case and the trace `DIR/traces/TAG`: `{:run RESULT :trace TEXT}`, the text empty when the engine wrote none. |
| `(engine-build e case tag labels timeout)` | `engine/hlab-build build` of the labels, with the paths of the case and `--out DIR/TAG.restored`; it must exit with status 0. It gives `{:run RESULT :trace TEXT}`, which `no-action?` takes. |
| `(no-action? built)` | Whether a trace has no `request` and no `result` line, and a standard output no line that starts with `executed `, `failed `, `skipped ` or `rejected `. |
| `(copy-closure e case references to)` | A new store `to` that holds those objects and no other, each copied from the store of the case at its `object-path`. |

### The packaged fixture

`fixtures/packaged/`, a workspace of two projects, both in `system/`:

| Project, product | Build file | Package file |
|---|---|---|
| `sample`, `sample` | `hlab-sample`, public: an `ocaml-binary` of `sample.ml`, with `:distribution :relocatable`. `inner`, private, and `shared`, exported to its product: each a `files` target of `data.txt` | `hlab-sample`, public: `{:build [(flat "hlab-sample")] :commands ["hlab-sample"] :requires []}` |
| `sample-tool`, `sample-tool` | `hlab-sample-tool`, public: the same rule, of `tool.ml` | `hlab-sample-tool`, public: `{:build [{:target "hlab-sample-tool" :outputs :all :directory "hlab-sample-tool"}] :commands ["hlab-sample-tool"] :requires ["sample:hlab-sample"]}` |

`A` is `sample:hlab-sample` and `B` `sample-tool:hlab-sample-tool`. **`B` is below `A`** in the
bytewise order that the package manager and the engine give labels: `-` is before `:`. A distribution is five
files: `NAME`, `NAME-real`, `ld-linux-x86-64.so.2`, `libc.so.6`, `libm.so.6`; the last
three are the same bytes in both.

### `candidate`

**Copies:** `sexp-lang` for the language library, `package-manager` for the package vocabulary,
`build-engine` and `build-rules-ocaml` for the fixture engine
configuration; fixture `packaged` for the two sample projects; catalog and pins for the real build.

`case-engine`. Six tests, each on `packaged` of its own. **It builds no target of the
repository**: the two programs of the fixture, by the pinned OCaml compiler, in each test
that needs a candidate. Its deadline is its own, 300,000 ms: six tests, each with a copy
of the workspace and two cold links of a few seconds.

**`first-candidate`**:

| Step | Does | Shows |
|---|---|---|
| `cold` | `real-candidate` of `A` | status 0; the trace has a `request` line; the last two lines of standard output are `package A PACKAGE` and `candidate CANDIDATE`, and no other line starts with `package ` or `candidate ` |
| `closure` | `closure` of `CANDIDATE`; `engine-build` of `A` | eight lines: `CANDIDATE`, `PACKAGE`, a tree, `TREE`, then **the references of the five files that the build restored**, by size and hash, in the order of their names; the build made no action |
| `nodes` | `node` of the two | the candidate: `candidate`, `x86_64-unknown-linux-gnu`, the revision; `named`, `A`, `PACKAGE`. The package: `package`, `A`, `built`, the platform; `command hlab-sample`; `artifact hlab-sample`; `beside` each of `hlab-sample-real`, `ld-linux-x86-64.so.2`, `libc.so.6`, `libm.so.6`; `capability posix-shell /bin/sh`; `tree TREE` |
| `warm` | `real-candidate` of `A`, twice on the command line | status 0; no action; the same two lines: a label given twice is one |
| `installed` | `copy-closure` of the eight; the store's test tool verifies it, and gives the same closure; `install` from it | status 0; standard output is `package A PACKAGE`, `installed CANDIDATE`; `installed?` of the root for `TREE` finds nothing: **a closure is all that an installation needs**; the copy is the same tree after |

**`second-candidate`**: `real-candidate` of `A`, then of `B`.

| Shows | By |
|---|---|
| a candidate names what was asked, and prints what it holds | status 0; the lines are `package B PB`, `package A PA`, `candidate CB`, the packages in the bytewise order of their labels; the node of `CB` has one `named` line, `B` with `PB` |
| the node of a package that is placed in a directory | `command hlab-sample-tool/hlab-sample-tool`; `artifact` the same; the four `beside` and the capability; `tree`, the tree of a directory that holds `hlab-sample-tool/` with the five restored files, which the test imports in a store of its own; `requires`, `A`, `PA` |
| **the closure shares what the two distributions share** | sorted, it is `CB`, `PB`, `PA`, the two trees of that import, the tree and the five blobs of `A`, and the two blobs that `B` alone has: three nodes, three trees, seven blobs |
| it repeats | `real-candidate` of `B` again: status 0; no action; the same three lines |
| an installation of it is the union | `copy-closure` of the thirteen, verified; `install`: status 0; the three lines, `installed` for `candidate`; `installed?` finds nothing for the tree of a directory with the five files of `A` and `hlab-sample-tool/` with the five of `B`; the copy is the same tree after |
| two packages asked together keep their own requirements | the package file of `B` has the directory `bin` and requires nothing; `real-candidate` of `B` and `A`: status 0; the candidate has two `named` lines, `B` then `A`; the node of `A` is the one of `first-candidate`, line for line; that of `B` has `command bin/hlab-sample-tool`, its artifact, its four `beside` and its capability |

**`flat`**: the package file of `B` has `(flat "hlab-sample-tool")` for its directory, and
still requires `A`. After `real-candidate` of `A` and an `engine-build` of the two, the
store is kept. `real-candidate` of `B`: status 1; standard error is `error package packages
sample-tool:hlab-sample-tool and sample:hlab-sample both provide ld-linux-x86-64.so.2`; no
line of standard output starts with `package ` or `candidate `; no action; the store is
the same tree, and `PRIVATE` is empty: **two packages of one root provide no path twice,
equal bytes or not**.

**`vocabulary`**: a project `package-extra`, of the product `package`, in `system/` of the
workspace, with `modules/acceptance-layout.sexp`: `(ns package.acceptance-layout {:export
:public})` and a function `layout` of a target, whose body the step writes. The package
file of `A` builds `[(layout "hlab-sample")]`. A project `other`, without target, has a
package file of one package without build, `witness`. `R` is the candidate of `A` with its own package file, made
first.

| The body of `layout` | `real-candidate` of `A` shows |
|---|---|
| `{:target target :directory "." :outputs :all}` | status 0; no action; the candidate is `R` |
| `(let [directory "."] {:outputs :all :directory directory :target target})` | the same: a module that changes and gives the same value changes nothing |
| `{:target target :directory "bin" :outputs :all}` | status 0; no action; another candidate, whose third line of closure is another tree |

And `real-candidate` of `other:witness`, before the first and after the last: status 0, no
action, the same candidate: a package that does not use the module does not change.

**`package-files`**: `evaluate` and `summarize` of the workspace by the engine, and an
`engine-build` of `A`; then every `package.sexp` of the workspace is removed, and the
three again. The two bundles have the same bytes, and the two summaries; the second build
made no action; the two restored trees are the same: **a package file is nothing to the
engine**.

**`refused-by-the-engine`**: a project `other`, of the product `other`, whose package file
the step writes; and, last, a platform.

| Step | Does | Shows |
|---|---|---|
| `private-target` | `other` builds `[(flat "sample:inner")]`; `real-candidate` of `other:witness` | status 1; standard error is `error graph consumer other: dependency sample:inner is not exported`, then `error build hlab-build artifacts for project other exited with status 1`; standard output is empty; no action |
| `product-target` | it builds `[(flat "sample:shared")]` | the same, with `error graph consumer other: dependency sample:shared has product visibility (sample, not other)` |
| `long-platform` | A project `long-platform`, in `system/`: an `ocaml-binary`, `sample`, of one source, with `:distribution :none`, and a package `sample` that builds it flat. In the catalog of the workspace, the target of `ocaml` is 65 `x`. `engine/hlab-build artifacts --consumer long-platform` of `long-platform:sample`; then `real-candidate` of it | the engine: status 0, and a report that is not empty: a token that is valid for it. The candidate: status 1; `error package long-platform:sample: target long-platform:sample was produced by toolchain ocaml for platform ` and the 65 `x`, `, not x86_64-unknown-linux-gnu`; no action |

After each of the three, [the store is the same tree and `PRIVATE` is
empty](#after-a-refusal): for `long-platform` the store is kept after the engine's own
command, which built the program, so that a candidate published before the refusal of its
platform is seen.

### `installed-pair`

**Copies:** `sexp-lang` for the language library, `package-manager` for the package vocabulary,
`build-engine` and `build-rules-ocaml` for the fixture engine
configuration; fixture `packaged` for the sample projects; catalog and pins for the real build.

`installed`. Three tests. `engine/` is the root of the engine's package alone;
`installed/` the root of the package manager's, which requires it; `packager/` the
distribution of the package manager as it is built.

**`root`**:

| Shows | By |
|---|---|
| **a package is installed with what it requires: the root is the union** | `installed/` holds five files and one directory, `hlab-package`, and nothing else, by `list`; the five files are those of `engine/`, name for name and byte for byte; `installed/hlab-package` and `packager` are the same tree, by `same-tree` |
| each file is executable, or not, as its package says | by `list`: the two launchers and the two loaders are `file executable`, the six other files `file plain`. **The modes `0555` and `0444` are not asked here**: an environment gives a content its own. They are shown where a test installs, by `installed?`: [`install`, `modes`](#install), and the two installations of [`candidate`](#candidate) |
| `control` | `same-tree` of `installed/hlab-package` and of `engine` says that they differ |

**`usage`**: `installed/hlab-package/hlab-package` with no argument: status 2; standard
error is `error usage expected candidate or install`.

**`fixture-candidate`**: [`packaged`](#what-the-group-adds). The candidate of `A` is made
twice, each in a store, an index, a scratch and a private directory of its own: by
`packager/hlab-package` with `engine/hlab-build`, then by
`installed/hlab-package/hlab-package` with `installed/hlab-build`.

| Shows | By |
|---|---|
| each pair builds | status 0, twice; each trace has a `request` line; each private directory is empty |
| **the installed pair makes the candidate that the built package manager makes** | the two candidate references are there, and are equal |

- **What the script hid under empty directories is not in an environment**: the checkout,
  the workspace and the store that the two programs were built in are at no path that a
  command of the scenario can reach. `repo/` is a copy, at another path, and the fixture
  names the language library and the vocabulary in it, in its two configurations: an
  input that is given, not one that is found. The script copied those modules into its
  fixture; this project can name no target that exports the vocabulary of the engine.
- **Not carried**: a pair that is built on both sides, since the built engine cannot be
  named here; that the installed engine evaluates as the built one does is
  [`installed-evaluates`](../../build-systemtest/README.md#installed-evaluates). That the
  toolchains are hidden from a command that needs none is shown by
  [`hidden-runs`](../../build-systemtest/docs/cases.md#hidden-runs), of the build product, not
  by a scenario of this project.

## Group 4: an installation and a candidate under failed calls

### `install-faults`

**Copies:** `sexp-lang` and `package-manager` to evaluate the package declaration of the small
workspace used by the candidate matrix; no fixtures or toolchains.

`case`, which has the tracer. No engine and no build. Three tests, each a **matrix**: one
normal run under the tracer gives the sites, and each site is one run more, in a parent of
its own, in which that call fails.

**A site** is an occurrence of a call of the place `0`, `CALL` and its number among the
calls of that name: the rule that fails it is `0:CALL:N:error=EIO`.

- **Which calls**: those that the normal trace wrote with a path or with a descriptor
  among their arguments, and `umask`. The test holds that list of names, and a second
  list, of the calls that are set aside: memory, signals, time, the process itself. **A
  call of the normal trace that is in neither fails the test**: a new call is put in a
  list by hand.
- **Which occurrences**: every `getdents64`; every one from the first `mkdir` or `mkdirat`
  of a staging directory on, `PARENT/.root.hlab-package-work.` or
  `PARENT/.root.hlab-package-root.` for an installation to `PARENT/root`, and
  `PRIVATE/hlab-package.` for a candidate; and, for an installation, every one before it
  whose arguments name a file of `STORE/objects/tree/`, **or whose result is a descriptor
  that leads to one**: the store opens an object a second time through `/proc/self/fd/N`,
  and the argument of that opening names no object; the `N<PATH>` of its `exit` line
  does. Among these, a **tree read** is an
  `open`, `openat`, `openat2`, `read`, `readv`, `pread64`, `preadv` or `preadv2` of an
  object of a tree.
- A marker of a site is looked for where a path starts: an argument that starts with the
  absolute prefix, which the test wrote.
- The normal run must have: a staging `mkdir`; one `getdents64` at least; for an
  installation, one tree read at least, **and one site at least that is a `write` or a
  `writev` on the descriptor 1**, the report; and the place `0` alone. The message of the
  test gives the four counts.
- **Why the report must be a site**: rule 3 of an installation is met by that site alone,
  and no step `control` gives it a run that is wrong. With the site there, the rule
  cannot go unexercised without a sign: a package manager that takes the root away fails
  it, and a judge that did not know the write for the report would give the run to rule
  5, which a root that is there fails. Without the site, both would pass.

**The verdict of an installation**, a definition of the namespace that gives the first
thing that is not so, for a run to `P/root` from a candidate whose tree is `T`:

1. the rule was applied: the trace has its `rule` line, and no `unused`;
2. **for a tree read**: status 1; standard output is empty; a line of standard error starts
   with `error store ` and holds `Input/output error`; the trace has no `mkdir` and no
   `mkdirat`; `P` is empty: a tree that cannot be read is refused before any staging;
3. **for a `write` or a `writev` on the descriptor 1**, the report: status 1; standard
   error has the line `error system Input/output error`; **`P/root` is there and whole**,
   by `installed?` for `T`; `P` holds `root` alone. It is the one exception to "no root on
   an error", and it is required: a failed report that took the root away left nothing,
   which the next rule would take;
4. otherwise, **the root is published whole** when the status is 0: `installed?` of
   `P/root` for `T` finds nothing, and `P` holds `root` alone;
5. **or nothing is left that is not reported**: status 1; nothing is at `P/root`; each
   entry of `P` has a line of standard error that starts with `error install cannot remove
   ` and that path, `: `;
6. for a `getdents64`: status 1, and a line of standard error starts with `error install `
   and ends with `: Input/output error`.

**Rule 5 is met by no site**: after one failed call an installation removes what it made,
and that removal passes, so nothing stays for a line to name. Each matrix of an
installation has **one run more, `removals`, with three rules and no site**:
`0:unlink:1+:error=EIO`, `0:unlinkat:1+:error=EIO` and `0:rmdir:1+:error=EIO`, so that
every removal of the command fails, the one at its end and the one that follows the
refusal.

| Shows | By |
|---|---|
| one rule at least was applied | the trace has a `rule` line |
| the installation is refused | status 1; standard output is empty; nothing is at `P/root` |
| **something stays** | `P` holds one entry at least: without it the next row says nothing, and the test fails here, in these words |
| **what stays is named** | rule 5: each entry of `P` has its line `error install cannot remove ` |

A rule that is never applied is no failure of the run: which of the three calls the
command makes is not of this document.

**`installation`**: the candidate of [`install`](#install), on a tree of a directory with
`bin/hlab-one`, executable, and `data`, plain. Every site has its verdict, and none names
anything. And the site of **the first opening of the staging directory**, the first `open`,
`openat` or `openat2` with `O_DIRECTORY` of a path of that directory after its `mkdir`:
status 1; its parent is empty; a line of standard error starts with `error install ` and
ends with `: Input/output error`: a directory that was just made is removed.

**`shared-directory`**: `tool candidate shared-directory`, on the trees of two directories,
`bin/hlab-one`, executable, and `bin/other-data`; `T` is the tree of a directory that holds
both. The same matrix: two packages that meet in one directory are installed, or removed,
whole.

**`candidate`**: [the small workspace](#what-the-rest-of-the-group-adds), whose package file
is `(ns package (:require [package.native :as n]))` and a definition, marked
`^{:package/package true}`, of `(n/package "meta-package" {:build [] :commands []
:requires []})`; `--hlab-build /unused-engine`. The command is run once, which puts the
candidate in the store; then the normal run under the tracer, whose standard output is
that of the first and which leaves `PRIVATE` empty; the store is kept. **Its verdict**, for
each site:

1. the rule was applied;
2. the store is the same tree;
3. the status is 0 or 1; with 0, standard output is that of the normal run;
4. for a `getdents64`: status 1; standard output is empty; a line of standard error starts
   with `error index ` or `error system ` and ends with `: Input/output error`;
5. an entry is left in `PRIVATE` only when the status is 1 and a line of standard error
   starts with `error system cannot remove `, that path and `: `. The test then moves it
   away, so that each site starts with an empty directory.

And the first opening of the private directory after its `mkdir`: status 1; a line starts
with `error system ` and ends with `: Input/output error`; nothing is left.

**`control`**, a step of `installation` and of `candidate`: each verdict is given a run
that is wrong, and names it: a run whose rule is of an occurrence that the command does not
reach, "the rule was not applied"; a refused run in whose parent, or private directory,
the test put a directory `left` afterwards, that entry.

- **Its deadline is its own, 600,000 ms**: three matrices, each of some hundreds of
  commands under the tracer, of a tenth of a second each or more. The script printed the
  duration of its own; the test's message gives the count of sites of each, so that the
  bound can be looked at again.
- The script made the first matrix on the closure of the engine's candidate: five files in
  one directory. The tree here has a directory below its root, so that an installation
  lists and makes one.

## What is left of the script, check by check

The last thirteen `pass` lines of `system/package-cli/tests/acceptance/run.sh`, each
with the row that takes its place or the reason why none does. The verifications of the last
column were made, [with these results](#removed-shell-checks), and the directory left whole, with `injection-matrix.sh`, `inject-install.sh`,
`read-injection-sites.pl`, `decode-node.pl`, `decode-artifacts.pl` and
`make-invalid-candidate.pl`.

| The script's check | Here | What was still to verify |
|---|---|---|
| the closure of the candidate of `build-cli:hlab-build`; its candidate node; its package node | [`candidate`, `first-candidate`](#candidate), on the fixture. **Not carried for the repository's package**: its nodes are in the store of the test command, which no command of a scenario reaches | nothing |
| the engine's report of the repository's distribution: kinds, roles, no ABI, flags | **Not carried here**: the report is the engine's. [`build-systemtest:artifacts`, `distribution`](../../build-systemtest/docs/cases.md#artifacts), holds the report of a relocatable program to the same five rows, by the same rule | nothing |
| the candidate of `package-cli:hlab-package`: three nodes, three trees, seven blobs; it repeats | `candidate`, `second-candidate`, on the fixture | nothing |
| a flat package of the second refuses the first shared path | `candidate`, `flat` | the mistake `X-flat-private`, on the row that was added |
| an installation from the closure alone, with its modes; the installation of the second candidate is the union | `candidate`, the two installations; and, for the repository's two packages, [`installed-pair`, `root`](#installed-pair) | nothing |
| the installed engine evaluates as the built one, the checkout, the workspace, the bootstrap run and the store masked | **Not carried here**: [`build-systemtest:installed-evaluates`](../../build-systemtest/README.md#installed-evaluates). What was masked is at no path of an environment | nothing |
| the installed package manager reports its usage; the installed pair builds the fixture's candidate, the same masked | `installed-pair`, `usage` and `fixture-candidate` | nothing |
| `defpackage` reports a refusal of the native at its call | [`package-declarations`, `macro-error`](#package-declarations) | the mistake `X-evaluation-published` |
| a long platform of a producer reaches the check of the candidate's platform | `candidate`, `refused-by-the-engine`, `long-platform` | the mistakes `X-platform-published` and `X-platform-private` |
| the matrix of failed calls | [`install-faults`](#install-faults) | **its own list**, below |

**What verifies `install-faults` against `injection-matrix.sh`**: a list of mistakes planted
in the package manager, each run under the script's matrix, which needs the host's `strace`,
and under the scenario. One for each line of the two verdicts, and for the first opening:

| Mistake | The line that must find it |
|---|---|
| a staging directory is made before the trees are read | a tree read: no `mkdir`; and the normal run, which must have a tree read before its first staging `mkdir` |
| a tree that cannot be read is taken for an empty one | a tree read: status 1, `error store` |
| the failure of a write of a file is not looked at | the root is published whole, or nothing is left |
| the failure of a change of mode is not looked at | the root has the documented modes |
| the failure of the rename that publishes leaves the staging directory, and no line names it | nothing is left that is not reported |
| the line `cannot remove` is not written for what stays | the run `removals`: what stays is named. No site finds it |
| a `getdents64` that fails is the end of the directory | a `getdents64`: status 1, `Input/output error` |
| a failure of the report on standard output removes the root | rule 3: for a write on the descriptor 1, the root is there and whole |
| the directory that was just made stays when its first opening fails | the first opening |
| with two packages in one directory, a failure in the second leaves the files of the first | `shared-directory`: nothing is left |
| `candidate`: a node is written again before a call that fails | the store is the same tree |
| `candidate`: the private directory stays, unreported | an entry is left only when reported |
| `candidate`: a failed call gives the status 2, or 0 with another output | the status, and the output of the normal run |
| `candidate`: a `getdents64` that fails is the end of the index | status 1, `Input/output error` |

- A mistake that the script's matrix finds and the scenario does not keeps the script; one
  that the scenario alone finds is noted, the reopenings through `/proc/self/fd` first.
- The two steps `control` of the scenario are the list's last two rows, for its own judges.

## Where the scenarios are asked for

**All seven of this part are asked with the workspace**: none needs a program beyond those
that a build of the repository needs, nor the network.

| Scenario | What it builds | Deadline |
|---|---|---|
| `package-declarations`, `configuration`, `work-directory`, `install` | nothing | 60,000 ms |
| `candidate` | no target of the repository; in each of its six tests, the two programs of the fixture, one OCaml source each | 300,000 ms, its own |
| `installed-pair` | no target of the repository; the first program of the fixture, twice. Its environment asks for the candidates of the two packages of the repository, whose distributions the other scenarios of the repository need too | 240,000 ms |
| `install-faults` | nothing | 600,000 ms, its own |

**Not measured**: the time of `install-faults`, whose matrices are some hundreds of traced
commands each. If it is more than a run from nothing can carry, it is the one that is
asked by name, as the script's own matrix could be left out with `--skip-injections`.

## Removed shell checks

| Checks | Verified revision | Both | Shell alone | Scenario alone | Neither | Shell `PASS` lines removed |
|---|---|---:|---:|---|---:|---:|
| [Group 1](#group-1-what-was-not-built): missing or corrupt objects, invalid nodes, tree entry bound, vectors and the write judge's hand-written samples | Control and prefix rerun on `d026b8bc` | 50 | 0 | 1: `J-link` | 0 | 10; the separate vector script also went |
| [Engine handoff](#engine-handoff): absent work directory, process protocol, private mode, replaced directory and bad reports | Missing rows rerun on `d026b8bc` | 68, including the stdout variant | 0 | 0 | 0 | 9 |
| [Rest of group 2](#what-the-rest-of-the-group-adds) and [group 3](#group-3-a-real-engine-on-packages-of-a-fixture), except the checks below | `4682bd4c` | 94 | 4 (retained, next row) | 1: `K-twice` | 0 | 27 |
| [The rest of the script](#what-is-left-of-the-script-check-by-check) but its matrix: the four retained mistakes, `X-platform-published`, `X-platform-private`, `X-flat-private` and `X-evaluation-published`, on the rows that were added | `60e15a35` | 4 | 0 | 0 | 0 | 12 |
| [Group 4](#group-4-an-installation-and-a-candidate-under-failed-calls): the matrix of failed calls | `60e15a35` | 16 | 0 | 0 | 2: `M06`, `M08` | 4: the script's last, and the three of the matrix itself |

The handoff scenario compares environment variable names with a control. It does not distinguish
values supplied by the caller for names that the launcher would add itself.

For `M06`, an installation that does not write `cannot remove` for what stays: one failed call
leaves nothing that this line alone would name. For `M08`, a failed report on standard output that
removes the root: the matrix and `install-faults` accept a refused run that leaves nothing. The row
`output` of [`install`](#install) finds that mistake.

**Not carried, for the repository's own two packages**: the bytes of their candidate and package
nodes and their closures, the modes of their installed files, and the engine's report of the
distribution of `hlab-build`. The table [above](#what-is-left-of-the-script-check-by-check) gives
the reasons, and the rows that show the same on a fixture. The comparison of the installed engine
with the built one under bind mounts that mask its inputs is not carried either.

The removed `package-files` shell check deleted package files that the build declares as fixture
inputs. Its scenario checks the same property in a fixture workspace where those files can be
removed.
