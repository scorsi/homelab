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

A step is written with the calls that it makes, each **named as a tracer shows it**: the system
call of x86-64 Linux that the pinned toolchain makes. [What a tracer sees](#what-a-tracer-sees)
gives, for each process, every call in order.

## Failed calls

A call of the system that fails is written, everywhere in this document, as the diagnostic

```
WHO: CALL: MESSAGE
WHO: CALL PATH: MESSAGE
```

- `WHO` is the process that made the call: `command`, `holder`, `supervisor` or `program`.
- `CALL` is the name of the system call, as the tables give it. The one exception is
  `realpath`, which resolves a path with one `readlink` for each component and stands for all
  of them.
- `PATH` is the path of what the call works on, when it has one:
  - the path that the call was given, absolute, but `../in/PROGRAM` for `execve`; for a call
    that names an entry from an open directory (`openat`, `openat2`, `mkdirat`, `newfstatat`,
    `unlinkat`, `fchmodat`), the absolute path of that entry;
  - for a call on an open file or directory (`read`, `pread64`, `write`, `fstat`, `fchmod`,
    `getdents64`, `flock`), the absolute path that it was opened by;
  - none for a call on a pipe or on a process (`read` and `write` of a pipe, `pipe2`, `clone`,
    `wait4`, `pidfd_open`, `pselect6`, `kill`), and for the calls that take no file.
- `MESSAGE` is the system's message for the error, as `strerror` gives it. A file of `/proc`
  that does not read as the kernel writes it is the diagnostic of its `read` or of its
  `readlink`, with the message `unexpected text`.
- A diagnostic is not escaped: a path is written with its bytes, a line feed included.

Three rules hold for every call of every process:

- `EINTR` is never a failure: the call is made again.
- **A failed `close` of a file or of a directory that was only read, or of anything when a
  process is about to return or to end, is not a failure**: nothing rests on it. Neither is the
  `close` of the three files of `/proc` that the holder writes at H4: what was written there
  took effect, or failed, at its `write`. The `close` calls that are failures are those of the
  ends of pipes, which the tables name.
- A call that the tables do not show as able to fail has its failure ignored: `getpid`,
  `getppid`, `geteuid`, `getegid`, `umask`, `lseek`, `rt_sigaction`, `rt_sigprocmask` and
  `set_robust_list`.

## The work directory

`Test_work.acquire` is given a path. One command at a time uses a work directory.

1. The path is resolved with its symbolic links followed. `WORK` is the result.
2. `WORK` is opened as a directory.
3. An exclusive lock is taken on the open directory with `flock`, and **waited for** as long as
   another holds it. There is no lock file.
4. The path is resolved again, and the result looked at: it must still be `WORK`, and `WORK`
   the directory that was opened, by its device and its file number.
5. <a id="the-callers-check"></a>**The caller's check is made**: `acquire` is given a
   function of `WORK`, and calls it here, with the lock held and nothing removed; and once more, with step 4, when step 6
   has waited for a supervisor, before it removes anything. The
   test command gives [its second look](../../test-cli/docs/cli.md#the-work-directory) at the
   paths of the request and at what the directory holds; a caller that has nothing to check
   gives a function that accepts. Neither look is at `RUN`: one that is moved out of `WORK`
   during the wait is [still emptied](../../test-cli/docs/cli.md#what-a-request-relies-on).
6. A [stale run directory](#stale-run-directories) is removed.

Refusals, in this order. Each is the error of `acquire`; nothing was created.

| Case | Text |
|---|---|
| the path is not absolute, or holds a NUL byte | `PATH: not an absolute path` |
| it cannot be resolved | `command: realpath PATH: MESSAGE` |
| it cannot be opened, or is not a directory | `command: openat WORK: MESSAGE` |
| the lock cannot be taken | `command: flock WORK: MESSAGE` |
| at step 4, the path no longer resolves, resolves to another path, or `WORK` is absent, is not a directory or is another directory | `WORK changed while its lock was waited for` |
| at step 4, a call fails for another reason | `command: realpath PATH: MESSAGE`, `command: fstat WORK: MESSAGE` or `command: newfstatat WORK: MESSAGE` |
| the caller's check refuses | what the check gave: its code and its text. **The lock is released, the directory is closed, and nothing was removed** |
| the stale run directory cannot be removed | the text of [removal](#removal) |

- "No longer resolves" is the failure of `realpath` with "No such file or directory" or "Not a
  directory"; "absent" and "not a directory" are those of `newfstatat` likewise.
- The lock lasts until `Test_work.release`, or until the command ends. The holder and the
  supervisor of a run inherit the open directory: when a command is killed, the lock lasts until
  they have ended too. A test program never inherits it.
- A second command on one work directory waits. It does not fail and it is not told: whoever
  starts two commands on one directory gets them one after the other.
- The library owns `WORK/run` and nothing else of `WORK`. It never looks at another entry.
  **It removes whatever directory is at `WORK/run`**, and cannot tell one that it did not make:
  the caller gives a directory that is its own. The test command [refuses one that is
  not](../../test-cli/docs/cli.md#the-work-directory) before it calls
  `acquire`.
- `release` raises `Invalid_argument` while the work directory has a run directory that
  `prepare` made, in whole or in part, and `remove` did not remove.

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

- `prepare` creates `RUN` in `WORK` (`mkdirat`), opens it (`openat2`, as [removal](#removal)
  opens a directory) and keeps it open until `remove`, then creates `in`, `work` and `out` in it
  (`mkdirat`), in this order. The mode is `0700`. `prepare` fails when `RUN` exists.
- `run` creates the four files in `RUN`, each new (`openat` with `O_CREAT` and `O_EXCL`), with
  mode `0600`. The umask of the command may clear bits of these modes.
- A failure of `prepare` is `command: mkdirat PATH: MESSAGE` or `command: openat2 RUN: MESSAGE`.
  What was created is [removed](#removal); when that fails too, its text follows the first
  after `; `, and **the work directory has its run directory**, although `prepare` gave none:
  `remove` tries again, `release` raises while it stays, a second `prepare` raises, and the
  next `acquire` removes it.
- **The program may write in `RUN/work` and in `RUN/out`.** Nothing stops it from writing
  elsewhere in `RUN`, or outside it: see [what a run does not give](#what-a-run-does-not-give).
  What it does to the entries of `RUN` cannot make the library read or change anything outside
  `RUN`: [links](#links-and-replaced-entries).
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
occurrence. In case 3, `PATH` is the first input, in the order of the list, that is a directory
of another, and `OTHER` the first input, in that order, that it is a directory of.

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

The walk is depth first, and takes the entries of each directory in bytewise order of their
names: a directory is walked when its name is met. Each entry is looked at, with `newfstatat`,
before it is judged, one that no input names included. It stops at the first entry that is not
expected; the inputs that are absent are looked for once the walk is done. A failure is the
[infrastructure error](#classification) of the run, with one of these reasons; no process was
started.

| Case | Reason |
|---|---|
| an entry that no input names | `input directory holds "PATH", which no input names` |
| an input whose entry is not a regular file | `input "PATH" is not a regular file` |
| an input whose execute bit differs | `input "PATH" is executable` or `input "PATH" is not executable` |
| an input that is absent | `input "PATH" is missing`, the first in the order of `inputs` |
| a call that fails | `command: CALL PATH: MESSAGE`, of `openat2` or `getdents64` for a directory, of `newfstatat` for an entry |

A symbolic link is not a regular file and is never followed. The bytes of the inputs are not
read: what they are is the caller's. **A directory on which something is mounted is not
entered**, `RUN/in` or one below it: each is opened as [removal](#removal) opens a directory,
and the walk fails there, `command: openat2 PATH: Invalid cross-device link`.

## The processes

```
command ── holder ── supervisor ── program ── what the program starts
                     └──────── the process namespace of the run ───────┘
           └──────────── the user and IPC namespaces of the run ───────┘
```

- **The holder** makes the namespaces with `unshare`: a user namespace, a process namespace and
  an IPC namespace. A process is never moved into a process namespace that it makes: its next
  child is the first process there. The holder then waits for that child, and **writes the
  outcome of the run: it is the only process that does**.
- **The supervisor** is that child: process 1 of the namespace. It starts the program, waits for
  it until [the deadline](#the-deadline), then ends everything that is left in the namespace,
  and reports to the holder through a pipe. When the supervisor ends, for whatever reason, the
  kernel kills every process of the namespace and waits for them before the supervisor's own
  end is seen by its parent.
- **The user namespace** maps one user and one group: the effective ones of the command, to
  themselves. The holder and the supervisor need it to make the process namespace. The program
  runs as the user of the command, with no capability; the other groups of the command stay,
  and read as the overflow group. A file that sets the user on execution has no effect there.
  A command that is the superuser is the exception: its program keeps the capabilities of the
  user namespace of the run, which are none over the host.
- **The IPC namespace** ends the System V objects and the message queues that a program leaves.
- **No mount is made**, by the library or, in the namespaces it makes, by the program: a
  program can mount only in a mount namespace that it makes itself, with a user namespace of
  its own, and that namespace ends with its processes.
- **Each child dies with its parent.** The holder and the supervisor each ask, with `prctl`, to
  be killed when their parent ends. A killed command thus ends the holder, the supervisor and
  the namespace, in that order, with no call of its own. **The supervisor is let go only once
  it has told the holder that it asked**: no program is started by a supervisor that would
  outlive its holder.
- **The signals of the command stop at the holder.** The command blocks every signal while it
  forks, and gives itself its mask back. The holder starts with every signal blocked: it gives
  every signal its default action, but `SIGPIPE`, which it ignores, then blocks none. The
  supervisor inherits that. No handler of the command runs in either, and a signal that the
  command ignores is not ignored there. The supervisor is process 1 of its namespace: a signal
  that a process of the run sends it has no effect, and from outside only `SIGKILL` and
  `SIGSTOP` reach it.
- **A signal that the command had noted is handled by the command.** A runtime that defers its
  handlers, as OCaml's does, may hold a signal that came just before C6 and whose handler has
  not run, and it runs no handler of a signal that is blocked. **The command runs those
  handlers itself**, between C6 and C7, with every signal still blocked
  (`Test_linux.run_noted_handlers`): for each signal that the runtime noted, in the order of
  their numbers, it takes the signal off the runtime's table and calls its handler as the
  runtime would. None is left to run in the holder, and none can be noted before the fork.
  - A handler runs so also when the command had blocked its signal since it came.
  - **A handler that raises** does so out of `Test_run.run`, as it would anywhere else in the
    command: the mask is given back, no holder exists, the signals that were not handled yet
    stay noted for the runtime, and the run directory is as C2 left it, for `remove`.
  - The method is the one of every fork of the test product from a process that has handlers:
    the runner's backend [uses it](../../test-backend-process/docs/process.md#what-a-tracer-sees).
- **The holder leaves the process group of the command** (H1): a signal that is sent to that
  group, as a terminal does for an interrupt, reaches the command and not the run. What the
  command does about it is the command's; when it ends, the holder ends with it (H2). The
  supervisor leaves the session at S5. A signal that the group received before the holder left
  it waits, blocked, and ends the holder when H1 unblocks it: the run is then the infrastructure
  error of a killed holder.
- The holder and the supervisor are the command's own program, after `fork`: nothing is
  executed but the test program. They end with `_exit`, write nothing to the streams of the
  command and run none of its exit functions.
- `Test_run.run` forks. The command must be one thread that never spawned a domain
  (`Unix.fork` refuses otherwise); it must not ignore `SIGCHLD`, or it cannot wait for the
  holder and every run is the infrastructure error `command: wait4: No child processes`; and
  its buffered output should be flushed.
- The holder and the supervisor inherit the descriptors of the command and wait with
  `pselect6`, which takes no descriptor numbered 1,024 or above: a command that holds about a
  thousand descriptors open gets the infrastructure error of that call.

### Who knows what

| Pipe | Made by | Written by | Read by | Carries |
|---|---|---|---|---|
| liveness | command (C5) | holder | command | The [supervision record](formats.md#supervision-record), then its end, which comes when the holder and the supervisor have both closed it. |
| report | holder (H5) | supervisor | holder | The byte `!` when the supervisor is ready, then the [outcome record](formats.md#outcome-record) of the supervisor. |
| start | holder (H5) | holder | supervisor | The byte `!`: the supervisor is let go. |
| exec | supervisor (S6) | program | supervisor | The byte `x` when `execve` is about to be called, then the diagnostic of the call that failed, if one did. |

Every pipe is closed on execution: the test program has none of them.

## Sequence of a run

`Test_run.run` is given a run directory that `prepare` made, whose inputs are placed, and a
run. It returns when no process of the run is left, in every case, and [raises only
then](#a-handler-that-raises-during-a-run). A run directory serves one call of `run`, whatever
its result: a second call raises `Invalid_argument`.

### In the command

| # | Step | Calls |
|---|---|---|
| C1 | [Check the inputs](#inputs). | `openat2`, `lseek`, `getdents64`, `close`, `newfstatat` |
| C2 | Create `supervision`, `outcome`, `stdout` and `stderr`, in this order, and keep them open. | `openat`, four times |
| C3 | Open `/dev/null` to read. | `openat` |
| C4 | Read the effective group, the effective user and the process number of the command. | `getegid`, `geteuid`, `getpid` |
| C5 | Make the liveness pipe. | `pipe2` |
| C6 | Block every signal. | `rt_sigprocmask` |
| C7 | Start the holder. | `clone` |
| C8 | Give the command its mask back. | `rt_sigprocmask` |
| C9 | Close the write end of the liveness pipe. | `close` |
| C10 | Wait for the holder. | `wait4` |
| C11 | Read the liveness pipe to its end: the supervision record, or nothing. | `read` |
| C12 | [Wait for the supervisor](#waiting-for-the-supervisor) of that record. | see there |
| C13 | Read the outcome record, from the descriptor of C2. | `pread64` |
| C14 | Check that `RUN/stdout` and `RUN/stderr` are still the files of C2, and give each its mode again. | `fstat`, `newfstatat`, `fchmod`, twice |
| C15 | Read the statement, when the program states its class and ended. | `openat2`, `fstat`, `read`, `close` |
| C16 | Look at each result file. | `openat2`, `fstat`, `close` |
| C17 | [Classify](#classification), close what was opened, return. | `close` |

- Every descriptor that the library opens is closed on execution.
- The holder and the supervisor hold the write end of the liveness pipe and the program does
  not: its end, in step C11, says that both have ended or are ending.
- **A failure of C1 to C7** is the infrastructure error of the run, with the diagnostic of the
  call as its reason; no process was started. The command goes to C17: C16 is not made, and
  each result file of the result is absent, which it is. C6 and C8 do not fail.
- **A failure of C9 to C12** does not stop the command: the call that failed is made a second
  time, and the command goes on whatever that gives. For C12 it is the whole wait that is made
  again, from its first step: it gives one result. C11 is made only when the write end was
  closed, since it would not end otherwise. When a call failed twice, the command may return
  before the processes of the run have ended: they are ending, by the kernel.
- **A failure of C9 to C14** makes the run an infrastructure error whose reason is the
  diagnostic of the first call that failed, the first time it failed, or, for C14,
  `RUN/NAME is no longer the file that was created`: see [the ending](#classification). A name
  at which nothing is any more, "No such file or directory" from the `newfstatat` of C14, is
  that case and no failed call.
- **C14 gives each of the two files the mode `0600` again**, by its descriptor: a program
  cannot leave its streams closed to the caller that the result hands them to. A file whose
  name no longer leads to it is given no mode: its `fchmod` is not made. **A file whose
  `fchmod` failed is not handed**: the result has no path for it, and the run is the
  infrastructure error of that call.
- A failure of C15 is the statement `Unreadable`, and one of C16 the result file `Unreadable`.

#### A handler that raises during a run

A handler of the command may raise at any step of `run`: a wait of C10 lasts as long as the
run. **`run` ends the run before the exception leaves it**, in this order:

| # | Step | Calls |
|---|---|---|
| E1 | Block every signal. | `rt_sigprocmask` |
| E2 | Kill the holder, when C7 started it and C10 has not given its end. | `kill`, with `SIGKILL` |
| E3 | Make C9 to C12, those that were not made, once each. | as there |
| E4 | Close what was opened. | `close` |
| E5 | Give the command its mask back and raise the exception again. | `rt_sigprocmask` |

- The holder is a child that was not waited for: its number is its own. Its end makes the
  kernel kill the supervisor, and with it every process of the namespace; E3 waits for them as
  C12 does. When the holder had ended, the supervisor had too, or is ending.
- **Nothing is classified and nothing is returned.** The run directory is as the run left it,
  with no process in it, for `remove`; a second call of `run` on it raises `Invalid_argument`.
- A call of E2 to E4 that fails changes nothing: the next is made, and the exception that is
  raised is the first one. A handler that would raise during E1 to E5 does not run there: every
  signal is blocked, and what the runtime notes stays noted for the command.
- **Before C7 no holder exists**: E2 and E3 are not made, and E4 closes what C2, C3 and C5
  opened. The run directory is as C2 left it. A handler that the command itself runs between
  C6 and C7 is [of this case](#the-processes), with the signals that were not handled yet
  left noted.
- **C9 comes first in E3**: while the command holds the write end of the liveness pipe, the
  read of C11 does not end.
- **E2 is not made when C10 failed with "No child processes"**: the holder has ended, and its
  number may be another process's. It is what an ignored `SIGCHLD` gives; `run` asks that it
  is not ignored, which is what makes the number the holder's until C10 has collected it.
- **E4 closes what `run` had recorded, and one descriptor may escape it.** The runtime runs a
  handler between the return of a call and the instruction that keeps its result: a
  descriptor that a call had just given when the handler raised is known to nothing, and
  stays open until the command ends. Only a block of every signal around every call that
  opens would close that window. It is one descriptor at most for a raise, closed on
  execution, of a file of `/proc`, of a file of the run directory or of a process: it holds
  no lock and stops no removal. A raise during the wait of C10, where nothing is being opened,
  leaves none.
- **A handler must not raise `Unix.Unix_error`**: `run` cannot tell it from the failure of the
  call during which the handler ran. It is taken for that failure, and the call is made again
  or the run is its infrastructure error, as the sequence says of the call.

### In the holder

| # | Step | Calls |
|---|---|---|
| H1 | Leave the process group of the command. Give every signal its default action, ignore `SIGPIPE`, block none. | `setpgid`, `rt_sigaction`, `rt_sigprocmask` |
| H2 | Ask to be killed when the command ends; end with status 1, writing nothing, if the command already has. | `prctl`, `getppid` |
| H3 | Make the namespaces. | `unshare` |
| H4 | Write `deny` to `/proc/self/setgroups`, then `GID GID 1` to `/proc/self/gid_map`, then `UID UID 1` to `/proc/self/uid_map`. | `openat`, `write`, `close`, three times |
| H5 | Make the report pipe, then the start pipe. | `pipe2`, twice |
| H6 | Start the supervisor. | `clone` |
| H7 | Close the write end of the report pipe, then the read end of the start pipe. | `close`, twice |
| H8 | Read one byte of the report pipe: the supervisor is ready when it is `!`. | `read` |
| H9 | Read the boot identifier, the start time of the supervisor and its three namespaces; read its own process number. | `openat`, `read`, `close`, twice; `readlink`, three times; `getpid` |
| H10 | Write the [supervision record](formats.md#supervision-record) to `RUN/supervision`, then to the liveness pipe. | `write`, twice |
| H11 | Write `!` to the start pipe, then close it. | `write`, `close` |
| H12 | Read the report pipe to its end. | `read` |
| H13 | Wait for the supervisor. | `wait4` |
| H14 | Write the [outcome record](formats.md#outcome-record) to `RUN/outcome`. | `write` |
| H15 | End, with status 0 when the outcome is not `failed`, with status 1 otherwise. | `exit_group` |

- `UID` and `GID` are those of C4, in decimal.
- **A failed call of H1 to H13** ends the holder: it writes the outcome `failed` with the
  diagnostic of the call, as H14, and ends with status 1. It waits for nothing: a supervisor
  that was not let go ends at S4, having done nothing, and one that was is killed by the kernel
  when the holder ends.
- **A call of H9, of H10 or the `write` of H11 may fail because the supervisor is gone**: one
  that failed at S4 has reported and ended, and the holder meets its absence in `/proc` or on
  the start pipe. After such a failure, and before H14, the holder closes the write end of the
  start pipe, when it is open, and reads the report pipe to its end, as H12. **When the report
  is an outcome record `failed`, the holder writes that record**, which says what failed, in
  the place of its own diagnostic. The supervisor was not let go: the report ends at once. A
  failure of that `close` or of that `read` changes nothing: the holder writes its own
  diagnostic.
- The `close` calls of H9 are of files that were only read: no failures. A failed `close` of
  H11, once its `write` succeeded, ends the holder as any failed call does, with its own
  diagnostic and without reading the report: the supervisor was let go.
- At H8, a byte other than `!`, or none, is not a failure: the supervisor is not ready and will
  not be. The holder skips H9 to H11 and goes on at H12, with that byte as the start of the
  report.
- **What the holder writes at H14**, by the first case that applies. The report is what H8 and
  H12 read, without a first `!`.

  | The report | The supervisor | The outcome written |
  |---|---|---|
  | is an outcome record `failed` | whatever | that record |
  | is another outcome record | exited with status 0 | that record |
  | anything else | exited with status `N` | `failed supervisor: exited with status N` |
  | anything else | was killed by signal `N` | `failed supervisor: was killed by signal N` |

- A failed `write` of H14 ends the holder with status 1.

### In the supervisor

| # | Step | Calls |
|---|---|---|
| S1 | Ask to be killed when the holder ends. | `prctl` |
| S2 | Close the write end of the start pipe, then the read end of the report pipe. | `close`, twice |
| S3 | Write `!` to the report pipe: ready. | `write` |
| S4 | Read one byte of the start pipe. End with status 1, reporting nothing, when there is none. | `read` |
| S5 | Leave the session of the command. | `setsid` |
| S6 | Make the exec pipe. | `pipe2` |
| S7 | Read the clock, then start the program. | `clone` |
| S8 | Close the write end of the exec pipe and read it to its end, until the deadline. | `close`, `pselect6`, `read` |
| S9 | Wait for the program, until the deadline. | `pidfd_open`, `pselect6` |
| S10 | Take the status of the program, when it ended. | `wait4` |
| S11 | Kill every process of the namespace and wait for each. | `kill`, `wait4` |
| S12 | Write the outcome record to the report pipe and end, with status 0 when the outcome is not `failed`, with status 1 otherwise. | `write`, `exit_group` |

- **A failed call of S1 to S3** ends the supervisor before it is ready: it writes the outcome
  `failed`, with the diagnostic of the call, to the report pipe, without the `!`, and ends with
  status 1.
- A failed `read` of S4 is reported likewise. No byte at S4 is not a failure of the supervisor:
  the holder ended or failed, and the outcome is the holder's to tell.
- **A failed call of S5 to S10** is the outcome `failed` with the diagnostic of the call: the
  supervisor goes to S11, then S12. `clock_gettime` makes no system call and does not fail.
- **S11** is `kill(-1, SIGKILL)`, which reaches every process of the namespace but the
  supervisor, then `wait4(-1, …)` until no child is left. It is made in every case, also when
  the program ended by itself: what the program started does not outlive it. "No such process"
  from `kill` and "No child processes" from `wait4` are not failures. Another failure of `kill`
  is the outcome `failed`, and the supervisor does not wait: its end makes the kernel kill.
  Another failure of `wait4` is the outcome `failed` as well. Neither replaces an earlier
  `failed` or `not-started`.
- A failed `write` of S12 ends the supervisor with status 1.
- **What the exec pipe says**, at S8:

  | The pipe gave | The program | Outcome |
  |---|---|---|
  | `x` and nothing else | **counts as started**: `execve` was reached | by S9 and S10 |
  | `x` and a diagnostic, or a diagnostic alone | was not started: the call failed | `not-started` with the diagnostic |
  | nothing | **ended before it wrote `x`**: something killed it | `not-started program: ENDED before execve`, `ENDED` being `exited with status N` or `was killed by signal N`, from S9 and S10: the wait of S9 is made as for a program that was started, so that the deadline bounds it |
  | not its end at the deadline | is still being started | `deadline` |

### In the program, before it is started

| # | Step | Calls |
|---|---|---|
| X1 | Make `/dev/null` its standard input, `RUN/stdout` its standard output and `RUN/stderr` its standard error; put the exec pipe on descriptor 3, closed on execution; close every descriptor from 4. | `dup3`, four times; `close_range` |
| X2 | Give every signal its default action and block none. | `rt_sigaction`, `rt_sigprocmask` |
| X3 | Set the file mode mask to `022`. | `umask` |
| X4 | Make `RUN/work` the working directory. | `chdir` |
| X5 | Set [the memory bound](#the-memory-bound). | `prlimit64`, twice |
| X6 | Write `x` on descriptor 3, then start the program. | `write`, `execve` |

A failure of X1 to X6 writes the diagnostic of the call on the exec pipe and ends the process
with status 127. The first `prlimit64` of X5 reads the limit and the second sets it.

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
| User | The effective user and group of the command, and no capability, [unless the command is the superuser](#the-processes). |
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

- The supervisor reads `CLOCK_MONOTONIC` just before it starts the program (S7). The deadline
  is that time plus `deadline_ms`. The clock does not count the time that the host is suspended.
- **The deadline covers everything from there**: the steps X1 to X6 of the program, its
  `execve` and its run. At S8 and at S9 the supervisor waits until what it waits for happens or
  the deadline comes, whichever is first, on a descriptor: it does not poll.
- **At the deadline, a program that has not ended is killed with everything else**: S11, at
  once, with `SIGKILL` and nothing before it. No signal asks the program to end and no time is
  left to it. A deadline that a program may answer, as the soft deadline of a scenario, is the
  program's own, earlier than this one.
- The outcome is then `deadline`, and the class [timeout](#classification), whatever the
  program wrote, and also when it had not been started yet.
- **An end counts when the supervisor saw it before the deadline.** Nothing on the system
  keeps the time at which a process ended: the supervisor knows only when it looked. So each
  time a wait of S8 or of S9 gives what was waited for, the supervisor reads the clock again,
  and **a clock at or past the deadline is the deadline**, whatever the wait gave; a wait that
  would begin at or past the deadline is not made.
  - **The limit is on one side only.** A program that ended in time, while its supervisor was
    kept from running until the deadline had passed, is a timeout: nobody can tell it from one
    that ended late. A program that had not ended at the deadline is never anything but a
    timeout: an end that was seen before the deadline came before it.
  - A program whose end was seen before the deadline, even an instant before, did not meet it:
    what it started may then be killed after the deadline without the run being a timeout.

## The memory bound

- X5 sets the **soft limit of `RLIMIT_DATA`** of the program's process to `memory_bytes`, and
  leaves the hard limit as it is. A bound above the hard limit is the failure of the second
  `prlimit64`.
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
- A bound below what a program needs to start is no failure of X5 or X6: the program is started
  and ends at once, as the system ends it, with a signal. It is classified from that end.

## Waiting for the supervisor

The supervisor is not a child of the command. When the holder is killed, the supervisor is
killed in turn, by the kernel, but ends a moment later; and a command that finds the run
directory of a killed command has no child at all. In both cases the end of the supervisor, and
with it of its namespace, is waited for on the word of a supervision record. **Nothing is ever
killed on the word of a record**: the supervisor that it names is ending already, since it asked
to die with its holder before it was let go.

The record comes from one of two places:

| Waited by | The record is |
|---|---|
| `run`, at C12 | what the holder wrote to the liveness pipe, read at C11. The file is not read: a test program cannot alter what the command waits on. |
| `remove`, and so `acquire` | the bytes of `RUN/supervision`, opened from `RUN` without following a symbolic link and read only when it is a regular file: at most 513 bytes. **A test program can have written them**: nothing that they hold stops the removal or makes it wait for long. |

Then:

1. Bytes that are [no record](formats.md#supervision-record) end the wait: nothing, a cut or
   altered text, a record of another version, a file that is absent, is not a regular file or
   is closed by its permissions. When the holder left them so, **no test program started**: the
   supervisor is let go only after the record is written, and neither the holder nor a
   supervisor that was not let go creates, renames or removes any file.
2. Read `/proc/sys/kernel/random/boot_id`. A boot other than the record's ends the wait.
3. Open a descriptor of the supervisor's process with `pidfd_open`. "No such process" ends the
   wait.
4. Read field 22 of `/proc/PID/stat`. A start time other than the record's, or a file that is no
   longer there, ends the wait: the number names another process.
5. Wait until the descriptor is readable, with `pselect6`: the supervisor has ended, and the
   kernel has ended and waited for every process of its namespace before that. For `run`,
   whose record the holder gave, there is no time limit. **For `remove`, the wait lasts at most
   10 seconds**, and ends without an error when they have passed: a supervisor that a true
   record names is ending already, and needs far less; a process that still lives then is not
   one, and the record was not the holder's.

| Step | Calls | Path in a diagnostic |
|---|---|---|
| 1, for `remove` | `openat2`, `fstat`, `read`, `close` | `RUN/supervision` |
| 2 | `openat`, `read`, `close` | `/proc/sys/kernel/random/boot_id` |
| 3 | `pidfd_open` | none |
| 4 | `openat`, `read`, `close` | `/proc/PID/stat` |
| 5 | `pselect6`, `close` | none |

| Case | Text |
|---|---|
| a failed call | `command: CALL PATH: MESSAGE`, or without a path, as the table says |

- A supervisor that already ended is the usual case: after a run whose holder ended by itself,
  step 3 ends the wait.
- "Closed by its permissions" is "Permission denied" from the `openat2` of step 1; "absent" is
  "No such file or directory", and "not a regular file" as [for the
  statement](#links-and-replaced-entries). None is a failed call.
- A record of another version is no record, from the file as from the liveness pipe: the
  removal does not wait on it, and does not stop for it.
- A supervisor that has ended may stay, an instant, as a terminated process that the host has
  not collected, when its holder ended before it. It runs nothing and holds no namespace.

## Classification

`Test_run.classify` gives the class and the reason of a run from what was observed. It is a
function of its arguments alone. The class `unavailable` is not one of its results: it is
decided before a run exists.

The **ending** of a run, by the first case that applies:

| # | Ending | When |
|---|---|---|
| 1 | `Refused REASON` | A step of C1 to C7 failed. |
| 2 | `Failed DIAGNOSTIC` | The holder exited with status 1 and the outcome is `failed`. |
| 3 | `Lost REASON` | The holder exited with another status than 0, or was killed. |
| 4 | `Lost REASON` | A step of C9 to C14 failed. |
| 5 | `Lost REASON` | There is no outcome record, or it is `failed`. |
| 6 | `Not_started DIAGNOSTIC` | The outcome is `not-started`. |
| 7 | `Deadline` | The outcome is `deadline`. |
| 8 | `Exited STATUS` | The outcome is `exited`. |
| 9 | `Signaled SIGNAL` | The outcome is `signaled`. |

- **An outcome counts only when the holder exited with status 0, or with status 1 for a
  `failed`.** The holder writes it once the supervisor has ended, and ends with status 0 only
  after it wrote one that is not `failed`. **A run whose holder, supervisor or command was
  killed is therefore never a pass**, whatever `RUN/outcome` holds: it has no holder that
  exited with status 0.
- The reason of cases 3 and 5 is `no outcome: the holder exited with status N` or
  `no outcome: the holder was killed by signal N`, `N` in decimal, a signal by its number on
  the system.
- The reason of case 4 is that of [the sequence](#in-the-command): the diagnostic of the first
  call that failed. A holder whose status is not known, C10 having failed twice, and an outcome
  that cannot be read, C13 having failed, are of this case.
- Case 2 comes before case 4: what failed inside the run says more than what failed while it
  was collected.

The **statement**, read only when the run says that the program states its class and the ending
is `Exited` or `Signaled`:

| Statement | When |
|---|---|
| `Stated` | `RUN/out/statement` is a regular file that [`parse`](formats.md#reading-a-statement) accepts. |
| `Malformed MESSAGE` | It is a regular file that `parse` refuses; `MESSAGE` is its message. Only the first 4,097 bytes are read. |
| `Missing` | Nothing is at that path, `RUN/out` being absent or no directory included. |
| `Unreadable DIAGNOSTIC` | It is not a regular file, or `RUN/out` or itself is a symbolic link: `command: openat2 RUN/out/statement: not a regular file`. Or a call failed: its diagnostic. |

`classify` raises `Invalid_argument` for a statement that is not as this says: one that was
read for a run that does not state its class or for another ending, and `Not_read` for a
program that states its class and ended.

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
| 15 | a result file could not be looked at | infrastructure error | the diagnostic of the call |

- **A deadline is a timeout whatever was stated** (row 3): a program that states `pass` and is
  still there at the deadline did not end.
- A program may state `timeout` and `infrastructure-error` itself (row 11): the scenario runner
  states the first when its own, earlier deadline is reached, and the second when what it runs
  on is lost.
- A program that does not state its class is not read: a file at `RUN/out/statement` changes
  nothing (rows 4 to 6), and a signal is a failure like a status.
- A program that states its class and ends in any way but the two statuses of [the
  format](formats.md#result-statement) is an infrastructure error (row 12), as is one that
  states `pass` and exits with status 1 or states another class and exits with status 0: an
  uncaught exception, an exhausted memory bound or a crash after the statement was written
  never pass.
- A result file that is missing changes no class but a pass: for the other classes the
  [result](#the-result) says which files are there.
- **A program that was killed before it wrote `x` was not started** (`Not_started`): a run
  that states no class is not a failure for it.
- **One that is killed between the `x` and the end of its `execve` counts as started.** The
  exec pipe closes then as it does when `execve` succeeds, and the supervisor cannot tell the
  two: the ending is `Signaled`, a failure for a run that states no class and an
  infrastructure error for one that does. X6 makes the window two calls wide, and nothing of
  the run sends a signal in it: only the host does, and its kill is then what it would be at
  the first instruction of the program.

## The result

`run` returns a value and leaves the run directory as the run left it, with no process in it.

| Field | Is |
|---|---|
| `class_` | The class. |
| `reason` | The reason of the table, or none. |
| `ending` | The ending. |
| `statement` | The statement as it was read, or that it was not read. |
| `stdout`, `stderr` | The absolute paths `RUN/stdout` and `RUN/stderr`, or none for a file that step C2 did not create, that step C14 did not find again or whose mode it could not give back. |
| `result_files` | For each name of `result_files`, in order: the absolute path `RUN/out/NAME` when it is a regular file, or that it is absent, that it is not a regular file, or the diagnostic of the call that could not look at it. |

- **The caller takes what it wants from these paths, then calls `Test_work.remove`.** The files
  are those that the program wrote: nothing copies or moves them, and no process can change them
  any more. The paths are valid until `remove`.
- An entry of `RUN/out` that is neither the statement nor a declared result file is not in the
  result and is removed with the rest.

### Links and replaced entries

A program can remove, replace or link any entry of `RUN`. **The library reads nothing through a
symbolic link and nothing outside `RUN`**, and every path that the result gives was checked to
be a regular file reached without a link.

| What is read | How | A link, or something else, in the way |
|---|---|---|
| the statement, `out/statement` | `openat2` from the descriptor of `RUN`, with `RESOLVE_BENEATH`, `RESOLVE_NO_SYMLINKS` and `RESOLVE_NO_XDEV`, to read and without blocking; then `fstat` | `out` or `statement` a symbolic link, or `statement` not a regular file: `Unreadable`, an infrastructure error |
| a result file, `out/NAME` | `openat2` likewise, to read and without blocking; then `fstat` | `out` or `NAME` a symbolic link, or `NAME` not a regular file: `Not_regular`. A file that its permissions close, or those of `out`: `Unreadable`, with the diagnostic of the `openat2` |
| the outcome and the supervision record of the run | the descriptors of C2, and the liveness pipe | nothing: the names are not looked at |
| the streams | `fstat` of the descriptors of C2 and `newfstatat` of `stdout` and `stderr` in `RUN`, without following a link: the same device and file number | `RUN/NAME is no longer the file that was created`: an infrastructure error |
| the supervision record of a stale run | `openat2` likewise; then `fstat` | [no record](#waiting-for-the-supervisor) |

- "Nothing at the path" is "No such file or directory" or "Not a directory" from `openat2`; a
  symbolic link in any component is "Too many levels of symbolic links", a mount "Invalid
  cross-device link", and a socket "No such device or address": all three are "not a regular
  file".
- **A result file that the result gives can be opened by the caller**: it was opened to read. A
  program that takes the permissions of a result file away has a run that is no pass (row 15
  of the [classification](#classification)).
- No process of the run is left when these are looked at, so a path that was found to be a
  regular file is still that file when the caller opens it.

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
  fails there, and nothing of the mount is changed, its mode included. **A directory is
  opened as one**, with `O_DIRECTORY`, here and wherever this document opens one with
  `openat2`: by `prepare` and in the walk of the inputs.
- **A directory is read to its end or the removal fails**: with `getdents64`, from its start
  (`lseek`), an error of the system before the end being a failure and never the end. An entry
  is removed only once its directory was read whole.
- **A directory is opened, then given the mode `0700`** through its descriptor (`fchmod`), so
  that a program cannot leave one that its own user cannot empty. A directory that cannot be
  opened for lack of permission is opened first with `O_PATH`, which needs none and refuses a
  mount and a link as above, then given the mode through that descriptor (`fchmodat` of its
  entry under `/proc/self/fd`), so that what took its name since is not changed, then opened again.
- The depth of the tree is not bounded, and the removal holds a bounded number of descriptors
  open whatever the depth: the 32 deepest directories of the path that it is on, and `RUN`,
  with one more for the instant in which a directory is opened before the farthest is closed.
  When it comes back to a directory above those, it opens it again from `RUN`, by its path
  there in as few calls as paths of 4,095 bytes allow, then each directory down to the one it
  needs: `openat2` and `close` more, for a tree deeper than 32 directories only.
- `RUN` is opened and given its mode at step 3, before the wait, which reads `supervision` from
  that descriptor; it is listed at step 4.

| For | Calls |
|---|---|
| `WORK/run` | `newfstatat` (step 1); `openat2`, `fchmod`; the calls of the wait (step 3); then `lseek`, `getdents64` and what follows, as a directory below |
| a directory | `openat2`, `fchmod`, `lseek`, `getdents64` until it gives nothing, then its entries, then `close`, and `unlinkat` from its parent |
| a directory without permission | `openat2`, which fails; `openat2` with `O_PATH`, `fchmodat`, `close`; then as a directory |
| each entry | `newfstatat`, then `unlinkat` unless it is a directory |
| the descriptor of `RUN` that `prepare` kept, when the command made the directory itself | `close`, once `WORK/run` is removed: one `close` more than a stale removal makes, and no failure |

Refusals and failures. The removal stops at the first: what was removed stays removed, and a
later removal starts again.

| Case | Text |
|---|---|
| `WORK/run` is not a directory | `WORK/run is not a directory` |
| the wait fails | the text of [the wait](#waiting-for-the-supervisor) |
| a call fails | `command: CALL PATH: MESSAGE`, `PATH` being the directory for `openat2`, `fchmod` and `getdents64`, and the entry otherwise. A failed `lseek` is [not looked at](#failed-calls) |

### Stale run directories

A run directory that `acquire` finds is stale: the command holds the lock, so no command that
lives made it. It is removed as above. The lock is what makes this safe: a command gets it only
once the holder and the supervisor of the killed command have closed the work directory, which
they do as they end. The wait of step 3 then covers the instant in which the kernel still ends
the processes of that supervisor's namespace.

**Nothing that a program leaves in its run directory stops its removal.** At `RUN/supervision`
in particular:

| The program left | The removal |
|---|---|
| nothing, something cut or altered, a record of another version, a directory, a link, a pipe | goes on at once: it is no record |
| a file that its permissions close | goes on at once: it is no record |
| a record that names a process that does not exist, or one whose start time differs | goes on at once, the wait ending at its step 3 or 4 |
| a record made to name a process of the host that lives | goes on after the 10 seconds of the wait; that process is not touched |

Everything else of `RUN` is removed as [removal](#removal) says, whatever its type and its
permissions.

## Failures

What a failure gives and what it leaves. In every row the processes of the run have ended when
`run` returns, and the run directory is there until `remove`.

| What fails or is killed | The run is | Left behind |
|---|---|---|
| a call of the command before the holder exists (C1 to C7) | an infrastructure error, the diagnostic of the call | nothing was started |
| a call of the holder (H1 to H13) | an infrastructure error, the diagnostic of the call | the supervisor, if it existed, ended at S4 or is killed by the kernel |
| the holder's `write` of the outcome (H14) | an infrastructure error, `no outcome: the holder exited with status 1` | everything had ended |
| the holder killed, at any moment | an infrastructure error, `no outcome: the holder was killed by signal N` | the supervisor is killed by the kernel, and waited for at C12 |
| a call of the supervisor (S1 to S10), its `kill` or its `wait4` of S11 | an infrastructure error, the diagnostic of the call | S11 was made, but after a failed `kill`: the kernel does it |
| the supervisor's `write` of S12 | an infrastructure error, `supervisor: exited with status 1` | S11 was made |
| the supervisor killed, once it was let go | an infrastructure error, `supervisor: was killed by signal N` | the kernel ended the namespace |
| the supervisor killed before it was let go | an infrastructure error: `supervisor: was killed by signal N` when the holder was at H8, else the diagnostic of the holder's call that met its absence, `holder: readlink /proc/PID/ns/…: No such file or directory` at H9 or `holder: write: Broken pipe` at H11 | no program was started |
| the supervisor's `read` of S4 | an infrastructure error, `supervisor: read: MESSAGE`, whichever call of the holder met its absence | no program was started |
| a call made for the program (X1 to X6) | an infrastructure error, the diagnostic of the call | the program was not started |
| the program killed before its `execve` | an infrastructure error, `program: was killed by signal N before execve` | the program was not started |
| the program killed, by anything, once started | the class of its ending | S11 was made |
| the deadline | a timeout | S11 was made |
| a call of the command after the holder exists (C9 to C14) | an infrastructure error, the diagnostic of the call, unless the holder reported a failure | C10 to C12 were still made |
| the command killed | nothing: there is no caller | the kernel ends the holder, the supervisor and the namespace; the run directory stays for the next `acquire` |
| a call of `remove` | the error of `remove` | what was not removed yet |

## The guarantee

After `Test_run.run` returned, however the run ended:

1. **No process of the run runs.** The holder was waited for; the supervisor has ended, and the
   kernel killed and waited for every process of its namespace before that. The exceptions are
   a supervisor whose record was never completed, which started nothing and is ending, and a
   run in which a call of C9 to C12 failed twice.
2. **No namespace of the run is left**: the three namespaces end with their last process, and so
   does any namespace that the program made inside them.
3. **No mount of the run is left**: the library makes none, and a program makes them only in
   namespaces of its own.
4. **The library created no file outside `RUN`**, and none in `RUN` but the entries of [the
   run directory](#the-run-directory). It read no file through a symbolic link of `RUN`.
5. **The run is a pass only if the command, the holder and the supervisor each lived to their
   end**: the class is a pass only when the holder exited with status 0, which it does only
   after the supervisor exited with status 0, having ended every process of its namespace.

After `Test_work.remove` returned without an error, `WORK/run` does not exist.

After a command was killed at any moment, and once another command has returned from `acquire`
on the same work directory, 1 to 4 hold for the run of the killed command and `WORK/run` does
not exist.

What the guarantee does not cover: what a test program writes outside `RUN`, and what it does
that outlives a process without being one, such as a file in a shared memory directory. The
library gives a program nowhere else to write; it does not stop it.

## What a tracer sees

[`checks supervision`](../../test-testkit/docs/checks.md#supervision) fails a call by its name
and its rank in a process, and traces what it starts: a tracer cannot attach to a process of
another on every host. This section fixes those ranks. Every call
is a system call of x86-64 Linux, as the pinned OCaml compiler and C library make them.

- **Around a `clone`**: the parent makes `rt_sigprocmask`, `clone`, `rt_sigprocmask`; the child
  begins with `set_robust_list`, `rt_sigprocmask`. The tables of the sequence show `clone`
  alone.
- **Until it gives nothing**: `getdents64` is called until it returns no entry, `read` of a
  pipe or of a file that is read whole until it returns no byte, `pread64` likewise. A file of
  `/proc` is read with one `read`.
- **Not listed**, and never failed by a test: the calls that the runtime makes for its memory
  and its signals at any moment (`mmap`, `munmap`, `mprotect`, `madvise`, `brk`, `futex`,
  `sigaltstack`, `rt_sigreturn`), and `exit_group`.
- **Listed, and outside the matrix** because their failure is not looked at ([failed
  calls](#failed-calls)): `getpid`, `getppid`, `geteuid`, `getegid`, `umask`, `lseek`,
  `rt_sigaction`, `rt_sigprocmask`, `set_robust_list`, and the `close` of what was only read or
  of what a process closes as it returns.
- **`clock_gettime` makes no system call**: it cannot be failed, and no step can fail by it.
- `rt_sigaction` is called once for each signal from 1 to 64 but `SIGKILL` and `SIGSTOP`: 62
  times at H1 and at X2.

The command, in `Test_work.acquire`:

| Step | System calls, in order |
|---|---|
| 1 | `readlink`, once for each component of the path |
| 2 | `openat` |
| 3 | `flock` |
| 4 | `fstat`; `readlink`, once for each component; `newfstatat` |
| 5 | those of [removal](#removal) |

The command, in `Test_work.prepare`: `mkdirat`, `openat2`, `mkdirat`, `mkdirat`, `mkdirat`.

The command, in `Test_run.run`:

| Step | System calls, in order |
|---|---|
| C1 | for each directory, from `RUN/in`: `openat2`, `lseek`, `getdents64` until it gives nothing, `close`; then, for each of its entries in bytewise order, `newfstatat` and, for a directory, its own calls |
| C2, C3 | `openat`, five times |
| C4 | `getegid`, `geteuid`, `getpid` |
| C5 | `pipe2` |
| C6 | `rt_sigprocmask`; then, for each signal that the runtime had noted, `rt_sigprocmask` twice, around its handler, and the calls of the handler |
| C7 | `rt_sigprocmask`, `clone`, `rt_sigprocmask` |
| C8 | `rt_sigprocmask` |
| C9 | `close` |
| C10 | `wait4` |
| C11 | `read` until it gives nothing |
| C12 | `openat`, `read`, `close`; `pidfd_open`; `openat`, `read`, `close`; `pselect6`; `close`: as far as [the wait](#waiting-for-the-supervisor) goes |
| C13 | `pread64` until it gives nothing |
| C14 | `fstat`, `newfstatat`, `fchmod`, for `stdout`; the same for `stderr` |
| C15 | `openat2`, `fstat`, `read` until it gives nothing or 4,097 bytes are read, `close` |
| C16 | for each result file: `openat2`, `fstat`, `close` |
| C17 | `close`, for each descriptor that is still open, in the order in which they were opened |

The holder:

| Step | System calls, in order |
|---|---|
| | `set_robust_list`, `rt_sigprocmask` |
| H1 | `setpgid`; `rt_sigaction`, 62 times; `rt_sigprocmask` |
| H2 | `prctl`, `getppid` |
| H3 | `unshare` |
| H4 | `openat`, `write`, `close`, three times |
| H5 | `pipe2`, `pipe2` |
| H6 | `rt_sigprocmask`, `clone`, `rt_sigprocmask` |
| H7 | `close`, `close` |
| H8 | `read` |
| H9 | `openat`, `read`, `close`; `openat`, `read`, `close`; `readlink`, three times; `getpid` |
| H10 | `write`, `write` |
| H11 | `write`, `close` |
| H12 | `read` until it gives nothing |
| H13 | `wait4` |
| H14 | `write` |

The supervisor:

| Step | System calls, in order |
|---|---|
| | `set_robust_list`, `rt_sigprocmask` |
| S1 | `prctl` |
| S2 | `close`, `close` |
| S3 | `write` |
| S4 | `read` |
| S5 | `setsid` |
| S6 | `pipe2` |
| S7 | `rt_sigprocmask`, `clone`, `rt_sigprocmask` |
| S8 | `close`; then `pselect6` and `read`, in turn, until `read` gives nothing |
| S9 | `pidfd_open`; `pselect6`, once unless a signal interrupts it |
| S10 | `wait4` |
| S11 | `kill`; `wait4` until it finds no child |
| S12 | `write` |

The program, before it is started:

| Step | System calls, in order |
|---|---|
| | `set_robust_list`, `rt_sigprocmask` |
| X1 | `dup3`, four times; `close_range` |
| X2 | `rt_sigaction`, 62 times; `rt_sigprocmask` |
| X3 | `umask` |
| X4 | `chdir` |
| X5 | `prlimit64`, `prlimit64` |
| X6 | `write`, `execve` |

A process that fails leaves its list where the sequence says, and then makes the calls of what
it does about it: the holder its `write` of H14, after `close` and `read` until it gives
nothing when the failure is of H9, of H10 or of the `write` of H11; the supervisor S11 and S12;
the program a `write` on the exec pipe.

## Checks

What the tests of this part show. Each line names what it serves: a criterion of the milestone
M0007 (`M0007 n`) or a line of the Verification of TEST-ADR-0001 (`ADR-1`) or TEST-ADR-0002
(`ADR-2`). The listing of processes is made by a program that shares nothing with the library,
from the supervision record alone. The failure of each call and the kills are shown from
outside by [`checks supervision`](../../test-testkit/docs/checks.md#supervision); the tests of
the project show the rest.

**What an outside observer may rely on.** The numbers of the namespaces name them only while
the run lives: the kernel gives a number again, and a listing that finds one after a run has
found another namespace.

- While the supervisor of the record exists, by its number and its start time, a process is of
  the run when its namespace reads as the record says.
- **Once no process has that number with that start time, no process of its namespace exists**:
  the kernel ended them before the supervisor's end could be seen. A supervisor that has ended
  may stay an instant with both, as a terminated process that nobody collected yet, state `Z`
  in its `/proc/PID/stat`: it counts as gone.
- **Once the observer holds the lock of the work directory**, taken as `acquire` takes it, the
  command, the holder and the supervisor that used the directory have ended: each kept it open
  to its end.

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
  has an entry too many, are infrastructure errors that start nothing;
- a program that is killed before its `execve` is an infrastructure error, for a run that states
  its class and for one that does not.

**The deadline** (`M0007 7`, `M0007 10`, `ADR-2` "ended at the hard deadline"):

- a program that sleeps past its deadline, ignoring every signal it can, is a timeout, ended
  within a bound of the deadline, with the children it started;
- a program that states `pass` and does not end is a timeout;
- a program that ends before the deadline and leaves a child is classified by its ending, and
  the child is gone.

**The memory bound** (`M0007 9`, `ADR-2` "exhaust its memory"):

- an OCaml program built with the pinned compiler that allocates past its bound ends, for large
  and for small allocations; when it states its class, the run is an infrastructure error;
- the same program under a bound that it does not reach passes;
- a bound too low for the program to start ends it with a signal: a failure when it states
  nothing, an infrastructure error when it states its class.

**Nothing is left** (`M0007 9`, `ADR-1` "kill the test program, kill the supervisor and fail
each system call of setup and teardown"):

- while a run lives, the listing finds the holder, the supervisor, the program and what it
  started, a child that left its session among them;
- kill, in turn, the program, the supervisor, the holder and the command, at each step from C7
  to C12, H1 to H14 and S1 to S12: the listing then finds the lock of the work directory free
  and no process with the number and the start time of the supervisor, no mount of the host
  lies under `WORK`, and the run is the
  infrastructure error of the table or, for the program, the class of its ending;
- **no run in which the holder, the supervisor or the command was killed is a pass**, at any
  step, a holder killed while the supervisor is slow to reach S1 and a supervisor killed after
  it reported included (guarantee 5);
- fail each call of [the tracer's lists](#what-a-tracer-sees) in turn, by its name and its rank
  in its process, but those that are outside the matrix, and each call of the wait and of the
  removal: the run is the infrastructure error that names the call, or `remove` gives its
  error, and the listing finds nothing;
- a command that has a handler for a signal, ignores another and blocks a third: none of that
  reaches the holder, the supervisor or the program, and a program that signals process 1 of
  its namespace changes nothing; a command that ignores `SIGCHLD` gets the infrastructure error
  of its `wait4`;
- a command that receives its handled signal every few milliseconds while it runs many
  programs: the handler runs in the command only, never in a holder;
- a signal sent to the process group of a command that handles it, during a run: the run goes
  on to its class, and the holder is in a group of its own;
- the supervisor's `read` of S4 failed: the reason of the run is that call's diagnostic, each
  time, without a tracer;
- a program that replaces `out`, `out/statement`, a result file, `stdout` or `supervision` by a
  symbolic link to a file outside `RUN`, or by a directory, is an infrastructure error or a
  result file that is not regular, and nothing outside `RUN` is read, traced by its calls;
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
- a stale directory whose record is empty, cut short, of another version, of another boot, not
  a regular file, of mode `0`, or whose process number now names another process, which is not
  killed: each is removed at once;
- **a program that leaves each of these at `RUN/supervision`**, and a record made with the
  boot, the number and the start time of a process of the host that lives: `remove` returns
  without an error, within its 10 seconds for the last, that process is untouched, and the next
  `acquire` finds no run directory;
- a program that takes every permission from `RUN/out`, from a result file and from its
  streams: the run is no pass for the first two, the streams are handed readable, and the
  removal goes on;
- `WORK/run` that is a file or a symbolic link is refused and untouched.

**Concurrent commands** (`ADR-1` "Supervision"):

- a second `acquire` on a work directory waits while the first command holds it, during a run
  included, and goes on when it is released or when the first command is killed;
- a work directory replaced while its lock is waited for is refused.

**Formats** (`ADR-1` "result statements match known-answer vectors"):

- the [vectors](formats.md#known-answer-vectors) of the statement;
- the supervision record of a real run is the record of the format, and names the processes
  that the listing finds.
