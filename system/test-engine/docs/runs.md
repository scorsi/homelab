# Test runs

How the library runs one test program under supervision and gives its class (TEST-ADR-0001,
"Test run", "Supervision", "Classes", "Result statement"). A run takes a program and files that
its caller placed, and gives one class, two streams and result files. It knows nothing of
scenarios, of the store or of what the program tests: the scenario runner is one test program,
and an executable of a test native to a language may be another.

Out of this document: where the inputs come from, the key of a run and the record of a pass,
the class `unavailable`, which is decided before a run exists, and the command line.

## Names

| Name | Is |
|---|---|
| `WORK` | The work directory, given by the caller, with its symbolic links resolved. |
| `RUN` | The run directory, `WORK/run`. |
| command | The process that calls the library. |
| holder | A child of the command, which makes the namespaces of the run. |
| supervisor | The child of the holder: the first process of the run's process namespace. |
| program | The test program, a child of the supervisor. |

The modules are [`Test_work`](../src/test_work.mli), for the two directories,
[`Test_run`](../src/test_run.mli), for the run, [`Test_statement`](../src/test_statement.mli)
and [`Test_linux`](../src/test_linux.mli). The formats are in [Formats](formats.md).

A call is named by its function of the C library. The system call that a tracer shows may bear
another name: `fork` is `clone`, and `pipe2`, `openat` or `newfstatat` stand for others.

## Failed calls

A call of the system that fails is written, everywhere in this document, as the diagnostic

```
WHO: CALL: MESSAGE
WHO: CALL PATH: MESSAGE
```

- `WHO` is the process that made the call: `command`, `holder`, `supervisor` or `program`.
- `CALL` is the name of the call, as the tables below give it. `PATH` is the path that the call
  was given, when it was given one: absolute, except `../in/PROGRAM` for `execve`.
- `MESSAGE` is the system's message for the error, as `strerror` gives it.

`EINTR` is never a failure: the call is made again.

## The work directory

`Test_work.acquire` is given a path. One command at a time uses a work directory.

1. The path is resolved with its symbolic links followed. `WORK` is the result.
2. `WORK` is opened as a directory.
3. An exclusive lock is taken on the open directory with `flock`, and **waited for** as long as
   another holds it. There is no lock file.
4. `WORK` is resolved and looked at again: it must still be the directory that was opened.
5. A [stale run directory](#stale-run-directories) is removed.

Refusals, in this order. Each is the error of `acquire`; nothing was created.

| Case | Text |
|---|---|
| the path is not absolute, or holds a NUL byte | `PATH: not an absolute path` |
| it cannot be resolved | `command: realpath PATH: MESSAGE` |
| it cannot be opened, or is not a directory | `command: open WORK: MESSAGE` |
| the lock cannot be taken | `command: flock WORK: MESSAGE` |
| it is no longer the directory that was opened | `WORK changed while its lock was waited for` |
| the stale run directory cannot be removed | the text of [removal](#removal) |

- The lock lasts until `Test_work.release`, or until the command ends. The holder and the
  supervisor of a run inherit the open directory: when a command is killed, the lock lasts until
  they have ended too. A test program never inherits it.
- A second command on one work directory waits. It does not fail and it is not told: whoever
  starts two commands on one directory gets them one after the other.
- The library owns `WORK/run` and nothing else of `WORK`. It never looks at another entry.
- `release` raises `Invalid_argument` while the work directory has a run directory that
  `prepare` made and `remove` did not remove.

## The run directory

`Test_work.prepare` makes the run directory. A work directory has at most one, so a test program
finds its files at the same path at each run.

| Path | Made by | Holds |
|---|---|---|
| `RUN` | `prepare` | Everything of one run. |
| `RUN/in` | `prepare` | The inputs, which the caller places. |
| `RUN/work` | `prepare` | Nothing: it is the working directory of the program. |
| `RUN/out` | `prepare` | Nothing: the program writes its statement and its result files there. |
| `RUN/supervision` | `run` | The [supervision record](formats.md#supervision-record). |
| `RUN/outcome` | `run` | The [outcome record](formats.md#outcome-record). |
| `RUN/stdout` | `run` | What the program and what it starts write to standard output. |
| `RUN/stderr` | `run` | The same for standard error. |

- The directories are created with `mkdir` and mode `0700`, in the order of the table, and the
  four files with mode `0600`, each new (`O_CREAT` and `O_EXCL`): the umask of the command may
  clear bits. `prepare` fails when `RUN` exists.
- A failure of `prepare` is `command: mkdir PATH: MESSAGE`. What was created is
  [removed](#removal); when that fails too, its text follows the first after `; `, and
  `WORK/run` stays for the next `acquire`.
- **The program may write in `RUN/work` and in `RUN/out`.** Nothing stops it from writing
  elsewhere in `RUN`, or outside it: see [what a run does not give](#what-a-run-does-not-give).
- Nothing bounds what a program writes in its streams or in its files. The statement alone has
  [a bound](formats.md#result-statement).

## The test run

A test run is a value of `Test_run.t`. Every field is required: none has a default.

| Field | Is |
|---|---|
| `program` | The path of the input that is started. |
| `arguments` | The arguments of the program, after the name it is started under. |
| `inputs` | The files that the caller places in `RUN/in`: for each, its path there and whether it is executable. |
| `environment` | The environment of the program: names and values, in the order given. |
| `deadline_ms` | [The deadline](#the-deadline), in milliseconds. |
| `memory_bytes` | [The memory bound](#the-memory-bound), in bytes. |
| `states_class` | Whether the program writes a [result statement](formats.md#result-statement). |
| `result_files` | The names of the files that the program writes in `RUN/out` besides its statement. |

An **input path** is one or more components separated by `/`. A component has 1 to 255 bytes,
none of them NUL or `/`, and is neither `.` nor `..`. The path has at most 4,089 bytes, so that
`../in/PATH` is a path that the system accepts. A **result file name** is 1 to 255 bytes: a
lowercase letter or a digit, then lowercase letters, digits, `.`, `_` and `-`.

`Test_run.make` checks the fields in the order below and gives the first refusal. `"…"` is the
text printed as OCaml's `%S` prints it; `N` counts from 1.

| # | Case | Text |
|---|---|---|
| 1 | an input path that is not one | `invalid input path "PATH"` |
| 2 | two inputs of one path | `input "PATH" is given twice` |
| 3 | an input that is a directory of another | `input "PATH" is a directory of input "OTHER"` |
| 4 | `program` is not the path of an executable input | `program "PATH" is not an executable input` |
| 5 | an argument that holds a NUL byte | `argument N holds a NUL byte` |
| 6 | an environment name that is empty or holds `=` or NUL | `invalid environment name "NAME"` |
| 7 | two values for one name | `environment name "NAME" is given twice` |
| 8 | a value that holds a NUL byte | `value of environment name "NAME" holds a NUL byte` |
| 9 | `deadline_ms` below 1 | `deadline is not positive` |
| 10 | `memory_bytes` below 1 | `memory bound is not positive` |
| 11 | a result file name that is not one | `invalid result file name "NAME"` |
| 12 | the result file name `statement` | `result file name "statement" is reserved` |
| 13 | two result files of one name | `result file "NAME" is given twice` |

Each case takes the first element at fault in the order of its list; case 2 names the second
occurrence, and case 3 the first input, in the order of the list, that is a directory of a later
or of an earlier one.

## Inputs

The caller places the inputs itself, between `prepare` and `run`, under the path that
`Test_work.inputs` gives: the library reads no store and copies no file. It is the caller that
knows where the bytes come from and that verifies them as it writes them; the library checks
what it can see.

Before anything is started, `run` walks `RUN/in`, reading each directory to its end:

- every entry is a regular file at the path of an input, or a directory that the path of an
  input needs;
- the owner-execute bit of each file is the `executable` of its input;
- every input is there.

The walk stops at the first entry that is not expected. A failure is the
[infrastructure error](#classification) of the run, with one of these reasons; no process was
started.

| Case | Reason |
|---|---|
| an entry that no input names | `input directory holds "PATH", which no input names` |
| an input whose entry is not a regular file | `input "PATH" is not a regular file` |
| an input whose execute bit differs | `input "PATH" is executable` or `input "PATH" is not executable` |
| an input that is absent | `input "PATH" is missing`, the first in the order of `inputs` |
| a directory that cannot be read | `command: CALL PATH: MESSAGE` |

A symbolic link is not a regular file and is never followed. The bytes of the inputs are not
read: what they are is the caller's.

## The processes

```
command ── holder ── supervisor ── program ── what the program starts
                     └──────── the process namespace of the run ───────┘
           └──────────── the user and IPC namespaces of the run ───────┘
```

- **The holder** makes the namespaces with `unshare`: a user namespace, a process namespace and
  an IPC namespace. A process is never moved into a process namespace that it makes: its next
  child is the first process there. The holder then only waits for that child.
- **The supervisor** is that child: process 1 of the namespace. It starts the program, waits for
  it until [the deadline](#the-deadline), then ends everything that is left in the namespace.
  When the supervisor ends, for whatever reason, the kernel kills every process of the
  namespace and waits for them before the supervisor's own end is seen by its parent.
- **The user namespace** maps one user and one group: those of the command, to themselves. The
  holder and the supervisor need it to make the process namespace. The program runs as the user
  of the command, with no capability; the other groups of the command stay, and read as the
  overflow group. A file that sets the user on execution has no effect there.
- **The IPC namespace** ends the System V objects and the message queues that a program leaves.
- **No mount is made**, by the library or, in the namespaces it makes, by the program: a
  program can mount only in a mount namespace that it makes itself, with a user namespace of
  its own, and that namespace ends with its processes.
- **Each child dies with its parent.** The holder and the supervisor each ask, with `prctl`, to
  be killed when their parent ends. A killed command thus ends the holder, the supervisor and
  the namespace, in that order, with no call of its own.
- The holder and the supervisor are the command's own program, after `fork`: nothing is
  executed but the test program. They end with `_exit`, write nothing to the streams of the
  command and run none of its exit functions.
- `Test_run.run` forks. The command must be one thread that never spawned a domain
  (`Unix.fork` refuses otherwise), and its buffered output should be flushed.

## Sequence of a run

`Test_run.run` is given a run directory that `prepare` made, whose inputs are placed, and a
run. It returns when no process of the run is left, in every case.

### In the command

| # | Step | Calls |
|---|---|---|
| C1 | [Check the inputs](#inputs). | `openat2`, `getdents64`, `fstatat` |
| C2 | Create `supervision`, `outcome`, `stdout` and `stderr`, in this order, and keep them open. | `openat` |
| C3 | Open `/dev/null` to read. | `open` |
| C4 | Make the liveness pipe. | `pipe2` |
| C5 | Start the holder. | `fork` |
| C6 | Close the write end of the liveness pipe. | `close` |
| C7 | Wait for the holder. | `waitpid` |
| C8 | Read the liveness pipe to its end. | `read` |
| C9 | [Wait for the supervisor](#waiting-for-the-supervisor). | see there |
| C10 | Read the outcome record. | `pread` |
| C11 | Read the statement, when the program states its class. | `openat`, `fstat`, `read` |
| C12 | Look at each result file. | `fstatat` |
| C13 | [Classify](#classification), close what was opened, return. | `close` |

- Every descriptor that the library opens is closed on execution.
- The holder and the supervisor hold the write end of the liveness pipe and the program does
  not: its end, in step C8, says that both have ended or are ending.
- A failure of C1 to C5 is the infrastructure error of the run, with the diagnostic of the call
  as its reason; no process was started. Steps C6 to C13 are still made, C7 to C9 only when C5
  succeeded.
- After C5 the command goes on to C13 whatever fails: the first failed call of C6 to C12 is the
  reason of an infrastructure error, unless an earlier one is.

### In the holder

| # | Step | Calls |
|---|---|---|
| H1 | Ask to be killed when the command ends; end if the command already has. | `prctl`, `getppid` |
| H2 | Make the namespaces. | `unshare` |
| H3 | Write `deny` to `/proc/self/setgroups`, then `GID GID 1` to `/proc/self/gid_map`, then `UID UID 1` to `/proc/self/uid_map`. | `open`, `write`, `close`, three times |
| H4 | Make the start pipe. | `pipe2` |
| H5 | Start the supervisor. | `fork` |
| H6 | Close the read end of the start pipe. | `close` |
| H7 | Read the boot identifier, the start time of the supervisor and its three namespaces. | `open`, `read`, `close`, twice; `readlink`, three times |
| H8 | Write the [supervision record](formats.md#supervision-record). | `write` |
| H9 | Write one byte to the start pipe and close it. | `write`, `close` |
| H10 | Wait for the supervisor. | `waitpid` |
| H11 | End with status 0 when the supervisor exited with status 0, with status 1 otherwise. | `_exit` |

- `UID` and `GID` are the user and the group of the command, in decimal.
- A failure of H1 to H9 ends the holder: it writes the outcome `failed` with the diagnostic of
  the call, then ends with status 1. The supervisor, if it exists, has not been let go: it ends
  at S2, having done nothing. A failure of H10 ends the holder with status 1 and writes nothing.

### In the supervisor

| # | Step | Calls |
|---|---|---|
| S1 | Ask to be killed when the holder ends. | `prctl` |
| S2 | Close the write end of the start pipe and read one byte from it. End, with status 1, when there is none. | `close`, `read` |
| S3 | Leave the session of the command. | `setsid` |
| S4 | Make the exec pipe. | `pipe2` |
| S5 | Read the clock, then start the program. | `clock_gettime`, `fork` |
| S6 | Close the write end of the exec pipe and read it to its end. | `close`, `read` |
| S7 | Wait for the program, until the deadline. | `pidfd_open`, `select`, `clock_gettime` |
| S8 | Take the status of the program, when it ended. | `waitpid` |
| S9 | Kill every process of the namespace and wait for each. | `kill`, `waitpid` |
| S10 | Write the [outcome record](formats.md#outcome-record) and end with status 0. | `write`, `_exit` |

- The exec pipe carries nothing when the program was started, and the diagnostic of the failed
  call otherwise. The outcome is then `not-started`.
- S9 is `kill(-1, SIGKILL)`, which reaches every process of the namespace but the supervisor,
  then `waitpid(-1, …)` until no child is left. It is made in every case, also when the program
  ended by itself: what the program started does not outlive it.
- A failure of S1 or of S3 to S8 is the outcome `failed` with the diagnostic of the call: the
  supervisor goes to S9, writes it and ends with status 1. A failure of `kill` other than "no
  such process" is one too. A failed `write` of S10 ends the supervisor with status 1.

### In the program, before it is started

| # | Step | Calls |
|---|---|---|
| X1 | Make `/dev/null` its standard input, `RUN/stdout` its standard output and `RUN/stderr` its standard error; put the exec pipe on descriptor 3, closed on execution; close every descriptor from 4. | `dup2`, three times; `dup3`; `close_range` |
| X2 | Give every signal its default action and block none. | `sigaction`, `sigprocmask` |
| X3 | Set the file mode mask to `022`. | `umask` |
| X4 | Make `RUN/work` the working directory. | `chdir` |
| X5 | Set [the memory bound](#the-memory-bound). | `getrlimit`, `setrlimit` |
| X6 | Start the program. | `execve` |

A failure of X1 to X6 writes the diagnostic of the call on descriptor 3 and ends the process
with status 127. `sigaction` and `umask` do not fail.

## What the program gets

| | |
|---|---|
| Program | `execve` of `../in/PROGRAM`, `PROGRAM` being the field `program`. |
| Arguments | `../in/PROGRAM`, then `arguments`, in order. |
| Environment | `NAME=VALUE` for each element of `environment`, in order, and nothing else. |
| Working directory | `RUN/work`, empty. |
| Descriptors | 0 reads `/dev/null`; 1 writes `RUN/stdout`; 2 writes `RUN/stderr`; no other is open. |
| Signals | Every action is the default; none is blocked. |
| File mode mask | `022`. |
| User | The user and the group of the command, and no capability. |
| Process | Process 2 of a process namespace whose process 1 is the supervisor; a session that is not the command's, without a controlling terminal. |
| Limits | The soft limit of its data size is the memory bound. Every other limit is the command's. |

The program finds its inputs at `../in/PATH`, writes its statement at `../out/statement` and its
result files at `../out/NAME`.

### What a run does not give

- **The files of the host are not hidden.** The program sees every path that its user sees, and
  may read and write wherever its user may. The library reads nothing but the run directory and
  hands the program nothing else, but it does not confine it: hiding the host is the work of
  what the program is, for a scenario the backend.
- `/proc` is the host's: it lists the processes of the host under their numbers there, which are
  not those that the program sees for itself and its children.
- The limits other than the memory bound, the priority and the supplementary groups are the
  command's.

## The deadline

- The supervisor reads `CLOCK_MONOTONIC` just before it starts the program (S5). The deadline
  is that time plus `deadline_ms`. The clock does not count the time that the host is suspended.
- At S7 the supervisor waits until the program ends or the deadline comes, whichever is first.
  It waits on a descriptor of the program's process: it does not poll.
- **At the deadline, a program that has not ended is killed with everything else**: S9, at once,
  with `SIGKILL` and nothing before it. No signal asks the program to end and no time is left to
  it. A deadline that a program may answer, as the soft deadline of a scenario, is the
  program's own, earlier than this one.
- The outcome is then `deadline`, and the class [timeout](#classification), whatever the
  program wrote. A program that ended before the deadline, even an instant before, did not meet
  it: what it started may then be killed after the deadline without the run being a timeout.

## The memory bound

- X5 sets the **soft limit of `RLIMIT_DATA`** of the program's process to `memory_bytes`, and
  leaves the hard limit as it is. A bound above the hard limit is the failure of `setrlimit`.
- The limit counts the private writable memory of one process: its heap, its anonymous mappings
  and its data. It does not count address space that is reserved and not writable, which an
  OCaml 5 program has some 256 MiB of when it starts: a limit on the address space would refuse
  such a program before its first allocation.
- Each process has its own count. What the program starts inherits the limit and may raise it up
  to the hard limit: the bound is a guard against a defect of the program, not a confinement,
  and not a bound on the run as a whole.
- **The supervisor observes nothing particular.** At the bound, an allocation of the program
  fails, and the program ends as it ends then: an OCaml program raises `Out_of_memory` for a
  large allocation, which it may catch, and otherwise aborts with `SIGABRT` after
  `Fatal error: allocation failure during minor GC` on its standard error. The run is classified
  from that end like any other.

## Waiting for the supervisor

The supervisor is not a child of the command. When the holder is killed, the supervisor is
killed in turn, but ends a moment later; and a command that finds the run directory of a killed
command has no child at all. In both cases the end of the supervisor, and with it of its
namespace, is waited for on the word of the supervision record. The steps, for a run directory:

1. Read `RUN/supervision`, at most 513 bytes. An absent or empty file, or one that is [no
   record](formats.md#supervision-record), ends the wait: **no test program started**, since the
   supervisor is let go only after the record is written, and neither the holder nor a
   supervisor that was not let go creates, renames or removes any file.
2. Read `/proc/sys/kernel/random/boot_id`. A boot other than the record's ends the wait.
3. Open a descriptor of the supervisor's process with `pidfd_open`. "No such process" ends the
   wait.
4. Read field 22 of `/proc/PID/stat`. A start time other than the record's, or a file that is no
   longer there, ends the wait: the number names another process.
5. Send `SIGKILL` through the descriptor with `pidfd_send_signal`.
6. Wait until the descriptor is readable, with `select` and no time limit: the supervisor has
   ended, and the kernel has ended and waited for every process of its namespace before that.

| Case | Text |
|---|---|
| a record of another version | `RUN/supervision: unknown supervision version V` |
| a failed call | `command: CALL PATH: MESSAGE`, or without a path for `pidfd_send_signal` and `select` |

- A supervisor that already ended is the usual case: after a run whose holder ended by itself,
  step 3 ends the wait.
- Step 5 kills nothing that step 4 did not show to be the supervisor of the record.
- A supervisor that has ended may stay, an instant, as a terminated process that the host has
  not collected, when its holder ended before it. It runs nothing and holds no namespace.

## Classification

`Test_run.classify` gives the class and the reason of a run from what was observed. It is a
function of its arguments alone. The class `unavailable` is not one of its results: it is
decided before a run exists.

The **ending** of a run, by the first case that applies:

| Ending | When |
|---|---|
| `Refused REASON` | A step of C1 to C5 failed. |
| `Lost REASON` | There is no outcome record. |
| `Failed DIAGNOSTIC` | The outcome is `failed`. |
| `Not_started DIAGNOSTIC` | The outcome is `not-started`. |
| `Deadline` | The outcome is `deadline`. |
| `Exited STATUS` | The outcome is `exited`. |
| `Signaled SIGNAL` | The outcome is `signaled`. |

The reason of `Lost` is `no outcome: the holder exited with status N` or
`no outcome: the holder was killed by signal N`, `N` in decimal, the signal by its number on
the system. That is what the caller gets when the holder or the supervisor was killed.

The **statement**, read only when the run says that the program states its class and the ending
is `Exited` or `Signaled`:

| Statement | When |
|---|---|
| `Stated` | `RUN/out/statement` is a regular file that [`parse`](formats.md#reading-a-statement) accepts. |
| `Malformed MESSAGE` | It is a regular file that `parse` refuses; `MESSAGE` is its message. Only the first 4,097 bytes are read. |
| `Missing` | Nothing is at that path. |
| `Unreadable DIAGNOSTIC` | It is not a regular file (`command: openat RUN/out/statement: not a regular file`), or a call failed. A symbolic link is not followed. |

The class and its reason, by the first row that applies. `CLASS` is the class of the statement
as the format writes it, and `END` is `exited with status N` or `was killed by signal N`.

| # | Ending | States its class | Statement | Class | Reason |
|---|---|---|---|---|---|
| 1 | `Refused R`, `Lost R` | | | infrastructure error | `R` |
| 2 | `Failed D`, `Not_started D` | | | infrastructure error | `D` |
| 3 | `Deadline` | | | timeout | `the program had not ended after N ms`, `N` being `deadline_ms` |
| 4 | `Exited 0` | no | | pass | none |
| 5 | `Exited N`, `N` not 0 | no | | failure | `the program exited with status N` |
| 6 | `Signaled N` | no | | failure | `the program was killed by signal N` |
| 7 | any | yes | `Missing` | infrastructure error | `the program END without a statement` |
| 8 | any | yes | `Malformed M` | infrastructure error | `the program END with a malformed statement: M` |
| 9 | any | yes | `Unreadable D` | infrastructure error | `D` |
| 10 | `Exited 0` | yes | `pass` | pass | none |
| 11 | `Exited 1` | yes | another class | the class stated | the reason of the statement, or none |
| 12 | any other | yes | any | infrastructure error | `the program stated CLASS and END` |

Then, for a pass only, the result files in the order of `result_files`:

| # | Case | Class | Reason |
|---|---|---|---|
| 13 | a result file is absent | infrastructure error | `result file NAME is missing` |
| 14 | a result file is not a regular file | infrastructure error | `result file NAME is not a regular file` |

- **A deadline is a timeout whatever was stated** (row 3): a program that states `pass` and is
  still there at the deadline did not end.
- A program may state `timeout` and `infrastructure-error` itself (row 11): the scenario runner
  states the first when its own, earlier deadline is reached, and the second when what it runs
  on is lost.
- A program that does not state its class is not read: a file at `RUN/out/statement` changes
  nothing (rows 4 to 6), and a signal is a failure like a status.
- A program that states its class and ends in any way but the two statuses of [the
  format](formats.md#result-statement) is an infrastructure error (row 12), as is one whose
  status is that of another class: an uncaught exception, an exhausted memory bound or a crash
  after the statement was written never pass.
- A result file that is missing changes no class but a pass: for the other classes the
  [result](#the-result) says which files are there.

## The result

`run` returns a value and leaves the run directory as the run left it, with no process in it.

| Field | Is |
|---|---|
| `class_` | The class. |
| `reason` | The reason of the table, or none. |
| `ending` | The ending. |
| `statement` | The statement as it was read, or that it was not read. |
| `stdout`, `stderr` | The absolute paths `RUN/stdout` and `RUN/stderr`, or none for a file that step C2 did not create. |
| `result_files` | For each name of `result_files`, in order: the absolute path `RUN/out/NAME` when it is a regular file, or that it is absent, or that it is not a regular file. |

- **The caller takes what it wants from these paths, then calls `Test_work.remove`.** The files
  are those that the program wrote: nothing copies or moves them, and no process can change them
  any more. The paths are valid until `remove`.
- An entry of `RUN/out` that is neither the statement nor a declared result file is not in the
  result and is removed with the rest.
- A result file is looked at without following a symbolic link. The caller opens it likewise.

## Removal

`Test_work.remove` removes the run directory of a work directory. It is the caller's last step
for a run, and the first of `acquire` for the run of a command that did not get there.

1. Look at `WORK/run` without following a symbolic link. Nothing there: done.
2. Anything but a directory is refused and left as it is.
3. [Wait for the supervisor](#waiting-for-the-supervisor) of that directory.
4. Remove everything under it, then the directory itself.

In step 4:

- **No symbolic link is followed**: every entry is reached from its directory, an open
  descriptor, and a link is removed as the entry it is.
- **No mount is crossed**: a directory under `RUN` on which something is mounted is not entered
  (`openat2` with `RESOLVE_NO_XDEV`, `RESOLVE_NO_SYMLINKS` and `RESOLVE_BENEATH`). The removal
  fails there.
- **A directory is read to its end or the removal fails**: with `getdents64`, an error of the
  system before the end being a failure and never the end. An entry is removed only once its
  directory was read whole.
- A directory is given the mode `0700` before it is read, so that a program cannot leave one
  that its own user cannot empty.
- The depth of the tree is not bounded, and the removal holds a bounded number of descriptors
  open whatever the depth.

Refusals and failures. The removal stops at the first: what was removed stays removed, and a
later removal starts again.

| Case | Text |
|---|---|
| `WORK/run` is not a directory | `WORK/run is not a directory` |
| the wait fails | the text of [the wait](#waiting-for-the-supervisor) |
| a call fails | `command: CALL PATH: MESSAGE`, `PATH` being the directory for `getdents64` and the entry otherwise |

### Stale run directories

A run directory that `acquire` finds is stale: the command holds the lock, so no command that
lives made it. It is removed as above. The wait of step 3 is what makes this safe when the
command that made it was killed an instant ago: its supervisor may still be ending.

## Failures

What a failure gives and what it leaves. In every row the processes of the run have ended when
`run` returns, and the run directory is there until `remove`.

| What fails or is killed | The run is | Left behind |
|---|---|---|
| a call of the command before the holder exists (C1 to C5) | an infrastructure error, the diagnostic of the call | nothing was started |
| a call of the holder (H1 to H9) | an infrastructure error, the diagnostic of the call | the supervisor, if it existed, ended at S2 |
| the holder's `waitpid` (H10), or the holder killed | an infrastructure error, `no outcome: …`, unless the supervisor had written its outcome | the supervisor is killed by the kernel, and waited for at C9 |
| a call of the supervisor (S1, S3 to S8) | an infrastructure error, the diagnostic of the call | S9 was made |
| the supervisor's `write` of the outcome, or the supervisor killed | an infrastructure error, `no outcome: the holder exited with status 1` | the kernel ended the namespace |
| a call made for the program (X1 to X6) | an infrastructure error, the diagnostic of the call | the program was not started |
| the program killed, by anything | the class of its ending | S9 was made |
| the deadline | a timeout | S9 was made |
| a call of the command after the holder exists (C6 to C12) | an infrastructure error, the diagnostic of the call, unless an earlier failure is the reason | C7 to C9 were still made |
| the command killed | nothing: there is no caller | the kernel ends the holder, the supervisor and the namespace; the run directory stays for the next `acquire` |
| a call of `remove` | the error of `remove` | what was not removed yet |

## The guarantee

After `Test_run.run` returned, however the run ended:

1. **No process of the run runs.** The holder was waited for; the supervisor has ended, and the
   kernel killed and waited for every process of its namespace before that. The one exception is
   a supervisor whose record was never completed: it started nothing, and is ending.
2. **No namespace of the run is left**: the three namespaces end with their last process, and so
   does any namespace that the program made inside them.
3. **No mount of the run is left**: the library makes none, and a program makes them only in
   namespaces of its own.
4. **The library created no file outside `RUN`**, and none in `RUN` but the entries of [the
   run directory](#the-run-directory).

After `Test_work.remove` returned without an error, `WORK/run` does not exist.

After a command was killed at any moment, and once another command has returned from `acquire`
on the same work directory, 1 to 4 hold for the run of the killed command and `WORK/run` does
not exist.

What the guarantee does not cover: what a test program writes outside `RUN`, and what it does
that outlives a process without being one, such as a file in a shared memory directory. The
library gives a program nowhere else to write; it does not stop it.

## Checks

What the tests of this part show. Each line names what it serves: a criterion of the milestone
M0007 (`M0007 n`) or a line of the Verification of TEST-ADR-0001 (`ADR-1`) or TEST-ADR-0002
(`ADR-2`). The listing of processes is made by a program that shares nothing with the library,
from the supervision record alone.

**Classes**, from a small set of test programs made for it (`M0007 7`, `ADR-1` "a known-bad
corpus yields each class"):

- a program that states nothing: status 0 is a pass, status 3 a failure, a signal a failure;
- a program that states its class: each row 7 to 12 of the table, among them a statement of
  `pass` with status 1, a statement of `failure` with status 0 and with status 2, a statement
  and a signal, no statement, a statement cut short, a symbolic link at `out/statement`;
- a pass that lacks a declared result file, and one whose result file is a symbolic link;
- `classify` alone, on every row, without a process.

**What the program gets** (`ADR-1` "Test run"):

- its arguments, its environment and nothing else in it, its working directory, its three
  descriptors and no other, its signal actions, its file mode mask, its process number 2, its
  user without capability, with a command that itself ignores a signal, holds open descriptors
  and has a restrictive mask;
- a program that cannot be executed, and one whose input is missing, has a wrong execute bit or
  has an entry too many, are infrastructure errors that start nothing.

**The deadline** (`M0007 7`, `M0007 10`, `ADR-2` "ended at the hard deadline"):

- a program that sleeps past its deadline, ignoring every signal it can, is a timeout, ended
  within a bound of the deadline, with the children it started;
- a program that states `pass` and does not end is a timeout;
- a program that ends before the deadline and leaves a child is classified by its ending, and
  the child is gone.

**The memory bound** (`M0007 9`, `ADR-2` "exhaust its memory"):

- an OCaml program built with the pinned compiler that allocates past its bound ends, for large
  and for small allocations; when it states its class, the run is an infrastructure error;
- the same program under a bound that it does not reach passes.

**Nothing is left** (`M0007 9`, `ADR-1` "kill the test program, kill the supervisor and fail
each system call of setup and teardown"):

- while a run lives, the listing finds the holder, the supervisor, the program and what it
  started, a child that left its session among them;
- kill, in turn, the program, the supervisor, the holder and the command, at each step from C5
  to C9: the listing then finds no process, no namespace of the record is that of a process, no
  mount of the host lies under `WORK`, and the run is the infrastructure error of the table or,
  for the program, the class of its ending;
- fail each call of the tables C, H, S and X in turn, and each call of the wait and of the
  removal: the run is the infrastructure error that names the call, or `remove` gives its
  error, and the listing finds nothing;
- every file that the library created is under `RUN`, traced by its calls.

**Run directories** (`ADR-1` "the run directory is gone", "Kill the test command: the next
command removes it"):

- after `remove`, `WORK/run` does not exist, for a tree with a directory without permission, a
  symbolic link to a directory outside it, whose target is untouched, a very deep tree and a
  very wide directory;
- a mount under `RUN`, and an error injected in the middle of the reading of a directory, fail
  the removal and remove nothing beyond;
- a command killed during a run, then `acquire` at once: the run directory is removed and no
  process of the killed run is left when `acquire` returns;
- a stale directory whose record is empty, cut short, of another version, of another boot, or
  whose process number now names another process;
- `WORK/run` that is a file or a symbolic link is refused and untouched.

**Concurrent commands** (`ADR-1` "Supervision"):

- a second `acquire` on a work directory waits while the first command holds it, during a run
  included, and goes on when it is released or when the first command is killed;
- a work directory replaced while its lock is waited for is refused.

**Formats** (`ADR-1` "result statements match known-answer vectors"):

- the [vectors](formats.md#known-answer-vectors) of the statement;
- the supervision record of a real run is the record of the format, and names the processes
  that the listing finds.
