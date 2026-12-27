# The box

`test-testkit:box` is what a scenario does in an environment that `/bin/sh` would otherwise
be asked for: make and change files, list and compare trees, and stand for another program.
An environment brings no tool, and the host promises `/bin/sh` alone
([`build-systemtest`](../../build-systemtest/README.md#what-the-project-holds)); a command
that is a line of shell is test code in shell again. With the box, a command of a scenario is
an argument vector: of the program under test, or of a tool.

It is public and relocatable, as the [tracer](tracer.md) is: a scenario of any product places
its five files in a directory of an environment, by a content, and starts `box` there.

**This document has the verbs that the first scenarios need.** A verb is added with its first
user, here first: [what is to come](#what-is-to-come) names those that are known.

**A change to what a verb that exists takes, does or prints is a change of every scenario
that uses the box.** `box-units` does not show what it breaks: the scenarios do. Before
such a change is joined, the scenarios of the gate's list are asked again, on the tree as it
will be: step 5 of [the handoff
replay](../../test-cli/docs/verification.md#the-handoff-replay), which is the test command
for the labels of `bootstrap/gate.labels`. It was learned from one: an argument that became
the end of a verb was the whole text that a joined case wrote. A verb that is added changes
nothing for them.

## Command line

```
box VERB ARGUMENT...
```

- **A path is absolute, or relative to the working directory of the box.** The box follows
  no symbolic link at the last name of a path that it writes, removes or lists.
- **Nothing is optional and nothing has a default**: a verb has its arguments, all of them.
- **What a verb creates has a mode that the box sets**, whatever the file mode mask: `0755`
  for a directory and for a file that is executable, `0644` for another file.
- It reads nothing on standard input.
- **No argument of a verb is `;` alone**: that argument [ends a verb](#several-verbs-in-one-start),
  for every verb, `write PATH ;` included: a text that is one `;` is not something that a verb
  can be given.

| Exit status | When |
|---|---|
| 0 | the verb did what it says; for a verb that looks, it could look, whatever it saw |
| 1 | a call of the system failed: `box: VERB PATH: ` and the system's message, on standard error, `PATH` being what the call worked on. What was done before stays |
| 2 | the command line is wrong: an unknown verb, a count of arguments that the verb does not take, an argument that is no number where one is asked. `box: usage: ` and the line of the verb, on standard error. Nothing was done |

- **The usage line of a verb is `box`, the verb and its arguments as this document writes
  them**: `box: usage: box write PATH TEXT`. For a verb that the box does not have, and for
  no verb at all, it is `box: usage: box VERB ARGUMENT...`.
- **The system's message is that of the error**, as the C library gives it for the host:
  "File exists", "No such file or directory". [Each refusal](#what-each-refusal-says) has
  its error.

## Verbs that change files

| Verb | Does | Fails when |
|---|---|---|
| `write PATH TEXT` | Creates the regular file `PATH` with the bytes of `TEXT`, or replaces its content. | its directory is not there; `PATH` is a directory, a link or a special file |
| `append PATH TEXT COUNT` | Adds `TEXT` at the end of the regular file `PATH`, `COUNT` times, `COUNT` from 1. It is how a file grows beyond what one argument holds. | `PATH` is not there or is no regular file |
| `mkdir PATH...` | Creates each directory, with those that lead to it. One that is there is left as it is. | something that is no directory has the name, or a name that leads to it |
| `copy FROM TO` | Copies a regular file with its owner-execute bit, or a tree: its directories, its regular files likewise, its symbolic links as links. | `TO` exists; its directory is not there; the tree holds something else: `box: copy PATH: neither a file, a directory nor a link` |
| `overlay FROM TO` | Copies the entries of the directory `FROM` into the directory `TO`, which exists, as `copy` does, creating the directories that `TO` lacks. | a file or a link of `FROM` has its name taken in `TO`: "File exists" |
| `rename FROM TO` | Renames, within one file system. | `TO` exists |
| `remove PATH...` | Removes each: a file, a link, or a tree, which it empties without following a link and without crossing a mount. | one is not there |
| `link TARGET PATH` | Creates the symbolic link `PATH` that holds `TARGET`, as given. | `PATH` exists |
| `fifo PATH` | Creates a named pipe. | `PATH` exists |
| `mode MODE PATH` | Gives `PATH` the mode `MODE`, three or four octal digits. | `PATH` is not there |

- **A verb that takes several paths stops at the first that fails**, in the order given.
- `write` and `append` take `TEXT` as it is: no escape is read, and no line feed is added.
- **The modes do not depend on the mask**: the box sets its own mask to 0 and gives each
  thing that it creates its mode.
- **A link among the names that lead to a path is followed; a link at its last name is
  not**: `mkdir a/b` with `a` a link to a directory creates `b` there, and `mkdir a` with `a`
  a link is refused.
- **`copy` of a `FROM` that is a link copies the link.** `overlay` takes two directories: a
  link at `FROM` or at `TO` is refused, as anything that is no directory.

### What each refusal says

`box: VERB PATH: MESSAGE`, with the status 1. `PATH` is as the verb was given it, or with
the names below it added.

| Verb | Case | `PATH` | Message |
|---|---|---|---|
| `write`, `append` | the path is a directory | the path | Is a directory |
| | it is a link | the path | Too many levels of symbolic links |
| | it is a pipe or another special file | the path | Invalid argument |
| | `append`: nothing is there; `write`: its directory is not there | the path | No such file or directory |
| `mkdir` | a name of the path, the last included, is something that is no directory, or the last is a link | the path | Not a directory |
| `copy`, `overlay` | a name is taken: `TO` for `copy`, a file or a link below `TO` for `overlay` | what is taken | File exists |
| | the tree holds a pipe or another special file | that entry | `neither a file, a directory nor a link`, which is the box's own |
| | `copy` of a tree into itself, or below itself | `TO` | Invalid argument |
| `overlay` | `FROM` or `TO` is no directory | that one | Not a directory |
| `rename` | `TO` exists | `TO` | File exists |
| | another failure: `FROM` is not there, the directory of `TO` is not there | `FROM` | the system's |
| `remove` | nothing is there | the path | No such file or directory |
| | the path is `.`, `..` or `/`, or ends with one of the first two | the path | Invalid argument |
| | the tree holds a directory on which something is mounted, or is one | where the removal stopped | Invalid cross-device link; what is mounted keeps its files |
| `link`, `fifo` | the path exists | the path | File exists |
| `mode` | the path is a link | the path | Too many levels of symbolic links |
| | nothing is there | the path | No such file or directory |

## Verbs that look

They print on standard output and exit with status 0 when they could look.

| Verb | Prints |
|---|---|
| `root` | The absolute path of the working directory, with its links resolved, and a line feed. A test asks for it once and writes absolute paths itself: `hlab-build` takes no other. |
| `list PATH...` | For each `PATH`, its line, then, when it is a directory, the lines of everything below it, depth first, the entries of a directory in bytewise order of their names. |
| `same-tree A B` | `same` when the two directories hold the same names, with the same kinds, the same bytes in their regular files, the same owner-execute bits and the same targets in their links. Otherwise one line for each difference, in bytewise order of the paths from the two roots: `only in A: REL`, `only in B: REL`, `differ: REL`. |

A line of `list` is the path, as given for the first and with `/NAME` added below it, one
space, and what is there:

| What is there | After the path |
|---|---|
| nothing | `absent` |
| a regular file | `file executable SIZE` or `file plain SIZE`, by its owner-execute bit, `SIZE` in decimal |
| a directory | `directory` |
| a symbolic link | `link TARGET`, the target as it is held |
| anything else | `other` |

- **A path that is not there is an answer, not a failure**: `list` is how a test sees that
  nothing was created. A path below a regular file is `absent` too. A `/` at the end of a
  path does not make `list` follow a link: the line is `link TARGET`.
- **`same-tree` names a missing entry once**: `only in A: REL` for the topmost name that `B`
  lacks, and no line for what is below it. Two entries of different kinds are `differ: REL`.
  The modes of the directories are not compared. `A` or `B` that is no directory is the
  failure "Not a directory", with the status 1.
- A path with a line feed in a name is written with that line feed: a test that lists a tree
  made the names.

## Standing for another program

**Started by a path whose last name is not `box`, the program is a stand-in.** A test copies
the launcher `box` under the name that it needs, in a directory that holds the four other
files of the distribution, and writes beside it a plan, `NAME.plan`. The stand-in reads the
plan, does what its lines say in their order, and ends by becoming another program or by
exiting. It is how a test counts the starts of a compiler, makes one fail, and puts a program
that must not run in the way of one that would.

A plan is lines, each a key, one space, and the rest of the line as its value:

| Line | Does |
|---|---|
| `# TEXT` | Nothing: a plan may differ from another by such a line alone. |
| `count PATH` | Adds the line `NAME` to the file `PATH`, which it creates when it is not there: one write, at the end. |
| `say TEXT` | Writes `TEXT` and a line feed on standard error. |
| `signal SIGNAL` | Sends itself the signal, by its name: `SIGTERM` or `SIGKILL`, the two that a plan may name. The stand-in first gives the signal its default action and unblocks it: it is taken as by a program that neither ignores nor blocks it. |
| `when-argument TEXT` | The lines that follow, up to the line `end`, are done only when one of the arguments that the stand-in was given is `TEXT`. Not nested. |
| `end` | Ends a `when-argument`. |
| `argument TEXT` | Adds `TEXT` to the arguments of the program of `exec`, before those that the stand-in was given, in the order of the lines. |
| `exec PROGRAM` | Becomes `PROGRAM`, with the arguments of the `argument` lines, then its own, and its own environment, which is [not quite that of its caller](#standing-for-another-program). |
| `exit STATUS` | Exits with that status, from 0 to 255. |

- **Every path of a plan is absolute**: a test knows the [root](#verbs-that-look) of its
  environment.
- **A plan ends with `exec` or with `exit`**, outside a `when-argument`, and nothing follows
  that line. Inside a `when-argument` either may come, and ends the stand-in there.
- **The stand-in's own failures have the status 125**, with `NAME: ` and the reason on
  standard error: no plan beside it; `NAME.plan:LINE: ` and what is wrong with the line; a
  program of `exec` that cannot be started, with the system's message.
- **The whole plan is read and checked before any line is done**: a plan with a wrong line
  does nothing. The reasons, after `NAME: NAME.plan:LINE: `, are `unknown key: KEY`, for a
  line whose first word is none of the table, a `#` without its space included; `not an
  absolute path`; `unknown signal: TEXT`; `not a status from 0 to 255`; `end without
  when-argument`; `when-argument without end`, at the line of the `when-argument`; `a line
  after the last exec or exit`; `the plan ends with neither exec nor exit`, at the last
  line, and at line 1 for an empty plan. No plan is `NAME: no plan: ` and the system's
  message.
- Inside a `when-argument`, the lines after an `exec` or an `exit` are read and never done.
- **The environment of the program of `exec` is the caller's as the launcher leaves it**:
  the launcher is a script of `/bin/sh`, which adds `PWD` and `SHLVL` and takes away
  `LD_LIBRARY_PATH`, `LD_AUDIT` and `LD_PRELOAD`. A program that is started through a
  stand-in is not given those three, and an environment that uses a stand-in has `/bin/sh`,
  which every environment has.
- The plan is read each time the stand-in starts: a test changes what a program does between
  two commands by writing the plan again.
- `NAME` is the last name of the path that the stand-in was started by, which the launcher of
  a relocatable distribution [hands
  on](../../build-engine/docs/rules.md#ocaml-archives-links-and-tests). Several stand-ins
  share the four other files of one directory: each is a copy of the launcher.

## What is to come

Nothing: each need that this section named is a part of this document, below, and is
written. A new one is named here first, so that nobody adds it twice, and is specified in
this document, with the scenario that needs it, before it is written.

## Checks

`test-testkit:box-units`, a test of the build. The test program links the source of the box and
is the box when it starts itself again, under the name `box` or under another:

- each verb that changes files: what it creates, with its mode under the masks `077`, `022`
  and `000`; each of its refusals, with the status 1, the line of the diagnostic, and what
  was there left as it was;
- `copy` and `overlay` of a tree with a file that is executable, a link that leads nowhere
  and an empty directory; a named pipe in the tree is refused;
- `remove` of a tree with a directory that its owner cannot write, and of a link to a
  directory, whose target keeps its files;
- `list`: each of the five kinds, a path that is not there, the order of a tree;
- `same-tree`: equal trees, and each of the three lines, for a name, for bytes, for a bit
  and for the target of a link;
- each wrong command line has the status 2 and changes nothing;
- the stand-in: each line of a plan; the order of the arguments; `count` from two stand-ins
  to one file; `when-argument` met and not met; a signal; each failure of its own, with the
  status 125; a plan written again between two starts.

**Two things of this document are not checked there**, and were shown once by the box's
author: that `count` is one write, which a test of the build cannot see without tracing
itself; and that `remove` crosses no mount, which is the frame's stub, checked by the
frame's own case. The messages of the system are compared as the C library gives them in
the C locale.

## For group 3 of the engine's cases: what runs together

The first two rows of [what is to come](#what-is-to-come), specified. They are a second unit
for whoever wrote the box and its tests. One thing above this line changes with it: [no
argument is `;` alone](#command-line).

**Nothing that a command of an environment starts outlives the command.** Two engines at
once, an engine that is killed while its compiler waits, a file that changes while it is
read: each is one command. So one start of the box takes several verbs, and some of them
start a program and leave it running until another verb.

### Several verbs in one start

```
box VERB ARGUMENT... ; VERB ARGUMENT... ; VERB ARGUMENT...
```

- **An argument that is `;` alone ends a verb.** No program that a verb starts can be given
  such an argument.
- **The whole command line is checked before the first verb is done**: one verb that is
  wrong is the status 2 for the start, and nothing was done.
- The verbs are done in order. **The first that fails ends the start**, with its status and
  its diagnostic; those after it are not done.
- **A program that a verb started and that no `wait` collected is ended when the start
  ends**, whatever its status: the box sends it `SIGKILL` and collects it. What that program
  itself started is the environment's to end, with the command.

### Programs beside the box

`NAME` is a path without its ending: the box writes `NAME.pid`, `NAME.out`, `NAME.err` and
`NAME.status`, each new: one that exists is the failure "File exists". A `NAME` names one
program of one start.

| Verb | Does | Fails when |
|---|---|---|
| `start NAME -- PROGRAM ARGUMENT...` | Starts `PROGRAM`, by its path, with the box's own environment, `/dev/null` as its standard input, `NAME.out` and `NAME.err` as its standard output and error. Writes its number and a line feed to `NAME.pid`. Does not wait. | the program cannot be started: `box: start PROGRAM: ` and the system's message |
| `start-blocked NAME -- PROGRAM ARGUMENT...` | The same, but the standard output of the program is a pipe that the box has filled: **the first write of the program there does not return** until `drain`. | the same |
| `drain NAME` | Reads the pipe of a `start-blocked` to its end, and writes to `NAME.out` what the program wrote, without what the box had filled it with. It returns when the program has closed its end. | `NAME` was not started so |
| `wait NAME MS` | Waits for the end of the program, `MS` milliseconds at most, and writes one line to `NAME.status`: `exited STATUS` or `signaled SIGNAL`, the signal by its name. **Whatever that line says, the verb has succeeded.** | the program has not ended after `MS`: the box ends it with `SIGKILL`, collects it, writes `signaled SIGKILL`, and fails: `box: wait NAME: not ended after MS ms` |
| `run NAME MS -- PROGRAM ARGUMENT...` | `start`, then `wait NAME MS`. | as the two |
| `signal NAME SIGNAL` | Sends the program `SIGTERM` or `SIGKILL`. | the program was collected already |
| `await-file PATH MS` | Returns when something is at `PATH`; it looks every 10 ms. | nothing is there after `MS`: `box: await-file PATH: not there after MS ms` |
| `await-blocked NAME MS` | Returns when the program sleeps in a `write` on its standard output: the first two fields of `/proc/PID/syscall` are `1` and `0x1`. | not after `MS`: `box: await-blocked NAME: not blocked after MS ms`; the program has ended |
| `limit-address-space BYTES` | The programs that this start of the box starts after it have that limit of address space (`RLIMIT_AS`), which they pass on. The box itself keeps its own. | |

- A `MS` is a number of milliseconds from 1; the time is that of a clock that does not jump.
- **The four files of a `NAME` are looked for before the program is started**: one that
  exists is "File exists", and nothing was started. `NAME.out` is created, empty, for a
  `start-blocked` too, and `drain` fills it. A program that cannot be started leaves
  `NAME.out` and `NAME.err`, empty, and no `NAME.pid`.
- **What a diagnostic names**: `start`, `start-blocked` and `run` say `box: start PROGRAM: `
  for a program that cannot be started; `run` says `box: wait NAME: ` when the time is over.
- **A `NAME` that this start of the box does not have, or whose program was collected**, is
  "No such process", for `wait`, for `signal` and for `await-blocked`; so is, for
  `await-blocked`, a program that has ended. `drain` of a program that was not started
  blocked, or a second `drain`, is "Invalid argument".
- **A signal that is neither `SIGTERM` nor `SIGKILL` is a wrong command line**, with the
  status 2, as in a plan.
- **A program has the file mode mask that the box was started with**, not the box's own,
  which is 0 for what the box creates. Its environment is the box's.
- **`limit-address-space` sets the soft and the hard limit.** One that is above the hard
  limit that the box was started with is the failure of the next `start`, with the system's
  message. **What a limit that is too small for a program does is the system's**: the start
  may fail, or the program may start and be ended by a signal, and the box makes neither so.
  A test gives a limit under which its program starts and that one thing of the program
  goes beyond, and assumes nothing of a smaller one.
- **`await-blocked` sees the first thread of the program, in the call `write`**: a program
  that writes its standard output from another thread, or with `writev`, is never seen
  blocked. It reads `/proc/PID/syscall`, which the system lets a process read of one that it
  started.
- **`wait` is the one verb that gives a status**, and it gives it in a file: a test reads
  `NAME.status`, `NAME.out` and `NAME.err` back after the command. The status of the start of
  the box says whether its verbs could be done, never what a program answered.

Two verbs more that change files, and one that looks:

| Verb | Does |
|---|---|
| `resize PATH SIZE` | Gives the regular file `PATH` the length `SIZE`, in bytes: shorter, or longer with a hole that takes no room. It fails when `PATH` is not a regular file, [as `write` does](#what-each-refusal-says). |
| `replace FROM TO` | Renames `FROM` to `TO` over the regular file that is there, in one step. It fails, "No such file or directory", when `TO` is not there, and "Invalid argument" when it is no regular file: both name `TO`. Another failure names `FROM`. |
| `alive FILE` | Prints `alive` or `gone`, and a line feed, for the process whose number `FILE` holds, as a `start` or a plan wrote it. A process that has ended and that nobody collected yet is `gone`. A file that does not hold a number and a line feed is the failure "Invalid argument". |

### Plan lines that wait and that write

For a compiler that is held while a file that the engine read changes, and for one that
changes it itself.

| Line | Does |
|---|---|
| `mark PATH` | Creates the empty file `PATH`; one that is there is left. |
| `wait PATH MS` | Waits until something is at `PATH`, looking every 10 ms. After `MS` milliseconds the stand-in fails, with the status 125: `NAME: wait PATH: not there after MS ms`. |
| `pid PATH` | Writes its process number and a line feed to `PATH`, which it creates or replaces. |
| `here FILE` | Writes the absolute path of its working directory, links resolved, and a line feed, to the file `FILE` **of that directory**: `FILE` is a name, the one value of a plan that is no absolute path. |
| `append PATH TEXT` | Adds `TEXT` and a line feed at the end of `PATH`, which it creates when it is not there. `PATH` is up to the first space of the value; `TEXT` is the rest. |
| `once PATH` | The lines that follow, up to `end`, are done only when nothing is at `PATH`; the empty file `PATH` is created before they are. |
| `when-file PATH` | The lines up to `end` are done only when something is at `PATH`. |
| `run PROGRAM` | Starts `PROGRAM` with the arguments that `exec` would give it, and waits. When it exits with status 0 the plan goes on; otherwise the stand-in ends there, with that status, or with 128 plus the number of the signal that ended the program. The `argument` lines stay for a later `run` or `exec`. |
| `link TARGET PATH` | Creates the symbolic link `PATH` that holds `TARGET`. `TARGET` is up to the first space. One that exists is a failure of the stand-in. |

- `once` and `when-file` are blocks as `when-argument` is: closed by `end`, not nested in one
  another, and an `exec` or an `exit` inside one ends the stand-in there.
- A failed call of one of these lines is the stand-in's own failure, with the status 125:
  `NAME: LINE-KEY PATH: ` and the system's message. So is a program of `run` that cannot be
  started: `NAME: run PROGRAM: ` and the message.
- **How a value with two parts is cut**: for `wait`, `MS` is what follows the last space,
  and the path may hold spaces; for `append` and for `link`, the first part ends at the
  first space, so the `PATH` of an `append` and the `TARGET` of a `link` hold none.
- **The reasons of a plan that is refused**, more than [those of the first
  part](#standing-for-another-program): `not a number of milliseconds from 1`; `not a
  name`, for `here`; `not a path, a space and a number of milliseconds`; `not a path, a
  space and a text`; `not a target, a space and a path`; `once without end` and `when-file
  without end`, at the line that opens; `a KEY inside another`, for a block in a block;
  `not a key, a space and a value: KEY`, for a key that is alone on its line and is not
  `end`.

### Checks, for group 3

More cases of `test-testkit:box-units`:

- several verbs: the order; a failure in the middle leaves what was done and does nothing
  after; a wrong verb at the end and nothing is done; a `;` at the start, at the end, and
  two together are wrong command lines;
- `start` and `wait`: the four files, with a program that exits with 3, one that a signal
  ends, and one that outlasts its `MS` and is killed; a program left without `wait` is gone
  when the box has ended;
- `start-blocked`, `await-blocked` and `drain`: a program that writes more than a pipe holds
  is blocked, is seen blocked, and its bytes are all in `NAME.out` and none of the box's;
- `await-file` met and not met, within a bound of time on both sides;
- `limit-address-space`: a program that maps more is refused the memory, and the box is not;
- `resize` to a larger and to a smaller size, by the length and the bytes: that the longer
  file has a hole is not checked, which would need what the language's library does not
  give, and was seen once by hand; `replace` over a
  file, and its two refusals; `alive` for a program that runs, one that has ended, and one
  that ended and is not collected;
- the plan lines: `mark` and `wait` between two stand-ins; a `wait` that is not met; `pid`
  and `here`; `append` twice; `once` done once over two starts; `when-file` met and not;
  `run` of a program that succeeds, then of one that exits with 4; `link`.

## For group 4 of the engine's cases: bytes, and a limit of data

Four verbs more. They are a third unit for whoever wrote the box and its tests.

| Verb | Does |
|---|---|
| `write-bytes PATH HEX` | As `write`, with the bytes that `HEX` names: pairs of hexadecimal digits, of either case. An argument cannot hold a NUL byte; this is how a test writes one. |
| `append-bytes PATH HEX COUNT` | As `append`, likewise. |
| `patch PATH OFFSET HEX` | Writes those bytes over the bytes of the regular file `PATH` from the byte `OFFSET`, counted from 0. The file keeps its length: bytes that would go beyond its end are the failure "Invalid argument", and nothing is written. |
| `limit-data BYTES` | As [`limit-address-space`](#programs-beside-the-box), for the limit of data of a program (`RLIMIT_DATA`). |

- A `HEX` with an odd count of digits, or with another character, is a wrong command line.
  An empty `HEX` writes an empty file with `write-bytes`, and adds nothing with
  `append-bytes`.
- **`patch` refuses what `write` refuses**, with the same messages, and a path where nothing
  is, "No such file or directory". An `OFFSET` is decimal digits; anything else, or a number
  that 64 bits do not hold, is a wrong command line. With an empty `HEX` it writes nothing,
  and takes an `OFFSET` up to the length of the file; beyond it, "Invalid argument".
- A diagnostic names the verb as it was given: `box: write-bytes PATH: `.
- **`limit-data` sets the soft and the hard limit**, for the programs that `start`,
  `start-blocked` and `run` start after it; a `run` of a plan takes none. What a limit that
  is too small does is the system's, [as for the other
  limit](#programs-beside-the-box): with 0, a shell was seen to start and to be ended by a
  signal.

More cases of `test-testkit:box-units`: `write-bytes` of every value of a byte, read back;
`append-bytes` 1,000,000 times of four bytes, by its size; `patch` in the middle and at the
end of a file, and beyond it; each wrong `HEX`; `limit-data`: a program that allocates more
is refused the memory.

## For the package manager's cases: a mask, and an output that fails

Three verbs more, for programs [beside the box](#programs-beside-the-box). They are a
fourth unit for whoever wrote the box and its tests.

| Verb | Does |
|---|---|
| `mask MODE` | The programs that this start of the box starts after it have the file mode mask `MODE`, three or four octal digits. The box keeps its own. |
| `start-full NAME -- PROGRAM ARGUMENT...` | As `start`, but the standard output of the program is `/dev/full`: every write there fails, "No space left on device". `NAME.out` is created and stays empty. |
| `start-closed NAME -- PROGRAM ARGUMENT...` | As `start`, but the standard output of the program is a pipe that nobody reads and whose other end is closed: a write there is "Broken pipe", and the signal `SIGPIPE` unless the program ignores it. `NAME.out` is created and stays empty. |

- **`mask` applies to every later `start`, `start-blocked`, `start-full`, `start-closed`
  and `run` of that start of the box**, and the last `mask` is the one. It changes nothing
  of the files that the box itself makes, `NAME.out`, `NAME.err`, `NAME.pid` and
  `NAME.status` included, nor of what the `run` of a stand-in starts. Of four digits, the
  nine permission bits alone have an effect.
- **Under `start-closed` the program has the default action of `SIGPIPE`, and the signal is
  not blocked**, however the box was started; the other starts leave what the box has.
- The two starts fail as `start` does: `box: start PROGRAM: ` and the message, `NAME.out`
  and `NAME.err` empty, no `NAME.pid`; and `box: start /dev/full: ` when that file cannot
  be opened.
- `wait` and `signal` are as for any program. `drain` of such a program is "Invalid
  argument", and `await-blocked` never sees it blocked: it has no pipe that the box reads.

More cases of `test-testkit:box-units`: a program that creates a file under `mask 777` and
under `mask 000`, by the mode of the file; a program that writes under `start-full` and
reports the error of its write; one under `start-closed` that is ended by `SIGPIPE`, and one
that ignores the signal and reports the error.

## For the store's cases: a bound file, a pause, and modes

Three verbs more. They are a fifth unit for whoever wrote the box and its tests.

| Verb | Does |
|---|---|
| `bound FROM ONTO` | The programs that this start of the box starts after it run in a user namespace and a mount namespace of their own, in which `FROM` is bound on `ONTO`, which exists and is of its kind: a file on a file, a directory on a directory. Nothing outside those programs sees it. It is how a test puts a device where a file was, without any right. |
| `pause MICROSECONDS` | Waits that long, from 1 to 10,000,000. |
| `modes PATH...` | A verb that looks. For each `PATH`, then, for a directory, for everything below it in the order of `list`: the path, one space, and its permission bits as four octal digits. A link has the line of the link, not of its target; a path where nothing is has `absent`. |

**`bound`:**

- **It does nothing by itself**: it adds a binding for the programs that this start of the
  box starts after it, by `start`, `start-blocked`, `start-full`, `start-closed` and `run`.
  Several `bound` add up, and are made in their order, anew for each program, before it is
  executed. `box bound FROM ONTO` alone has the status 0, whatever the two paths are.
- **The two paths are looked at when a program is started**, not before. Neither may be a
  symbolic link at its last name, with or without a `/` after it: "Too many levels of
  symbolic links". Two paths that are no directories go together, whatever their kinds: a
  device on a regular file. A directory with something that is none is "Not a directory".
- **A binding that cannot be made fails that start**, as a program that cannot be started
  does: `box: start PROGRAM: ` and the system's message, `NAME.out` and `NAME.err` empty,
  no `NAME.pid` and no `NAME.status`. On a host that gives an unprivileged process no user
  namespace, the message is "Operation not permitted".
- In its namespace the program has the user and the group that the box has. The binding is
  private to it and to what it starts, and is not recursive: what is mounted below `FROM`
  is not bound.

**`pause`:**

- `MICROSECONDS` is decimal digits, zeroes at the start allowed. `0`, a sign, another text,
  and more than 10,000,000 are a wrong command line: the status 2, and [nothing of the
  start was done](#several-verbs-in-one-start).
- It waits until that time has passed on a clock that does not go back: a sleep that a
  signal cuts is taken again.

<a id="modes"></a>**`modes`:**

- A path is printed as it was given, a `/` at its end included, and with `/NAME` added
  below it: `sub/` gives the lines of `sub/` and of `sub//c`. A path where nothing is has
  the line `PATH absent`.
- **The four digits are the twelve bits of a mode**: the set-user, set-group and sticky bits
  are the first digit, as in `4711` and `1777`.
- **A directory that cannot be read has its own line, then the failure** `box: modes PATH:
  Permission denied`, and the status 1, as `list` does: the lines before it were printed.
- **`modes` is what `same-tree` does not compare**: a test that must see that nothing
  changed a mode keeps the lines of `modes` before and compares them after.

More cases of `test-testkit:box-units`, each from a sentence above:

| Verb | Cases |
|---|---|
| `bound` | a program under it reads the bytes of `FROM` at `ONTO`, and the box, after it, reads those of `ONTO`; two `bound` in one start, both seen; a device on a regular file, which the program sees as a device; `bound` alone with two paths where nothing is, status 0; then a start after it, which fails with its text and leaves the two empty files and no `NAME.pid`; a link as `FROM`, a link as `ONTO`, each with and without its `/`; a directory on a file; `run` under a binding |
| `pause` | `pause 200000` takes at least 200 ms and less than 5 s; `0`, `+1`, `10000001` and `x` have the status 2, and a `write` before them in the same start wrote nothing; `0200000` is taken |
| `modes` | a tree with a file of each of four modes, a link, whose line is the link's, and a missing path; a path given with its `/`; a directory without rights, with its line, the failure and the status 1 |

**What no case shows**: a host without user namespaces: the gate's host has them, since the
process backend needs them, and a test cannot take them away. That a binding is not
recursive, which needs something mounted below `FROM`. A `pause` that a signal cuts. And
**no case waits the longest `pause`**: the refusal of one microsecond more shows the bound.

## For the bootstrap's cases: a program found on a path, an exchange, the parent

Four plan lines more, for a stand-in that is put first on a `PATH` in the place of `cp` or of
`mv`: it does one thing at the instant when a script calls that program, and then is the
program. They are a sixth unit for whoever wrote the box and its tests.

| Line | Does |
|---|---|
| `exec-in PATHS NAME` | As `exec`, for the first file `NAME` that the stand-in may execute in the directories of `PATHS`, in their order. `PATHS` is absolute directories separated by `:`, up to the first space; `NAME` is the rest, a name without `/`. |
| `run-in PATHS NAME` | As `run`, for the program found so. |
| `exchange A B` | Exchanges what is at the two paths, in one step: both are there before and after, and nothing sees one without the other. `A` is up to the first space. |
| `signal-parent SIGNAL` | Sends the signal, `SIGTERM` or `SIGKILL`, to the process that started the stand-in, and goes on. |

- **A stand-in must not find itself**: a test gives as `PATHS` the directories of the host,
  without the one that holds the stand-in.
- **How the program is found**: in each directory in turn, `DIRECTORY/NAME`, links
  followed, is taken when it is a regular file that the stand-in may execute. One that is
  not there, that cannot be looked at, that is no regular file, that may not be executed or
  whose links loop is passed over, as a directory that is not there. A space in `NAME` is
  of the name.
- **Once found, it is the program of `exec` or of `run`, and no other is tried**: a file
  that the system cannot execute is the failure of `exec`, "Exec format error", with the
  path that was found.
- None is found: the stand-in's own failure, with the status 125, `STAND-IN: exec-in NAME:
  not found in PATHS`, `STAND-IN` being the name of the stand-in, or `run-in` likewise.
- **`run-in` is `run` in everything else**: after a status 0 the plan goes on; after a
  status 7 the stand-in ends with 7, and after an end by `SIGTERM` with 143, and nothing
  that follows is done.
- **`exchange`**: both paths are absolute; `B` is the rest of the line, its spaces kept. A
  `/` at the end of either is taken away, so a symbolic link at a last name is exchanged
  itself, not what it leads to. It is one call of the system. The two paths are on one file
  system, and a failure is the stand-in's own, which names `A`: `STAND-IN: exchange A: `
  and the system's message, with the status 125.
- **`signal-parent`** sends to the parent that the stand-in has at the instant of the line:
  one whose first parent ended has another, and a test does not write such a plan. A
  parent outside the process namespace of the stand-in is "No such process"; no case shows
  it. A failure is the stand-in's own, `STAND-IN: signal-parent SIGNAL: ` and the message.
- **The reasons of a plan that is refused**, more than those of the earlier parts: `not
  directories, a space and a name`, for `exec-in` and `run-in`, a relative directory, an
  empty one and a name with a `/` included; `not two paths`, for `exchange`, a relative
  one included; `unknown signal: TEXT`, for `signal-parent` with another signal than the
  two. A plan is checked whole before any line is done, so nothing before a refused line
  was done. `exec-in` ends a plan as `exec` does.

More cases of `test-testkit:box-units`, each from a sentence above:

| Line | Cases |
|---|---|
| `exec-in` | the program is in the second directory of two, and gets the `argument` lines before the stand-in's own arguments; both hold it, and the first is taken; the first holds a directory of that name, then a file without the execute right, then a link that loops, and the second is taken each time; a link to the program is followed; a name with a space; no directory holds it, with the status 125 and its text; a file found that is no program, with "Exec format error" and its path, though a later directory holds a good one |
| `run-in` | the plan goes on after it; a program that exits with 7, and one that ends itself by `SIGTERM`: the statuses 7 and 143, and a `mark` after it not done |
| `exchange` | two directories, each with the files of the other after it; a link as `A`, which is exchanged as a link; a `/` at the end of each; a `B` with a space; a path where nothing is, with the text that names `A` and the status 125 |
| `signal-parent` | a stand-in started by a program that waits: `SIGKILL`, and the status of that program says so; `SIGTERM` likewise; the stand-in goes on to its `exit` |
| a refused plan | one for each reason; a `mark` before the refused line left nothing |

## For group 5 of the engine's cases: the arguments of a stand-in

One plan line more, for a launcher whose test must see **in which order** it was given two
arguments: `when-argument` says that an argument was there, never where. It is a seventh
unit for whoever wrote the box and its tests, and changes nothing of a line that exists.

| Line | Does |
|---|---|
| `arguments PATH` | Adds to the file `PATH`, which it creates when it is not there, one line for each argument that the stand-in was given, in their order: the argument as it is, and a line feed. |

- **The arguments are those of the start**, without the name by which the stand-in was
  started and without those of the `argument` lines, which are for the program of `exec`.
  A stand-in that was given none adds nothing, and creates the file.
- The lines of one start are added by one write, at the end, as [`count`](#standing-for-another-program)
  adds its line: two stand-ins that record to one file do not mix their lines.
- `PATH` is absolute, and is the whole value of the line, spaces included. An argument that
  holds a line feed is written with it: a test that reads the file gave the arguments.
- Inside a block it is done when the block is; a failure of its call is the stand-in's own,
  with the status 125: `NAME: arguments PATH: ` and the system's message. A `PATH` that is
  not absolute is the reason `not an absolute path`, and the plan is refused whole.

More cases of `test-testkit:box-units`: a stand-in given three arguments, one of them
empty and one with a space, records three lines in order, and the program of its `exec`
still gets them after those of the `argument` lines, which are not recorded; two starts
add six lines; no argument, an empty file; inside a `when-argument` that is not met,
nothing is created; a relative `PATH` refuses the plan, and a `mark` before it left
nothing.

**What the line does where this section was silent**, as it is written:

- The file is opened as [`count`](#standing-for-another-program) opens its own: created
  with the mode `0644`, whatever the mask, and a link at its last name is followed.
- The lines of one start are one `write`; a write that takes fewer bytes is the stand-in's
  own failure, `NAME: arguments PATH: short write`, with the status 125, and is not tried
  again.
- An empty argument is an empty line. An argument that holds a line feed is written as it
  is: a record of three arguments may be more than three lines.
