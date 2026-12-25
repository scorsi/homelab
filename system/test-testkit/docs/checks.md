# The checks

`checks` is one executable with one subcommand for each suite that judges the test product
from outside: the acceptance harness of the test command, four fault matrices, the small
traced checks, and the encoders of vectors.

**Nothing is written yet.** Each section names the shell suite that it replaces, which stays
until [its removal rule](#when-a-shell-suite-is-removed) is met. **The shell suite is the
reference for what a case does**: this document fixes the frame, the arguments, the names of
the cases and what each must find; whoever writes a case reads the shell case of the same
name, and reports a difference that it finds between that case and the documents of the
product instead of choosing.

## The frame of a suite

```
checks SUITE ARGUMENT... WORK [CASE...]
```

- Every path is absolute. `WORK` is a path at which nothing exists: the suite creates it,
  writes everything there and nowhere else, and removes it when every case passed. When a
  case failed it keeps it and prints `evidence: WORK` on standard error.
- Without a `CASE` every case of the suite runs, in the order of this document. A `CASE` that
  the suite does not have is a usage error.
- **Standard output**: one line `PASS NAME` or `FAIL NAME` for each case, as it ends, then one
  line `N passed, M failed`. `NAME` is the name of this document, one line, with the values of
  a family in it. Nothing else is written there.
- **Standard error**: for a case that failed, what was expected and what was seen, and the
  file of the evidence that shows it.
- **Exit status**: 0 when every case passed; 1 when one failed; 2 for a command line that is
  wrong, with the usage on standard error and no case run. **The status is the whole
  contract** for whoever starts the suite.
- A case that cannot be set up fails: a missing capability of the host is no reason to skip.
- **A case passes on what the suite observed**, each expectation checked: a difference that is
  printed and not counted is a defect of the suite (the shell supervision suite had one).
- Each case has a directory of its own under `WORK`, named after it; no case reads what
  another wrote.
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
| `COUNT` | How many times the step makes it: a number, or `*` for as many as the kernel answers with (a directory read to its end, a write in parts). |
| `EFFECT` | `fails`: an error injected there must give the failure that the document says. `ignored`: the document says that a failure there changes nothing. `outside`: the call is made and no error of it is looked at. |

- Lines are in the order of the sequence, for each role. A blank line and a line that starts
  with `#` are skipped; a `#` line names the document and the section that the lines below
  come from.
- **A site is named `PHASE STEP ROLE CALL OCCURRENCE`**, the occurrence counted within the
  step. The matrix turns it into a rule of the tracer by counting, in the baseline trace of
  the phase, the calls of that name that the role made before it.
- **The baseline comes first**: for each phase the matrix traces the fixture without a rule
  and compares the calls of each role, in order, with the table. A call that the table lacks,
  or lacks in that place, fails the case `PHASE trace agrees call by call`; no site is tried
  for a phase whose baseline fails.
- Calls that the documents put outside every table (`getpid`, `rt_sigprocmask` and the like)
  are listed once, in `tables/outside`, and skipped by the comparison.

| File | From |
|---|---|
| `tables/run.sites`, `acquire.sites`, `prepare.sites`, `wait.sites`, `remove.sites` | `test-engine/docs/runs.md`: "Sequence of a run", "The work directory", "The run directory", "Waiting for the supervisor", "Removal", and "What a tracer sees" |
| `tables/passes.sites` | `test-engine/docs/reuse.md`: "Opening and creating", "Publication", "Lookup" |
| `tables/process.sites` | `test-backend-process/docs/process.md`: the tables of calls of `open_`, `start`, `run`, `read`, `export`, the helper, the first process and the command |

## `supervision`

```
checks supervision TRACER DRIVER WORK [CASE...]
```

Replaces `system/test-engine/tests/supervision/` (`run.sh`, `matrix.sh` and five Perl files).
`DRIVER` is the restored test executable of `test-engine:supervision`, whose `drive`
subcommands the suite uses as the shell does. The suite no longer builds it.

| Case, by its name | Count |
|---|---|
| `real record lists a live run; kill the program during C10`; `kill the supervisor during C10`; `kill the holder during C10` | 3 |
| `a signal to the command group reaches the command only` | 1 |
| `a handler raising during C10 leaves no process or descriptor of the run` | 1 |
| `second acquire waits during a run and goes on after release`; `… and removes it immediately after command death`; `a work path replaced while acquire waits is refused` | 3 |
| `remove refuses a private bind mount and leaves its target intact`; `deep removal works with only 64 available descriptors` | 2 |
| `trace the PHASE fixture`, `PHASE trace agrees call by call with runs.md`, for `run`, `acquire`, `prepare`, `wait`, `remove`, `wide`, `reopen` | 14 |
| `PHASE STEP ROLE CALL occurrence N: EIO`, for each site whose effect is `fails`; `STEP ROLE CALL occurrence N: EIO is ignored`, for each whose effect is `ignored` | by the tables |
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

- **One name changes**: `strace injects unshare EIO in the sole H3 tracee` becomes the last
  but one row. It was there to show that the two injectors agreed; with one tracer it shows
  that a rule on a call that one process alone makes is applied.
- **The untraced S4 cases keep no tracer**: the filter of the kernel that fails one `read` is
  set by the suite itself, in the process that it starts, as `fail-start-read.pl` did.
- The roles are `command 0`, `holder 0.1`, `supervisor 0.1.1`, `program 0.1.1.1`.
- No case is dropped.

## `passes`

```
checks passes TRACER PROBE CAS-TEST-TOOL WORK [CASE...]
```

Replaces `system/test-engine/tests/passes/` (`run.sh`, `check-layout.pl`, `trace-sites.pl`).
`PROBE` is the restored `test-engine:passes-probe`; `CAS-TEST-TOOL` hashes the fixtures and
creates the store.

| Case, by its name | Count |
|---|---|
| `SEQUENCE baseline follows reuse.md`, for `create`, `open`, `publish`, `replace`, `lookup` | 5 |
| `SEQUENCE error at STEP CALL[N]` and `SEQUENCE signal at STEP CALL[N]`, for each site of the five | by the table |
| `two creators race at N5` | 1 |
| `lookup refuses a mount within the index`; `lookup refuses a mount at the entry name` | 2 |
| `publication retries interrupted removal of a provisional entry` | 1 |
| `index creation sets exact modes with a restrictive umask`; `publication sets exact shard modes with a restrictive umask`; `replacement sets the exact entry mode with a restrictive umask` | 3 |
| `L2 reads at most 286 bytes of a 64 MiB entry` | 1 |

- `error` is `error=EIO` at the site; `signal` is the process killed at the entry of the call.
  After each, a lookup by another process gives what `reuse.md` guarantees.
- The layout of the index after a case is read by the suite's own code
  (`src/formats/`, the pass entry), as `check-layout.pl` did.
- The optional fifth argument of the shell suite, a prepared workspace, is dropped: the suite
  builds nothing.
- No case is dropped.

## `isolation`

```
checks isolation TRACER ISOLATION-TEST RELOCATABLE-PROBE TOOLCHAINS WORKSPACE STORE WORK [CASE...]
```

Replaces `system/test-backend-process/tests/isolation/` (`run.sh` and five Perl files).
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
| `calls-OPERATION`, `compare-calls-OPERATION` and `inject-calls-OPERATION-SITE` for each site, for `open`, `start`, `read`, `export`, `run` | by the table |
| the same three families for `calls-empty-input`, `calls-empty-read`, `calls-drain`, `calls-expired`, `calls-first-killed`, with the sites that the shell suite keeps for each | by the table |
| `helper-killed-before-report`; `helper-exits-before-report`; `helper-cannot-report-failure`; `command-reports-failed-not-started`; `command-cannot-report-not-started` | 5 |
| `stream-write-names-file`; `stream-write-without-file-name`; `compare-stream-write-name`; `compare-stream-write-no-name`; `retry-interrupted-stream-name` | 5 |
| `calls-deep-export`; `compare-deep-export`; `export-unsearchable-root`; `compare-unsearchable-root` | 4 |
| `retry-close-before-go`; `fallback-kill-helper`; `cannot-end-after-fault`; `cannot-end-after-until` | 4 |
| `tracer-helper-unshare` | 1 |
| `start-work-past-until`; `read-work-past-until`; `export-work-past-until`; `run-work-past-until`; `run-not-started-past-until` | 5 |
| `reap-helper-after-two-failed-waits`; `reap-helper-after-one-failed-wait` | 2 |
| `start-root-mode-under-setgid`; `export-mode-under-setgid`; `open-empty-file-mode`; `start-root-mode`; `export-destination-mode` | 5 |
| `start-number-after-expiry` | 1 |

- The roles of `process.sites` are `runner 0`, `helper 0.1`, `first 0.1.1`, `command 0.1.1.1`,
  under the letters `R`, `H`, `F` and `K` that the shell suite's faults use.
- **Dropped**: `build and restore isolation executable`, the caller's now. **Renamed**:
  `strace-helper-unshare` is `tracer-helper-unshare`.
- The two relocation cases are those that the test executable prints itself under
  `--relocate`; the suite starts it and requires both lines, as the shell does.

## `runner`

```
checks runner TRACER RUNNER-TEST WORK [CASE...]
```

Replaces `system/test-runner/tests/fixtures/runner-external.sh`. `RUNNER-TEST` is the restored
test executable of `test-runner:runner`.

| Case, by its name | Count |
|---|---|
| `runner file-access and publication trace` | 1 |
| `runner killed at KIND`, for `load`, `start`, `run`, `read`, `read-bytes`, `export`, `stop`, `sleep`, `hard`, `log`, `step-begin`, `step-end` | 12 |
| `report write control reaches cleanup` | 1 |
| `runner exits at failed EVENT write`, for `step-begin`, `operation`, `soft-deadline` | 3 |
| `stream write control publishes a pass statement`; `a failed stream write is reported as a lost environment`; `a failed stream write followed by a failed report write exits 2` | 3 |
| `a refusal after the soft deadline during loading still states infrastructure error`; `a delivered SIGALRM after lost cannot write a soft-deadline event` | 2 |

No case is dropped.

## `small`

```
checks small TRACER PROJECTS-TEST REQUEST-TEST PLAN-TEST SOURCES WORK [CASE...]
```

Replaces four scripts of `system/test-engine/tests/fixtures/`: `check-project-io.sh`,
`check-project-mount.sh`, `request/trace.sh` and `plan/candidate-read.sh`. The three
executables are those restored for `test-engine:projects`, `test-engine:request` and
`test-engine:plan`; `SOURCES` is `system/test-engine` of the revision under test, for the
fixtures that `trace.sh` and `candidate-read.sh` read.

| Case, by its name | From |
|---|---|
| `listed-entry-disappears`; `listed-build-file-disappears`; `directory-disappears-before-open`; `root-disappears-before-lookup`; `directory-disappears-on-first-read`; `directory-disappears-after-batch`; `root-disappears-during-read`; `directory-read-error-after-batch`; `test-file-read-counts-toward-time-limit` | `check-project-io.sh` |
| `a mount under a modules directory is not looked at` | `check-project-mount.sh`, which has one check and no name for it |
| `post-commit publication error stops request; retry hits`; `failed close of a lookup is pass-index`; `partial prepare retries removal and retains the work lock`; `materialization error is followed by the cleanup diagnostic`; `root paths are refused under the guarded tracer` | `request/trace.sh` |
| `P6 candidate read error precedes nonzero exit` | `plan/candidate-read.sh` |

No case is dropped.

## `acceptance`

```
checks acceptance HLAB-BUILD HLAB-PACKAGE TEST-COMMAND TOOLCHAINS CAS-TEST-TOOL TRACER
                  WORKSPACE WORK [CASE...]
```

Replaces `system/test-cli/tests/acceptance/` (`run.sh`, `observe.pl`, `proxy.pl`). Its
contract with the product is [`verification.md`](../../test-cli/docs/verification.md) of the
test command, which this harness applies whole: what it observes by itself, the matrix of the
criteria, the known-bad corpus.

- `HLAB-BUILD`, `HLAB-PACKAGE` and `TEST-COMMAND` are restored executables, `TOOLCHAINS` the
  directory of the pinned toolchains, `CAS-TEST-TOOL` the store's test tool.
- **`WORKSPACE` is a directory that holds the revision under test**, which the harness only
  reads: it copies it for each case and adds the fixture projects to the copy. The shell
  harness archived `HEAD` with `git`; whoever starts this one gives it a clean extraction.
- **The fixtures stay where they are**, `system/test-cli/tests/acceptance/fixtures/`, read
  from `WORKSPACE`: the known-bad corpus, `corpus-systemtest`, is a project in the common
  language, and is data here.

| Case | Shows, in one line; the rest is the shell case and `verification.md` |
|---|---|
| `usage` | The command line, its refusals, the `mkdir` of `--out` |
| `config` | Each `config` error, alone |
| `overlaps` | Every ordered pair of directories of a request that may not overlap |
| `work-directory` | The look before the lock |
| `signals` | An inherited ignored `SIGCHLD`; a closed pipe |
| `planning` | Each refusal of planning, located; that planning calls no procedure, by its time |
| `effects` | A build is the same with and without test files; a scenario namespace is refused in a build file |
| `installed-evaluates` | The oracle of the host; a second request hits |
| `ordered-steps` | The events of the report in their order |
| `fresh-environments` | What each start printed |
| `build-systemtest` | The scenarios of the project in one request, pass then hit |
| `capability` | Absent, unstated, present; no supervision when absent |
| `corpus` | The eight rows of the known-bad corpus, with the times of the two deadlines |
| `cleanup` | The endings of criterion 9, with the listing |
| `host-paths` | The list file and the probe from inside |
| `reuse` | Each row of what a second request does |
| `materialization` | What the programs are given; a source edited after planning; an artifact removed or corrupt |
| `output-copy` | Files copied whole; the unlisted file absent |
| `distribution` | A fault for each assertion of the scenario; **and the launcher without its `libm.so.6` starts no program** |

- **The last check comes from `system/build-testkit/tests/witness.sh`**, its one check left.
  The harness restores `build-testkit:witness` with `HLAB-BUILD`, copies four of its five
  files, starts the launcher under the tracer with `--calls execve,execveat`, and requires
  that the output has one `exec` line, that of the launcher. A scenario sees a status and two
  streams; it cannot tell that nothing else was started.
- **The tracer is what `strace` was**: a request that is traced is started under it. The
  harness finds the processes of a run from the supervision record and from `/proc`, and the
  helper of a command from the `process` lines of the trace under the runner's place.
- **What it observes by itself** is `verification.md`: the reaper, the listing after a
  request, the bounds of time, the oracle of the host, what a command sees, a fault for each
  assertion. `src/host/` holds it, and `src/acceptance/` uses it; no case decides by a line of
  the command alone.
- `proxy.pl`, the program that stands between the command and `hlab-build` in
  `materialization`, becomes a mode of `checks` itself: `checks proxy …`, with the arguments
  that the shell harness gave the script. It records what it was given before it changes
  anything.
- No case is dropped.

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

`test-testkit:units` checks each reader against the committed vectors of the product, accepted
and refused: the vectors are the one thing that the product's tests and these readers share.

## `vectors`

```
checks vectors CAS-TEST-TOOL SOURCES WORK
```

Replaces `encode.pl` and `check.sh` of `system/test-engine/tests/vectors/` and of
`system/test-runner/tests/vectors/`. `SOURCES` is `system/` of the revision under test.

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

- One case for each kept file: `FILE matches fresh generation`, six in all. The suite writes
  the six files under `WORK` and compares each, byte for byte, with the one under `SOURCES`.
- The encoder writes the bytes from the documents and computes BLAKE3 with `CAS-TEST-TOOL`, as
  the Perl did. It shares nothing with `src/formats/`: one writes, the other reads, and
  `units` runs the reader over what the encoder wrote.
- The native tests of the product go on reading all twelve files; nothing changes for them.
- The two `README.md` of the vector directories say, once this is written, which files have
  an encoder and how a text vector is added.

## When a shell suite is removed

**A suite is removed when its replacement has found what the suite finds, and not before.**
For each row, a verifier who wrote neither injects the errors one at a time on a scratch copy
of the product, runs the shell suite and the replacement, and records both verdicts. The
replacement must fail on every error on which the shell suite fails; an error that neither
finds is recorded and removes nothing from the bar.

| Replacement | Shell suite removed | Errors to inject |
|---|---|---|
| `supervision` | `test-engine/tests/supervision/` | The 15 of `reviews/supervision.md`: the 10 that its suite found, and 3, 8, 9, 12 and 15, which it did not. **15 must be found**: a diagnostic that names `chmod` for `fchmod` was printed as a mismatch and counted as a pass. Then one for each family of the table of cases: a step whose kill is not survived, a site whose error is swallowed, a wait that kills. |
| `passes` | `test-engine/tests/passes/` | Those of `reviews/passes.md` that concern the index (16 of 17 were found; the one that was not is of the artifact report, a native test's). Then: a publication without its `fsync`, a rename before the write is whole, a mode that follows the mask, a mount taken for a type. |
| `isolation` | `test-backend-process/tests/isolation/` | The seven of `reviews/backend.md` that the unit target does not find: `empty` created `0400`; the start number taken after the look at the time; the root created `0700`; the last drain of the streams skipped; the destination of an export `0700`; the helper waited for once on error; a pipe closed once on error. Then a hidden path left visible. |
| `runner` | `test-runner/tests/fixtures/runner-external.sh` | The one of `reviews/runner.md` that no case found: `session.lost` dropped from the condition that writes `soft-deadline`. Then: a report write whose failure is ignored, a kill at an operation that leaves a statement. |
| `small` | The four scripts of `test-engine/tests/fixtures/` | From `reviews/projects.md`: an empty listing returned on `EIO`; a listed entry skipped on `ENOENT` when it is a `build.sexp`. From `reviews/plan-request.md`: the cleanup diagnostic dropped when the request already failed; a failed read of the package tool reported only when it exits 0. |
| `acceptance` | `test-cli/tests/acceptance/run.sh`, `observe.pl`, `proxy.pl`; `build-testkit/tests/witness.sh` | The 21 of `reviews/acceptance.md`, the 12 that the first shell harness missed included, and those of `reviews/command-witness-scenarios.md`. For `witness.sh`: a launcher that starts the program before it looks for its files. |
| `vectors` | The two `encode.pl` and `check.sh` | One byte changed in each of the six committed files; one field written wrong in the encoder, for each of the three formats. |

The verifier's table, error by error with the two verdicts, is the evidence of the removal.
