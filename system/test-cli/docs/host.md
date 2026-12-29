# What a host holds

What a host needs so that `hlab-test run --config FILE`, started in a workspace, tests it
(HOMELAB-ADR-0011): three installed commands, the toolchains, four directories that are kept
between requests, a work directory and three configuration files. **Everything is named by a
line of a file; nothing is found at a fixed place.** The commands below are typed by a person,
once for a host: no script holds them, and none sequences them.

`HOST` is an absolute directory that whoever owns the host chooses. `WS` is a workspace: a
checkout of the repository, at the revision `REV`.

- **`HOST` is outside every checkout and outside a directory that the system cleans**, `/tmp`
  for one: the engine stops, `error inputs-changed DIRECTORY`, when a directory that leads to
  the toolchains changes in its mode, its owner, its times or its place.
- **Its path holds letters, digits, `.`, `_`, `-` and `/` alone**: the root of an environment
  lies under the work directory, and [a case refuses a root of other
  bytes](../../build-systemtest/docs/cases.md#what-a-case-is-given).

## The layout

| Path | Is | Kept | Named by |
|---|---|---|---|
| `HOST/toolchains/` | the work directory of the scripts that fetch the toolchains; `RUN`, its one directory `run.XXXXXXXX`, is the root of the three toolchains | until a pin changes; never moved | `toolchain-root` of the build configuration |
| `HOST/path/` | links to the programs of the base system: the `PATH` of an action | yes | `environment PATH` of the build configuration |
| `HOST/store/` | the store instance | yes | `store` |
| `HOST/index/` | the action index of the engine | yes | `index` |
| `HOST/passes/` | the index of passes | yes | `passes` |
| `HOST/scratch/` | the scratch directory of the engine | yes: its path is in every action key | `scratch` |
| `HOST/work/` | the work directory of the test command, with the output and the trace of its last request | no | `work` |
| `HOST/installed/N/` | a root that `hlab-package` installed, `N` counting from 1 | until a later one is named | `hlab-build`, `hlab-package`; and the command line of whoever starts `hlab-test` |
| `HOST/config/` | the configuration files of the host, and no other file: `build-config`, `package-config`, `test-config`, and each other test configuration that the host uses | yes | `build-config`, `package-config`; `--config`; and `hidden-path HOST/config` of every test configuration |
| `HOST/first/` | what the first builds wrote: their outputs, their traces, and the action index of the build by the engine of the seed | no: it may be removed once a root is installed | nothing |
| `HOST/package/` | the work directory and the traces of `hlab-package candidate`, when a person prepares a root | no | nothing |

- **Losing the store, an index or the scratch costs builds and runs, never a wrong result.**
- Nothing of a host is in a key but the bytes of its build configuration, for the runs that
  are [given it](../../test-engine/docs/reuse.md#what-a-key-holds-and-what-it-does-not).

## What the host must have

- An x86-64 Linux, 6.9 or later, with unprivileged user, PID, IPC and mount namespaces, a bind
  mount in such a mount namespace, unprivileged `seccomp` filters, and the right of a process
  to trace its children: where the kernel has Yama, `/proc/sys/kernel/yama/ptrace_scope` is 0
  or 1. The capability of the process backend,
  [`unprivileged-namespaces`](../../test-backend-process/docs/process.md), is stated by the
  test configuration; nothing probes.
- The programs of the base system that an action and the fetch of the toolchains start: `sh`,
  `dirname`, `realpath`, `mkdir`, `mktemp`, `curl`, `sha256sum`, `mv`, `rm`, `cp`, `cat`,
  `chmod`, `tar`, `xz`, `env`, `uname`. No compiler of the host is used, and none is on the
  `PATH` of an action.
- For whoever types the commands below: `ln`, and `git` for a clean worktree.
- **Until the test product is judged by scenarios**, for whoever starts [the
  suites](verification.md#the-suites-of-the-test-product): `flock`, on the `PATH` of the
  person, which a test executable of the test product starts in the suite `small`; and
  `unshare`, `newuidmap` and `newgidmap`, with subordinate ids for the user, for the store's
  ownership program.
- What a scenario `:by-name` needs beyond that is said with its rows: the network, `git`,
  `gpgv`.
- **No directory of the host that must not be listed is in a workspace**: the three commands
  [list a workspace whole](cli.md#what-is-listed).

## The three configurations

`RUN` is the absolute path of the toolchain root.

```
HOST/config/build-config                      HOST/config/package-config
  build-engine-config 3                         package-manager-config 1
  eval-time-limit-ms 60000                      eval-time-limit-ms 60000
  eval-memory-limit-bytes 1073741824            eval-memory-limit-bytes 1073741824
  eval-depth-limit 10000                        eval-depth-limit 10000
  language-library foundation/sexp-lang         language-library foundation/sexp-lang
  toolchain-root rust RUN
  toolchain-root ocaml RUN
  toolchain-root c RUN
  environment PATH HOST/path
  environment LC_ALL C
```

```
HOST/config/test-config
  test-config 2
  eval-time-limit-ms 60000
  eval-memory-limit-bytes 1073741824
  eval-depth-limit 10000
  language-library foundation/sexp-lang
  capability unprivileged-namespaces present
  hidden-path HOST/installed
  hidden-path HOST/config
  hlab-build HOST/installed/N/hlab-build
  build-config HOST/config/build-config
  hlab-package HOST/installed/N/hlab-package/hlab-package
  package-config HOST/config/package-config
  store HOST/store
  index HOST/index
  passes HOST/passes
  scratch HOST/scratch
  work HOST/work
```

- The files are written by hand, without the indentation shown, each line ended by a line
  feed. The values are those that every request of the repository has had; they are the
  host's to change.
- **A change of one byte of `HOST/config/build-config` runs again every run that is given it.**
- <a id="what-the-file-hides"></a>**The two `hidden-path` lines are required: [a
  configuration hides its own files](cli.md#a-configuration-hides-its-own-files), or is
  refused.** `hidden-path HOST/config` covers the test configuration itself and the files of
  `build-config` and of `package-config`; `hidden-path HOST/installed` covers the directories
  of the two executables, whichever root `N` they are of. The test command hides by itself
  the workspace and the directories of the lines `store`, `index`, `passes`, `scratch` and
  `work`, and [nothing else](../../test-engine/docs/planning.md#the-host-paths). `RUN` and
  `HOST/path` are not hidden: a build inside an environment needs both. The home of the user
  is the host's choice.
- <a id="every-configuration-hides-the-configurations"></a>**Every configuration file of
  the host is in `HOST/config/`**, so that one line of each test configuration covers them
  all: itself, the others, and the two files of the engine and of the package manager. **A
  test configuration that is kept elsewhere**, as one that an agent writes for a work
  directory of its own, **has a line that covers its own file**, or is refused: nothing hides
  a file for being the one that `--config` names.
- **A second test configuration** serves the one scenario that passes only where the
  toolchains are hidden, [`build-systemtest:hidden-runs`](../../build-systemtest/docs/cases.md#hidden-runs):
  `HOST/config/test-config-hidden`, which is `HOST/config/test-config` with one line
  `hidden-path` more for each distinct toolchain root, one line here, `hidden-path RUN`: the
  three toolchains have one root, and a path is hidden once. It is asked by name, with that
  file.
- **Two workspaces tested at once** are two test configurations that differ by `work`
  ([two commands at once](cli.md#two-commands-at-once)): `HOST/config/test-config` and a
  second file beside it, with a second work directory beside `HOST/work`.

## From nothing to the three commands

Until toolchains are packages, the scripts of `bootstrap/` fetch them, once on a host
(register of decisions, 2026-12-29); the same run gives a first engine, `E0`, the seed's
(HOMELAB-ADR-0006). **It is the one use of the seed**: what it made builds one target, and
is judged by nothing.

```sh
# 1. The programs of the base system, as links: the PATH of the fetch and of every action.
mkdir -p HOST/path HOST/config HOST/first/home HOST/first/tmp HOST/work
for tool in sh dirname realpath mkdir mktemp curl sha256sum mv rm cp cat chmod tar xz env uname
do ln -s "$(command -v "$tool")" HOST/path/"$tool"; done

# 2. The toolchains and the first engine. It fetches each archive that HOST/toolchains/cache
#    does not hold, over the network, and verifies every one against its pin, fetched or not.
env -i HOME=HOST/first/home TMPDIR=HOST/first/tmp LC_ALL=C PATH=HOST/path \
    sh WS/bootstrap/tools/build.sh HOST/toolchains \
    zig-x86_64-linux rust-x86_64-linux ocaml-x86_64-linux
#    It prints the line "Build engine: RUN/build-engine/hlab-build": E0 is that path, and RUN,
#    HOST/toolchains/run.XXXXXXXX, is read there. Each start makes a new run directory.

# 3. Write HOST/config/build-config and HOST/config/package-config, with RUN.

# 4. A store.
env -i E0 store-create --store HOST/store --layout-version 1 --algorithm b3 --encoding none

# 5. The engine of the revision, built by the first engine: one target, and no test.
#    Its action index is its own, and is the host's for nothing else.
env -i E0 build --config HOST/config/build-config --workspace WS --store HOST/store \
    --index HOST/first/seed-index --scratch HOST/scratch --trace HOST/first/engine.trace \
    --out HOST/first/engine.out build-cli:hlab-build
#    E1 is HOST/first/engine.out/build-cli/hlab-build/hlab-build.

# 6. The package manager, built by that engine, on the host's index, which is new.
env -i E1 build --config HOST/config/build-config --workspace WS --store HOST/store \
    --index HOST/index --scratch HOST/scratch --trace HOST/first/package.trace \
    --out HOST/first/package.out package-cli:hlab-package
#    P1 is HOST/first/package.out/package-cli/hlab-package/hlab-package.

# 7. The candidate of the three commands, on the same index: the results of step 6 are hits,
#    and E1 executes what that index does not hold, the link of its own engine included.
mkdir -p HOST/package/work
env -i P1 candidate --config HOST/config/package-config --workspace WS --revision REV \
    --platform x86_64-unknown-linux-gnu --hlab-build E1 --build-config HOST/config/build-config \
    --store HOST/store --index HOST/index --scratch HOST/scratch \
    --trace HOST/package/candidate-1.trace --work HOST/package/work test-cli:hlab-test
#    Its last line is "candidate REF".

# 8. The root.
mkdir HOST/installed
env -i P1 install --store HOST/store --candidate REF --root HOST/installed/1

# 9. Write HOST/config/test-config, with N = 1. Then, in the workspace:
cd WS && HOST/installed/1/hlab-test/hlab-test run --config HOST/config/test-config
```

- `WS` is a clean worktree of `REV` when a candidate states `REV`: nothing verifies it, and
  [whoever asks answers for
  it](../../package-manager/docs/candidates.md#the-source-revision).
- **Step 5 names one target, not the product**: a build of a product runs its native tests,
  and whoever seeds an engine replays no test (HOMELAB-ADR-0011).
- <a id="the-index-of-the-seed"></a>**No entry that the engine of the seed wrote is in the
  host's index.** An engine returns a result that its index holds without executing it,
  whoever wrote the entry: on one index, step 7 would install what `E0` built. So step 5 has
  an index of its own, `HOST/first/seed-index`, and `HOST/index` is made by step 6: what is
  installed, and what the first request reuses, is the result of an action that `E1`, or an
  engine that `E1` built, executed.
  - **What is apart is the entries of the two indexes, and nothing else.** The two engines
    execute actions of the same keys, the link of the engine for one, each for its own
    index. They share the store: an object is content-addressed, and a result of either may
    be the bytes that the other wrote.
  - **They share the scratch**, whose path is in every key. It keeps the tree of the last
    action that was executed there; the next action that is executed replaces it, and a hit
    does not touch it.
  - `E1` itself is what the seed's engine built: that is the handoff (HOMELAB-ADR-0006), and
    it is used for steps 6 and 7 alone.
  - **An archive cache that an earlier run of the seed left may be given to step 2**: a copy
    of its `cache` directory at `HOST/toolchains/cache`, before the start. Each archive of it
    is verified against its pin as a fetched one is, and one that fails is refused.
- That an engine builds itself to the same bytes is the row `seed` of
  [`handoff`](../../build-systemtest/docs/cases.md#handoff), which a request shows; it is no
  part of what makes the installed engine `E1`'s.
- Steps 4 to 8 start no test. The first request of step 9 runs every scenario asked with the
  workspace: nothing is in the index of passes.

### That the installed engine builds

Once a root is installed, and before it is used: the installed engine builds a product of the
revision, twice, with every option that a build takes; the second build executes nothing.

```sh
env -i HOST/installed/N/hlab-build build --config HOST/config/build-config --workspace WS \
    --store HOST/store --index HOST/index --scratch HOST/scratch \
    --trace HOST/first/installed.trace --out HOST/first/installed.out --product build
mv -T HOST/first/installed.out HOST/first/installed-1.out
#    The same command again: its lines are "hit" and "output", and none is "executed".
```

- **`--out` names a directory that does not exist**: the output of the first build is moved,
  or removed, before the second.
- The first build executes what the candidate did not need, the native tests of the product
  among them: a build of a product runs them, until the test command does.

### From a host that has an engine already

A host on which an engine, a package manager and the toolchains exist, built or installed,
skips steps 1 to 6: `E1`, `P1`, `RUN` and the directories are those that it has, and steps 7
and 8 are the same two commands. **The toolchain root stays where it was made**: a launcher
holds its absolute path.

- What was built elsewhere stays there: the build configuration and the `PATH` of an action hold
  absolute paths. So it is outside every directory that the system cleans.
- The store and the scratch may stay where they are too, named by the lines of
  `HOST/config/test-config`; a scratch at another path executes every action once more.
- **The host's action index is new**, as [above](#the-index-of-the-seed), when an engine of
  the seed has written in the one that is there: step 7 is given another, at which nothing is.
- **At a revision that has no package `test-cli:hlab-test`**, step 7 names
  `package-cli:hlab-package`: the root then has two commands, which is what a host needs to
  build that package at the revision that declares it.

### A new root

**A root is installed once**: an installation replaces nothing, and nothing activates a root
(PACKAGE-ADR-0001, "Installation"). A new `hlab-test`, `hlab-build` or `hlab-package` is a
new directory, and the lines that name the commands are edited by hand, until generations
exist.

```sh
mkdir -p HOST/package/work
env -i HOST/installed/N/hlab-package/hlab-package candidate --config HOST/config/package-config \
    --workspace WS --revision REV --platform x86_64-unknown-linux-gnu \
    --hlab-build HOST/installed/N/hlab-build --build-config HOST/config/build-config \
    --store HOST/store --index HOST/index --scratch HOST/scratch \
    --trace HOST/package/candidate-M.trace --work HOST/package/work test-cli:hlab-test
env -i HOST/installed/N/hlab-package/hlab-package install --store HOST/store \
    --candidate REF --root HOST/installed/M
```

with `M` being `N` + 1 and `WS` a clean worktree of `REV`; then the lines `hlab-build` and
`hlab-package` of `HOST/config/test-config` name `HOST/installed/M`, and the command that is started
is `HOST/installed/M/hlab-test/hlab-test`. The two `hidden-path` lines do not change:
`HOST/installed` holds every root.

**When a new root is needed**:

| Case | Why |
|---|---|
| a workspace changes the interface between the test command and its runner | the command plans with the interface that it was linked with (TEST-ADR-0002, "Consequences"): the `hlab-test` that the workspace builds is installed first, and that revision is then judged by itself |
| a workspace changes the rules of the engine, so that the engine builds itself to other bytes | the row `seed` of `handoff` compares the engine that the installed one built with the engine that this one builds: it fails until the installed engine is the workspace's |
| the installed engine or package manager cannot read the workspace | a newer one is installed; when no installed engine can build the revision, [the seed](#from-nothing-to-the-three-commands) gives one. That is the only use of the seed |
| a correction of one of the three commands changes verdicts | the passes that the wrong one left are wrong: [a run from nothing](cli.md#a-run-from-nothing) follows |

- An installed command is in no key: installing a new root runs nothing again by itself.
- **After a change of a toolchain root**, a pin that changed and toolchains fetched again, a
  run from nothing follows: no key holds what a root holds.

## What is run beside `hlab-test`, until the native tests are test runs

Until the test command runs the tests native to a language (register of decisions,
2026-12-14, temporary), a revision is good when three things pass, **in any order, each
started by a person**:

| What | How |
|---|---|
| the scenarios | `hlab-test run --config HOST/config/test-config`, in the workspace |
| the native tests of the five products | `hlab-build build --product P`, for `sexp-lang`, `content-addressed-store`, `build`, `package` and `test`, with the installed engine, the directories of the host and [every option of a build](#that-the-installed-engine-builds), `--out` naming a directory that does not exist: a build runs again only the tests whose inputs changed |
| the test product, judged from outside | [the nine suites](verification.md#the-suites-of-the-test-product) of `test-testkit:checks`, by whoever changes the test product |

**One check is started by none of the three**: the store's [ownership
program](../../../foundation/content-addressed-store/docs/scenarios.md#to-be-carried), which
needs a second owner that no run can be given today. It is run by hand, by whoever changes
what it checks, with `unshare`, `newuidmap` and `newgidmap` of the host; **it is to be carried
to the test system**, and is delayed until an environment can give a command a second owner.

Nothing orders them and nothing collects their statuses: a launcher that did would be a second
thing that decides what runs.
