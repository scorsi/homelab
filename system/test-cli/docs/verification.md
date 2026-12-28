# Verification

What checks the test product from outside it (HOMELAB-ADR-0008): the acceptance suite of the
command, with its known-bad corpus, and the step of the handoff replay. The checks themselves
are listed where each part is specified:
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
product, as the suites of [`hlab-build`](../../build-cli/tests/acceptance/README.md) and of
`hlab-package` do. It replaced a shell script, since no test code stays in shell or Perl (the
owner, 2026-12-25). Everything that this document asks of "the harness" binds that program.
**"Independent of the runner" is a rule of linking**: the harness [links nothing of the test
product](../../test-testkit/README.md#what-it-may-link-and-what-it-may-not) and is started on
the host, by no run.

```
checks acceptance HLAB-BUILD HLAB-PACKAGE TEST-COMMAND TOOLCHAINS CAS-TEST-TOOL TRACER
                  WORKSPACE WORK [CASE...]
```

- `HLAB-BUILD`, `HLAB-PACKAGE` and `TEST-COMMAND` are restored executables; `TOOLCHAINS` is the
  directory of the pinned toolchains, which the build configurations name. **The test
  configuration hides it only for the requests whose scenarios build nothing**: a scenario
  that makes the engine build, as `build-systemtest:distribution`, [needs it
  seen](cli.md#toolchains). **The test configuration of a case has one `hidden-path`,
  `TOOLCHAINS`, and none in the two cases whose requests hold that scenario**,
  `build-systemtest` and `distribution`: its second test builds inside an environment, and
  fails with `error toolchain` where the root is hidden. That a program runs with the
  toolchains hidden is shown by `host-paths` and by [`checks
  isolation`](../../test-testkit/docs/checks.md#isolation). `CAS-TEST-TOOL` is the store's
  test tool, to create a store and to hash; `WORK` is a directory for everything the suite
  writes.
- `WORKSPACE` holds the revision under test; the harness only reads it, and adds its fixture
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
| files | An exact listing, by `find`, of every directory that the request names and that is the test product's: `--work`, `--passes` with its parent, `--out`, and the directory of the case that holds them. | `--work` holds `requests` and `package`, the second empty, and no `run`. `--passes` holds `format`, `tmp`, empty, and under `entries` exactly one entry for each key that a line `pass` of the suite printed for this index; its parent holds no `NAME.init.N`. `--out` holds exactly the files that the [layout](cli.md#the-output-directory) gives the runs of the request. The directory of the case holds no name that the case did not make. |
| files elsewhere | In a traced request: every call of the command, of the holder and of the supervisor that creates a name and succeeds (`openat` with `O_CREAT`; `openat2` whose flags create, truncate or open to write, or are not given by the trace; `mkdir`, `mkdirat`, `symlink`, `symlinkat`, `link`, `linkat`, `mknodat`, `rename`, `renameat2`), with its path as the tracer resolves it. | Each of these paths lies under `--work`, `--passes`, its parent or `--out`, or under `--store`, where the store's library publishes the files of a pass. |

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
  the tables of calls that [the external suites](#the-handoff-replay) check call by call.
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
  the probe of the corpus is given holds, beside the hidden paths of the configuration,
  `--workspace`, `--store`, `--index`, `--passes`, `--scratch`, `--out`, the directory of
  `--trace` and the directory of the toolchains, each as a directory that must be seen empty
  while the host has a file in it, and `WORK/requests` and `WORK/run/in` as absent. The check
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
level, which the [handoff replay](#the-handoff-replay) runs. A lower case is named where the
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

## The handoff replay

**The replay is the gate until [the gate](gate.md) is written**: that document says what
takes its place, step by step, and what of it becomes the scenario `handoff`.

`bootstrap/tests/handoff-replay.sh` gains, after the acceptance of `hlab-package`, what it has
for the package product, with the restored engine 1 and the restored `hlab-package`:

1. **Build the `test` product**: `run_build --product test`, on the store and the index of the
   package stage, which hold what `test-engine` links. Every target of `test-engine`,
   `test-runner`, `test-backend-process`, `test-cli` and `test-testkit` is built and every
   unit suite run; the expected runs are the test targets of their build files, written as
   the script writes those of `package-manager`.
   - **It is two requests.** `test-testkit:box-units` and `test-testkit:tracer-units` trace
     their own children, and a process has one tracer: they cannot run under the `strace` of
     the replay. The first request, traced, names every target of the product but those two.
     The second, not traced, is the product, and executes those two alone.
   - **The launches of those targets are not counted**: the limit of the replay's count of
     launches for this product. What they run is the tracer on their own fixtures, whose
     processes are what the tests judge. Their requests and their reported actions are checked.
2. **A second build of the product executes nothing** and restores the same files.
3. **Run the acceptance suite** of this document, on the clean extraction of the revision,
   which is its `WORKSPACE`, with the engine, `hlab-package`, the `test-command` that step 1
   restored, the toolchains and the store's test tool. It has no injection matrix: those are
   the suites of step 4. It takes about twenty minutes.
4. **Run the external suites of the product**, each from the verification checkout, in the
   order of the table below. None is skipped: a suite that cannot run fails the replay.
5. **Ask the test command for the scenarios of the gate**, once, with the labels of the
   gate's list: the restored `test-command`, engine 1 as `--hlab-build`, `hlab-package`, the
   clean extraction as the workspace, and a test configuration that hides nothing of the
   toolchains, since some of these scenarios build. **Each run that was asked for must have
   its line, and that line must be a `pass`**: the engine's own lines are [on the same
   output](cli.md#standard-output-and-standard-error) and are not judged. It comes after
   steps 3 and 4: the scenarios of the other products rest on a test product that its own
   outside checks have just passed. The scenarios are those of every test file of the
   workspace that `gate.labels` names, [wherever a test file may
   lie](../../test-engine/docs/test-files.md#a-test-file-needs-no-build-file): in the projects
   of `foundation/` and of `system/`, and in `bootstrap/`, which has no build file.

<a id="what-comes-before-the-scenarios"></a>**What comes before the scenarios.** The runner
of step 5 is built from the workspace that the scenarios judge, and it evaluates each test
with the language of that workspace. A scenario is therefore no judge of what its runner is
made of: a mistake there can make every assertion pass. Two things are judged from outside
the scenarios, and before them:

| What the runner is made of | Judged by | Where in the replay |
|---|---|---|
| the language, `foundation/sexp-lang` | its fourteen native test targets, every target of its build file that is a test | **asked for by name, in a build of their own**, before the build suite and the products: on an empty store, so that each runs. Their expected runs are written as those of the other products, and a build of the whole product `sexp-lang` must then execute nothing: no test target is left out |
| the test product | its unit suites, the acceptance suite and the external suites | steps 1, 3 and 4 |

- A failure of either stops the replay before step 5: the scenarios are not asked of a
  runner that is known to be wrong.
- **A scenario that passes says nothing of the language**, and one of
  `foundation/sexp-lang` is the bar for [the host of its tests
  alone](../../../foundation/sexp-lang/docs/scenarios.md#the-bar).
- **One build that fails hides every verdict of step 5**: the test command plans a request
  whole before any run starts (TEST-ADR-0002), so a target that a scenario names and that
  does not build ends the request without a line for any label. It is meant: the replay is
  red, and the engine's diagnostic names the target. The scenarios are asked again once it
  builds.

**One check of another product is run by the replay itself, outside the engine and outside
the test command**: the store's [ownership
program](../../../foundation/content-addressed-store/docs/scenarios.md#the-one-native-case-ownership),
which the engine builds with the store's product and which the replay starts in an empty
directory with `PATH` and `LC_ALL=C` alone. It needs `unshare`, `newuidmap` and
`newgidmap` of the host, which neither the `PATH` of a build action nor an environment
has. It is no scenario for that reason alone, and becomes one when an environment can
give a command a second owner: later, outside the milestone M0007.

**A green replay shows the fault matrices of the product**: that nothing is left behind a run
and that a kill at any point is survived (criteria 9 and 10 of the milestone M0007) rest on
these suites, and nothing else runs them again when the code changes.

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
| `test-testkit:checks`, `labels` | `WORKSPACE GATE ON-DEMAND WORK` | that every scenario of the workspace is asked for by the gate, or is listed as asked for by hand |

- `CAS-TEST-TOOL` is the restored test tool of the store, and
  [`DRIVER`](../../test-testkit/docs/checks.md#supervision) is
  `OUT/test-engine/supervision/test`.
- `TRACER` and `checks` are the restored `test-testkit:tracer` and `test-testkit:checks`, and
  [`RUNNER-TEST`](../../test-testkit/docs/checks.md#runner) is `OUT/test-runner/runner/test`.
- [`PROBE`](../../test-testkit/docs/checks.md#passes) is the restored `test-engine:passes-probe`,
  and `TABLES` is `system/test-testkit/tables` of the verification checkout.
- [`ISOLATION-TEST` and `RELOCATABLE-PROBE`](../../test-testkit/docs/checks.md#isolation) are
  `OUT/test-backend-process/isolation/test` and the directory
  `OUT/test-backend-process/relocatable-probe`; `TOOLCHAINS`, `WORKSPACE` and `STORE` are the
  root of the pinned toolchains and the workspace and the store that those were built from and
  in.
- `PROJECTS-TEST`, `REQUEST-TEST` and `PLAN-TEST` are the executables that step 1 restored for
  the targets `test-engine:projects`, `test-engine:request` and `test-engine:plan`, whose rule [exports
  the test executable](../../build-engine/docs/rules.md#ocaml-archives-links-and-tests) under
  the name `test`: `OUT/test-engine/TARGET/test`.
- `SOURCES` is `system/test-engine` of the verification checkout for `small`, and `system`
  for `vectors` and `formats`.
- `WORK` is, for each suite, a path of its own at which nothing exists: the suite creates it.
  All lie under the work directory of the replay, and every path is absolute.
- A suite passes when it exits with status 0; the replay keeps its output in a log, as it does
  for the acceptance suites.

**Each suite of the testkit is a subcommand of
[`checks`](../../test-testkit/docs/checks.md), which builds nothing**: step 1 restores
`test-testkit:tracer`, `test-testkit:checks` and the test executables that they drive, and
this step starts each subcommand once. They replaced the shell suites of the product, whose
[removals](../../test-testkit/docs/checks.md#removals) have each the table of their
verifier. None is left in shell. Step 3 is `checks acceptance`, with the arguments
[above](#the-acceptance-suite).

- The test product needs no `strace` and no Perl of the host: the
  [tracer](../../test-testkit/docs/tracer.md) is the project's own. The replay keeps them
  for its own observation of the builds.

**What these suites need of the host**, which the replay checks with its other prerequisites,
before anything is built:

| Need | Checked by |
|---|---|
| `strace`, `perl`, `unshare`, `mount`, `umount`, `flock`, on x86-64 Linux | their presence, and `uname -m` |
| unprivileged user, process and IPC namespaces | `unshare -Urpfi true` |
| an unprivileged private mount namespace, in which a bind mount can be made and removed | `unshare -Urm --propagation private true`, then a `mount --bind` of a directory on itself and its `umount`, in such a namespace |
| `strace` that follows a child into such namespaces | `strace -f` of `unshare -Urpfi true` |
| unprivileged `seccomp` filters, for one case of `checks supervision` | a process that sets one and sees its read fail |
| a process may trace its children, for the tracer of the suites and of the scenarios that place it | `/proc/sys/kernel/yama/ptrace_scope` holds 0 or 1, or is not there |
| `strace` that fails a call of a child | the same with an injected `EIO` at the child's `unshare`: the child must see it |
| Linux 6.9 or later, for `checks supervision`, which signals a process group by a descriptor | `uname -r` |

**A limit of the gate: nothing may change a directory that leads to the toolchains while it
runs.** The engine stops, `error inputs-changed DIRECTORY`, when such a directory changes in
its mode, its owner, its times or its place, and the daily cleaning of `/tmp` by the system
does that to `/tmp` itself: a gate whose work directory lies under it failed once so. It is
a failure of the host and not of the revision: the line names a directory above the work
directory, and the gate is run again. A work directory that no service of the host cleans
does not meet it.

The script has the exact commands. The capability of the host that the `process` backend
needs is the second and the third rows. `strace` and Perl serve the replay's own observation
of the builds; [`test-testkit`](../../test-testkit/README.md#how-it-is-built-and-run) needs
neither, and says what it needs.

What changes in the lists of the script, by its own rules:

| List | Change |
|---|---|
| `observed_processes`, the archives that launch two processes | Each library of the product that has C stubs is one more: `test-engine:library`, `test-backend-process:library`, and `test-runner:library` if it has stubs. |
| `expected_convention_changes`, `ocaml-library-convention` | The libraries of the product that use `library-fields` are `declared`; every target of the product that links one is `affected`. |
| `expected_historical_affected`, the two header edits | `test-engine:library` links the store's binding: it, the targets that link it and the two executables of `test-cli` are `affected`. |
| the generations, `--product build` | `build-systemtest` is of the product `build`: its `files` targets are requested, execute no action and restore their files, so the lists of executed actions do not change and the compared outputs gain those files. |
| the edits | An edit that the script makes to a source of the engine or of the store reruns no test of the `test` product, which the edits do not request. |

**The script prints 37 `PASS` lines**: 23 outside the test product, that of [the native tests
of the language](#what-comes-before-the-scenarios) among them, one for each of steps 1 to 3
and 5, one for [the hidden request](gate.md#the-hidden-request), which follows step 5, and one
for each of the nine suites of step 4, which names it. The 23 change as the suites of the
other products become scenarios of step 5: each such change states its count.
