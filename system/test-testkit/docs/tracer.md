# The tracer

`tracer` runs a command and records the system calls of every process that the command starts.
It can make a chosen call fail, wait or end its process. It replaces `strace` and the Perl
controller of the supervision suite.

**Nothing of it is written yet.**

## Why the project's own

- **A controller of our own is needed whatever is chosen.** `strace` injects by the count of
  a call over all the processes that it follows: it cannot fail the third `close` of the
  supervisor and no other process's, nor hold one process at a call until another has reached
  its own. The supervision suite already has a `ptrace` controller for that, in Perl.
- **The reader of `strace`'s text is the most fragile part of the suites**: an output that no
  document fixes, read by expressions that follow one version.
- **One tool, one output that this document fixes**, and one thing less that the host must
  provide. The same tool can be placed in an environment, where no `strace` is.

The cost is a tracer to write and to test, about a thousand lines of OCaml and C.

## Command line

```
tracer --output FILE [--calls NAME,NAME...] [--bytes N] [--rule RULE]... [--control]
       -- PROGRAM [ARGUMENT...]
```

- `PROGRAM` is started by its path, with the arguments, the environment, the working directory
  and the three standard streams of the tracer. It is the **root** process.
- `--output FILE` is created, new, and written one line at a time, each with one `write`: it
  can be followed while the command runs.
- `--calls` names the calls that are recorded; without it every call is. A rule applies to its
  call whether the call is recorded or not.
- `--bytes N` bounds what is recorded of a buffer, 0 to 65,536; without it, 0.
- `--control` makes the tracer read lines on its standard input: see [holding](#holding).
  The root then has `/dev/null` as its standard input.
- Every process that a traced process creates is traced, through `fork`, `vfork`, `clone` and
  `clone3`, threads included, into any namespace.

| Exit status | When |
|---|---|
| that of the root | the root exited |
| 128 plus the number of the signal | a signal ended the root |
| 2 | the command line is wrong; standard error says how |
| 125 | the tracer failed: `tracer: ` and what failed, on standard error |

The tracer ends when the root has ended **and** no traced process is left: a process that the
root left behind keeps it. `--control` gives the way out: `detach`.

## The engine

The tracer is a module of `trace-library` and a command line over it.

- **`src/trace/engine.mli` has one entry, `run`**, which takes what the command line takes:
  the path of the output, the calls to record, the bound of a buffer, the rules, the program
  and its arguments, and, for `--control`, a descriptor that the commands are read from. It
  gives the status that the tracer exits with.
- **`src/tracer.ml` reads the command line and calls it**, with its standard input as that
  descriptor. Nothing of this document is in that file but the reading of the options and the
  usage.
- `tracer-units` is a test of the build: it is given no built executable, and compiles no
  program of its own. It calls `run` on **itself**: its fixtures are C functions linked into
  the test program, which, started with the name of one as its first argument, runs that
  function and nothing else. [`checks tracer`](checks.md#tracer) shows the command line.

## Processes

A process is named by its **place in the tree of creations**: `0` is the root, `0.1` the first
process that the root created, `0.1.2` the second that `0.1` created. A thread is a process
here. The place does not change when the parent ends or when the process executes a program.

A matrix gives roles to places: for a run of `test-engine`, the command is `0`, the holder
`0.1`, the supervisor `0.1.1`, the program `0.1.1.1`.

## Output

Lines of text, fields separated by one space, in the order in which the tracer saw the events.
`TEXT` is a string between `"` with `\"`, `\\`, `\n`, `\t`, `\r` and `\xHH` for every other
byte below `0x20` or above `0x7e`.

| Line | When |
|---|---|
| `tracer 1` | first |
| `process PLACE PID` | a process is first seen; `PID` is its number on the host |
| `enter PLACE INDEX NAME ARGUMENT...` | a call is entered. `INDEX` counts the calls of the process from 1, recorded or not |
| `exit PLACE INDEX ok VALUE` or `exit PLACE INDEX error ERRNO` | the call returned; `VALUE` in decimal, `ERRNO` by its name (`EIO`) |
| `exec PLACE TEXT` | an `execve` succeeded: the path of the program |
| `signal PLACE NAME` | a signal is delivered to the process |
| `rule PLACE INDEX RULE` | a rule was applied to that call, before its effect |
| `held LABEL PLACE INDEX` | a process is held |
| `end PLACE exited STATUS` or `end PLACE signaled NAME` | the process ended |
| `lost PLACE` | the tracer no longer sees the process, which it did not see end |

- `NAME` of a call is its name in the kernel's table for x86-64 (`openat2`, `pselect6`,
  `newfstatat`), or `call-N` for a number that the tracer's table lacks. The table has every
  call that the documents of the product name.
- **An argument** is a decimal number; or, for a descriptor, `N<TEXT>` with what
  `/proc/PID/fd/N` leads to at the entry, `N<>` when it leads nowhere; or, for a path or a
  string, a `TEXT` of at most 4,096 bytes; or, for a buffer that is written (`write`,
  `pwrite64`, `sendto`), a `TEXT` of its first `--bytes` bytes followed by its length,
  `TEXT/LENGTH`; or `-` for an argument that the tracer does not decode. Which argument of
  which call is which kind is the tracer's table, listed in its source in one place.
- A call that returns a descriptor has `ok N<TEXT>`.
- A call that does not return (`exit_group`, a process killed inside a call) has an `enter`
  and no `exit`.
- A line is written whole or not at all. The order of the lines of two processes is that in
  which the tracer was told, which is the kernel's order of stops.

## Rules

```
RULE := PLACE:CALL:OCCURRENCE:ACTION[@exit]
```

The rule applies to the `OCCURRENCE`th call named `CALL` that the process at `PLACE` makes,
counted from 1 for that process and that call. `ACTION` is done when the call is entered, or
when it returns with `@exit`.

| Action | Does |
|---|---|
| `error=ERRNO` | The call is not made; it returns the error. **For `close` the descriptor is closed** and the error returned, as the kernel does for a `close` that fails. Not with `@exit`. |
| `result=N` | The call is not made; it returns `N`. Not with `@exit`. |
| `kill` | The process is ended with `SIGKILL`, before the call is made, or after it returned. |
| `signal=NAME` | The signal is sent to the process at that point. |
| `delay=MS` | The process waits that long at that point. |
| `exit=STATUS` | The call is replaced by `exit_group(STATUS)`. Not with `@exit`. |
| `hold=LABEL` | The process is [held](#holding) at that point. |

- Two rules for one call of one process are applied in the order given.
- A rule that was never applied is no error of the tracer: the last line of the output is
  `unused RULE` for each, after every `end`, so that a check can require that its fault was
  met.
- `ERRNO` is any name of `errno.h` for Linux on x86-64.

## Holding

With `--control`, a line of standard input is a command:

| Command | Does |
|---|---|
| `release LABEL` | The process held under the label goes on. |
| `kill LABEL` | It is ended with `SIGKILL` where it is held. |
| `release LABEL when PLACE:CALL:OCCURRENCE[@exit]` | It goes on when that other call is reached; given before or after the hold. |
| `detach` | The tracer stops tracing, ends every traced process with `SIGKILL` and exits with status 125. |

A label is held at most once. An unknown command, or a label that is not held and will not
be, is a line `control: ` and the reason on standard error; the tracer goes on. The end of
standard input is `detach` when a process is held, and nothing otherwise.

## What it does to what it traces

- A traced process runs slower, and a signal that would stop it is reported and passed on.
- **The tracer adds no call to a process and changes no memory of one**, but for the result of
  a call under `error`, `result` and `exit`.
- A process that is traced cannot be traced by another: a program that traces itself fails.
- With `--calls`, the tracer may let the other calls run without stopping the process, by a
  filter of the kernel; the output and the counts are the same either way.

## Limits

- x86-64 Linux only.
- It traces what the root creates, never a process that exists already.
- It reads the target of a descriptor at the entry of a call: a descriptor that another
  thread changes meanwhile may be named wrongly.
- It does not follow a process into a virtual machine, and sees nothing of the kernel's own
  work for a call.

## Checks

What `test-testkit:tracer-units` shows, through `run`, on fixtures written in C whose calls are
fixed:

- each kind of line, for a program that opens, reads, writes, forks twice, executes another
  and exits; the places of the processes of a tree three deep; a thread;
- `--calls` records only what it names and leaves every `INDEX` as without it; `--bytes` cuts
  a buffer and gives its length;
- each action, at entry and at exit where it may be: the error that the program sees, the
  descriptor closed under a failed `close`, the status of `exit`, the signal, the delay
  within a bound, the kill before and after the call;
- a rule on the second occurrence of a call in the second child leaves the first child and
  the first occurrence alone;
- a hold released by a command, released by another process's call, and killed; `detach`
  with a process held; the end of standard input;
- `unused` for a rule that is never met; the status that `run` gives for a root that exits and
  for one that a signal ends;
- a program that is killed from outside while it is in a call, and one whose child outlives it.
