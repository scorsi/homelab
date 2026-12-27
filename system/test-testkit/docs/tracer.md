# The tracer

`tracer` runs a command and records the system calls of every process that the command starts.
It can make a chosen call fail, wait or end its process. It replaces `strace` and the Perl
controller of the supervision suite.

**The tracer is written; its tests are being written.**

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
tracer --output FILE [--calls NAME,NAME...] [--writing-opens] [--bytes N] [--rule RULE]...
       [--control] -- PROGRAM [ARGUMENT...]
```

- `PROGRAM` is started by its path, with the arguments, the environment, the working directory
  and the three standard streams of the tracer. It is the **root** process.
- `--output FILE` is created, new, and written one line at a time, each with one `write`: it
  can be followed while the command runs. A file that exists is the tracer's failure, 125.
- The root also has every other descriptor that the tracer was started with. **The
  environment is the tracer's as the tracer has it**: the launcher of a relocatable
  distribution unsets `LD_LIBRARY_PATH`, `LD_AUDIT` and `LD_PRELOAD` before the tracer starts,
  so the root does not get those three.
- **A program that cannot be started** is the tracer's failure, 125, after the lines of the
  attempt: the root's `enter` of `execve`, its `exit` with the error, and its `end`.
- `--calls` names the calls that are recorded; without it every call is. A rule applies to its
  call whether the call is recorded or not. **It chooses `enter` and `exit` lines only**: the
  lines `process`, `exec`, `signal`, `rule`, `held`, `end` and `lost` are written whatever it
  names.
- <a id="writing-opens"></a>**`--writing-opens` records an opening only when it may
  change something.** Of the calls `open`, `openat` and `openat2` that are recorded, the
  `enter` and the lines that answer it are written when the flags of the call ask to
  write, to create or to truncate: an access mode other than 0 in their two low bits, or
  one of `O_CREAT`, `O_TRUNC`, `O_APPEND`, `O_TMPFILE`; for `openat2`, the flags of its
  structure, and always when the tracer could not read them. An opening that only reads has
  no line. Every other call is recorded as without the option, and a rule applies to an
  opening whether it is recorded or not. **It is what lets a trace of every write of a
  command be read back whole**: a command that opens three thousand objects to read them
  wrote a megabyte and a half of such lines, more than an environment gives back.
  - `O_PATH` alone and `O_DIRECTORY` alone ask for none of it: no line. `O_TMPFILE` is
    judged by its whole mask, and such an opening is recorded also when the kernel refuses
    it.
  - **"Could not read them"**, for `openat2`: a structure shorter than the 24 bytes that
    the tracer decodes, or of which it could read a part alone. Such an opening is always
    recorded, whatever of its flags was read. A structure that the program itself may not
    read, and that the tracer reads, is judged by its flags.
  - A call that the kernel starts again is recorded, or not, as its first entry was. The
    option given twice is refused, as `--control` is. The line of usage names it.
- `--bytes N` bounds what is recorded of a buffer, 0 to 65,536; without it, 0.
- `--control` makes the tracer read lines on its standard input: see [holding](#holding).
  The root then has `/dev/null` as its standard input.
- Every process that a traced process creates is traced, through `fork`, `vfork`, `clone` and
  `clone3`, threads included, into any namespace.

| Exit status | When |
|---|---|
| that of the root | the root exited |
| 128 plus the number of the signal | a signal ended the root |
| 2 | the command line is wrong; standard error says how. A rule `hold` without `--control`, one of `N+`, and two rules that hold under one label, are of this |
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

- **The root's first call is the `execve` that starts the program**: `enter`, `exec`, `exit`,
  with the index 1. `0:execve:1` is the start of the program.
- **An `execve` by a thread that is not the first of its process**: the kernel ends the other
  threads and the one that executed takes the number of the process. The tracer writes `lost`
  for the place of the first thread; the `exec` line and everything after it are under the
  place of the thread that executed. When that happens in the root, the status of the tracer
  is still that of the process whose number the root had.

## Output

Lines of text, fields separated by one space, each ended by a line feed, in the order in
which the tracer was told of the events.

**What that order promises.** The lines of one process are in the order in which it did
things. A line that is the effect of another comes after it: the `process` line of a child
after its creator's `enter` of the call that made it; the `end` of a process that a rule
killed after the `rule` line. **Between two processes that are not so tied the order is not
the order of time**: the kernel reports stops that wait together in an order of its own.
A check that needs "this before that" across two processes ties them with a
[hold](#holding).
`TEXT` is a string between `"` with `\"`, `\\`, `\n`, `\t`, `\r` and `\xHH` for every other
byte below `0x20` or above `0x7e`.

| Line | When |
|---|---|
| `tracer 1` | first |
| `process PLACE PID` | a process is first seen; `PID` is its number on the host |
| `enter PLACE INDEX NAME ARGUMENT...` | a call is entered. `INDEX` counts the entries of the process from 1, recorded or not |
| `again PLACE INDEX NAME ARGUMENT...` | [a call that a signal interrupted is entered again](#a-call-that-the-kernel-starts-again): an entry with its own index, and no new occurrence of the call |
| `exit PLACE INDEX ok VALUE` or `exit PLACE INDEX error ERRNO` | the call returned; `VALUE` in decimal, `ERRNO` by its name (`EIO`) |
| `exec PLACE TEXT` | an `execve` succeeded: the path of the program |
| `signal PLACE NAME` | a signal reaches the process, also one that it ignores, as `SIGCHLD` by default |
| `rule PLACE INDEX RULE` | a rule was applied to that call, before its effect; for a rule `@exit`, after the `exit` line. `RULE` is the rest of the line, the rule in its one writing: a number has no leading zero; `PLACE` is the rule's |
| `held LABEL PLACE INDEX` | a process is held |
| `end PLACE exited STATUS` or `end PLACE signaled NAME` | the process ended |
| `lost PLACE` | the tracer no longer sees the process, which it did not see end |

- **What a reader may require of the lines**: a place has its `process` line before any other
  line, and none after its `end` or its `lost`; the indexes of a place's `enter` and `again`
  lines grow; an `exit` line answers the last of them for its place, with its index; an
  `again` line comes after an `exit` of its place that had one of the four codes; a `held`
  label has no
  space, `:` or `@`; after the first `unused` line come `unused` lines only.
- `NAME` of a call is its name in the kernel's table for x86-64 (`openat2`, `pselect6`,
  `newfstatat`), or `call-N` for a number that the tracer's table lacks. The table has every
  call that the documents of the product name.
- **`NAME` of a signal** is `SIG` and its name (`SIGKILL`), or `SIG` and its number for one
  without a name, the real-time signals 32 to 64 (`SIG34`).
- **`ERRNO`** is the name of `errno.h` (`EIO`); `E` and its number for one without a name
  (`E530`); and, for [a call that a signal
  interrupted](#a-call-that-the-kernel-starts-again), one of `ERESTARTSYS`, `ERESTARTNOINTR`,
  `ERESTARTNOHAND`, `ERESTART_RESTARTBLOCK`.
- **An argument** is a decimal number, signed where the kernel takes it signed and unsigned
  otherwise, within 64 bits, flags and modes included; or, for a descriptor, `N<TEXT>` with
  what `/proc/PID/fd/N` leads to at the entry, `N<>` when it leads nowhere, and `-100<TEXT>`
  with the working directory for the descriptor that stands for it; or, for a path or a
  string, a `TEXT` of at most 4,096 bytes; or, for a buffer that is written (`write`,
  `pwrite64`, `sendto`), a `TEXT` of its first `--bytes` bytes followed by its length,
  `TEXT/LENGTH`, the length being also the argument that follows; or `-` for an argument that
  the tracer does not decode, and for an address that it cannot read. Which argument of which
  call is which kind is the tracer's table, listed in its source in one place and written by
  hand: the names and the numbers of the calls are checked against the kernel's headers, the
  kinds of the arguments are not.
- **`TEXT` is written with `\n`, `\t` and `\r` for those three**, and `\xHH` with lowercase
  digits for the other bytes that it must escape; a reader refuses `\xHH` for a byte that has
  another form, and takes either case.
- A call that returns a descriptor has `ok N<TEXT>`, the two forms of `fcntl` that duplicate
  one included. `pipe2` does not show its two descriptors; the third argument of `fcntl` is
  `-`.
- **The third argument of `openat2` is decoded**: `FLAGS/MODE/RESOLVE`, the three numbers of
  what the call was given, each unsigned, of 64 bits, in decimal. It is how a check sees that
  a file is opened without following a link, without crossing a mount, beneath its directory,
  or without blocking. **The fourth argument is the size of what the program gives**: with
  one above 24 the first three numbers are written all the same; with one below 24, or when
  the 24 bytes cannot be read whole, the argument is `-`.
- `exec` gives the path as the call was given it; for `execveat` with an empty path, what its
  descriptor leads to.

**What is not decoded, and is the limit.** The tracer shows what a call was given in its
registers and three things behind an address: a path, a buffer that is written, and the
`openat2` above. It does not show:

| Not shown | What a check uses in its place |
|---|---|
| what a call filled in: the bytes of a `read`, the entries of `getdents64`, the status of `wait4` | the next call of the process; the line `end … exited N` of the child; a mark that a process writes |
| a time that a call was given: the limit of `pselect6`, of `ppoll`, the length of a sleep | a clock of the check, around the call |
| a set of signals: a mask, what `rt_sigaction` was given | `/proc/PID/status`, read while the process is held |
| the two descriptors of `pipe2`; the third argument of `fcntl` | the `N<TEXT>` of the calls that use them |

A check that needs one of these has its other evidence, and says which in its case. Decoding
more is a change of this document first.
- A call that does not return (`exit_group`, a process killed inside a call) has an `enter`
  and no `exit`.
- A line is written whole or not at all. The order of the lines of two processes is that in
  which the tracer was told, with [what that promises](#output) and no more.

### A call that the kernel starts again

When a signal interrupts a call that waits, the kernel ends the call with one of four codes of
its own, `ERESTARTSYS`, `ERESTARTNOINTR`, `ERESTARTNOHAND` or `ERESTART_RESTARTBLOCK`, which
the tracer sees at the exit. **The program never sees them.** After the signal, and its
handler if it has one, either the kernel starts the call again by itself, or the program is
given `EINTR` and, as the programs of the product do, makes the call again. The tracer cannot
tell the two at the exit, and a check does not care: in both, one call of the program was
entered twice.

**The rule, which the tracer applies and writes, and which nothing else works out again.**
A process has at most one **interrupted call**: the call of its last `exit` that had one of
the four codes.

| The process then enters | The tracer writes | The occurrence |
|---|---|---|
| the same call, by its number, with the same arguments as the kernel was given them: those that the call takes, by the tracer's table, the low half alone of one that is of 32 bits, as the kernel reads it, and all six for a call that the table lacks | `again PLACE INDEX NAME ARGUMENT...`, in the place of `enter` | the same as the interrupted call's: it is not counted |
| `restart_syscall` | `again PLACE INDEX restart_syscall` | the same: it is the kernel's way to start some calls again |
| the same call with other arguments | `enter`, as for any call | a new one; the interrupted call is forgotten |
| another call | `enter` | its own; the interrupted call is still remembered, since a handler's calls come before the call is started again |

- **The interrupted call is forgotten** when a call written `again` for it exits with anything
  but one of the four codes, or when the process enters the same call with other arguments. An
  `again` that exits with one of the four codes is interrupted in its turn.
- An `again` line has a new `INDEX`, and its `exit` line answers it. A rule at the entry was
  applied at the first entry of its occurrence, and is not applied again; a rule `@exit` is
  applied at the first exit of the occurrence that has none of the four codes. **The `rule`
  line of a rule `@exit` then has the index of that later entry**, not that of the `enter`:
  a check that looks for it looks by the rule, not by the index.
- **`--calls` chooses by the interrupted call**: an `again` line and the `exit` that answers
  it are written when the interrupted call is recorded, whatever the name of the entry.
  `--calls restart_syscall` alone does not write them. A `restart_syscall` that no
  interrupted call comes before is an `enter` like any other, under its own name.
- **A reader counts as the tracer writes**: a line `again` is no new call of its name. It does
  not compare names or arguments itself.

**What a check may rely on.** The occurrence of a call is the same in two runs of one fixture
whenever a signal arrives, when:

- the program lets the kernel start the call again, or makes it again itself with the same
  arguments, as a loop on `EINTR` does;
- no handler of that process makes a call of that name;
- and no handler's own call is interrupted while one of the program's is: the tracer remembers
  one interrupted call for a process, the last.

A program that, after `EINTR`, gives up and later makes the same call with the same arguments
has that call counted with the interrupted one: the interrupted call did nothing, and the two
cannot be told apart. A program that retries with other arguments has a new occurrence, and
its counts move with the signal.

## Rules

```
RULE       := PLACE:CALL:OCCURRENCE:ACTION[@exit]
OCCURRENCE := N | N+
```

The rule applies to the `N`th call named `CALL` that the process at `PLACE` makes, counted
from 1 for that process and that call, [a call that is entered again counting
once](#a-call-that-the-kernel-starts-again). **With `N+` it applies to that call and to every
later one of that name**: a guard that fails every call of a kind is one rule, and has no
last occurrence after which it stops guarding. `ACTION` is done when the call is entered, or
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

- Two rules for one call of one process are applied in the order given. Of several that give
  the call its result, `error`, `result` and `exit`, the last is the one that does; a rule
  that comes after a `kill` at the same point is `unused`.
- `result=N` may be negative: from -1 to -4095 the program sees an error, and the `exit` line
  writes it as one. `result` on `close` leaves the descriptor open, where `error` closes it.
- A rule that was never applied is no error of the tracer: the last line of the output is
  `unused RULE` for each, after every `end`, so that a check can require that its fault was
  met. A rule of `N+` is used once it was applied once, and has a `rule` line each time.
- `hold` takes no `N+`: a label is held once. Such a rule is a command line that is wrong.
- `ERRNO` is any name of `errno.h` for Linux on x86-64.

## Holding

With `--control`, a line of standard input is a command:

| Command | Does |
|---|---|
| `release LABEL` | The process held under the label goes on. |
| `kill LABEL` | It is ended with `SIGKILL` where it is held. |
| `release LABEL when PLACE:CALL:N[@exit]` | It goes on when that other call is reached; given before or after the hold. |
| `detach` | The tracer stops tracing, ends every traced process with `SIGKILL` and exits with status 125. |

A label is held at most once. An unknown command, or a label that is not held and will not be
(no rule holds under it, or its hold is over, or the process that it would hold has ended), is
a line `control: ` and the reason on standard error; the tracer goes on.

- **A command may come before its hold**: `release` and `kill` are kept for the label, and
  `when` is met at once when its call was reached already.
- **`when` names one call**: `N+` there is refused as an unknown command is, with the line
  `control: not a call PLACE:CALL:N[@exit]: ` and the text that was given.
- **While standard input is open the tracer waits**: a process that is held stays held, also
  when every process is, since a command may still come.
- **After the end of standard input, nothing more can be told, and the tracer detaches when
  nothing can move**:
  - when a process is held, or comes to be held, under a label that no command was given for;
  - when every process that is left is held: each then waits for a `when` that none of them
    can reach.

  A file of commands is thus read whole before it decides anything: a `release … when` in it
  still releases, as long as a process runs that may reach its call.

## In an environment

The tracer is public so that a scenario of another product places it: a command of an
[`process` environment](../../test-backend-process/docs/process.md#a-command) may trace what
it starts, a build engine with its actions included.

- **It is placed as a directory**, by a content: `{:directory "tracer" :target
  "test-testkit:tracer"}`, and started as `tracer/tracer`. It is a relocatable
  distribution: its launcher needs `/bin/sh`, which an environment has.
- **`--output` and every path of a rule are best given absolute**: a relative `--output` is
  taken from the working directory of the command. A test knows the root of its environment
  from [the box](box.md#verbs-that-look).
- **The paths in the lines are those of the host**, as the kernel resolves them: the root of
  the environment is their start, and a test compares with it in front.
- **The place `0` is the root from its first program on.** A program that is started through
  a launcher is one process that executes three times, the script, the loader, the program:
  the trace has more than one `exec 0` line, and **an occurrence at the place `0` counts the
  calls of the launcher too**. A rule for the Nth call of the program itself takes its
  number from a trace without rule, never from the document of the program.
- **A trace that a test reads back is cut down with `--calls`**: a file that an environment
  gives back has at most 1,048,576 bytes, and a build of a small target has some hundreds of
  lines for a few calls and tens of thousands for all.
- **A process is traced by one tracer.** A scenario cannot trace what is already traced, and
  cannot itself be run under one: the gate does not trace the test command of a request
  whose scenarios place the tracer.

## What it does to what it traces

- A traced process runs slower, and a signal that would stop it is reported and passed on.
- **The tracer adds no call to a process and changes no memory of one**, but for the result of
  a call under `error`, `result` and `exit`.
- A process that is traced cannot be traced by another: a program that traces itself fails.
- **Every call stops its process, twice, whatever `--calls` names**: an index counts the calls
  that are not recorded too, and a rule may name any call. `--calls` makes the output
  shorter, not the run faster.

## Limits

- x86-64 Linux only. A traced process that makes a call through the 32-bit interface ends the
  tracer, 125.
- A process that is created with the flag that asks not to be traced is not traced, nor what
  it creates.
- A process that is killed while it creates another may leave its child at a wrong place,
  when several end at once. **The child is traced and collected all the same**: every process
  that a traced process created is the tracer's until it has ended and the tracer has
  collected it, also one whose creator ended before the creation was reported. The tracer
  does not end while one is left, and leaves none behind when it ends. **Such a creator may
  end before its child is told**: the `process` line of the child then comes after the `end`
  of its creator, followed by the child's own lines, if only its `end`. No case of
  `tracer-units` reaches that instant, since the kill must land inside the call that
  creates, where no rule applies: what shows it is a matrix that kills at every step, which
  waits without end when a child is not collected.
- A tracer that is started with `SIGINT` ignored is not ended by it.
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
- **a call that a signal interrupts** is one occurrence, when the kernel starts it again and
  when the program does, after `EINTR`, with the same arguments: a rule on the occurrence
  after it is applied to the same call with and without the signal; the line `again` and the
  code are written. After `EINTR`, the same call with other arguments is `enter` and a new
  occurrence. A handler's call of another name leaves the interrupted call remembered;
- with standard input open, every process held waits; at its end, a hold without a command
  detaches, and so does every process held under a `when`;
- the first call of the root is its `execve`; a thread that executes a program gives `lost`
  for the first thread and goes on under its own place;
- a command given before its hold; a file of commands that ends while a `when` is pending and
  a process still runs;
- a program that is killed from outside while it is in a call, and one whose child outlives it.
