# The runner

What executes one test of a scenario (TEST-ADR-0002, "Runner", "Capabilities", "Deadlines",
"Limits", "Classes"). The runner is a [test program](../../test-engine/docs/runs.md) of
`test-engine`: it is started in a run directory, runs one procedure of the common language with
the capabilities that the procedure asks for, writes a report as it goes, states its class and
exits.

Out of this document: who writes the inputs and from what (test files, planning, the store),
the key of a run, and the command line of the test command.

## As a test program

| | |
|---|---|
| Started as | `../in/PROGRAM`, **with no argument**, in the working directory `RUN/work`. |
| Reads | [its inputs](#inputs) under `../in`, and nothing else of the host. |
| Writes | under `../out` and in its working directory. |
| States its class | yes: `../out/statement`, [as `test-engine` reads it](../../test-engine/docs/formats.md#result-statement). |
| Exits with | `0` when it states `pass`, `1` when it states another class, `2` when it [could not state one](#when-the-runner-cannot-report). |
| Result files | `report`, and `environment-NAME.stdout` and `environment-NAME.stderr` for each environment of the declaration. |

- The runner is given everything by its inputs: an argument is refused, `error usage the runner
  takes no argument` on standard error, with status 2.
- Whoever prepares the run declares exactly these result files. The runner creates each of them
  before it loads anything, so that a pass lacks none. Each is created new, with mode `0600`:
  one that is there already is a [failure to report](#when-the-runner-cannot-report).
- The runner's own standard output and standard error hold nothing in a run that goes well:
  what it has to say is in the report.

## Inputs

All under `../in`. The runner looks at these paths and at no other entry: its own files are
wherever the run puts them.

| Path | Is | Format |
|---|---|---|
| `declaration.sexp` | What to run. | [Declaration of a run](formats.md#declaration-of-a-run) |
| `host-paths` | The paths of the host to hide. | [Host paths](formats.md#host-paths) |
| `modules/PRODUCT/A/B.sexp` | The source of the namespace `PRODUCT.A.B`. | the common language |
| `environments/NAME/PATH` | The file at `PATH` in the contents of the environment `NAME`. | any |

- **A namespace is one file**: `modules/`, then each part of its name as a path component, then
  `.sexp`. `sexp-lang.core` is `modules/sexp-lang/core.sexp`, and
  `build.acceptance.distribution` is `modules/build/acceptance/distribution.sexp`, whether its
  source lies under `modules/` or under `tests/modules/` of its project. The runner has no index
  of projects and applies no rule of layer or of visibility: planning did.
- The files are those of the import closure of the scenario namespace, `sexp-lang.core`
  included, as planning read them. `test.native` and `sexp-lang.kernel` are native and have no
  file.
- A namespace without its file is the language's refusal `namespace N cannot be found: no file
  modules/… among the inputs of the run`. The resolver accepts every require.
  - A file that is there and cannot be read gives `PATH: MESSAGE` in the place of the `no file`
    text, `PATH` being `modules/…` and the message the system's.
  - A required name that is no namespace name of the formats has no file and none is looked
    for: it is the `no file` refusal, with the path that its parts would give.
- In a location, the source of a namespace is its path here: `modules/build/acceptance/
  distribution.sexp:12:3`.
- The contents of an environment are the regular files under `environments/NAME`, with their
  execute bits: files that were placed one by one, or the root that `hlab-package` installed.
  The runner does not tell them apart. An environment without contents has no directory there.

## Sequence

| # | Step | On failure |
|---|---|---|
| 1 | Refuse any argument. | status 2 |
| 2 | Read the monotonic clock: [the start of the runner's clock](#deadlines). | |
| 3 | Create `../out/report` and write its version line. | [cannot report](#when-the-runner-cannot-report) |
| 4 | Read the declaration, then the host paths. | [refused](#before-the-test) |
| 5 | Find the backend that the declaration names. | refused |
| 6 | Create the two stream files of each environment, empty. | cannot report |
| 7 | Write the `start` event. Arm the soft deadline. | |
| 8 | Create the directories `backend` and `staging` in the working directory, with mode `0700`. Open the backend on the first. | refused |
| 9 | Start the [budget](#limits) and load the scenario namespace. | refused, or a [limit](#classes) |
| 10 | Find the test and what it asks for. | refused |
| 11 | Make the capabilities. Write `called`, then call the procedure with them. | |
| 12 | Write how the procedure ended. Revoke every capability. | |
| 13 | Write the `end` event, then the statement, and exit. | cannot report |

- The runner is one thread and never forks but through its backend.
- The stream files are opened once, at step 6, to read and to append. The runner hands their
  descriptors to its backend, [which writes to them and gives them to no
  command](backends.md#run), and reads back from them what a command wrote.
- The statement is written to `../out/.statement` and renamed to `statement`: it is there whole
  or not at all.
- The runner ends no environment when the procedure has ended: it exits, and the supervisor
  ends what is left. Revoking is not ending: at step 12 the capabilities stop being usable, and
  nothing is called on a backend.
- **The context of the backend** is made at step 8. Its `run` is the parent of the working
  directory and its `directory` the new `backend`, both as the system names the working
  directory of the runner: absolute, with no symbolic link in them. Its contents are the
  directories `../in/environments/NAME` that exist. `staging` is where the runner
  [stages](backends.md#start) the directories that a start receives, each under a number.

### Before the test

What is refused before the procedure is called. Planning loaded the same files with the same
interface and checked the same things, and the test command and the runner come from one
revision: **a refusal here is a disagreement between them, not a verdict on what is tested. It
is an infrastructure error**, never a failure. The runner writes the event `refused TEXT`, then
`end infrastructure-error`, and states that class with the reason `before the test: TEXT`.

| Step | Case | `TEXT` |
|---|---|---|
| 4 | the declaration cannot be read as a file | `declaration.sexp: MESSAGE`, the system's |
| 4 | it is no declaration | `declaration.sexp: MESSAGE`, of [`read`](formats.md#declaration-of-a-run); a refusal of the reader names the file itself, which is then written twice |
| 4 | the host paths, likewise | `host-paths: MESSAGE` |
| 5 | no backend of the runner has the name | `backend "NAME" is not in this runner, which has: A, B`, its backends in bytewise order |
| 8 | a directory cannot be created | `mkdir PATH: MESSAGE`, `PATH` being absolute and the message the system's |
| 8 | the backend cannot be opened | `backend NAME: DIAGNOSTIC` |
| 9 | the reader refuses a source | `SOURCE:LINE:COLUMN: reader refusal: MESSAGE` |
| 9 | analysis refuses a form | `SOURCE:LINE:COLUMN: analysis refusal: MESSAGE` |
| 9 | the load is refused | `SOURCE:LINE:COLUMN: load refusal: MESSAGE`, or `load refusal: MESSAGE` without a location |
| 9 | a top-level form raises | `SOURCE:LINE:COLUMN: error CATEGORY: MESSAGE`, without the location when the error has none |
| 10 | the namespace has no such definition | `NAMESPACE defines no TEST` |
| 10 | the definition is not marked `:test true` | `NAMESPACE/TEST is not a test` |
| 10 | its value is not a function | `NAMESPACE/TEST is not a function` |
| 10 | a parameter that is none of the names below | `NAMESPACE/TEST: nothing is handed for the parameter NAME` |

`CATEGORY` is the keyword in its canonical printing. An environment of the declaration named
`log` or `clock` is refused at step 4, by the format: those two names are the runner's.

A refusal is an infrastructure error **also when the soft deadline came first**, while the
backend was opened or the namespace loaded: the [classes](#classes) put it before the timeout.

### What a test is handed

The [parameters of a test](../../../foundation/sexp-lang/docs/library.md#sexp-langtest) are read
from the metadata of its definition, as `deftest` records them: the items of the first item of
`:arglists` when that item is a vector, and none otherwise. The procedure is called with one
argument for
each, in order:

| Parameter | Argument |
|---|---|
| `log` | the log capability |
| `clock` | the clock capability |
| the name of an environment of the declaration | the capability of that environment |

- The name of a parameter is all that is looked at. A test without parameter is called without
  argument: it is a pure test, which the runner runs like any other.
- An environment that no parameter names is not started and costs nothing.
- The capabilities are made at step 11 and at no other moment: loading has none to find.

## Deadlines

- **The runner's clock** is `CLOCK_MONOTONIC`, counted in milliseconds from step 2. The times of
  the report, `now` and the soft deadline are on it. It starts a little after the
  [deadline of the run](../../test-engine/docs/runs.md#the-deadline), which the supervisor
  counts from before the runner exists.
- **The soft deadline** is `:soft-deadline-ms` on that clock. The runner arms it with a timer
  (`setitimer` with `ITIMER_REAL`, so `SIGALRM`), at step 7: loading counts.
- **When it comes**, once:
  1. the runner writes the event `soft-deadline`;
  2. it asks the budget for the cancellation, `Sexp_budget.cancel`, with `:grace-ms`;
  3. an [operation](native-interface.md#operations) in progress ends: its `until` was at most
     the soft deadline, so its backend ends what it had started and returns; the runner writes
     `done … interrupted`, and the operation raises the cancellation;
  4. an evaluation that is computing notices at its next check.
- **An operation whose backend had returned is done, not interrupted.** When the deadline is
  noticed while the result of the operation is being made, the runner writes the `done` of
  what the backend returned, after `soft-deadline`, and the operation then raises the
  cancellation in the place of its result: the report says what happened in the environment,
  and the procedure never sees the result.
- **The deadline is the clock's, and the signal only one way to meet it.** Whoever first finds
  the runner's clock at or past `:soft-deadline-ms` does 1 and 2, once for the run:
  - the handler of the signal;
  - an operation whose backend returned `Expired` for the soft deadline: it waits for the clock
    to read `:soft-deadline-ms`, which is at most a millisecond away, and waits for no signal.
    The runner's clock advances as the monotonic clock of the system does; a session that is
    given a clock that stands still, in a test, never ends that wait;
  - the runner, when the procedure has ended or the load has, before it writes how.
- **After an environment was lost, the clock is not looked at**: the `lost` event is followed
  by `end` and by no `soft-deadline`.
- While the backend is opened, at step 8, there is no budget to ask: a deadline that comes then
  is written and asked for when `open_` has returned, with the time of that moment. `open_`
  [waits for nothing](backends.md#the-contract). When `open_` fails, the event is written all
  the same and nothing is asked: the run is the refusal.
- The signal may come while a backend ends what it had started: [every call that it interrupts
  is made again](backends.md#time).
- **The grace period** is what follows: the `finally` blocks run, innermost first, as [the
  language says](../../../foundation/sexp-lang/docs/language.md#cancellation). Every capability
  is still valid, and an operation called there waits for its own timeout and for nothing else.
  Every event written from `soft-deadline` on is of the grace period.
- **The runner does not end the grace period: the supervisor does.** The deadline of the run is
  the soft deadline plus the grace (TEST-ADR-0002), and at that time the supervisor kills the
  runner and everything else. Nothing is written then: the report stays without an `end`, there
  is no statement, and `test-engine` gives the class `timeout` for the deadline.
- A procedure whose `finally` blocks end within the grace is stated by the runner itself, as a
  `timeout`.
- The class is `timeout` **once the soft deadline has come before the procedure ended**, even
  when no check noticed it and the procedure returned or raised.

## Limits

| Limit | Stated in | Counts | Exhausted |
|---|---|---|---|
| processor time of the evaluation | `:limits :processor-ms` | The processor time of the runner's process, user and system, from step 9: loading and the procedure, not the commands. | `limit time` |
| memory of the evaluation | `:limits :memory-bytes` | The heap of the runner retained above its level at step 9. | `limit memory` |
| depth of the evaluation | `:limits :depth` | As the language counts it. | `limit depth` |
| memory of the runner's process | the [run](../../test-engine/docs/runs.md#the-memory-bound) of `test-engine` | The data of the process, by the system. | the runner dies or cannot go on |
| timeout of an operation | its last argument | Monotonic time from its call. | the error `:test/timeout` |
| soft deadline, grace | `:soft-deadline-ms`, `:grace-ms` | See [deadlines](#deadlines). | |

- **The budget's clock is processor time**, `Sexp_budget.start ~now` being the processor time of
  the process, in seconds. The language has one clock for its time limit and for its grace: the
  grace that the runner gives to `cancel` is therefore counted in processor time, which runs no
  faster than the monotonic clock. It cannot end before the supervisor ends the run, and the
  runner relies on no `finally` being cut by it.
- A limit of the evaluation ends it at once: no `catch` sees it and no `finally` runs. One that
  is met at step 9 before the load begins, while the evaluation is made, is a limit like
  another: `limit`, an infrastructure error.
- **The memory of the evaluation is what it retains**, as the language measures it when it
  checks: a procedure that allocates much and keeps little does not reach the limit, whatever
  it allocates, and ends by another limit or by a deadline.
- The process bound is stated above the evaluation's, by whoever prepares the run: the heap of
  the evaluation is part of the process. A runner that reaches it ends as an OCaml program does
  ([memory bound](../../test-engine/docs/runs.md#the-memory-bound)): when it can still write, it
  reports a `defect`; when it cannot, it dies without a statement. Both are infrastructure
  errors.
- The memory bound of the runner's process is the runner's alone: a backend does not let it
  bound a command.

## Classes

What the runner states, by the first row that applies.

| # | What happened | Events | Class stated | Exit | Reason of the statement |
|---|---|---|---|---|---|
| 1 | [refused before the test](#before-the-test) | `refused` | `infrastructure-error` | 1 | `before the test: TEXT` |
| 2 | an environment was [lost](backends.md#failures) | `done … lost`, `lost` | `infrastructure-error` | 1 | `environment NAME#S was lost: DIAGNOSTIC` |
| 3 | a native or the runner raised what is no error of the language | `defect` | `infrastructure-error` | 1 | `defect: TEXT` |
| 4 | the soft deadline came before the procedure ended | `soft-deadline`, then how it ended | `timeout` | 1 | `the soft deadline of N ms was reached` |
| 5 | a limit of the evaluation was exhausted | `limit` | `infrastructure-error` | 1 | `the evaluation exhausted its KIND limit` |
| 6 | the procedure ended on an error that nothing caught | `error`, with its frames and causes | `failure` | 1 | the message of the error |
| 7 | the procedure returned | `returned` | `pass` | 0 | none |

- Rows 2 and 3 come before row 4: a run that broke is not a timeout, even in its grace period.
  Row 4 comes before 5 to 7: what a procedure does after the soft deadline does not change its
  class.
- **Every uncaught error is a failure**, a `:test/failure` of an assertion like any other
  category: a `:type` error of the scenario, a `:test/timeout` that it did not catch, a
  `:capability` error. The `error` event has its category, message, data, location, the frames
  of its trace and its causes.
- **The runner writes at most 64 frames of a trace, and at most 8 causes.** The frames of the
  error, and of each cause, are written innermost first; when a trace has more than 64, a
  `frames-omitted` event follows the 64th with the count of the others. The causes are written
  from the error outwards; when there are more than 8, a `causes-omitted` event follows the
  frames of the 8th with the count of the others.
- The data of an error is written in its canonical printing, which the report cuts as any text.
- A failure whose error has an empty message is stated without a reason: a statement has no
  empty one.
- The value that the procedure returns is not looked at.
- An environment lost and a defect end the evaluation as a limit does: no `finally` runs.
- A reason is cut to the 4,000 bytes that fit
  [a statement](../../test-engine/docs/formats.md#result-statement):
  a longer one is its longest prefix of whole characters within 3,997 bytes, then `…`; a control
  character in it is replaced by one space.
- `TEXT` of a defect is the exception as OCaml prints it.

These are the classes that the runner states. `test-engine` gives the class of the run from the
statement and from how the runner ended:

| The runner | Class of the run |
|---|---|
| states a class and exits as that class asks | that class |
| is killed at the deadline of the run | timeout |
| is killed otherwise, exhausts its process memory, or exits with status 2 | infrastructure error |

### When the runner cannot report

A failure to create or to write the report or the statement, or to create a stream file,
leaves the runner nothing to say it with. It writes `error report PATH: MESSAGE` on its
standard error, with the system's message, and exits with status 2, whatever it had found:
`test-engine` then gives an infrastructure error, since the runner did not end as its
statement, or the absence of one, asks.

**The runner exits where the write failed**: in an operation, in a step or in the handler of
the soft deadline as anywhere else. The evaluation does not go on to its next event, and no
further operation reaches the backend.

**A failed write to a stream file is not of these: it is the backend's `Lost`.** The backend
is what [writes the streams](backends.md#run), and a call of its own that fails is a
[loss](backends.md#failures), with its diagnostic. The runner has its report to say it with:
`done … lost`, the `lost` event, `end infrastructure-error`, the statement, and the exit that
the class asks. When the report cannot be written either, as on a file system that is full,
that second failure is the runner's and ends it as above.

## Checks

What the tests of this project show, beyond the [vectors](formats.md#known-answer-vectors), the
[conformance of the interface](native-interface.md#conformance), [of the
library](library.md#conformance) and [of a backend](backends.md#conformance-tests). Each line
names what it serves: a criterion of the milestone M0007 (`M0007 n`) or a line of the
Verification of TEST-ADR-0001 (`ADR-1`) or TEST-ADR-0002 (`ADR-2`). The runner is run as a test
program of `test-engine`, on prepared run directories, with the backend that the line needs.

**As a test program** (`ADR-1` "Test run")

- an argument is refused with status 2 and no statement;
- a pass has its report, its statement and the two stream files of each environment, an
  environment that was never started included;
- the runner reads no file outside `../in` and writes none outside `../out` and its working
  directory, traced by its calls.

**Before the test** (`M0007 1`, `ADR-2` "refused, located")

- each row of the table is an infrastructure error with its text, and starts no environment: a
  declaration of each refused kind, a backend that the runner lacks, a namespace without its
  file, a source that the reader, the analysis or the load refuses, a top-level form that
  raises, a test that is absent, unmarked or no function, a parameter that names nothing;
- a call with a wrong count of arguments and an unknown operation in a scenario are analysis
  refusals when the namespace is loaded, located at their form (`M0007 1`).

**What a test is handed** (`ADR-2` "Capabilities", `M0007 8`)

- a test gets what its parameters name, in their order; a pure test runs; an environment that
  no parameter names is never started;
- loading a namespace that calls an operation at top level with a made-up value raises a
  `:type` error: no capability exists then;
- every capability is revoked once the procedure has ended; the operation `end` revokes the
  started environment that it is given and the directories taken from it.

**Steps** (`M0007 3`, `ADR-2` "Steps named out of alphabetical order")

- a test with the steps `zeta` then `alpha` reports `step-begin` and `step-end` of `zeta`, then
  of `alpha`;
- nested steps are reported as they nest; a step that raises ends as `raised`; a step that the
  soft deadline interrupts has no end.

**Environments** (`M0007 5`, `ADR-2` "Two starts from one declaration")

- two starts of one environment do not see each other's writes, and a third sees the contents
  as they were;
- a directory passed explicitly to a start is seen there, as it was when it was passed;
- the output of each command is in the stream files at the offsets that the report gives, for
  two environments and several starts.

**Classes** (`M0007 7`, `ADR-2` "Classes")

- each row of the table: a failing assertion, an uncaught error of another category with a
  cause, an exceeded soft deadline, a lost environment, a defect of a native, a refusal;
- an operation whose timeout ends raises `:test/timeout`, which a procedure may catch and go
  on; uncaught, it is a failure;
- an error is reported with its category, message, data, location, frames and causes, an error
  raised inside a macro expansion with its expansion frames;
- an error with 65 frames and one with 9 causes are reported with 64 and 8, and the count of
  the rest;
- an error whose message is empty is a failure stated without a reason.

**Deadlines** (`M0007 10`, `ADR-2` "cancelled at its soft deadline")

- a procedure that computes without end is cancelled at its soft deadline and is a timeout;
- one that waits in `run`, in `sleep` and in `start` at the soft deadline has that operation
  ended, `done … interrupted`, and what the operation had started is gone;
- its `finally` blocks run, use `log`, `run` and `read-file` with success, and the report has
  their events after `soft-deadline`: the run is a stated timeout;
- a procedure whose `finally` outlasts the grace is killed at the deadline of the run: the
  report is unfinished, there is no statement, and the run is a timeout;
- `now` grows, and reads `:soft-deadline-ms` in the grace period;
- a procedure that returns at the instant of the soft deadline is a timeout;
- with the signal of the soft deadline held back, an operation that waits is interrupted at the
  soft deadline all the same, within the bound of its backend, and a procedure that returns
  after it is a timeout: the event `soft-deadline` is written once;
- a refusal after a soft deadline that came during the load is an infrastructure error.

**Limits and death** (`M0007 9`, `ADR-2` "Kill the runner or exhaust its memory at each
operation")

- the processor time, the memory and the depth of the evaluation exhausted, each: `limit`, an
  infrastructure error, no `finally`; for the memory, by a procedure that retains what it
  allocates without end;
- a procedure that waits for a long command uses none of its processor time;
- the runner killed during each operation that waits in turn, between its `operation` event and
  its `done`, and during loading: an infrastructure error of the run, a report that holds the
  events until then and reads as unfinished, what the backend had copied of the output of the
  command in progress in its stream file, and nothing left behind
  ([guarantee](../../test-engine/docs/runs.md#the-guarantee)). The natives that do not wait
  give a harness no moment to act in: they are covered by the kill after their event, for `log`
  and the steps;
- the runner made to exhaust the memory of its process, by a procedure that retains values under
  a limit of the evaluation stated above the bound: an infrastructure error, and nothing left
  behind;
- a report or a statement that cannot be written: status 2, at the write that failed, with no
  operation reaching the backend after it.

**Namespaces** (`M0007 4`, `ADR-2` "Edit a helper")

- the runner loads only the files under `../in/modules`; a namespace whose source differs
  between two runs changes what the second one runs, with the same runner.
