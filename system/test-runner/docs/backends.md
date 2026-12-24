# Backends

What a backend is to the runner (TEST-ADR-0002, "Backends"): the contract that each implements,
in [`Test_backend`](../src/test_backend.mli), and the conformance tests that each passes. A
backend provides environments; the runner executes a test in them. A procedure never sees a
backend: it sees the [operations](native-interface.md), which this contract makes the same
everywhere.

A backend is a project of its own, `test-backend-NAME`, a library that depends on this project
for the contract. [`process`](../../test-backend-process/docs/process.md) is the first.

## Assembly

- The runner is an executable that `test-cli` links: [`Test_runner.main`](../src/test_runner.mli)
  with **the list of the backends that it contains, written in the program**. Nothing is
  discovered or loaded when it runs.
- A backend has a **name**, a name of [the formats](formats.md#names), and one **host
  capability** (TEST-ADR-0001), also a name. Two backends of one list with one name are refused
  when the runner starts.
- The [declaration](formats.md#declaration-of-a-run) of a run names one backend. A name that the
  runner does not contain is [refused before the test](runner.md#before-the-test).
- The test command, which decides before a run whether a host capability is stated present,
  takes the name and the capability of each backend from the same values.

## The contract

A backend is opened once for a run and then starts environments. Every function is called by
the runner's one thread, one call at a time.

| Function | Does |
|---|---|
| `open_` | Prepares the backend for one run, from the [context](#context). It starts nothing. |
| `start` | Makes a new environment from contents and from directories. |
| `run` | Runs one command in an environment, to its end. |
| `read` | Gives the bytes of a file of an environment. |
| `export` | Copies a directory of an environment to a directory of the host, for a later `start`. |
| `stop` | Ends an environment. |

These are the five operations of TEST-ADR-0002: `export` and the directories of `start` are the
two halves of "receive at a start a directory passed explicitly".

### Context

| Field | Is |
|---|---|
| `run` | The absolute path of the run directory. |
| `directory` | An absolute path under `RUN/work`: a directory that exists, is empty and is the backend's own. |
| `contents` | For an environment name, the absolute path of the directory that holds its contents, or none for an environment without any. |
| `hidden` | The [host paths](formats.md#host-paths), in their order. |

### Time

Every function but `open_` is given `until`, a time on `CLOCK_MONOTONIC`, in seconds, as
`Test_linux.monotonic_time` gives it. **A function returns by then**: when the time comes and it
is not done, it ends what it had started for this call and returns `Expired`. A function called
when the time has passed starts nothing. A wait that a signal interrupts is taken up again for
the time that remains.

The runner turns the timeout of an [operation](native-interface.md#conventions), and the soft
deadline, into `until`: a backend knows neither.

### Failures

A function returns its result or one of:

| Failure | Says | The runner |
|---|---|---|
| `Refused R` | The call cannot be done as asked, and the environment is as it was. `R` is one of the refusals below. | raises the ordinary error of [the operation](native-interface.md#operations) |
| `Expired` | `until` came. What the call had started is ended; the environment is still usable. | raises `:test/timeout`, or the cancellation at the soft deadline |
| `Lost DIAGNOSTIC` | The environment cannot be used any more, or the backend cannot do its work, for a reason that is not the procedure's. | ends the evaluation: the run is an [infrastructure error](runner.md#classes) |

- **Lost** is what no scenario can cause or mend: a call of the system that fails where the
  contract gives no refusal (no space, no process, a mount refused), a guest that no longer
  answers, a file of the backend that vanished. Its diagnostic names what failed, on one line.
- A host capability that is stated present and that the host lacks shows as `Lost` at the first
  call that needs it (TEST-ADR-0001, "Host capabilities").
- After `Lost`, the runner calls nothing more on that environment.

| Refusal | From | When |
|---|---|---|
| `Exists PATH` | `start` | A directory is to appear at a path of the contents. |
| `No_directory` | `export` | Nothing is at the path, or it is not a directory. |
| `Not_copied ENTRY` | `export` | The directory holds something that is neither a regular file, a directory nor a symbolic link; `ENTRY` is its path inside. |
| `Not_started MESSAGE` | `run` | The program could not be executed, or the working directory entered. |
| `No_file` | `read` | Nothing is at the path. |
| `Not_a_file` | `read` | The path is not a regular file, or a component is a symbolic link. |
| `Too_large N` | `read` | The file has `N` bytes, more than the bound given. |

### `start`

Given a name, and for each directory to receive its environment path and a **staged directory**:
an absolute path of the host, under `RUN/work`, that the runner filled with `export`.

- The new environment holds the contents of that name, each file at its path with its execute
  bit, then each staged directory at its path, and nothing else. Its root can be written.
- **The contents are never altered**: not by `start`, and not by anything that a command of any
  environment does. A later `start` of the same name finds them as they were.
- A staged directory belongs to the backend from the call on: it may move it instead of copying
  it. The runner stages one for each use.
- `start` is not called with a path that is `.`, nor with two paths of which one lies inside the
  other: the runner refuses them first.

### `run`

Given the [command](native-interface.md#run), with the input as bytes, and two open
descriptors.

- The command gets: its arguments as given; **exactly the environment given**; the working
  directory, resolved from the root of the environment; a standard input that gives the bytes
  and then ends; no other descriptor; every signal at its default action; no terminal.
- **Its standard output and standard error go to the two descriptors**, which are opened to
  append. Everything that the command and what it started wrote is there when `run` returns,
  and nothing else was written to them.
- `run` returns when the command has ended, with its exit status or with the number of the
  signal that ended it. **Every process that the command started is ended before it returns**,
  on every path: a normal end, `Expired`, `Lost`.
- Nothing of the command is interpreted: no search of the program, no shell.
- The limits of the runner's process are not the command's: the bound on the runner's memory
  ([limits](runner.md#limits)) does not bound what a command uses.

### `read`

Given an environment path and a bound, gives the bytes of the regular file there, of at most
that many bytes. It follows no symbolic link in any component.

### `export`

Given an environment path and an absolute path of the host that does not exist, whose parent
does, under `RUN/work`: makes there a directory that holds a copy of the directory of the
environment: regular files with their execute bit, directories, and symbolic links as links,
never followed. Nothing of the environment changes. On a failure the destination may be left in
part; the runner does not use it.

### `stop`

Ends the environment: no process of it is left, and the runner calls nothing more on it. What
its files become is the backend's: the run directory is removed after the run.

## What a backend owes

1. **Everything that it starts lives in the run's process namespace** (TEST-ADR-0002): every
   process is a descendant of the runner, so that the end of the
   [supervisor](../../test-engine/docs/runs.md#the-processes) ends it. A backend talks to no
   process that the run did not start, leaves no process behind a call that returned, and
   detaches none.
2. **Every file that it creates is under its `directory`**, or inside what only the run can see:
   a mount namespace or a guest that ends with its processes.
3. **No cleanup rests on it**: a backend that is killed with the runner at any instruction
   leaves nothing that the supervisor and the removal of the run directory do not end.
4. **Environments share nothing**: no file, no process and no name passes from one to another
   but through `export` and `start`.
5. <a id="hidden-host-paths"></a>**The hidden host paths show nothing of the host**: no command
   can read, list or change what the host has at a path of `hidden` or under it. How a backend
   hides a path that lies above its own files is its own; it says so in its document.
6. **A command sees nothing of the run directory** but its environment: not the inputs of the
   run, not the contents, not another environment, not the report.
7. It reads no clock but for `until`, and gives the procedure nothing that depends on where the
   run directory is, but the paths that a command finds for itself.

## Conformance tests

One test program, in this project, runs against any backend: it is given a value of
`Test_backend.t`, opens it on a directory of its own, and shows each behaviour below. A backend
passes when all hold. The tests of a backend project run it; so do the tests of this project,
against the **backend made for tests**, `tests/fake_backend.ml`, which keeps environments as
plain directories and runs nothing: it serves the tests of the [interface](native-interface.md)
and of the [library](library.md), and is no backend of a runner.

The commands of the tests are executables that the test program brings in the contents: it
relies on nothing that an environment shows of itself.

**Start**

- the files of the contents are there, at their paths, with their bytes and their execute bits;
  an environment without contents has an empty root;
- two starts of one name: a file that a command writes, changes or removes in one is as the
  contents have it in the other, and in a third started afterwards;
- a command that writes over, removes or replaces a file of the contents leaves the contents
  directory of the context byte for byte as it was;
- a staged directory appears at its path with its files, execute bits, directories and symbolic
  links; changes made afterwards in the environment it came from do not show;
- a path of the contents for a staged directory is `Refused (Exists _)`, and starts nothing.

**Run**

- the arguments arrive as given: an empty one, one with spaces, one with a newline, one that
  starts with `-`;
- the environment of the command is exactly the map: an empty map gives an empty environment;
- the working directory is the one given, `.` and a directory below;
- the input arrives whole and then ends; without input the first read is the end;
- a status from 0 to 255 and a signal are reported as such;
- the two streams are in the two descriptors, whole and apart, for a command that writes 4 MiB
  to each, and for one that writes bytes that are no text;
- a command has no descriptor above 2, no terminal, default actions for its signals;
- a process that the command left in the background, one that left its session and one that
  ignores every signal it can are ended when `run` returns: a later command finds none, and a
  file that they would write later is not written;
- a program that does not exist, one that is not executable and a working directory that does
  not exist are `Refused (Not_started _)`;
- `until` that comes during a command gives `Expired` within a bound of that time, leaves no
  process of the command, and the environment runs a next command.

**Read and export**

- a file is read whole; an empty file; a file of exactly the bound, and one byte more is
  `Too_large`;
- a missing file, a directory, a symbolic link to a file and a path through a symbolic link are
  the refusals of the table;
- an exported directory holds what the environment has, a symbolic link as a link whose target
  is not copied; a named pipe inside is `Not_copied`; a missing directory is `No_directory`.

**Isolation**

- a command cannot read the contents directory, the directory of the context, the report or a
  file of another environment at the paths that they have on the host;
- for each hidden path that exists: a command finds none of what the host has there, by its
  name or by listing, and cannot create a file there;
- after `stop`, no process of the environment is left.

**Time and loss**

- each function called with `until` in the past returns `Expired` and starts nothing;
- a backend killed in the middle of `start`, of `run` and of `export`, with its runner, leaves
  no process once the supervisor has ended, and nothing outside the run directory.
