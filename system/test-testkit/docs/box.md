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

| Exit status | When |
|---|---|
| 0 | the verb did what it says; for a verb that looks, it could look, whatever it saw |
| 1 | a call of the system failed: `box: VERB PATH: ` and the system's message, on standard error, `PATH` being what the call worked on. What was done before stays |
| 2 | the command line is wrong: an unknown verb, a count of arguments that the verb does not take, an argument that is no number where one is asked. `box: usage: ` and the line of the verb, on standard error. Nothing was done |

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
  nothing was created.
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
| `signal SIGNAL` | Sends itself the signal, by its name: `SIGTERM`, `SIGKILL`. |
| `when-argument TEXT` | The lines that follow, up to the line `end`, are done only when one of the arguments that the stand-in was given is `TEXT`. Not nested. |
| `end` | Ends a `when-argument`. |
| `argument TEXT` | Adds `TEXT` to the arguments of the program of `exec`, before those that the stand-in was given, in the order of the lines. |
| `exec PROGRAM` | Becomes `PROGRAM`, with the arguments of the `argument` lines, then its own, and its own environment. |
| `exit STATUS` | Exits with that status, from 0 to 255. |

- **Every path of a plan is absolute**: a test knows the [root](#verbs-that-look) of its
  environment.
- **A plan ends with `exec` or with `exit`**, outside a `when-argument`, and nothing follows
  that line. Inside a `when-argument` either may come, and ends the stand-in there.
- **The stand-in's own failures have the status 125**, with `NAME: ` and the reason on
  standard error: no plan beside it; `NAME.plan:LINE: ` and what is wrong with the line; a
  program of `exec` that cannot be started, with the system's message.
- The plan is read each time the stand-in starts: a test changes what a program does between
  two commands by writing the plan again.
- `NAME` is the last name of the path that the stand-in was started by, which the launcher of
  a relocatable distribution [hands
  on](../../build-engine/docs/rules.md#ocaml-archives-links-and-tests). Several stand-ins
  share the four other files of one directory: each is a copy of the launcher.

## What is to come

Named here so that nobody adds them twice; each is specified in this document before it is
written, with the scenario that needs it.

| Need | For |
|---|---|
| Several verbs in one start of the box, and among them to start a program beside the box, wait for a file, signal the program and wait for its end: nothing that a command started outlives the command, so what runs together runs in one command | the cases of the engine with two engines at once, or an engine that is killed |
| Plan lines that wait for a file, create one, and change one once | a compiler that is held while a file that it reads changes |
| A stand-in that counts only when one of its arguments is a given text | the launches of the pinned toolchains, seen where their launchers start `env` |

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
