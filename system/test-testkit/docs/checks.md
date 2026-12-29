# The checks

`checks` is one executable with one subcommand for each suite that judges the test product
from outside: the acceptance harness of the test command, four fault matrices, the small
traced checks, and the encoders of vectors.

Each section names the shell suite that it replaced. All are [removed](#removals): this document
fixes the frame, the arguments, the names of the cases and what each must find, and the code is
what each case does. A difference between a case and the documents of the product is reported
instead of chosen.

## The frame of a suite

```
checks SUITE ARGUMENT... WORK [CASE...]
```

- Every path is absolute. `WORK` is a path at which nothing exists: the suite creates it,
  writes everything there and nowhere else, and removes it when every case passed. When a
  case failed it keeps it and prints `evidence: WORK` on standard error.
- Without a `CASE` every case of the suite runs, in the order of this document. A `CASE` that
  the suite does not have is a usage error. **The cases that are named run once each, in the
  order of this document**, whatever the order and the number of times that they are named.
- **A `WORK` that exists, or that cannot be created, is a command line that is wrong**: status
  2, and nothing run.
- The directory of a case is named after it, a `/` of the name written `%2F`.
- **The cases of a suite are known before anything runs**: from this document, and for a
  matrix from its tables, which it reads. Listing them writes nothing and starts nothing.
- **A suite that cannot say what its cases are fails whole**: a table that cannot be read.
  Status 1, the reason on standard error, and no count line: there is no count to give.
- **A suite that runs no case fails**: its list of cases is empty. Status 1, the count line
  `0 passed, 0 failed`, `checks: SUITE ran no case` on standard error, and `WORK` removed. A
  selection cannot be empty: a `CASE` that the suite does not have is a usage error.
- <a id="the-table-of-counts"></a>**The number of cases of each suite is one table of the
  repository**: the list of the suites in `src/checks.ml`, each with its number, which is
  written as a number and never computed from the cases.

  | `acceptance` | `supervision` | `passes` | `small` | `runner` | `isolation` | `vectors` | `formats` | `tracer` |
  |---:|---:|---:|---:|---:|---:|---:|---:|---:|
  | 19 | 260 | 157 | 17 | 22 | 264 | 6 | 12 | 13 |

  The numbers here and the `N cases` of each section below repeat that table and decide
  nothing. They are those of a start without a `CASE`, and none depends on the host.
- **The frame holds a suite to its number before anything runs.** When the cases that the
  suite has, for the arguments that it was given, are not that many, the suite fails
  whole, as one that cannot say what its cases are: status 1, the line `checks: SUITE has
  N cases, and its table says M` on standard error, no count line, and no case run,
  whatever `CASE` names. **`WORK` is not there after**: nothing was written in it, and
  there is no evidence to keep, so no line `evidence: WORK` either. A command line that is wrong is still status 2, and comes first;
  a suite without any case is still the failure above, in its words.
- **A case does not leave a suite without a line that says so.** Whoever adds or removes a
  case, or a line of a table of sites, changes the number of the suite in the same
  commit. A number that follows a suite which lost a case is a line of that change, and
  its reviewer reads it: that line is what the rule gives, and no more. A case that is
  replaced by another, the number kept, is not seen.
- **Why the frame, and not whoever starts the suite**: a person starts a suite, and reads no
  output for a count. A status of 0 alone would also be given by a suite that lost cases:
  this one says both.
- **A `WORK` that cannot be removed after every case passed is a failure**: status 1, after
  the count line, with the reason on standard error. **The frame removes a tree of any
  depth**: it enters each directory and removes its entries by their names, so no path that
  it gives the system is longer than a name, and one of more than 4,095 bytes is removed like
  another. A directory that its owner cannot list, search or write is given the mode `0700`
  and removed: a case may leave one.
- **The removal crosses no mount**: a directory on which something is mounted is not entered
  and not given a mode, the removal fails there, and nothing of what is mounted is changed
  (`openat2` with `RESOLVE_NO_XDEV`, as [the product removes a run
  directory](../../test-engine/docs/runs.md#removal)). **No suite leaves a mount that the
  frame sees**: a case that needs one makes it in a mount namespace of its own, which ends
  with its processes. The guard is for the suite that would be wrong: "everything there and
  nowhere else" is also true of what is removed. A mount on `WORK` itself, or on one file
  below it, fails the removal too, as the system refuses to remove what is mounted on; no
  case shows either: the case of the frame mounts on a directory below `WORK`.
- **A case fails by one exception of the frame**, `Suite.Failed`, with its reason;
  `Suite.fail` raises it. The frame prints that reason for the case, on standard error, and
  prints it also when the exception is shown by the runtime. **A reason may have several
  lines**, as the two texts that a reader compared: it is printed as given, and nothing
  reads standard error by its lines. Any other exception fails the case too, with its name.
- **Standard output**: one line `PASS NAME` or `FAIL NAME` for each case, as it ends, then one
  line `N passed, M failed`. `NAME` is the name of this document, one line, with the values of
  a family in it. Nothing else is written there.
- **Standard error**: for a case that failed, what was expected and what was seen, and the
  file of the evidence that shows it.
- **Exit status**: 0 when the suite has the cases of [its table](#the-table-of-counts), at
  least one ran and every case passed; 1 when one failed, when none ran, or when the suite
  has not the number of its table; 2 for a command line that is wrong, with the usage on standard error and no case run. **The status is the whole
  contract** for whoever starts the suite.
- A case that cannot be set up fails: a missing capability of the host is no reason to skip.
- **A case passes on what the suite observed**, each expectation checked: a difference that is
  printed and not counted is a defect of the suite (the shell supervision suite had one).
- Each case has a directory of its own under `WORK`, named after it; no case reads what
  another wrote. **The one exception is `WORK/shared`**, which the frame makes before the
  first case and gives to each: what several cases need and one run can give, as the
  baseline of a phase. Whichever case needs it first makes it, the others read it, and a
  case that finds it failed fails with that reason.
- The suite signals a process only by a descriptor of that process, after it has checked the
  process's number and start time, never by a name or a pattern.
- `TRACER` below is the restored `test-testkit:tracer`.

## The tables of sites

A matrix fails each documented call of a sequence in turn. **The calls are those of the
documents of the product**, copied into `tables/`, one file for each sequence, by the test
writer and not by the implementer of the product:

```
sites 1
role NAME PLACE
PHASE STEP ROLE CALL COUNT EFFECT
```

| Field | Is |
|---|---|
| `role` lines | The name of a process of the sequence and its [place](tracer.md#processes) in the tree: `command 0`, `holder 0.1`. |
| `PHASE` | The fixture that shows the step: a name of the matrix. |
| `STEP` | The step as its document numbers it: `C12`, `H4`, `W6`, `L2`, `R10`. |
| `CALL` | The system call, by its name in the tracer's output. |
| `COUNT` | How many times the step makes it: a number, exactly that many; `?`, once or not at all; `+`, once or more; `*`, any number, none included. |
| `EFFECT` | `fails`: an error injected there must give the failure that the document says. `ignored`: the document says that a failure there changes nothing. `outside`: the call is made and no error of it is looked at. |

- Lines are in the order of the sequence, for each role. A blank line and a line that starts
  with `#` are skipped; a `#` line names the document and the section that the lines below
  come from.
- **The form is strict**: one space between two fields; `sites 1` is the first line that is
  neither blank nor a comment; a role is declared above its first use; no two roles have one
  name or one place.
- **A loop**: lines that follow one another among those of one phase and one role, of one
  step, whose counts are `+` or `*`, are the calls of one loop. The lines of another role
  written between them break nothing. Their calls come in any order and in any number, each `+`
  name once at least: "`pselect6` and `read`, in turn" is two `+` lines. Lines of a number or
  of `?` are in their order, never in a loop.
- **Within one step and one role, a line of a number does not come after a line of `?`, `+`
  or `*` of the same call**: how many times the earlier line ran is not known before a trace,
  so the later one would have no number to be named by. The table is refused,
  `FILE:LINE: a counted CALL follows an uncounted one in step STEP`. A document's step that
  does so is written as two, `R12.1` and `R12.2`: a step's name is the document's, and may
  have such an ending.
- **A variant of a fixture is a phase of its own**, with its own lines: the read of an empty
  file is a phase without the line of the `pread64`, not an optional line of the phase that
  reads. `?` and `*` are for what one fixture does or not from one run to the next: a write
  that the kernel takes in parts, a wake without data.
- **`tables/outside`**: one name of a call on each line, each once, blank lines and lines that
  start with `#` skipped, no first line. A call that is there is skipped by the comparison, and
  so is a line of the effect `outside` that names it. **Such a line still says where its step
  is**: a matrix that must find a step whose only calls are of that file, to end a process
  there, finds it by that line in the trace, and requires the call to be there. A line of
  another effect that names it is
  refused: a call that any table fails or ignores, as `close`, is not in that file.

**Where a sequence lies in a trace.** A process makes calls before and after the sequence
that a table describes: the runtime's, the driver's, the program's own.

- **For the process that the driver of the product is**, the matrix cuts the sequence between
  the two marks that the driver writes on its standard output around it. Each matrix says
  which writes they are; the calls between them are the span.
- **For a process that the sequence creates**, the span is all its calls, or, for one that
  executes a program, its calls up to that `execve`, which is the last.
- **The rule of the tracer counts from the start of the process**, not of the span: the
  matrix gives the span, and the site keeps both the occurrence within its step, which names
  it, and the rank among all the calls of that name of the process, which the rule has. [A
  call that a signal interrupted counts once](tracer.md#a-call-that-the-kernel-starts-again):
  the tracer writes which entries those are, and the comparison takes its word.

**The cases of a matrix, from its tables alone.** For each phase, in the order of the table:

| Case | For |
|---|---|
| `PHASE trace agrees call by call` | the phase: its baseline. Each matrix has its own words for it, which its section gives: they name the document that the table comes from |
| `PHASE STEP ROLE CALL occurrence K: EIO` | each `K` from 1 to the number, for a line of a number whose effect is `fails` |
| `PHASE STEP ROLE CALL each occurrence: EIO` | a line of `?`, `+` or `*` whose effect is `fails`: every occurrence that the baseline shows, one after the other |
| the same two with `: EIO is ignored` | a line whose effect is `ignored` |
| the same two with another word after the `:` | another fault that the matrix tries at each site: `: killed` for `passes` |

- **One form of name for the three matrices**, the phase always first: no two cases of a
  suite have one name. A line of the effect `outside` has no case.
- **`K` counts, for one phase, step, role and call, the occurrences of its lines of a number,
  in their order**: the second line `close 2` of a step has the occurrences 3 and 4. It is the
  occurrence within the step, since no uncounted line of that call comes before.
- **Several lines of `?`, `+` or `*` of one phase, step, role, call and effect are one case**,
  `each occurrence`: every occurrence of that call that the baseline shows in the step, after
  those of its lines of a number.
- **The baseline comes first**: the matrix traces the fixture of the phase without a rule and
  compares the calls of each role, in their span and in order, with the table. A call that the
  table lacks, or lacks in that place, fails the baseline case of the phase. The trace is
  kept in `WORK/shared`, for the cases of the sites of that phase; a phase whose baseline
  failed fails each of them.
- **Every line that has a case is reached**: a line of the effect `fails` or `ignored` whose
  call the baseline of its phase does not show fails its case, `each occurrence` included. A
  table does not name what its fixture cannot reach.
- The name of a site, in a message, is `PHASE STEP ROLE CALL occurrence K`.
- Calls that the documents put outside every table (`getpid`, `rt_sigprocmask` and the like)
  are in `tables/outside`.
- **A matrix is given the tables**: `TABLES`, in the three command lines below, is the
  directory `system/test-testkit/tables` of the revision under test. An executable carries no
  data file, and the tables are to be read by a reviewer where they are.

| File | From |
|---|---|
| `tables/run.sites`, `acquire.sites`, `prepare.sites`, `wait.sites`, `remove.sites` | `test-engine/docs/runs.md`: "Sequence of a run", "The work directory", "The run directory", "Waiting for the supervisor", "Removal", and "What a tracer sees" |
| `tables/passes.sites` | `test-engine/docs/reuse.md`: "Opening and creating", "Publication", "Lookup" |
| `tables/process.sites` | `test-backend-process/docs/process.md`: the tables of calls of `open_`, `start`, `run`, `read`, `export`, the helper, the first process and the command |

## `supervision`

```
checks supervision TRACER TABLES DRIVER WORK [CASE...]
```

Replaced the external shell suite of supervision, [removed](#when-a-shell-suite-is-removed).
`DRIVER` is the restored test executable of `test-engine:supervision`, whose `drive`
subcommands the suite uses, as the shell suite did; the suite does not build it.

| Case, by its name | Count |
|---|---|
| `real record lists a live run; kill the program during C10`; `kill the supervisor during C10`; `kill the holder during C10` | 3 |
| `a signal to the command group reaches the command only` | 1 |
| `a handler raising during C10 leaves no process or descriptor of the run` | 1 |
| `second acquire waits during a run and goes on after release`; `… and removes it immediately after command death`; `a work path replaced while acquire waits is refused` | 3 |
| `remove refuses a private bind mount and leaves its target intact`; `deep removal works with only 64 available descriptors` | 2 |
| `trace the PHASE fixture`, `PHASE trace agrees call by call with runs.md`, for `run`, `acquire`, `prepare`, `wait`, `remove`, `wide`, `reopen` | 14 |
| the [cases of the sites](#the-tables-of-sites) of the seven phases | by the tables |
| `STEP: SIGKILL at entry`, for C1 to C17, H1 to H15, S1 to S3, S5 to S12 and X1 to X6 | 49 |
| `S4: kill the supervisor after the holder wrote the start byte`; `H8: kill supervisor before ready while holder waits for !`; `H9: kill supervisor after stat and before readlink`; `H11: kill supervisor before the holder writes the start byte`; `hold supervisor before S1, kill holder at H8, then allow S1`; `S12: kill the supervisor after its report and before exit` | 6 |
| `kill the program before execve in a run that states no class`; `kill after x at execve entry: the program counts as started`; `S11 kills and reaps after Not_started` | 3 |
| `a live supervisor is waited for without being killed on the word of its record`; `ESRCH opening the supervisor stat ends the wait` | 2 |
| `the deadline covers the program paused before execve`; `a pidfd that becomes ready after the deadline cannot give a pass`; `a ready S9 return observed after the deadline gives a timeout`; `S9 spends the remaining deadline and S11 adds no grace` | 4 |
| `failed C14 mode restoration does not hand back unreadable stdout`; `a short data limit still starts a program with a large argument vector`; `a reported failure defeats a command-side collection error` | 3 |
| `H9 preserves the S4 report when reading a vanished namespace`; `H10 preserves the S4 report when its record write fails`; `H11 preserves the S4 report when the start-pipe write meets its absence` | 3 |
| `untraced S4 failure keeps its own diagnostic (N)`, for 1, 2 and 3 | 3 |
| `a signal delivered before clone is handled only by the command`; `a noted handler raises at C6 before any fork`; `a handler raising during C2 closes the recorded descriptors` | 3 |
| `a forged live identity delays removal for at most 10 seconds`; `an EIO during bounded removal leaves the live process and directory intact`; `a mode-000 record naming a live process starts no wait`; `a record of another version naming a live process starts no wait` | 4 |
| `EIO on the second directory batch does not remove any entries`; `an EIO reopening an evicted ancestor names it and permits a retry` | 2 |
| `the tracer injects unshare EIO in the sole H3 process` | 1 |
| `replace ENTRY with KIND; do not read outside RUN`, for `out`, `out/statement`, `out/z`, `stdout`, `supervision`, each with `link` and `directory` | 10 |

- The span of the command is between the driver's writes of `phase`, a tab and the name of
  the phase, and of `phase`, a tab and `returned`.
- **Names that change**: the shell's `STEP ROLE CALL occurrence N: EIO is ignored` gains its
  phase, as every case of a site has it, and a line of `+` or `*` is one case where the shell
  had one for each occurrence that it saw. `strace injects unshare EIO in the sole H3 tracee`
  becomes the last but one row. It was there to show that the two injectors agreed; with one
  tracer it shows
  that a rule on a call that one process alone makes is applied.
- **The untraced S4 cases keep no tracer**: the filter of the kernel that fails one `read` is
  set by the suite itself, in the process that it starts, as a script of the removed suite did.
- The roles are `command 0`, `holder 0.1`, `supervisor 0.1.1`, `program 0.1.1.1`.
- **What the tables take from `runs.md` for their fixtures**: C1 has its directory calls
  twice, the input of the fixture being `in/bin/probe`; the phase `wait` holds steps 2 to 5,
  the driver's marks being around the wait alone, and step 1 is in `remove`; in `remove`,
  `wide` and `reopen`, step 4 is one loop, with no order among the entries of a directory:
  the suite walks the tree of the fixture and requires each call on its path, in its nesting
  and its number; `wide` fails `getdents64` and the calls of steps 1 and 3 only.
- **Every `close` is failed**: seven that must fail the run, seventeen that the document says
  change nothing. The shell suite failed none, although it said that it did.
- A step whose calls are all of `tables/outside`, C4, C6, C8, H15, X2 and X3, is found by its
  line of the effect `outside`, for the case that ends a process there.
- What the trace does not show, the suite reads while the process is held or asleep: the
  limit of a `pselect6` and a mask of signals, from `/proc`.
- The flags, the mode and the resolution of an `openat2` are read in the trace, and required
  where `runs.md` gives them: the directories of C1, the statement and the results (C15, C16),
  the directory that `prepare` opens, and in a removal the record and every directory.
- **260 cases**, where the shell suite had 283 in the verifier's run (its count depends on the
  length of its paths): a line of `+` is one case.
- It needs Linux 6.9 or later: a signal is sent to a process group by a descriptor.
- **No case mounts something under the inputs of a run**: that such a directory is not
  entered is shown by what C1 asks of its `openat2`, the three bits, and not by the
  diagnostic of a run that meets one.
- No case is dropped.

## `passes`

```
checks passes TRACER TABLES PROBE CAS-TEST-TOOL WORK [CASE...]
```

Replaced the external shell suite of the index of passes, [removed](#when-a-shell-suite-is-removed).
`PROBE` is the restored `test-engine:passes-probe`, whose `drive prepare` creates the store;
`CAS-TEST-TOOL` hashes the fixtures.

| Case, by its name | Count |
|---|---|
| `SEQUENCE baseline follows reuse.md`, for `create`, `open`, `publish`, `replace`, `lookup` | 5 |
| the [cases of the sites](#the-tables-of-sites) of the five phases, each site with `: EIO` and with `: killed` | by the table |
| `two creators race at N5` | 1 |
| `lookup refuses a mount within the index`; `lookup refuses a mount at the entry name` | 2 |
| `publication retries interrupted removal of a provisional entry` | 1 |
| `index creation sets exact modes with a restrictive umask`; `publication sets exact shard modes with a restrictive umask`; `replacement sets the exact entry mode with a restrictive umask` | 3 |
| `L2 reads at most 286 bytes of a 64 MiB entry` | 1 |

- `: EIO` is `error=EIO` at the site; `: killed` is the process killed at the entry of the
  call. After each, a lookup by another process gives what `reuse.md` guarantees. The shell
  named them `SEQUENCE error at STEP CALL[N]` and `SEQUENCE signal at STEP CALL[N]`.
- The one role is `probe 0`. **Its span is the calls on the index**: for `create` and `open`,
  those between its two marks, `begin PHASE` and `end`; for `publish`, `replace` and
  `lookup`, from its first call on `PASSES` to its last before the next one on the store,
  whose calls, W1 and L6, are no part of the table. Any other call on the index between the
  marks fails the baseline.
- **The expected entries are built by the writers of `src/formats/`**, and compared byte for
  byte: the suite is given no vector. Those writers are held to the committed vectors by the
  suite [`formats`](#formats), as the readers are.
- That an `openat2` follows no link, crosses no mount and does not block is shown by what
  happens with a pipe or a link at the entry, and a link or a mount at `tmp`, `entries` and
  `entries/11`; and by the three numbers of each `openat2` of the sequence, which the baseline
  case reads in [the third argument of the call](tracer.md#output) in its trace; the same case
  requires `O_CLOEXEC` of every `openat` and `openat2` of its sequence.
- **157 cases**, where the shell suite had 163: `create N1 mkdir`, `publish W3 openat` and
  `replace W3 openat` are lines of `+`, one case each for `: EIO` and `: killed`.
- The layout of the index after a case is read by the suite's own code
  (`src/formats/`, the pass entry), as the removed shell suite did with a script of its own.
- The optional fifth argument of the shell suite, a prepared workspace, is dropped: the suite
  builds nothing.
- No case is dropped.

## `isolation`

```
checks isolation TRACER TABLES ISOLATION-TEST RELOCATABLE-PROBE TOOLCHAINS WORKSPACE STORE WORK
                 [CASE...]
```

Replaced the external shell suite of the `process` backend,
[removed](#when-a-shell-suite-is-removed).
`ISOLATION-TEST` is the restored test executable of `test-backend-process:isolation`,
`RELOCATABLE-PROBE` the directory restored for `test-backend-process:relocatable-probe`.
`TOOLCHAINS`, `WORKSPACE` and `STORE` are the three directories that the relocation case hides:
the root of the pinned toolchains, the workspace that the executables were built from and the
store that they were built in.

| Case, by its name | Count |
|---|---|
| `process.relocatable-with-hidden-toolchain`; `process.relocatable-visibility-control` | 2 |
| `trace-OPERATION`, for `open`, `start`, `run`, `read`, `export`; `refused-exec` | 6 |
| `kill-start-runner`, `kill-run-helper`, `kill-run-first`, `kill-run-runner`, `kill-export-runner` | 5 |
| the [cases of the sites](#the-tables-of-sites) of the phases `open`, `start`, `read`, `export`, `run`, and of the five variants `empty-input`, `empty-read`, `drain`, `expired`, `first-killed`, each a phase with its own lines | by the table |
| `helper-killed-before-report`; `helper-exits-before-report`; `helper-cannot-report-failure`; `command-reports-failed-not-started`; `command-cannot-report-not-started` | 5 |
| `stream-write-names-file`; `stream-write-without-file-name`; `compare-stream-write-name`; `compare-stream-write-no-name`; `retry-interrupted-stream-name` | 5 |
| `calls-deep-export`; `compare-deep-export`; `export-unsearchable-root`; `compare-unsearchable-root` | 4 |
| `retry-close-before-go`; `fallback-kill-helper`; `cannot-end-after-fault`; `cannot-end-after-until` | 4 |
| `tracer-helper-unshare` | 1 |
| `start-work-past-until`; `read-work-past-until`; `export-work-past-until`; `run-work-past-until`; `run-not-started-past-until` | 5 |
| `reap-helper-after-two-failed-waits`; `reap-helper-after-one-failed-wait` | 2 |
| `start-root-mode-under-setgid`; `export-mode-under-setgid`; `open-empty-file-mode`; `start-root-mode`; `export-destination-mode` | 5 |
| `start-number-after-expiry` | 1 |
| `start-refuses-existing-path`; `export-refuses-pipe` | 2 |

- **The driver runs the backend as a supervised program**, so the roles of `process.sites`
  are below it: `runner 0.1.1.1`, `helper 0.1.1.1.1`, `first 0.1.1.1.1.1`,
  `command 0.1.1.1.1.1.1`, under the letters `R`, `H`, `F` and `K` that the shell suite's
  faults use. The span of the runner is between its writes of `begin OPERATION` and
  `end OPERATION`. The phases are tried in the order of the table.
- **`export` has a second fault, `: EACCES`**, at every site of the phase whose effect is
  `fails`, those of its step `root` as those of `into`: thirty cases that the shell suite did
  not have.
- The rounds of R10 are made the same from one run to the next by a rule that delays each
  poll by 20 ms.
- The suite does not take the lock of the work directory, which the shell took: it checks
  that every descendant has ended. The length of a sleep is not shown by the trace: the suite
  bounds the whole time.
- **Every `openat2` must open inside the run**, and the baselines of `start`, `read` and
  `export`, with `compare-deep-export`, require of each the numbers that the words of
  `process.md` need: the resolution has `RESOLVE_BENEATH`, `RESOLVE_NO_SYMLINKS` and
  `RESOLVE_NO_XDEV`, 13; the flags open to read, and for `read` without blocking,
  `O_NONBLOCK`; the mode is 0. Another bit is no failure: the document does not speak of it.
- **The last two cases are not of the shell suite**: a staged directory at the path of a file,
  and a pipe in what is exported. The driver prints any such refusal as `Refused other`: the
  cases show from the trace and the files that the path was refused and nothing moved, that the
  pipe was never opened. The word and the path of the refusal are shown by the conformance
  tests of the backend.
- **264 cases**, where the shell suite had 293: the two baseline cases of a phase are one; a
  line of `+` is one case; thirty are the second fault of `export`; two are new.
- **Dropped**: `build and restore isolation executable`, the caller's now. **Renamed**:
  `strace-helper-unshare` is `tracer-helper-unshare`; the shell's `calls-NAME` and
  `compare-calls-NAME` are `NAME trace agrees call by call`, and its `inject-calls-NAME-SITE`
  the cases of the sites. A variant tries the sites that the shell kept for it: its other
  lines have the effect `outside`.
- The two relocation cases are those that the test executable prints itself under
  `--relocate`; the suite starts it and requires both lines, as the shell does.

## `runner`

```
checks runner TRACER RUNNER-TEST WORK [CASE...]
```

Replaced the external shell suite of the runner, [removed](#when-a-shell-suite-is-removed).
`RUNNER-TEST` is the restored test executable of `test-runner:runner`.

| Case, by its name | Count |
|---|---|
| `runner file-access and publication trace` | 1 |
| `runner killed at KIND`, for `load`, `start`, `run`, `read`, `read-bytes`, `export`, `stop`, `sleep`, `hard`, `log`, `step-begin`, `step-end` | 12 |
| `report write control reaches cleanup` | 1 |
| `runner exits at failed EVENT write`, for `step-begin`, `operation`, `soft-deadline` | 3 |
| `stream write control publishes a pass statement`; `a failed stream write is reported as a lost environment`; `a failed stream write followed by a failed report write exits 2` | 3 |
| `a refusal after the soft deadline during loading still states infrastructure error`; `a delivered SIGALRM after lost cannot write a soft-deadline event` | 2 |

- 22 cases. No case is dropped.
- The first case traces the test executable's `trace-child` role, with a reply that the
  suite prepares and a program and a soft deadline that it overwrites.
- The test executable needs `/bin/sh`, for the fixture that stands for a runner.

## `small`

```
checks small TRACER PROJECTS-TEST REQUEST-TEST PLAN-TEST SOURCES WORK [CASE...]
```

Replaced four traced shell scripts of `system/test-engine/tests/fixtures/`,
[removed](#when-a-shell-suite-is-removed). The three executables are those restored for
`test-engine:projects`, `test-engine:request` and `test-engine:plan`; `SOURCES` is
`system/test-engine` of the revision under test, for the fixtures that the cases of the
request and of planning read.

| Case, by its name | Of |
|---|---|
| `listed-entry-disappears`; `listed-build-file-disappears`; `directory-disappears-before-open`; `root-disappears-before-lookup`; `directory-disappears-on-first-read`; `directory-disappears-after-batch`; `root-disappears-during-read`; `directory-read-error-after-batch`; `test-file-read-counts-toward-time-limit` | the reading of the workspace |
| `a mount under a modules directory is not looked at` | a mount in the workspace |
| `post-commit publication error stops request; retry hits`; `failed close of a lookup is pass-index`; `partial prepare retries removal and retains the work lock`; `materialization error is followed by the cleanup diagnostic`; `root paths are refused under the guarded tracer` | a request |
| `P6 candidate read error precedes nonzero exit`; `a workspace file that cannot be read is error system PATH` | planning |

- No case is dropped.
- **`root paths are refused under the guarded tracer`** runs `--root-guard-child` under
  the tracer in five variants, one for each line of the configuration that names a directory of the request. A rule of `1+` denies each call that would change the host;
  `openat` uses `256+` to allow the loader's first calls.
- 17 cases.
- What the trace does not show, the suite has other evidence for: the call after the first
  batch that is not empty, for the entries of a directory; the pipe that a child writes a
  mark to; the line `end … exited 12` of a child, for a status.
- The prepare mode of the request's test executable starts `flock`, which it finds on its
  `PATH`: the host must have it.

## `acceptance`

```
checks acceptance HLAB-BUILD HLAB-PACKAGE HLAB-TEST TOOLCHAINS CAS-TEST-TOOL TRACER
                  WORKSPACE WORK [CASE...]
```

Replaced the shell acceptance suite of the test command, with its Perl observers,
[removed](#when-a-shell-suite-is-removed). Its
contract with the product is [`verification.md`](../../test-cli/docs/verification.md) of the test
command, which this harness applies whole: what it observes by itself, the matrix of the
criteria, the known-bad corpus.

- `HLAB-BUILD`, `HLAB-PACKAGE` and `HLAB-TEST` are restored executables, `TOOLCHAINS` the
  directory of the pinned toolchains, `CAS-TEST-TOOL` the store's test tool.
- **`WORKSPACE` is a directory that holds the revision under test**, which the harness only
  reads: it copies it for each case and adds the fixture projects to the copy. **Whoever
  starts the suite gives it a clean worktree of the revision, never a checkout whose root
  holds what its version control ignores**: the copy is of the whole directory.
- **The fixtures stay where they are**, `system/test-cli/tests/acceptance/fixtures/`, read
  from `WORKSPACE`, as [their README](../../test-cli/tests/acceptance/fixtures/README.md) says: the
  known-bad corpus, `corpus-systemtest`, is a project in the common language, and is data here.

| Case | What it checks | Criterion |
|---|---|---|
| `usage` | `expected run`; an option other than `--config`, `--config` twice, without a value and with a relative one; an argument that is no label; **a working directory that is no workspace**: a directory without a layer, a project directory, and one whose `system` is a link. Each with its text, status 2, and nothing created under the directories of the configuration. | Command contract; M0017 2 |
| `config` | Missing file/final LF/header/limits/library; **each of the nine lines missing in turn, the first in their order when two are**; malformed lines and duplicates independently, a relative path of each of the nine among them; a file of version 1; **a configuration that does not hide its own files**, each of the five things left out in turn, the others covered by their own line, and once by a directory above and through a link; a line that leads nowhere covers nothing. | Command contract; M0017 2 |
| `overlaps` | The first five rules of [the paths](../../test-cli/docs/cli.md#the-paths-of-a-request), **in both directions**: each of the five lines as the workspace and inside it; `work` against `store`, `index`, `passes`, `scratch` and the workspace, each inside the other; `passes` likewise; what is read or run, in `WORK/out`. Through a link, with equality and containment, and with a destination that is yet to be made; a line that is a link which leads nowhere. The command line comes before the configuration, and the configuration before the paths. That the rules are looked at again under the lock, with a link turned while the request waits, is held by the test `test-engine:request`. | Command contract |
| `work-directory` | Foreign files are refused before locking and leave a pre-existing run, output and trace intact. A directory with only the five command-owned names is accepted; a regular file is refused. **`WORK/out` holds no file of the request before, and `WORK/trace` none of its bytes**: a sentinel in each is gone, and no trace is there after a request whose build actions are all hits. An `out` that is a file and a `trace` that is a directory are held by `test-engine:request`. | Command contract |
| `signals` | An inherited ignored `SIGCHLD` does not break the build, package or run waits. A closed pipe ends the build process with `SIGPIPE`; a closed pipe at the command's own first write, the line `planned N`, ends the request with `Broken pipe` and no run. | Command contract |
| `planning` | An earlier valid scenario does not run if the later one fails P2–P6. Exact located diagnostics and no test procedures called: a request that includes a nonterminating test is refused within 10 seconds, with a 20-second evaluation limit. | 1 |
| `effects` | With and without its test file, the real build engine evaluates, summarizes and builds the same workspace identically. A pure test library is usable by a build file; a scenario namespace is refused. A package file and a test file that try to reach `test.native` are refused before a build starts. | 8 |
| `installed-evaluates` | Compare the installed engine's bundle exported on stdout, by bytes and digest, with the result of evaluating the same fixture workspace on the host. The report records the installed engine first, then the built engine. Both subsequent requests hit and restore the same tree; only the one on a different scratch path executes build actions. | 2 |
| `ordered-steps` | The report has `zeta` before `alpha`, with each body's log between its own begin and end events. | 3 |
| `fresh-environments` | Three starts; compare the bytes emitted by each command with the expected views of each start, using offsets from the report. Check the absent file in start 2 and the read of the transferred directory in start 3. | 5 |
| `build-systemtest` | One request for six named scenarios of `build-systemtest`, `distribution`, `fresh-environments`, `inspector`, `installed-evaluates`, `ordered-steps` and `witness-starts`, passes every test that they declare, in label and declaration order. A second request on the same scratch hits them all, executes no action and restores the same files. | 2, 3, 5, 11 |
| `capability` | Absent on a miss, unstated, present, and absent on a hit; output layout, diagnostics, key equality and no supervision on a miss with capability absent or on a hit. | 6 |
| `corpus` | All eight [known-bad corpus rows](../../test-cli/docs/verification.md#the-known-bad-corpus), including the exact assertion and cause, both deadlines, a sleeping command's helper and runner killed from outside, and a refused capability. Failed runs publish nothing: the pass index holds what it held, and the store gains no file that a run wrote, on a store that already held every input of the request. A repeated failure still runs. | 6, 7, 9, 10 |
| `cleanup` | Kill the command, check its processes and namespaces have ended within 5 seconds and its run directory still matches the live listing, then retry. Also kill the supervisor with the command alive and exhaust the runner's process memory. | 9 |
| `host-paths` | Probe every request path from inside the environment, as well as configured hidden paths, **the configuration, its two files and the directories of the two executables among them, each found empty**. Check the resolved and deduplicated path list, root and `/proc` refusals, and lengths exactly at and one byte above the format bound. | 2 |
| `materialization` | The build subprocess receives exact arguments, an empty environment and `/dev/null`. Edit a source after the build report and verify that the runner uses the previously read bytes. Remove or corrupt a named artifact after the build report; the request fails and removes its run directory. During a live run compare the declaration, sources, runner artifacts and installed package root. | Command contract |
| `output-copy` | A synthetic runner writes an oversized statement, two streams, a declared report and an unlisted file. The class uses the bounded read; the copied files have all their original bytes, and the unlisted file is absent. | Command contract |
| `reuse` | Every row of the [reuse table](../../test-cli/docs/cli.md#what-a-second-request-does) together with the repeated failure in `corpus`, but the rows of a copy and of `:asked`. This includes the expansion of `step` and changes to `:grace-ms` and `:runner-memory-bytes`. **A byte of the build configuration**, a limit of the evaluation, which leaves every artifact with its reference: the run that is given the file is made again and no other, and the report of the engine has the bytes that it had. **A request without a label**, in a workspace that the case made without the known-bad corpus, asks the scenarios `:with-workspace` and prints `by-name` for the other; it is refused, status 1, once none is left to ask. A run by name, a copy, and the line `planned N` after a program that leaves its last line without an end are held by `test-engine:request` and `test-engine:plan`. **Every request of the suite is read by one reader**, `Format_command.request`: with the status 0 it asks for `planned N`, `N` being one at least, and for exactly `N` lines of runs, each a `hit` or a `pass`; the test `reader-units` holds it. | 4; M0017 1, 6, 7 |
| `distribution` | The five bundle files and their executable flags, the relocated witness, and the incomplete launcher. Repeat with one fault at a time and require exactly the named assertion at its authored place, with `distribution-builds` still passing. For each library separately, load it from its copy outside the moved bundle with loader diagnostics enabled. | 11 |

- 19 cases. **The last column is the row of [the matrix of the
  criteria](../../test-cli/docs/verification.md#where-each-criterion-is-shown) of the
  milestone M0007 that names the case**, and, after `M0017`, the criteria of that milestone
  that the case shows on fixture workspaces; "Command contract" is a case that no criterion
  names, and that holds the command to [its own document](../../test-cli/docs/cli.md#checks).
- <a id="how-the-harness-starts-the-command"></a>**The harness starts the command as a person
  does**: with `--config` and labels, in a working directory that is the workspace of the
  case. For each request it writes the configuration, whose nine lines name the restored
  `HLAB-BUILD` and `HLAB-PACKAGE`, their two configurations and the directories of the case;
  the output and the trace are read under the work directory of that file. **Each
  configuration [hides its own files](../../test-cli/docs/cli.md#a-configuration-hides-its-own-files)**:
  a line for the directory of the case that holds the three files, and one for the directory
  of each restored executable. No case gives the
  command a revision, an output directory or a trace.
- **No case was added for the request of M0017**: what it changed is held by the cases that
  held the subject before, and by the unit tests of `test-engine` and of `test-cli`.
- **The tests of `build-systemtest` are read in its test file, not listed in the harness**:
  for each of the six scenarios, the strings of the `:tests` vector of its `defscenario`,
  in their order, as `system/build-systemtest/test.sexp` of `WORKSPACE` writes them. A
  scenario of the six that the file lacks, or whose `:tests` is not a vector of strings on
  the lines of its form, fails the case. A list of tests in the harness went out of date
  each time a scenario gained one. The other scenarios of the project are asked for by
  `hlab-test`, run on the workspace.
- The command suite does not repeat the [distribution checks of the build product and the
  build rule corpus](../../build-systemtest/README.md#distribution). The unexpected-exception
  handler of the command has no deterministic trigger in its interface and is not exercised.

- **The last check of `distribution` came from the shell script of `build-testkit`**, the one
  check that it had left. The harness restores `build-testkit:witness` with `HLAB-BUILD`, copies four of its five
  files, starts the launcher under the tracer with `--calls execve,execveat`, and requires
  that the output has one `exec` line, that of the launcher, **and one call of the two in
  all**: an attempt to start another program that failed has no `exec` line. A scenario sees
  a status and two streams; it cannot tell that nothing else was started.
- **The tracer is what `strace` was**: a request that is traced is started under it. The
  harness finds the processes of a run from the supervision record and from `/proc`, and the
  helper of a command from the `process` lines of the trace under the runner's place.
- **What it observes by itself** is `verification.md`: the reaper, the listing after a
  request, the bounds of time, the oracle of the host, what a command sees, a fault for each
  assertion. `src/host/` holds it, and `src/acceptance/` uses it; no case decides by a line of
  the command alone.
- **The program that stands between the command and `hlab-build` in `materialization`, a Perl
  program in the shell suite, is `checks` itself under another name.** The test command is given
  the path of a program and chooses its arguments, so no word can say "proxy": the name does.
  - The harness copies the five files of its own distribution, from the directory that it was
    started in, into a directory of the case, the launcher under the name `hlab-build-proxy`,
    and writes beside them a file `proxy.plan`.
  - **Started by a path whose last name is `hlab-build-proxy`, `checks` is the proxy**: it
    reads `proxy.plan` in the directory of that path, records the arguments, the environment
    and the standard input that it was given, then does what the plan says and starts the
    engine that the plan names, with the same arguments.
  - `proxy.plan` is lines `KEY VALUE`: `engine PATH`, `record PATH`, and one line for each
    change that the shell harness asked of the script, under the name that the case gives it.
    The case `materialization` is the reference for what each change is.
  - No shell is written: the launcher is the one that the engine made for `checks`.
  - **The changes** are `quiet`, `trace`, `refuse`, `replace-source`, `remove-object`,
    `corrupt-object` and `replace-artifact`.
  - **The environment that it records is compared with that of a start by the harness with
    an empty one**, through the same launcher: the launcher is a script of `/bin/sh`, which
    unsets `LD_LIBRARY_PATH`, `LD_AUDIT` and `LD_PRELOAD` and adds `PWD` and `SHLVL`. One of
    those three that the command would give is not seen: the limit of this check.
- **No path that the harness gives the command lies outside the directory of its case**: the
  frame refuses to start a request otherwise. So `host-paths` gives no line that leads to `/`: the
  refusals `FILE: KEYWORD PATH leads to /` are shown by [`small`](#small), where the request runs under
  a tracer that fails every call that would change the host.
- **The one use of a `PATH`**: the builds that the harness asks of the engine need the tools
  of the host that the toolchain scripts start, `sh`, `cp`, `tar` and the like. The frame has
  their names in one list, finds each on its own `PATH`, and links them into a directory of
  the case, which is the `PATH` of the build configuration. No compiler is among them, and
  the harness itself starts none of them.
- **Each case has a store, an index and a scratch root of its own**, and `WORK/shared` holds
  nothing: a case builds the runner cold, in about 8 s. The revision that it states is the
  word `acceptance`: `WORKSPACE` has no history.
  - **One store for every case is not allowed**: cases remove and damage objects, and each
    would read what another wrote. A seed in `WORK/shared` that each case copies is within
    the frame's rule, and is not used: it would save those 8 s for a case.
  - The suite takes about twenty minutes, of which `distribution` takes six to ten: its
    scenario builds the witness cold twice inside an environment, and each fault is a request
    of its own. No seed shortens that: it is what the criterion asks.
- **The harness gives `/bin/sh` no line of its own to run on the host, and writes no program
  of one.** The lines of `/bin/sh` that its source holds are data of two kinds, both of
  `src/acceptance/runs.ml`:
  - **what a scenario must have run**, compared with the arguments of a `run` of the report:
    the commands of a scenario are lines of `/bin/sh`, which is the one tool that an
    environment has;
  - **the faults of `distribution`**, each [an edit of one definition of the scenario
    namespace](../../test-cli/docs/verification.md#a-fault-for-each-assertion): the command
    that a fault puts in the place of one of the scenario's is of the same kind as the one
    that it replaces, and is run by the test command, in an environment. A fault is written
    beside its name and the assertion that it is for; a file of the fixtures would need a
    content more in the environment, which would change more than one definition.
- **A traced request starts with a rule that delays its first call by 250 ms**: a command
  under the tracer can end between two looks of 20 ms, and a hold cannot help, since the
  harness must first see it.
- The lock of a work directory is read in `/proc/locks`.
- **`output-copy` keeps a program of `/bin/sh` in the place of the runner**: a fixture, a file
  of the fixtures as the one that stands for a runner in `test-engine` is, and no test code.
- **One check of the shell harness is not made**: it found the helper of a command by the
  write of its number that it saw in the trace. The helper is found by its place under the
  runner's, which that write added nothing to.
- No other case is dropped.

### The readers of formats

`src/formats/` reads what the product writes, **from the format documents**, and shares no
code with what writes it:

| Format | Document |
|---|---|
| The lines of the command, on both streams | `test-cli/docs/cli.md`, "Standard output and standard error" |
| The report | `test-runner/docs/formats.md`, "Report" |
| The result statement, the supervision record, the outcome record | `test-engine/docs/formats.md` |
| The host paths | `test-runner/docs/formats.md`, "Host paths" |
| A pass entry and the layout of the index of passes | `test-engine/docs/reuse.md` |
| A run key, to write and to read | `test-engine/docs/reuse.md` |

The suite [`formats`](#formats) checks each reader against the committed vectors of the
product, accepted and refused: the vectors are the one thing that the product's tests and
these readers share.

## `formats`

```
checks formats CAS-TEST-TOOL SOURCES WORK [CASE...]
```

`SOURCES` is `system/` of the revision under test. It replaces nothing: it is what holds the
readers of `src/formats/` to the product's own vectors. **It is a suite and not a test of the
build**, because a test of this project reads the files of this project alone, and a copy of
the vectors here would be a second statement of them.

| Case, by its name | Reads |
|---|---|
| `statement reads its accepted vectors`; `statement refuses its refused vectors` | `test-engine/tests/vectors/statement-accepted.tsv`, `statement-refused.tsv` |
| `run key reads its vectors`; `run key refuses its refused vectors` | `…/key.tsv`, `key-refused.tsv` |
| `pass entry reads its vectors`; `pass entry refuses its refused vectors` | `…/pass-entry.tsv`, `pass-entry-refused.tsv` |
| `report reads its accepted vectors`; `report refuses its refused vectors` | `test-runner/tests/vectors/report-accepted.tsv`, `report-refused.tsv` |
| `host paths reads its accepted vectors`; `host paths refuses its refused vectors` | `…/host-paths-accepted.tsv`, `host-paths-refused.tsv` |
| `run key writes its vectors again` | `test-engine/tests/vectors/key.tsv` |
| `pass entry writes its vectors again` | `test-engine/tests/vectors/pass-entry.tsv` |

- 12 cases.
- **A writer of `src/formats/` is held to the same vectors**: for a run key and for a pass
  entry, what the reader read of an accepted vector is written again, and gives its bytes.
  The matrix of the index of passes builds what it expects with those writers.
- An accepted vector is read to the fields that its line gives after the bytes, each equal.
  Run-key and pass-entry refusals match the documented message in the vector. The statement,
  report and host-path readers use their own words; those cases check that the reader refuses.
- `CAS-TEST-TOOL` gives the digests: a run key is the hash of its bytes, and a pass entry
  ends with one. The readers ask it by a process, as the encoders do.
- The declaration has no reader here: no check reads one.
- **The lines of the command are read for what they can say**: a line of standard output that
  has the form of a run is given as one, and [so may be a line of the build
  engine](../../test-cli/docs/cli.md#standard-output-and-standard-error); the harness keeps
  those whose label and test it asked for. A line of standard error `error test` is a run
  that did not pass when a label and a test that ends with `:` follow, and a refusal in
  prose otherwise.
- The supervision and outcome records have no committed vectors; their reader is shown by the
  matrix that uses it.

## `tracer`

```
checks tracer TRACER WORK [CASE...]
```

The executable `tracer` by its command line, which `tracer-units` cannot reach: a test of the
build is not given a built executable. The traced program is `/bin/sh` with a command.

| Case, by its name |
|---|
| `the status of the root is the tracer's`; `a signal that ends the root is 128 plus its number`; `a wrong command line is 2`; `a program that cannot be started is 125` |
| `the output file is new and is refused when it exists`; `the output is followed while the command runs` |
| `--calls records what it names`; `--bytes bounds a buffer` |
| `a rule of the command line is applied and reported` |
| `--control releases a held process`; `--control kills a held process`; `detach ends what is traced`; `the end of standard input with a process held is detach` |

13 cases.

## `vectors`

```
checks vectors CAS-TEST-TOOL SOURCES WORK [CASE...]
```

Replaced the Perl encoders of vectors and their shell checkers, one pair in
`system/test-engine/tests/vectors/` and one in `system/test-runner/tests/vectors/`,
[removed](#when-a-shell-suite-is-removed). `SOURCES` is `system/` of the revision under test.

**The rule**: a format keeps an independent encoder when no person can write its vectors by
hand. A vector of a text format is its own oracle; an encoder as long as the format added
nothing but a second place for the same mistake.

| Vectors | Format | Encoder | The committed file |
|---|---|---|---|
| `test-engine/tests/vectors/key.tsv`, `key-refused.tsv` | binary | **kept**, in `src/vectors/` | stays; the suite makes it again and compares |
| `…/pass-entry.tsv`, `pass-entry-refused.tsv` | binary | **kept** | the same |
| `test-runner/tests/vectors/host-paths-accepted.tsv`, `host-paths-refused.tsv` | text header, then paths that end with a NUL byte | **kept** | the same |
| `test-engine/tests/vectors/statement-accepted.tsv`, `statement-refused.tsv` | text | dropped | stays, as data: a new vector is written by hand and reviewed against the format document |
| `test-runner/tests/vectors/declaration-accepted.tsv`, `declaration-refused.tsv` | text, the common language | dropped | the same |
| `…/report-accepted.tsv`, `report-refused.tsv` | text | dropped | the same |

- 6 cases: one for each kept file, `FILE matches fresh generation`, `FILE` being the
  name of the file without its directory. The suite writes the six files under `WORK` and
  compares each, byte for byte, with the one under `SOURCES`.
- **The fixtures are data, apart from the code that encodes them**: for each format, one
  table at the head of its module of `src/vectors/`, with the name of each vector and the
  values that it is made of. The `README.md` beside the vector files names that module as
  where the vectors of that format are described.
- The encoder writes the bytes from the documents and computes BLAKE3 with `CAS-TEST-TOOL`, as
  the Perl encoders did. It shares nothing with `src/formats/`: one writes, the other reads, and the
  suite `formats` runs the reader over the committed files that the encoder must give again.
- The native tests of the product go on reading all twelve files; nothing changes for them.
- The two `README.md` of the vector directories say which files have an encoder and how a text
  vector is added.

## When a shell suite is removed

**A suite is removed when its replacement has found what the suite finds, and not before.**
For each row, a verifier who wrote neither injects the errors one at a time on a scratch copy
of the product, runs the shell suite and the replacement, and records both verdicts. The
replacement must fail on every error on which the shell suite fails; an error that neither
finds is recorded and removes nothing from the bar.

| Replacement | Shell suite removed | Errors to inject |
|---|---|---|
| `supervision` | The external shell suite of supervision: **removed** | The 15 of `reviews/supervision.md`: the 10 that its suite found, and 3, 8, 9, 12 and 15, which it did not. **15 must be found**: a diagnostic that names `chmod` for `fchmod` was printed as a mismatch and counted as a pass. Then one for each family of the table of cases: a step whose kill is not survived, a site whose error is swallowed, a wait that kills. |
| `passes` | The external shell suite of the index of passes: **removed** | Those of `reviews/passes.md` that concern the index (16 of 17 were found; the one that was not is of the artifact report, a native test's). Then: a publication without its `fsync`, a rename before the write is whole, a mode that follows the mask, a mount taken for a type. |
| `isolation` | The external shell suite of the `process` backend: **removed** | The seven of `reviews/backend.md` that the unit target does not find: `empty` created `0400`; the start number taken after the look at the time; the root created `0700`; the last drain of the streams skipped; the destination of an export `0700`; the helper waited for once on error; a pipe closed once on error. Then a hidden path left visible. |
| `runner` | The external shell suite of the runner: **removed** | The one of `reviews/runner.md` that no case found: `session.lost` dropped from the condition that writes `soft-deadline`. Then: a report write whose failure is ignored, a kill at an operation that leaves a statement. |
| `small` | The four traced shell scripts of `test-engine/tests/fixtures/`: **removed** | From `reviews/projects.md`: an empty listing returned on `EIO`; a listed entry skipped on `ENOENT` when it is a `build.sexp`. From `reviews/plan-request.md`: the cleanup diagnostic dropped when the request already failed; a failed read of the package tool reported only when it exits 0. |
| `acceptance` | The shell acceptance suite of the test command, and the shell check of `build-testkit`: **removed** | The 21 of `reviews/acceptance.md`, the 12 that the first shell harness missed included, and those of `reviews/command-witness-scenarios.md`. For the check of the launcher: a launcher that starts the program before it looks for its files. |
| `vectors` | The two Perl encoders and their shell checkers: **removed** | One byte changed in each of the six committed files; one field written wrong in the encoder, for each of the three formats. |

The verifier's table, error by error with the two verdicts, is the evidence of the removal.

### What goes with the shell suites

No test code used only by the removed shell suites remains.

The variants `exists` and `fifo` of the driver of `test-backend-process:isolation`, which no
shell suite ran, stay: `checks isolation` uses them in `start-refuses-existing-path` and
`export-refuses-pipe`.

### Removals

On revision `3e7afb5` (x86-64 NixOS), a verifier who wrote neither side injected the errors
one at a time in a scratch copy, rebuilt, and ran both the shell suite and its replacement.
Both found every error below. Without an error, both passed every case.

| Suite | Error injected | Found by the shell suite and by the replacement |
|---|---|---|
| `runner` | `session.lost` dropped from the condition that writes `soft-deadline` | `a delivered SIGALRM after lost cannot write a soft-deadline event` |
| `runner` | a failed write of the report of an operation ignored | `runner exits at failed operation write` |
| `runner` | a pass statement written before the operation `run` can finish | `runner killed at run`; `a failed stream write followed by a failed report write exits 2` |
| `small` | an empty listing returned on `EIO` | `directory-read-error-after-batch` |
| `small` | a listed `build.sexp` skipped on `ENOENT` | `listed-build-file-disappears` |
| `small` | the cleanup diagnostic dropped when the request already failed | `partial prepare retries removal and retains the work lock`; `materialization error is followed by the cleanup diagnostic` |
| `small` | a failed read of the package tool reported only when it exits 0 | `P6 candidate read error precedes nonzero exit` |
| `vectors` | one byte changed in each of the six committed files | the case of that file (the shell: its comparison) |
| `vectors` | version 2 of the run key written by the encoder | the cases of `key.tsv`, `key-refused.tsv`, `pass-entry.tsv`, `pass-entry-refused.tsv` |
| `vectors` | version 2 of the pass entry written by the encoder | the cases of `pass-entry.tsv`, `pass-entry-refused.tsv` |
| `vectors` | the host path `/A` encoded as `/B` | the case of `host-paths-accepted.tsv` |
| `passes` | the field reader compares with `<` for `<=` | `lookup baseline follows reuse.md` |
| `passes` | no check of trailing bytes; the read of an entry capped at its expected length | `L2 reads at most 286 bytes of a 64 MiB entry` |
| `passes` | W4 without its `fsync`, or without its `close`; W7 without its `fsync`; the rename before the `fsync`, or before the write | `publish baseline follows reuse.md`, `replace baseline follows reuse.md` |
| `passes` | W8 without its `fsync` | `publish baseline follows reuse.md` |
| `passes` | an interrupted cleanup not tried again | `publication retries interrupted removal of a provisional entry` |
| `passes` | creation and publication under the caller's mask | `index creation sets exact modes with a restrictive umask`, `replacement sets the exact entry mode with a restrictive umask` |
| `passes` | the mode of the provisional file alone following the mask | `replacement sets the exact entry mode with a restrictive umask` |
| `passes` | a mount taken for a wrong type of file, in either of two ways | `lookup refuses a mount at the entry name` |
| `isolation` | `empty` created `0400` | `open-empty-file-mode` |
| `isolation` | the start number taken after the look at the time | `start-number-after-expiry` |
| `isolation` | the root of an environment created `0700` | `start-root-mode`, `start-root-mode-under-setgid` |
| `isolation` | the last drain of the standard streams skipped | `drain trace agrees call by call` (the shell: `calls-drain`) |
| `isolation` | the destination of an export left `0700` | `export-destination-mode`, `export-mode-under-setgid` |
| `isolation` | the helper waited for once on error | `reap-helper-after-one-failed-wait` |
| `isolation` | a pipe closed once on error | `run R13 runner close occurrence 1: EIO` to `occurrence 4` (the shell: `inject-calls-run-R-R13-close-6` to `-9`) |
| `isolation` | the scratch directory of the toolchain left visible | `process.relocatable-with-hidden-toolchain` |

Neither side of `passes` found five errors of the index (the checksum not compared, the key not
compared with the file name, the expected file names not compared, the blobs not looked for
past a missing one, an oversized blob reference accepted) and four of the run key. The native
tests `test-engine:passes` and `test-engine:run-key`, which stay, find them. Without an error,
the replacement had 6 cases fewer than the shell suite: one case covers both occurrences of a
call where the shell had two.

The errors of `isolation` were injected on revision `88c497f`, by the same method. Without an
error, the shell suite passed 293 cases and the replacement 262; the difference is stated
[above](#isolation).

The 19 errors of `supervision` were injected on revision `7e958910`, by the same method.
Without an error, the shell suite passed 283 cases and the replacement 260. No error was found
by the shell suite alone.

| Suite | Error injected in `test-engine` | Found by |
|---|---|---|
| `supervision` | an exit with status 0 not required of a success-like outcome of the holder | both: `H15: SIGKILL at entry` |
| `supervision` | S11 skipped when the program is `Not_started` | both: `S11 kills and reaps after Not_started` |
| `supervision` | the S11 collector not called after `kill` | both: `run trace agrees call by call with runs.md` |
| `supervision` | a partial listing returned when `getdents64` fails | both: `EIO on the second directory batch does not remove any entries`, and the case of the site |
| `supervision` | the wait on a stale record shortened from 10 s to 1 s | both: `a forged live identity delays removal for at most 10 seconds` |
| `supervision` | the descriptors of deep ancestors not closed | both: `deep removal works with only 64 available descriptors` |
| `supervision` | the whole time given again at S9 | both: `a pidfd that becomes ready after the deadline cannot give a pass`; `S9 spends the remaining deadline and S11 adds no grace` |
| `supervision` | a sleep before S11 once the deadline has come | both: `S9 spends the remaining deadline and S11 adds no grace` |
| `supervision` | `RLIMIT_AS` set for `RLIMIT_DATA` | both: `trace the run fixture` |
| `supervision` | a failed removal by `fchmod` named `chmod` | both: the cases of the `fchmod` sites of `remove` |
| `supervision` | the report of a supervisor that was killed at S12 accepted | both: `S12: kill the supervisor after its report and before exit` |
| `supervision` | the error of the `fchmod` of C14 swallowed | both: `failed C14 mode restoration does not hand back unreadable stdout` |
| `supervision` | `SIGKILL` sent to the supervisor during a wait without bound | both: `a live supervisor is waited for without being killed on the word of its record` |
| `supervision` | a failure of the `close` at S8 ignored | the replacement alone: `run S8 supervisor close occurrence 1: EIO`; the shell suite failed no `close` |

The mistakes of `acceptance` were injected on revision `65f18ebf`, and on `15b8100b` for the
witness and for the cases of `build-systemtest`, by the same method. Without a mistake, each
side passed 17 of the 18 cases that could run on `65f18ebf`: `build-systemtest` expected an
earlier list of tests in both, and passed in both on `15b8100b`. **The rows of `host-paths` were
run as scratch-only controls**, without the link to `/`, without `--trace /t` and without the
hidden `/proc`, which the verifier's restriction on paths did not allow.

| Suite | Mistake injected | Found by |
|---|---|---|
| `acceptance` | a failing run printed as a pass; a soft deadline classed as a failure; the run left after a failure | both: `corpus` |
| `acceptance` | a detached process left by a run | both: `corpus` |
| `acceptance` | a file left in the index of passes; a failing result published in it | both: `corpus` |
| `acceptance` | a run made again on a hit | both: `installed-evaluates`, `reuse` |
| `acceptance` | a run directory made when the capability is absent | both: `capability`, `corpus` |
| `acceptance` | the store, the workspace and the index not hidden (a control, see above) | both: `host-paths` |
| `acceptance` | each test called during planning | both: `planning` |
| `acceptance` | two steps swapped; two log messages of the bodies swapped | both: `ordered-steps` |
| `acceptance` | the built engine run for the installed one; two engines of the environment given the same wrong metadata | both: `installed-evaluates` |
| `acceptance` | the supervisor's deadline shortened; the soft timer late | both: `corpus` |
| `acceptance` | the bundled libraries not asserted; fake lines of the loader | both: `distribution` |
| `acceptance` | the engine's index listed after planning | both: `installed-evaluates` |
| `acceptance` | the processes not ended with their parent | both: `cleanup` |
| `acceptance` | a failed open of a configuration diagnosed without its file | both: `config` |
| `acceptance` | a destination that does not exist not resolved through its parent | both: `overlaps` |
| `acceptance` | the second start replaced by the first, with and without its file reads; the original fixture modified | both: `fresh-environments` |
| `acceptance` | a launcher that starts the program without its `libm.so.6` | both: the replacement in `distribution`, the shell in its check of the witness |
| `acceptance` | a witness that drops arguments, reads its standard input, or swaps two arguments | both: `build-systemtest`; not the shell's check of the witness, which is of the missing library alone |

Neither side of `acceptance` found two mistakes: the scenario comparing the built bundle with
itself, a known limit of what an acceptance harness can see, and the explicit read of the
transferred fixture dropped from `fresh-environments`. The authors of the new suite showed
seven more, which the verifier did not run again on the replacement's side: a detached sleeper
of 8 s (`corpus`), the runner's memory left out of the key (`reuse`), the supervisor's
deadline doubled (`corpus`), an assertion of the second start dropped (`fresh-environments`),
a changed usage diagnostic (`usage`), `--out` made despite a refused overlap (`overlaps`) and
a process started before a refusal of planning (`planning`).

Neither side of `supervision` found five errors. The native tests of
`test-engine:supervision` find three: an exit with status 1 accepted with a statement `pass`,
the hard data limit lowered too, and at most 4,096 bytes of a statement read. The two others
are of the reading of a statement, which `test-engine:statement`, which stays, finds: the
reason trimmed before it is judged, and a control byte named before invalid UTF-8.
