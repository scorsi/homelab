# The `process` backend

How the first backend provides environments (TEST-ADR-0002, "Backends": "a fresh directory, an
empty environment and a private mount namespace in which the host paths show nothing"). An
environment is a directory of the run directory. A command is a process of the host, started in
namespaces of its own in which that directory is the one place it can write and the hidden
paths are empty.

The contract that this document fulfils is that of [backends](../../test-runner/docs/backends.md);
the words `start`, `run`, `read`, `export`, `stop`, `until`, `Refused`, `Expired` and `Lost` are
its. Nothing here is seen by a procedure.

## Name and host capability

| | |
|---|---|
| Name | `process` |
| Host capability | `unprivileged-namespaces` |

`unprivileged-namespaces` says that a process of the user of the test command, without any
privilege, can make user, process, IPC and mount namespaces, a user namespace inside another,
and in those mount a `tmpfs` and a `proc` file system and change the attributes of mounts with
`mount_setattr` (Linux 5.12). The kernel lets a `proc` be mounted there only where the `/proc`
of the host is mounted whole, with nothing mounted over a part of it. **It covers the
[supervision of the
run](../../test-engine/docs/runs.md#the-processes) as well**: a scenario of this backend
requires this capability and no other.

A host that is stated to have it and does not shows it at the first call that needs it:
supervision fails as [`test-engine` says](../../test-engine/docs/runs.md#failures), or `start`
and `run` return `Lost` with the diagnostic of the call.

## The backend's directory

Under the `directory` of the [context](../../test-runner/docs/backends.md#context):

| Path | Holds |
|---|---|
| `empty` | A regular file without content, of mode `0444`: what a hidden file shows. |
| `input` | The standard input of the command in progress. |
| `environments/N` | The root of the environment of the `N`th call of `start`. |

- `open_` creates `empty` and `environments`. Its errors are those of [a failed
  call](#failed-calls).
- **`environments` has the mode `0755`, exactly**: `open_` gives it that mode once it is made
  (`chmod`). The directory of the backend may lie under one that has a set-group-ID bit, which
  every directory made there inherits, with the group of its parent: without this, the root
  of an environment and the files that a command creates would depend on where the work
  directory of the request lies. Nothing below `environments` inherits the bit.
- **`N` counts the calls of `start` from 1, whatever they return**: a call that is refused,
  that expires or that is lost has used its number. It is the backend's own number, and not the
  [start number](../../test-runner/docs/formats.md#events) of the report.
- **`open_` refuses a hidden path that cannot be hidden**, by what it leads to through its
  symbolic links, once: `/proc` or something under it, `hidden path PATH is under /proc`, since
  the backend mounts a `/proc` for each command and reaches through it what it holds open; and
  `/`, `hidden path PATH leads to /`, since a mount over the root hides nothing from a process
  that is already there. A path that leads nowhere, or that the user cannot reach, is not
  refused, one that is written under `/proc` and does not exist included. The first process
  looks again when it [hides the path](#hidden-paths): a link that
  was turned since is `Lost`, with the same text.

## Failed calls

A call of the system that fails where this document gives no refusal is `Lost`, or the error of
`open_`, with the diagnostic

```
CALL: MESSAGE
CALL PATH: MESSAGE
```

- `CALL` is the name of the system call, as [the tables](#what-a-tracer-sees) give it.
- `PATH` is the path of what the call works on, when it has one: the path that it was given,
  made absolute; for an entry named from an open directory, the absolute path of that entry;
  for a call on an open file or directory (`read`, `write`, `pread64`, `fstat`, `getdents64`,
  and a `close` that counts), the path that it was opened by; for `rename`, the destination;
  for `mount` and `mount_setattr`, the path mounted on. A call on a pipe or on a process, and
  one that takes no file, has none.
- `MESSAGE` is the system's message for the error, as `strerror` gives it.
- A diagnostic is one line: a line feed of a path is written as a space.
- **`EINTR` is never a failure**: the call is made again, in every process, also while a
  function ends what it had started.
- A failed `close` of what was only read is not a failure. Those that are failures are the
  `close` of a file that was written and of the ends of pipes that the tables name.
- A call that fails in the helper, in the first process or in the command before its `execve`
  reaches the runner through [the report](#who-tells-what), and is the `Lost` of `run`.

## `start`

1. Create `environments/N`, with mode `0755`.
2. Copy the contents of the name into it, when it has any: each directory with mode `0755`, each
   regular file with its bytes and mode `0755` when its owner may execute it, `0644` otherwise.
   The contents directory is only read, with every directory read to its end.
3. Move each staged directory to its path, with `rename`, in bytewise order of the paths,
   after creating the directories that lead there.

- The modes are these whatever the file mode mask of the runner is: `start`, `export` and
  `open_` set it to `022` for their time and give it back.
- A staged directory whose path is a file or a directory that step 2 made, or lies below a
  file that it made, is `Refused (Exists PATH)`, `PATH` being the path that was given for it.
  The environment of this start is abandoned, and nothing else changes.
- An entry of the contents that is neither a directory nor a regular file, and any failed call,
  is `Lost`: a [failed call](#failed-calls), or `contents of NAME hold PATH, which is neither a
  file nor a directory`, `PATH` being relative to the contents directory.
- `until` is looked at once the number is taken, then before each entry of the contents,
  before each 64 KiB of a file and before each staged directory, and [a last
  time](../../test-runner/docs/backends.md#time) when the last directory is moved: `Expired`
  abandons the environment likewise.
- **Each start has its own copy**, so two starts share no file, and nothing that a command does
  reaches the contents: a command cannot even [see them](#what-a-command-sees).

## A command

`run` makes three processes for one command, all descendants of the runner:

```
runner ── helper ── first ── command ── what the command starts
                    └──── the process namespace of the command ─────┘
          └──── the user and mount namespaces of the command ───────┘
```

- **The runner** makes the pipes, starts the helper, lets the first process go once it holds
  it, copies the two streams of the command as they come, and ends everything at `until`.
- **The helper** makes a user namespace, a mount namespace and a process namespace with
  `unshare`, maps the user and the group of the runner to themselves, starts the first process,
  tells the runner its number and waits for it.
- **The first process** is process 1 of the command's process namespace. It asks to be killed
  when the helper ends, waits to be let go, prepares [what the command
  sees](#what-a-command-sees), starts the command, waits for it, reports how it ended and
  exits. **When it exits, the kernel kills every process that the command left**, and its
  parent sees its end only after that.
- **The command** is process 2. It has the user of the runner and **no capability, and can gain
  none**: it is started with `no_new_privs`, so that a program of the host that carries
  capabilities, or sets its user on execution, gives it nothing. It can neither unmount nor
  remount what was prepared. **It drops the capabilities of the first process before it enters
  its root** (`capset`): with them it would enter a directory that its permissions close, where
  `run` owes `Not_started`.
- **A command may trace the processes that it starts** (`ptrace`), and they theirs: nothing
  that the backend sets forbids it, `no_new_privs` included, and they are all in the user
  namespace of the command. It is the host that may: with Yama's `ptrace_scope` at 2 or 3 no
  unprivileged process traces another. The host of a scenario that places
  [the tracer](../../test-testkit/docs/tracer.md#in-an-environment) has it at 0 or 1.
- The helper and the first process are the runner's own program, after `fork`: nothing is
  executed but the command. They end with `_exit`. They hold capabilities of the user
  namespace, which the command lacks: **the kernel gives the command no way to what they hold**,
  their descriptors under `/proc/1` included.

The command gets:

| | |
|---|---|
| Program and arguments | `execve` of the first argument, with the arguments as given. |
| Environment | Exactly the map of the command, in bytewise order of names. |
| Working directory | The root of its environment, then the directory of the command inside it. |
| Standard input | `/dev/null` when the input has no byte; otherwise the file `input`, which holds the bytes. Both are opened to read, by the first process, once every mount is read-only. |
| Standard output and error | The write ends of two pipes that the runner made and reads: **never the descriptors that `run` was given**. |
| Other descriptors | None. |
| Signals | Every action is the default; none is blocked. |
| File mode mask | `022`. |
| Limits | Those of the runner, but the soft limit of its data size, which is its hard limit: the [memory bound of the runner](../../test-runner/docs/runner.md#limits) is not the command's. |
| Session | The runner's: no terminal. |

### The streams

- **The runner copies what the two pipes give to the two descriptors of `run`**, as it comes,
  while it waits for the command: it waits on the pipes, on the report and on the helper at
  once. A command that writes faster than the runner copies waits, as with any pipe.
- When every process of the command has ended, the runner reads what the pipes still hold,
  until they give nothing, and writes it: the two streams are then whole. It does not wait for
  the end of the pipes, which a command could keep from coming.
- **A command cannot reach what was recorded.** Its descriptors 1 and 2 are pipes: reading
  them, truncating them and opening them again under `/proc/self/fd` give it nothing of the
  stream files, which lie in the run directory, hidden. Its descriptor 0 is a file opened
  through a read-only mount: it cannot be opened again to write.
- Nothing bounds what a command writes: the stream files grow with it.

### Who tells what

Four pipes, all made by the runner and closed on execution:

| Pipe | Written by | Read by | Carries |
|---|---|---|---|
| report | helper, first process, command before its `execve` | runner | The records below. |
| go | runner | first process | The byte `!`: the runner holds the first process, which may go on. Its end without a byte: the runner gave up, and the first process ends having prepared nothing. |
| output, error | the command and what it starts | runner | The two streams. |

A record of the report is a word, one space, a text and a `NUL` byte, written with one `write`:

| Record | Written by | Says |
|---|---|---|
| `first PID` | helper | The first process exists, under that number for the runner. |
| `failed TEXT` | helper, first process, command | A call failed: its [diagnostic](#failed-calls). |
| `killed SIGNAL` | helper | A signal ended the first process. |
| `not-started MESSAGE` | command | `chdir` or `execve` failed: the system's message. |
| `exited STATUS`, `signaled SIGNAL` | first process | How the command ended. |

How `run` ends, by the first case that applies:

| # | Case | Result |
|---|---|---|
| 1 | a call of the runner failed | `Lost`, its [diagnostic](#failed-calls) |
| 2 | `until` came | `Expired` |
| 3 | the report has a `failed` record | `Lost`, the text of the first |
| 4 | a signal ended the helper | `Lost`, `the command's helper was killed by signal N` |
| 5 | the report has a `killed` record | `Lost`, `the command's first process was killed by signal N` |
| 6 | the report has a `not-started` record | `Refused (Not_started MESSAGE)` |
| 7 | the report has an `exited` or a `signaled` record | the ending of the command |
| 8 | none of these | `Lost`, `the command's helper exited with status N` |

- A failure of `chdir`, to the root of the environment or to the directory of the command, and
  of `execve` are case 6, for a permission that a command took away as for a missing file.
- **In every case no process of the command is left when `run` returns**, and its two streams
  are whole as far as the command wrote them. The runner knows it by one of three things: the
  helper exited with status 0, which it does only once it collected the first process; the
  descriptor of the first process became readable, which the kernel makes it only once it
  killed and collected every process of the namespace; or the first process was never let go,
  and the report pipe, which it holds, reached its end.
- In cases 1 and 2 the runner closes the go pipe and kills the first process by its descriptor,
  with `SIGKILL` and nothing before it. A call without which a process could be left, that
  kill, a wait or the close of a pipe, is made a second time when it fails; when the first
  process cannot be killed, the helper is, and the kernel kills the first process with it.
- **A wait for the helper that failed twice is followed by the wait of the last resort**: a
  `wait4` of the helper that does not wait, every 10 ms, a hundred times at most, until one
  gives the helper. `run` is `Lost` either way, with the diagnostic of the first wait that
  failed. Only when the hundred fail is the helper left: it has ended or is ending, runs
  nothing of the command, and the supervisor collects it when the runner has exited.
- <a id="when-nothing-can-be-killed"></a>**When neither can be killed**, both kills are made
  again every 10 ms, a hundred times, with a `wait4` of the helper that does not wait. If the
  helper has not ended then, `run` returns **`Lost`, `the command could not be ended:` and the
  diagnostic of the first kill that failed, whatever else happened before, `until` included**:
  never `Expired`, after which the environment would be used again. **It is the one case in
  which `run` returns while a process of the command may live.** The runner ends the
  evaluation, as for any `Lost`, and calls nothing more on the backend; the process is of the
  run's process namespace, and the supervisor ends it when the runner has exited. The pipes
  are closed as at R13 and are not read to their end.
- **No command can cause cases 4, 5 and 8**: it cannot signal the helper, which it does not
  see, and the kernel delivers no signal that a process of the namespace sends to its
  process 1.

### What a command sees

The first process prepares the mount namespace in this order. Each mount lives in that namespace
alone and ends with the command.

1. Every mount is made private, then **every mount is made read-only**.
2. The standard input of the command, the file `empty` and the root of the environment are
   opened: the mounts that follow hide them.
3. Each [hidden path](#hidden-paths) is hidden, in their order.
4. The run directory is hidden like a hidden path that is a directory.
5. The root of the environment is shown again at its own path, writable.
6. A `/proc` of the command's process namespace is mounted on `/proc`. It is not read-only: a
   command writes there what the system lets any process write of itself, as a program that
   makes a user namespace of its own must.

What results:

- **The one place of the host that a command can write is the root of its environment.**
  Everywhere else is a read-only file system: `/tmp`, the home of the user and shared memory
  directories included. A device such as `/dev/null` still takes what is written to it.
- **A write elsewhere fails; with which error is the system's.** It checks the permissions of a
  file and whether its mount is read-only in an order of its own: a file created in a hidden
  directory is refused as on a read-only file system, a write to a hidden file for its
  permissions. No test and no scenario should rest on which.
- A command that needs a temporary directory is given one inside its environment, by a variable
  of its command.
- The command sees the file system of the host, read-only, but the hidden paths: its dynamic
  loader, its libraries and `/bin/sh` are the host's unless its environment brings them.
- **The toolchains of the host are of that file system** (TEST-ADR-0002, "Toolchains"): a
  command reaches them at their paths, which the build configuration of the request names,
  and cannot change them. A command that makes the engine build gives it a store, an index, a
  scratch root, a trace and an output directory inside its environment, the one place where
  anything can be written, a temporary directory for its tools included.
- `/proc` shows the processes of the command and no other.
- **The root of an environment is at its path on the host**, `…/environments/S` under the run
  directory, and that path is the working directory of a command. A command can learn where the
  run directory is; it cannot see what is in it.

### Hidden paths

The paths of the context, in their order, each looked at when a command is prepared. **A path is
followed through its symbolic links**, the last component included: what is hidden is what the
path leads to, by any name.

| The path leads to | It is hidden by |
|---|---|
| a directory | a new, empty, read-only file system mounted on it |
| anything else | the file `empty` bound over it, read-only |
| `/`, `/proc`, or something under `/proc` | nothing: it cannot be hidden. [`open_` refused it](#the-backends-directory); a link that was turned since is `Lost` |
| nothing, or what the user of the runner cannot reach | nothing: there is nothing to see |
| a directory hidden before it, or something under one | nothing: it is hidden already |

- A hidden directory is empty, and nothing can be created in it. A hidden file reads as empty
  and cannot be written.
- **A symbolic link is not hidden: what it leads to is.** The link stays, and shows where it
  led; a link that leads nowhere, to itself included, hides nothing.
- "Cannot reach" is the refusal of a directory on the way for its permissions. The command has
  the user of the runner and less privilege than the process that looks: what that process
  cannot reach, no command can. Any other failure is a [failed call](#failed-calls).
- "Hidden before it" is told from the path that the system gives for what was opened, the same
  whichever links led there.
- A hidden path inside the run directory adds nothing: the run directory is hidden whole, and
  the root of an environment is shown again as the run made it.
- **A hidden path that lies above the root of the environment is not empty**: it shows the
  directories that lead to that root, one inside the other, and nothing beside them. This is
  the usual case: the work directory of a request is a hidden path, and the run directory is
  hidden in every case. Nothing else of those directories is visible: not the inputs of the
  run, not the contents, not another environment, not the report.
- A hidden path is hidden with everything under it. Hiding a directory that holds what commands
  need, their loader or `/bin/sh`, makes every command `Not_started`: which paths are hidden is
  the request's.

## `read`

Opens the path below the root of the environment, following no symbolic link in any component
and crossing no mount, and reads the file.

| Case | Result |
|---|---|
| nothing at the path, or a component that is not a directory | `Refused No_file` |
| a directory, a symbolic link in any component, or another type | `Refused Not_a_file` |
| the root of the environment, a directory on the way or the file refuses its owner | `Refused (No_access PATH)`, with the path asked |
| more bytes than the bound | `Refused (Too_large N)`, nothing being read |
| another failed call | `Lost`, its [diagnostic](#failed-calls) |

- It starts no process: the runner reads the directory of the environment itself, as the user
  that the commands have. **It changes no permission to read**: what a command closed to its
  owner is closed to `read`, and is a refusal.
- The cases are told from the error of the call that opens: "No such file or directory" and
  "Not a directory" are the first row; "Too many levels of symbolic links", "No such device or
  address" and a file that is not regular the second; "Permission denied" the third.
- `until` is looked at before the root is opened, before the file is read, and a last time
  when it is read and closed.

## `export`

Copies the directory at the path, below the root of the environment, into the new directory
`into`: directories, regular files with their bytes and their execute bit, as `start` copies
contents, and symbolic links as links, with `symlinkat` and their targets unread. Every
directory is read to its end; no link is followed and no mount crossed.

| Case | Result |
|---|---|
| the path is not a directory, or a component is a symbolic link | `Refused No_directory` |
| an entry that is none of the three | `Refused (Not_copied ENTRY)` |
| a directory that cannot be opened or read, a file that cannot be read, for their permissions | `Refused (No_access ENTRY)`, the path inside the directory; `.` for the directory itself, for the root of the environment and for what leads to the directory |
| `until` comes | `Expired` |
| another failed call | `Lost`, its [diagnostic](#failed-calls) |

- `ENTRY` is told from the call that failed with "Permission denied": one that opens, lists or
  looks at something of the environment. A failure of a call on `into` is never this row.
  **It is the path that the call names**: for a directory that can be listed and not entered,
  one of mode `0600`, the first entry of it that could not be looked at, not the directory.
  The directory asked itself, when it is so, is `.`: the copy opens it first by that name, the
  root of the environment as any other.
- `until` is looked at before the directory is opened, then before each entry and before each
  64 KiB of a file, and a last time when the copy is done and closed.
- **`into` is created with mode `0755`, exactly**: it is given that mode again once it is
  opened (`fchmod`), so that a set-group-ID bit of the directory in which it is made neither
  stays on it nor passes to what is copied into it.

## `stop`

Marks the environment ended. No process of it exists between two commands, so nothing is
killed; its directory stays where it is, and goes with the run directory. With `until` in the
past it is `Expired`, as every function, and marks nothing.

## Limits

- The kernel and the file system of the host are shared: the hidden paths are hidden, not
  absent, and a command sees every other path that the user of the test command can read.
- The network, the host name, the time and the users of the host are the host's.
- A command sees where the run directory lies.
- Nothing bounds what a command writes in its environment or to its streams, nor the memory,
  the processes or the processor time that it uses, beyond the timeout of its operation. **A
  command that exhausts the host breaks the run**: the call that meets the lack is `Lost`, or
  is the failure of whoever makes it, the runner or `test-engine`.
- The network is the host's: a command can reach whatever listens there, and hand it what it
  holds.
- The runner waits with `pselect6`, which takes no descriptor numbered 1,024 or above: a runner
  that holds that many open cannot run a command, and `run` is `Lost` with that call.
- `export` opens each directory from the directory that was asked: a tree of depth `d` costs it
  a time that grows as the square of `d`.

## What a tracer sees

Every call of the system that the backend makes, for each process, in order:
[`checks isolation`](../../test-testkit/docs/checks.md#isolation) fails a call by its name and
its rank in a process. The names and the rules are those of
[`test-engine`](../../test-engine/docs/runs.md#what-a-tracer-sees): the system calls of x86-64
Linux as the pinned compiler and C library make them; around a `clone`, the parent makes
`rt_sigprocmask`, `clone`, `rt_sigprocmask` and the child begins with `set_robust_list`,
`rt_sigprocmask`, which the tables do not repeat; "until it gives nothing" for `getdents64` and
for a `read` or a `pread64` that reads to an end; the calls of the runtime for its memory and
its signals, and `exit_group`, are not listed; `clock_gettime`, by which `until` is looked at,
makes no system call.

**Outside the matrix**, because their failure is not looked at: `umask`, `geteuid`, `getegid`,
`lseek`, `rt_sigaction`, `rt_sigprocmask`, `set_robust_list`, and the `close` of what was only
read, a descriptor of a process included. **The `close` of an end of a pipe counts, read end or
write end.** Every other call of the tables is failed in turn by `checks isolation`.

**Calls of special cases**, which the tables do not repeat:

| When | Calls |
|---|---|
| a `write` to a stream file fails | `readlink` of its name under `/proc/self/fd`, to name the file in the diagnostic; when it fails, the diagnostic has no path |
| [nothing can be killed](#when-nothing-can-be-killed) | `pidfd_send_signal`, `kill`, `wait4` and `clock_nanosleep`, in turn, a hundred times at most |
| a wait for the helper failed twice | `wait4` and `clock_nanosleep`, in turn, a hundred times at most |
| the runtime had noted signals at R4 | `rt_sigprocmask`, twice for each, around its handler |
| a directory of a copy lies at a path of more than 4,095 bytes from the one that was opened | `openat2` once for each part of 4,095 bytes at most, and `close` of the directories passed |
| `read` of a file without a byte | no `pread64` |

A directory is **copied** by the same calls in `start` and in `export`: for the directory, then
for each directory that it holds, in bytewise order of their names, each with those that it
holds before the next.

| What | System calls, in order |
|---|---|
| open the directory to copy, then the one to copy into | `openat2`, twice |
| list the first | `lseek`; `getdents64` until it gives nothing |
| each entry, in bytewise order of names | `newfstatat` |
| an entry that is a directory | `mkdirat` |
| an entry that is a regular file | `openat`, `fstat`; `openat`, which creates; `read` and `write` in turn, 64 KiB at most each, until `read` gives nothing; `close` of the copy; `close` |
| an entry that is a symbolic link, in `export` | `readlinkat`, `symlinkat` |
| close the two | `close`, twice |

The runner, in `open_`: for each hidden path, `openat`, which names what it leads to, then
`readlink` of that name under `/proc/self/fd` and `close`, the last two only when something is
there; then `umask`; `openat`, `close`, for `empty`; `mkdir`, then `chmod`, for `environments`;
`umask`.

The runner, in `start`:

| Step | System calls, in order |
|---|---|
| | `umask` |
| 1 | `mkdir` |
| 2, when the name has contents | `openat`, of the contents; `openat`, of the root; the calls of a copy; `close`, twice |
| 3 | `openat`, of the root; for each staged directory: `newfstatat` for each directory that leads to its path, with `mkdirat` when nothing is there, then `newfstatat` of the path and `rename`; `close` |
| | `umask` |

The runner, in `run`:

| # | Step | System calls, in order |
|---|---|---|
| R1 | Write the input to `input`, when it has bytes. | `openat`; `write`, 64 KiB at most each; `close` |
| R2 | Make the report pipe, the go pipe, the output pipe and the error pipe; make the read ends of the last two not block. | `pipe2`, four times; `fcntl`, twice for each of the two |
| R3 | Read the effective user and group. | `geteuid`, `getegid` |
| R4 | Block every signal, run the handlers of the signals that the runtime had noted, start the helper, give the runner its mask back. | `rt_sigprocmask`; `clone`; `rt_sigprocmask` |
| R5 | Close the write ends of the report, output and error pipes. | `close`, three times |
| R6 | Open a descriptor of the helper. | `pidfd_open` |
| R7 | Read the report until it names the first process, or the helper ends. | `pselect6` and `read`, in turn |
| R8 | Open a descriptor of the first process. | `pidfd_open` |
| R9 | Let it go: write `!` to the go pipe, then close it. | `write`, `close` |
| R10 | Until the helper has ended: wait for the report, the two streams and the helper; read each pipe that has something, in that order; write to the descriptor of its stream what a stream pipe gave. | `pselect6`; `read`; `write` |
| R11 | Wait for the helper. | `wait4` |
| R12 | Read the report to its end. Read the output pipe, then the error pipe, until each gives nothing, and write it. | `read`; `read`, `write` |
| R13 | Close what R2, R6 and R8 opened and is still open, in the order in which it was opened. | `close` |

- **R4 is the method of `test-engine`**, by the same function
  ([`Test_linux.run_noted_handlers`](../../test-engine/docs/runs.md#the-processes)): with every
  signal blocked, the runner itself runs the handler of each signal that the runtime had
  noted. None runs in the helper. A runner does not block, look, unblock and block again: a
  signal that stays noted would let that go on without end.
- At R13, a failed `close` of an end of a pipe is made a second time and is then a failure,
  `Lost`; that of a descriptor of a process is none.
- The runner keeps the read end of the go pipe open until R13: its `write` of R9 to a first
  process that has ended is then no signal.
- At R7, a helper that ends before it named the first process skips R8 and R9: the go pipe is
  closed, and R12 waits for a first process that was not let go.
- At R8, "No such process" is not a failure: the first process was killed, which the helper
  tells.
- **When `until` comes, or a call fails, from R6 on**: `close` of the go pipe;
  `pidfd_send_signal` of the first process, when the runner holds it, "No such process" not
  being a failure; R11; when the helper did not exit with status 0 and the runner holds the
  first process, `pidfd_send_signal` again and `pselect6` until its descriptor is readable; R12
  and R13. A failed call of this list is made a second time; a `pidfd_send_signal` that fails
  twice is followed by `kill` of the helper.
- **When the helper did not exit with status 0, in every other case too**: after R11, when
  the runner holds the first process, it makes the same `pidfd_send_signal` and `pselect6`
  until that descriptor is readable, then R12 and R13. A first process that something killed
  is such a case: nothing came of `until` and no call failed, and the runner must still know
  that [no process of the command is left](#a-command) before it returns.
- `until` is looked at before R1 and before each `write` of R1; from R7 on it bounds each
  `pselect6`; and it is looked at a last time after R13. A command that ended in time and
  whose collection, R11 to R13, ended after `until` is `Expired`: case 2, with nothing left to
  kill.

The helper:

| # | Step | System calls, in order |
|---|---|---|
| H1 | Give every signal its default action and block none. | `rt_sigaction`, 62 times; `rt_sigprocmask` |
| H2 | Close the read end of the report pipe, then the write end of the go pipe. | `close`, twice |
| H3 | Make the namespaces. | `unshare` |
| H4 | Write `deny` to `/proc/self/setgroups`, then `GID GID 1` to `/proc/self/gid_map`, then `UID UID 1` to `/proc/self/uid_map`. | `openat`, `write`, `close`, three times |
| H5 | Start the first process. | `clone` |
| H6 | Tell its number. | `write` |
| H7 | Wait for it. | `wait4` |
| H8 | Tell the signal that ended it, if one did. End: with status 0 when it exited with status 0, with status 1 otherwise. | `write` |

A failed call of H1 to H7 is told, `failed`, with one `write`, and ends the helper with
status 1. **The `write` of H6 is told like the others**: the helper tries the `failed` record
all the same. When that `write` fails too, nobody is told, and the status of the helper says
it: [case 8](#who-tells-what). A failed `write` of H8 is not told: the helper ends with
status 1.

The first process:

| # | Step | System calls, in order |
|---|---|---|
| F1 | Ask to be killed when the helper ends. | `prctl` |
| F2 | Read one byte of the go pipe. End with status 1, telling nothing, when there is none. | `read` |
| F3 | Make every mount private, then read-only. | `mount`, `mount_setattr` |
| F4 | Open `/dev/null` or `input` to read; open `empty`, then the root of the environment, to name them. | `openat`, three times |
| F5 | Hide each hidden path, then the run directory. | see below |
| F6 | Show the root of the environment again, writable. | `mount`, `mount_setattr` |
| F7 | Mount `/proc`. | `mount` |
| F8 | Start the command. | `clone` |
| F9 | Wait for the command, collecting on the way what it left. | `wait4`, until it gives the command |
| F10 | Tell how it ended, and end with status 0. | `write` |

F5, for one path:

| What | System calls, in order |
|---|---|
| open what the path leads to, to name it | `openat` |
| nothing there, a component that is no directory, a link that leads nowhere, or no permission on the way | nothing more |
| look at its type and at its path | `fstat`, `readlink` of its name under `/proc/self/fd` |
| it leads to `/`, to `/proc` or under `/proc` | told `failed`, with the text of [`open_`](#the-backends-directory) |
| it is, or lies under, a directory hidden before | `close` |
| a directory | `mount`, `mount_setattr`; then, when the root of the environment lies under it, for each directory that leads to the root and for the root: `mount_setattr`, `mkdir`, `mount_setattr`; `close` |
| anything else | `mount`, `mount_setattr`; `close` |

A failed call of F1 to F9 is told, `failed`, with one `write`, and ends the first process with
status 1: the kernel then ends the command, if it exists.

The command, before it is started:

| # | Step | System calls, in order |
|---|---|---|
| K1 | Put its input on descriptor 0, the write ends of the output and error pipes on 1 and 2, the report pipe on 3, closed on execution; close every descriptor from 4. | `dup3`, four times; `close_range` |
| K2 | Set the file mode mask to `022`. | `umask` |
| K3 | Set the soft limit of its data size to the hard one. | `prlimit64`, twice |
| K4 | Gain no privilege from what it executes, and drop every capability. | `prctl`, `capset` |
| K5 | Enter the root of the environment, then the directory of the command. | `chdir`, twice |
| K6 | Start the program. | `execve` |

- The report pipe is not duplicated when it is descriptor 3 already: `dup3`, three times.
- A failed call of K1 to K4 is told, `failed`; one of K5 or K6, `not-started`; each with one
  `write`, and the process ends with status 127.
- **A failed `write` of `not-started` is told `failed`**, as a failed call. When that `write`
  fails too, nothing says that the program was not started, and the command reads as one that
  exited with status 127: it is the one failure of the report that shows as an ending.
- The signals of the command are those that the helper set at H1: every action the default,
  none blocked.

The runner, in `read`: `openat`, of the root; `openat2`, `fstat`; `fstat`; `pread64` until the
size is read; `close`, twice. The second `fstat` gives the size; the first, with the `openat2`,
refuses what is no regular file, without blocking.

The runner, in `export`: `umask`; `openat`, of the root; `openat2`, of the directory; `mkdir`,
of `into`; `openat`, then `fchmod`, of `into`; the calls of a copy; `close`, three times;
`umask`.

## Checks

What the tests of this project show. Each line names what it serves: a criterion of the
milestone M0007 (`M0007 n`) or a line of the Verification of TEST-ADR-0002 (`ADR-2`). The
tests of the project are `test-backend-process:isolation`; the failure of each call and the
deaths of processes are shown from outside by
[`checks isolation`](../../test-testkit/docs/checks.md#isolation).

- the [conformance tests](../../test-runner/docs/backends.md#conformance-tests) pass, the
  backend being opened as process 2 of a namespace that `test-engine` made (`ADR-2` "The
  conformance tests pass on every backend");
- two starts from one declaration: a file written, changed and removed in one is as the contents
  have it in the other; the contents directory is byte for byte as before (`M0007 5`, `ADR-2`
  "Two starts");
- a directory exported from one environment and staged into another is seen there (`M0007 5`,
  "a directory passed explicitly is visible to the second");
- a command finds each hidden directory empty and each hidden file empty, and cannot write
  there, whatever the error: for the checkout, a toolchain directory, a store, a single file,
  a path that does not exist, **a path that is a symbolic link to a directory and one to a
  file, whose targets are then hidden under their own names too**, a link that leads nowhere,
  and a path under a directory that the user cannot enter (`M0007 2`, `ADR-2` "A command in a
  `process` environment finds the host paths empty");
- a hidden path under `/proc` is refused by `open_`;
- with the work directory hidden, a command sees, of it, only the directories that lead to its
  root: the inputs, the contents, another environment and the report are not there (`M0007 5`);
- a command cannot create a file in `/tmp`, in its home, in a shared memory directory or in
  another environment, and can in its root (`M0007 9`, "no … temporary file behind");
- a relocatable OCaml distribution placed in the contents runs with the toolchain that built it
  hidden, through its launcher and `/bin/sh` (`M0007 2`);
- the environment of a command is exactly its map; it has no capability and `no_new_privs`, is
  process 2, sees only its own processes in `/proc`, and cannot unmount or remount anything
  (`ADR-2` "Backends");
- **a command cannot reach what the runner recorded**: it reads nothing of the stream files
  through its descriptors 1 and 2 or their names under `/proc/self/fd`, truncating them changes
  no file, its descriptor 0 cannot be opened to write, and it can open nothing that process 1
  holds, by `/proc/1/fd`, `/proc/1/cwd` or `/proc/1/root`; the stream files hold afterwards
  what each command wrote, in order (`M0007 2`);
- a command that takes every permission from a file, from a directory and from the root of its
  environment gets `No_access` from `read` and from `export`, `Not_started` from a next `run`
  there, and never `Lost`; the run directory is removed afterwards all the same (`M0007 9`);
- a background process, one that left its session and one that ignores its signals are gone
  when `run` returns, and after `Expired` (`M0007 9`);
- the helper killed, and the first process killed, during a command: `Lost`, each with its own
  text, and no process of the command is left; the helper killed before it told the number of
  the first process: `Lost`, and no process is left when `run` returns (`M0007 9`);
- a command that kills every process it can, process 1 of its namespace included, is not
  `Lost`: it ends as a command that a signal ended (`M0007 9`);
- the runner killed during `start`, during a command and during `export`: once the supervisor
  has ended, no process, no namespace and no mount of the run is left, and nothing was written
  outside the run directory (`M0007 9`);
- a command is not bound by the memory bound of the runner (`ADR-2` "Limits");
- **each call of [the tables](#what-a-tracer-sees) failed in turn**, by its name and its rank
  in its process, but those outside the matrix: `Lost` with the diagnostic of the call, or the
  error of `open_`, and no process left; for K5 and K6, `Not_started`; for a call of a copy
  failed with "Permission denied" on the side of the environment in `export`, `No_access`
  (`M0007 9`, `ADR-1` "fail each system call of setup and teardown").
