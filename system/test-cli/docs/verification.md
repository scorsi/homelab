# Verification

What checks the test product from outside it (HOMELAB-ADR-0008): the acceptance suite of the
command, with its known-bad corpus, and the [suites](#the-suites-of-the-test-product) that
whoever changes the test product starts. The checks themselves are listed where each part is specified:
[runs](../../test-engine/docs/runs.md#checks),
[test files](../../test-engine/docs/test-files.md#checks),
[planning](../../test-engine/docs/planning.md#checks),
[reuse](../../test-engine/docs/reuse.md#checks),
[the runner](../../test-runner/docs/runner.md#checks),
[the `process` backend](../../test-backend-process/docs/process.md#checks) and
[the command](cli.md#checks).

## The acceptance suite

[`checks acceptance` of `test-testkit`](../../test-testkit/docs/checks.md#acceptance), with its
nineteen cases: a compiled harness that drives the command line and nothing else of the
product. It replaced a shell script, since no test code stays in shell or Perl (the owner,
2026-12-25). Everything that this document asks of "the harness" binds that program.
**"Independent of the runner" is a rule of linking**: the harness [links nothing of the test
product](../../test-testkit/README.md#what-it-may-link-and-what-it-may-not) and is started on
the host, by no run.

```
checks acceptance HLAB-BUILD HLAB-PACKAGE HLAB-TEST TOOLCHAINS CAS-TEST-TOOL TRACER
                  WORKSPACE WORK [CASE...]
```

- **The harness starts the command as a person does**: in a workspace that it made, a copy of
  `WORKSPACE`, with a configuration file that it wrote for the case, whose nine lines name
  directories of the case. It gives the command no option but `--config`.
- `HLAB-BUILD`, `HLAB-PACKAGE` and `HLAB-TEST` are restored executables, those that the
  workspace builds and not the installed ones; `TOOLCHAINS` is the
  directory of the pinned toolchains, which the build configurations name. **The test
  configuration hides it only for the requests whose scenarios build nothing**: a scenario
  that makes the engine build, as `build-systemtest:distribution`, [needs it
  seen](cli.md#toolchains). **The test configuration of a case hides `TOOLCHAINS`, but in the
  two cases whose requests hold that scenario**, `build-systemtest` and `distribution`: its
  second test builds inside an environment, and fails with `error toolchain` where the root
  is hidden. **Every configuration of a case [hides its own
  files](cli.md#a-configuration-hides-its-own-files)**: one line for the directory of the
  case that holds the three files, one for the directory of each restored executable; the
  case `config` leaves each out in turn. That a program runs with the
  toolchains hidden is shown by `host-paths` and by [`checks
  isolation`](../../test-testkit/docs/checks.md#isolation). `CAS-TEST-TOOL` is the store's
  test tool, to create a store and to hash; `WORK` is a directory for everything the suite
  writes.
- `WORKSPACE` holds the revision under test, [a clean
  worktree](#the-suites-of-the-test-product); the harness only reads it, and adds its fixture
  projects to copies of it. A fixture project is a directory of
  [`tests/acceptance/fixtures/`](../tests/acceptance/fixtures/README.md), whose build file and
  test file are kept under other names, since a file named `build.sexp` marks a project
  wherever it lies.
- It reads the class of a run from the line of the command, and nothing of the product decides
  whether a case passes: the listing of processes, the reading of statements and of reports, and
  the comparison of output directories are the harness's own.
- Without a `CASE` every case is run.

## What the harness observes by itself

**A scenario that passes says what the scenario asserted, and the harness cannot see into it.**
Where a criterion of the milestone is about what happened, the harness has an observation of
its own, and a case passes on that observation: the line `pass` is not enough. A review of the
suite injected 21 errors in the product and in the scenarios, of which 12 passed; each means
below names those that it is there for.

### The listing after a request

Made after every request of the suite, whatever its ending, and at the instants that the
cases of [criterion 9](#where-each-criterion-is-shown) name.

| What | How the harness lists it | Nothing left means |
|---|---|---|
| processes | **The harness starts every request under a reaper**: a process of its own that has made itself the child subreaper (`prctl`, `PR_SET_CHILD_SUBREAPER`) before it starts the command, or the tracer of the command. A process that the command started, directly or not, and whose parent has ended is then a child of the reaper, whatever session or group it made. The listing is the descendants of the reaper in `/proc`, by their parent numbers. | When the process of the command has ended, the reaper has no descendant that lives but the tracer. A terminated process that its parent has not collected is gone. |
| namespaces | A namespace lasts while a process is in it or a mount holds it. The first is the listing of processes. For the second, and for a process that would have joined one: the identities of the user, process, IPC and mount namespaces that the live snapshot recorded, from the supervision record and from `/proc/PID/ns` of each process of the run, are looked for in `/proc/PID/ns` of every process that the harness can read; and the `nsfs` lines of `/proc/self/mountinfo` are compared with those before the request. | No process is in a namespace of the run, and no `nsfs` mount was added. |
| mounts | The lines of `/proc/self/mountinfo` whose mount point or whose root lies under the directory of the suite, before and after. | The same lines. |
| files | An exact listing, by `find`, of every directory that the configuration of the request names and that is the test product's: `work`, `passes` with its parent, and the directory of the case that holds them. | `WORK` holds `requests`, `package`, the second empty, `out`, `trace` when a program wrote one, and no `run`. **When the index was there before the request, or a run of the request was of a scenario `:with-workspace`**: `PASSES` holds `format`, `tmp`, empty, and under `entries` exactly one entry for each key that a line `pass` of the suite printed for this index, a line whose key is the word `by-name` giving none; its parent holds no `NAME.init.N`. **Otherwise**, after a request whose every run is by name on a `PASSES` at which nothing was: nothing is at `PASSES`, and its parent holds what it held. `WORK/out` holds exactly the files that the [layout](cli.md#the-output-directory) gives the runs of the request. The directory of the case holds no name that the case did not make. |
| files elsewhere | In a traced request: every call of the command, of the holder and of the supervisor that creates a name and succeeds (`openat` with `O_CREAT`; `openat2` whose flags create, truncate or open to write, or are not given by the trace; `mkdir`, `mkdirat`, `symlink`, `symlinkat`, `link`, `linkat`, `mknodat`, `rename`, `renameat2`), with its path as the tracer resolves it. | Each of these paths lies under `WORK`, under `PASSES` or its parent, or under the store, where the store's library publishes the files of a pass and of a copy. |

- **The output of a request lasts until the next request on its work directory**: a case that
  compares the outputs of two requests reads copies of them. The frame makes one of `WORK/out`
  and one of `WORK/trace` after each request, beside its other evidence.
- **A case that asks without a label is given a workspace whose test files it chose**: the
  default frame adds the known-bad corpus, whose scenarios fail on purpose, to every copy of
  `WORKSPACE`; a request without a label on such a copy asks for them and fails. The rows of
  [`reuse`](../../test-testkit/docs/checks.md#acceptance) that ask without a label use a
  fixture workspace without the corpus, in which every scenario asked with the workspace
  passes.
- **How the listing reads the host**, so that it says what it claims:
  - **A process whose first thread has ended while others run is alive**: the system shows it
    in the state of a terminated process, and it is not one.
  - **The command has a process group of its own, and is ended with `SIGKILL` if the reaper
    ends**: nothing that the harness started outlives the harness.
  - The namespaces that are read are the four of the table, of users, of processes, of IPC
    and of mounts. That of the children of a process is not.
  - **A namespace is looked for at the time of the check, never later**: the kernel may give
    its number to another once it is gone.
  - **The root of a mount, in `mountinfo`, is a path within its file system and not on the
    host**: "lies under the directory of the suite" is checked by the device of the mount and
    the directory that the path stands for there, not by comparing the two texts.
  - **The listing of files is of a tree that nothing changes any more**: an entry that
    disappears while it is listed is an error of the listing, not an absence.
- **In a traced request the listing of processes is made when the command ends, not when the
  tracer does**: a tracer that follows children waits for one that was left, and would hide it
  behind a delay. The harness knows the process of the command by its number and its start
  time and looks at it every 20 ms.
- A process that the listing finds is a failure of the case, reported with its command line;
  the harness may then end it, by a descriptor of the process, since it is a descendant of its
  own reaper.
- **The limit**: no listing covers the host. A file that the product would create at a path
  that no option names is seen only in a traced request, and only for the three processes
  whose paths the tracer resolves; what the runner, the backend and a command create is in
  the tables of calls that [the external suites](#the-suites-of-the-test-product) check call by call.
  `--store`, `--index` and `--scratch` are the engine's and the store's, and are not listed.

Errors 04 and 04b of the review (a process left in a session of its own) are found by the
listing of processes; error 05 (a file left in the index of passes) by the listing of files.

### Time

The harness has a clock of its own, `CLOCK_MONOTONIC`. **`T0` is the instant at which it sees
the supervision record of a run**, `WORK/run/supervision`, which the holder writes just before
it lets the supervisor go; it looks every 20 ms. The supervisor reads its clock for the
deadline a moment before, and the runner starts its own a moment after: both are within the
margins below.

| Scenario of the corpus | Declared | The harness asserts |
|---|---|---|
| `exceeded-deadline` | soft 3,000 ms, grace 3,000 ms | the line `soft-deadline` is in `WORK/run/out/report` no sooner than `T0` + 2,500 ms and no later than `T0` + 4,500 ms; its own time in the report is from 3,000 to 3,500; the runner of the snapshot has ended no sooner than `T0` + 2,500 ms and before `T0` + 5,500 ms, with its statement, the `log` of its `finally` and `end timeout`: it ended by itself within the grace |
| `outlasted-grace` | the same | the runner of the snapshot is alive at `T0` + 5,500 ms and has ended at `T0` + 9,000 ms; there is no statement and no `end` |
| a command killed, in `cleanup` | | every process of the snapshot has ended within 5,000 ms of the kill, before any other command is started on the work directory |
| a request that planning refuses | evaluation time limit 20,000 ms | the request ends within 10,000 ms: see [criterion 1](#where-each-criterion-is-shown) |

- **Each bound has a lower and an upper side**, and its margin is less than half of what it
  bounds: a hard deadline that is twice as long, or that comes at half its time, is outside.
  A case that needs more margin on a host says so by failing; the bound is not widened.
- These are errors 15 (a hard deadline of 12 s for 6), 16 (a kill at about 3 s), 17 (a soft
  deadline 2 s late) and 21 (a killed command whose run lived on to its own deadline).

### The oracle of the host

For `installed-evaluates`, the harness makes the bundle that the criterion compares with:

1. It assembles the fixture workspace on the host, from the verification checkout and by the
   [table of the scenario](../../build-systemtest/README.md#installed-evaluates): the files of
   `build-systemtest/fixtures/evaluation`, the stand-in build files under their names, the
   modules of `foundation/sexp-lang` and the three vocabulary modules of `build-engine`.
2. It runs `HLAB-BUILD evaluate --config FILE --workspace DIR --emit FILE` there, with an empty
   environment: **the bundle of the host**.
3. It takes the bundle of the run from what [the scenario
   exports](../../build-systemtest/README.md#installed-evaluates): the bytes of the last `run`
   of the report in `environment-host.stdout`, by the offset and the length of its `done`,
   which are the hexadecimal of the bundle that the installed engine wrote.
4. It compares the two, byte for byte, and their digests as `CAS-TEST-TOOL` gives them. It
   also checks in the report that the first `run` is the installed engine, that the
   `read-bytes` of `installed.bundle` gave the size of the bundle of the host, and that the
   bytes exported are of that size.

This is error 14 (a scenario that compares a bundle with itself): the harness no longer rests
on the comparison that the scenario makes. **The limit**: the harness sees the bytes that the
scenario exported. That they are those of the file that the installed engine wrote is the
scenario's word, held by the order and the arguments of its operations in the report.

### What a command sees

- **The paths of a request are probed from inside**, in the case `host-paths`: the list that
  the probe of the corpus is given holds, beside the hidden paths of the configuration, the
  workspace, the directories of the lines `store`, `index`, `passes` and `scratch`, and the
  directory of the toolchains, each as a directory that must be seen empty while the host has a
  file in it; `WORK/requests`, `WORK/out` and `WORK/run/in` as absent, since a work directory
  [shows the way to the environment and no more](../../test-backend-process/docs/process.md#hidden-paths);
  and **what
  a configuration must hide of itself**, the configuration, the two files of `build-config`
  and `package-config` and the directories of the two executables, each found empty from
  inside, by the lines that [the command asks
  for](cli.md#a-configuration-hides-its-own-files). The check
  of the list file stays. This is error 10 (a backend that hides by name).
- **What an environment holds is printed by its commands**, in `fresh-environments`: the
  harness compares, for each `run` of the report, the bytes of that command in
  `environment-box.stdout` with what [the scenario
  says](../../build-systemtest/README.md#fresh-environments) that start must see. This is
  error 18 (an assertion dropped from the scenario).

### A fault for each assertion

For `distribution`, and wherever a case shows that a scenario fails on a fault:

- **One fault makes one assertion fail**, and the harness says which: the request must print
  `failure`, and the `error :test/failure` of the report must be the one assertion that the
  fault is for, by its message and its place, and the only one.
- A fault is an edit of one definition of the scenario namespace in the workspace of the
  case, which [the scenario keeps](../../build-systemtest/README.md#distribution) apart for it.
- **The fault of a library from elsewhere**, one for `libc.so.6` and one for `libm.so.6`:
  the program is started through the loader of the bundle as [its launcher starts
  it](../../build-engine/docs/rules.md#ocaml-archives-links-and-tests), with the same options
  but `--library-path 'apart-m:$ORIGIN'`, or `apart-c` for the other, and with `LD_DEBUG`
  still set. The loader splits that list before it expands `$ORIGIN`, so one library is
  initialised from a copy outside the bundle and everything else is as in the run that
  passes. Only the assertion on where that library was initialised from fails. A fault that
  unsets `LD_DEBUG` shows nothing of it: the assertion on the transfer of control fails first.

This is error 19 (the assertion on the bundled libraries dropped, with every fault still
failing).

## Where each criterion is shown

For each criterion of the milestone M0007: the case of this suite and what the harness
observes by itself, then the cases of the lower suites that show the same thing at their
level, which a build of the product and [the suites](#the-suites-of-the-test-product) run. A lower case is named where the
command level need not repeat it, and says why.

| # | Case, and what the harness observes | Lower suites | Not shown from outside |
|---|---|---|---|
| 1 | `planning`: each refusal with its place, and no run directory, no holder and no runner in the trace. **No procedure is called**: a request for a scenario whose test takes no parameter and computes without end, and for one that check 3 refuses, ends with that refusal and no other line within 10,000 ms, under a time limit of 20,000 ms (error 11). | `test-engine:plan`, the cases `P4 …`. | A procedure that planning would call and that ends at once: a call without capability has no effect but its time. |
| 2 | `installed-evaluates`: [the oracle of the host](#the-oracle-of-the-host); a second request hits. `host-paths`: [the paths of the request probed from inside](#what-a-command-sees), and the list file. | `test-backend-process:isolation`, the hidden directory, file and links of the conformance tests; `checks isolation`, `process.relocatable-with-hidden-toolchain`. | |
| 3 | `ordered-steps`: the events of the report, with the log of each body between its own. | [The steps](../../test-runner/docs/runner.md#checks) of `test-runner:runner`. | |
| 4 | `reuse`: the keys that change for each row of [what a second request does](cli.md#what-a-second-request-does). The macro that is edited is one that a scenario uses, `step`, by its expansion, and the runs pass again. The fields changed are `:grace-ms` and `:runner-memory-bytes`, the one field that reaches the key by a field of its own. | **Each field of a run changes its key**: `test-engine:run-key`, the vectors `scenario-…` of `key.tsv`, `scenario-memory` among them, and the case of each field. The command level shows the two routes, not each field: error 08 is found there. | |
| 5 | `fresh-environments`: [what each start printed](#what-a-command-sees), and the start number of each operation. | `test-backend-process:isolation`: [each start has its own copy](../../test-backend-process/docs/process.md#checks). | |
| 6 | `capability`, `corpus`. | | |
| 7 | `corpus`: the line, the statement and the last event of each row, and [the time](#time) of the two deadlines. | `test-engine:classification`. | |
| 8 | `effects`. | | |
| 9 | `corpus`, `cleanup`: [the listing](#the-listing-after-a-request) after each ending, and the endings below. | `checks supervision`: `real record lists a live run; kill the program during C10`, `kill the supervisor during C10`, `kill the holder during C10`, `second acquire waits during a run and removes it immediately after command death`; `STEP: SIGKILL at entry`, a kill at each step. | Files at paths that no option names: [the limit](#the-listing-after-a-request). |
| 10 | `corpus`: `exceeded-deadline` and `outlasted-grace`, by [the time](#time) of the harness. | `checks supervision`: `S9 spends the remaining deadline and S11 adds no grace`, `the deadline covers the program paused before execve`; `test-runner:runner`, `the soft deadline is armed during loading`. | |
| 11 | `distribution`: [a fault for each assertion](#a-fault-for-each-assertion). | The shell case `distribution` of `hlab-build`, for what stays. | |

**The endings of criterion 9**, each from a live run whose snapshot the harness took:

| Ending | The harness does | And asserts |
|---|---|---|
| the interpreting process is killed | kills the runner | the line `infrastructure-error`; the listing, with nothing left and no `WORK/run` |
| it exhausts its memory | lets it allocate | the same |
| the supervisor is killed too, the command alive | kills the supervisor: the kernel ends the interpreting process with it, and no instant has one dead and the other waiting | the same: the run directory is removed by the command |
| nothing is left to remove it | kills the command: the kernel ends the holder, then the supervisor and the run | within 5,000 ms, no process of the snapshot, no namespace and no mount; **`WORK/run` is there, with exactly the files of the live listing**: only the run directory is left. Then the next command on the work directory removes it before its own run. |

"Leaves only the action directory, which the engine removes" has two halves here. While the
command lives it removes the run directory at once, and the state between is an instant of
its own that nothing outside sees. It is seen where the command is dead: the fourth row.

## The known-bad corpus

One fixture project, `corpus-systemtest` of a product `corpus`, whose scenarios each end in one
class. The harness asks for each and checks the line of the command, the statement and the last
event of the report.

| Scenario | What its test does | Line | Statement | Report ends with |
|---|---|---|---|---|
| `passes` | returns | `pass` | `pass` | `end pass` |
| `failing-assertion` | `(is (= 1 2))` | `failure` | `failure`, with the message of the assertion | `end failure` |
| `uncaught-error` | raises an error of another category, with a cause | `failure` | `failure` | `end failure` |
| `exceeded-deadline` | computes without end, with a `finally` that logs | `timeout` | `timeout` | `end timeout`, after `soft-deadline` and the log |
| `outlasted-grace` | computes without end, with a `finally` that sleeps past the grace | `timeout` | none | no `end`: the report is unfinished |
| `crashed-environment` | runs a command that sleeps; the harness kills the helper of that command, which it finds from the supervision record | `infrastructure-error` | `infrastructure-error` | `end infrastructure-error`, after `lost` |
| `killed-runner` | runs a command that sleeps; the harness kills the runner | `infrastructure-error` | none | no `end` |
| `refused-capability` | anything; the configuration states `unprivileged-namespaces` absent | `unavailable`, with the capability | no file | no file |

- **A crashed environment** is an environment that the backend reports
  [lost](../../test-runner/docs/backends.md#failures): with `process`, a command whose helper
  or first process was killed from outside. Nothing that a scenario runs can cause it.
- **A refused capability** is the host capability of the backend, stated absent: the class
  `unavailable`. A procedure that uses a capability value that was revoked gets an ordinary
  error, and is a failure like another.
- Each run of the corpus but `passes` leaves the index of passes as it was.

## The suites of the test product

**Until the test product is judged by scenarios, the suites of
[`test-testkit:checks`](../../test-testkit/docs/checks.md) are commands, each started by
whoever changes the test product** (HOMELAB-ADR-0011; the milestone that moves their cases to
scenarios removes this section). Nothing starts them for a person, nothing orders them, and
[`hlab-test`](cli.md) does not run them: a revision that changes the test product is good
when they pass and `hlab-test` does.

- They run on what four builds of the clean worktree restore, with the installed engine of
  [the host](host.md), each into an `--out` of its own. `hlab-build build --product test`
  restores what the test product builds, its `--out` being `OUT` below, and the unit suites of
  the product run in that build. **It restores none of the three executables of other products
  that the suites ask for**: each comes from the build of its product, at this path under that
  build's `--out`.

  | Executable | `--product` | Path |
  |---|---|---|
  | `HLAB-BUILD` | `build` | `build-cli/hlab-build/hlab-build` |
  | `HLAB-PACKAGE` | `package` | `package-cli/hlab-package/hlab-package` |
  | `CAS-TEST-TOOL` | `content-addressed-store` | `content-addressed-store-testkit/tool/cas-test-tool` |

  `HLAB-TEST` is `OUT/test-cli/hlab-test/hlab-test`.
- **`WORKSPACE` and `SOURCES` are a clean worktree of the revision under test**, as `git
  worktree add` gives it, **never a checkout whose root holds what its version control
  ignores**: `acceptance` copies `WORKSPACE` whole for each case, and would copy that with it.
- The first is `checks acceptance`, with the arguments [above](#the-acceptance-suite). It has
  no injection matrix: those are the other suites. It takes about twenty minutes.
- None is skipped: a suite that cannot run fails.

<a id="what-comes-before-the-scenarios"></a>**What no scenario judges.** The runner of a
request is built from the workspace that the scenarios judge, and it evaluates each test with
the language of that workspace. A scenario is therefore no judge of what its runner is made
of: a mistake there can make every assertion pass. Two things are judged from outside the
scenarios:

| What the runner is made of | Judged by |
|---|---|
| the language, `foundation/sexp-lang` | its fourteen native test targets, every target of its build file that is a test, which stay native (HOMELAB-ADR-0011) |
| the test product | its unit suites and the suites of this section |

- **A scenario that passes says nothing of the language**, and one of
  `foundation/sexp-lang` is the bar for [the host of its tests
  alone](../../../foundation/sexp-lang/docs/scenarios.md#the-bar).
- **One build that fails hides every verdict of a request**: the test command plans a request
  whole before any run starts (TEST-ADR-0002), so a target that a scenario names and that
  does not build ends the request without a line of a run and without the line `planned`;
  the lines `by-name` and those of the two programs may have been written. It is meant: the
  request fails, and the engine's diagnostic names the target. The scenarios are asked again once it
  builds.

**The suites show the fault matrices of the product**: that nothing is left behind a run and
that a kill at any point is survived (criteria 9 and 10 of the milestone M0007) rest on these
suites, and nothing else runs them again when the code changes.

| Suite, under `system/` | Arguments | Shows |
|---|---|---|
| `test-testkit:checks`, `supervision` | `TRACER TABLES DRIVER WORK` | a failure and a kill at each call of a run |
| `test-testkit:checks`, `passes` | `TRACER TABLES PROBE CAS-TEST-TOOL WORK` | the same for the index of passes; its modes and its mounts |
| `test-testkit:checks`, `small` | `TRACER PROJECTS-TEST REQUEST-TEST PLAN-TEST SOURCES WORK` | the reading of the workspace under failed calls; a mount under a `modules/` directory; the removal and the lock of a request under failed calls; a failed read of the package manager's output |
| `test-testkit:checks`, `runner` | `TRACER RUNNER-TEST WORK` | the runner when it cannot report, and its signals |
| `test-testkit:checks`, `isolation` | `TRACER TABLES ISOLATION-TEST RELOCATABLE-PROBE TOOLCHAINS WORKSPACE STORE WORK` | what a command sees, and a failure at each call of the backend |
| `test-testkit:checks`, `vectors` | `CAS-TEST-TOOL SOURCES WORK` | that the committed vectors of the product are what the encoders write |
| `test-testkit:checks`, `formats` | `CAS-TEST-TOOL SOURCES WORK` | the readers and the writers of the testkit, held to those vectors |
| `test-testkit:checks`, `tracer` | `TRACER WORK` | the tracer, by its command line |

- `CAS-TEST-TOOL` is the restored test tool of the store,
  `content-addressed-store-testkit:tool`, and
  [`DRIVER`](../../test-testkit/docs/checks.md#supervision) is
  `OUT/test-engine/supervision/test`.
- `TRACER` and `checks` are the restored `test-testkit:tracer` and `test-testkit:checks`, and
  [`RUNNER-TEST`](../../test-testkit/docs/checks.md#runner) is `OUT/test-runner/runner/test`.
- [`PROBE`](../../test-testkit/docs/checks.md#passes) is the restored `test-engine:passes-probe`,
  and `TABLES` is `system/test-testkit/tables` of the clean worktree.
- [`ISOLATION-TEST` and `RELOCATABLE-PROBE`](../../test-testkit/docs/checks.md#isolation) are
  `OUT/test-backend-process/isolation/test` and the directory
  `OUT/test-backend-process/relocatable-probe`; `TOOLCHAINS`, `WORKSPACE` and `STORE` are the
  root of the toolchains, the clean worktree, and the store that the executables were built
  in.
- `PROJECTS-TEST`, `REQUEST-TEST` and `PLAN-TEST` are the executables that the build restored
  for the targets `test-engine:projects`, `test-engine:request` and `test-engine:plan`, whose rule
  [exports the test executable](../../build-engine/docs/rules.md#ocaml-archives-links-and-tests) under
  the name `test`: `OUT/test-engine/TARGET/test`.
- `SOURCES` is `system/test-engine` of the clean worktree for `small`, and `system`
  for `vectors` and `formats`.
- `WORK` is, for each suite, a path of its own at which nothing exists: the suite creates it.
  Every path is absolute.
- A suite passes when it exits with status 0.
- **The suite `isolation` compares the whole mount table of the host**: when a service of the
  host changes it during the suite, `systemd-tmpfiles-clean` for one, two of its cases fail,
  and the suite is run again.

**Each suite of the testkit is a subcommand of
[`checks`](../../test-testkit/docs/checks.md), which builds nothing.** They replaced the shell
suites of the product, whose [removals](../../test-testkit/docs/checks.md#removals) have each
the table of their verifier. None is left in shell.

- They need no `strace` and no Perl of the host: the
  [tracer](../../test-testkit/docs/tracer.md) is the project's own.
  [`test-testkit`](../../test-testkit/README.md#how-it-is-built-and-run) says what they need, and
  [the host document](host.md#what-the-host-must-have) what the whole of it does.
- **One check of another product is no scenario and is started by nothing**: the store's
  [ownership
  program](../../../foundation/content-addressed-store/docs/scenarios.md#the-one-native-case-ownership),
  which needs `unshare`, `newuidmap` and `newgidmap` of the host, which neither the `PATH` of
  a build action nor an environment has. Whoever changes what it checks starts it by hand, as
  the store's document says, until an environment can give a command a second owner.
