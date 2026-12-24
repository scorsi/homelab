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
| `open_` | Prepares the backend for one run, from the [context](#context). It starts nothing and waits for nothing: it is given no time to return by. |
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
| `run` | The absolute path of the run directory, with no symbolic link in any component. |
| `directory` | An absolute path under `RUN/work`, likewise: a directory that exists, is empty and is the backend's own. |
| `contents` | For an environment name, the absolute path of the directory that holds its contents, or none for an environment without any. |
| `hidden` | The [host paths](formats.md#host-paths), in their order. |

### Time

Five functions are given `until`: `start`, `run`, `read`, `export` and `stop`. It is a time on
`CLOCK_MONOTONIC`, in seconds, as `Test_linux.monotonic_time` gives it. `open_` is given none.

- **A function does not go on past `until`**: when the time comes and it is not done, it ends
  what it had started for this call and returns `Expired`. It returns later than `until` by the
  time that this ending takes, and by that of the one call of the system that was in progress,
  which nothing cuts short, and by no more: a backend ends a command by killing it, never by
  asking, so that the time does not depend on what the command does.
- **A result says that `until` had not come when the work was done.** `start`, `run`, `read`
  and `export` look at the time once more when everything else is done, the last thing before
  they return, and return `Expired` when it has come, although the work is whole: what they
  had made is then abandoned as for any `Expired`.
  - **The limit is on one side only.** Work that was done in time, with a last look that
    came late, is `Expired`: nobody can tell it from work that was done late. Work that was
    done after `until` is never a result.
  - What is not promised: that the caller has the result before `until`. Time passes between
    the last look and the return, and it is not looked at again.
  - **The last look comes before a result only.** A refusal is true whenever it is found: in
    `start`, `read` and `export` one that is found after `until` is still the refusal. `run`
    has the order of [its own cases](../../test-backend-process/docs/process.md#a-command),
    where `until` comes before a command that was not started: that one is `Expired`.
- Each of the five, called when the time has passed, starts nothing and returns `Expired`:
  `stop` too, which has then ended nothing.
- **A signal ends no call.** The timer of the soft deadline may fire during any call of a
  backend, also while a function ends what it had started: every call of the system that a
  signal interrupts is made again, and a wait is taken up again for the time that remains.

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
  answers, a file of the backend that vanished. Its diagnostic names what failed, on one line:
  a line feed that it would hold, in a path for example, is written as a space.
- **What a command did to the files of its environment is never `Lost`**: their types, their
  names, their links and their permissions. Wherever a function meets them the contract has a
  refusal, `No_access` for what permissions close, and a backend that would get a failed call
  there returns the refusal.
- What a backend does not bound of what a command takes from the host, space, memory or
  processes, can break the run for whoever meets the lack. A backend says what it bounds.
- A host capability that is stated present and that the host lacks shows as `Lost` at the first
  call that needs it (TEST-ADR-0001, "Host capabilities").
- After `Lost`, the runner calls nothing more on that environment.

| Refusal | From | When |
|---|---|---|
| `Exists PATH` | `start` | A staged directory is to appear at a path that the contents hold, or below a file of the contents. `PATH` is the path given for that directory. |
| `No_directory` | `export` | Nothing is at the path, it is not a directory, or a component is a symbolic link. |
| `Not_copied ENTRY` | `export` | The directory holds something that is neither a regular file, a directory nor a symbolic link; `ENTRY` is its path inside. |
| `No_access PATH` | `read`, `export` | Permissions close what is to be read. For `read`: the file, or a directory that leads to it; `PATH` is the path asked. For `export`: the directory, something inside it, or a directory that leads to it; `PATH` is the path inside the directory, `.` for the directory itself and for what leads to it. |
| `Not_started MESSAGE` | `run` | The program could not be executed, or the working directory entered, permissions included. |
| `No_file` | `read` | Nothing is at the path, or a component of it is not a directory. |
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
- A backend may number its environments for itself. Such a number is its own: the [start
  number](formats.md#events) of the report is the runner's, and counts otherwise.

### `run`

Given the [command](native-interface.md#run), with the input as bytes, and two open
descriptors.

- The command gets: its arguments as given; **exactly the environment given**; the working
  directory, resolved from the root of the environment; a standard input that gives the bytes
  and then ends; no other descriptor; every signal at its default action; no terminal.
- **The backend writes to the two descriptors what the command and what it started write to
  their standard output and standard error**: the bytes of each stream in their order, as they
  come, and nothing else. Everything is there when `run` returns.
- **A command never holds these descriptors, nor any other of a file of the run.** Its standard
  output and its standard error are ends that the backend made for it and reads. No command can
  therefore read what an earlier command wrote, nor shorten or change what was recorded, of
  another command or of itself. Its standard input, likewise, is nothing through which it could
  change a file of the run.
- The two descriptors are the runner's: of the [stream files](formats.md#streams-of-an-environment),
  opened to read and to append. A backend writes to them and neither reads nor closes them.
  What a command wrote and the backend had not copied yet when the runner is killed is lost.
- `run` returns when the command has ended, with its exit status or with the number of the
  signal that ended it. **Every process that the command started is ended before it returns**,
  on every path: a normal end, `Expired`, `Lost`. The one exception is a backend that could
  not end them: it returns `Lost`, never `Expired`, with a diagnostic that says so, and the end
  of the run ends them.
- Nothing of the command is interpreted: no search of the program, no shell.
- The limits of the runner's process are not the command's: the bound on the runner's memory
  ([limits](runner.md#limits)) does not bound what a command uses.

### `read`

Given an environment path and a bound, gives the bytes of the regular file there, of at most
that many bytes. It follows no symbolic link in any component. A file that its permissions, or
those of a directory on the way, close to its owner is `No_access`: a backend that could read
it all the same does not.

### `export`

Given an environment path and an absolute path of the host that does not exist, whose parent
does, under `RUN/work`: makes there a directory that holds a copy of the directory of the
environment: regular files with their execute bit, directories, and symbolic links as links,
never followed. Nothing of the environment changes, its permissions included: what they close
is `No_access`. On a failure the destination may be left in part; the runner does not use it.

### `stop`

Ends the environment: no process of it is left, and the runner calls nothing more on it. What
its files become is the backend's: the run directory is removed after the run. A `stop` that
returns `Expired` or `Lost` may have ended nothing: the runner calls nothing more on the
environment all the same, and the end of the run ends what is left.

## What a backend owes

1. **Everything that it starts lives in the run's process namespace** (TEST-ADR-0002): every
   process is a descendant of the runner, so that the end of the
   [supervisor](../../test-engine/docs/runs.md#the-processes) ends it. A backend talks to no
   process that the run did not start, leaves no process behind a call that returned, and
   detaches none. A process of its own that has ended is collected before the call returns:
   when the system refuses even that, the call is `Lost`, and what is left runs nothing and is
   collected by the supervisor.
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
   run, not the contents, not another environment, not the report, not a stream file. A backend
   that keeps an environment at a path of the host may show the directories that lead to it, by
   their names and with nothing else in them.
7. It reads no clock but for `until`, and gives the procedure nothing that depends on where the
   run directory is, but the paths that a command finds for itself.
8. **A command holds nothing of the runner's**: no descriptor that the runner or the backend
   opened, but the three that the backend made for it, and no way to those of the processes
   that prepared it.

## Conformance tests

One test program, in this project, runs against any backend: it is given a value of
`Test_backend.t` and the groups to show, opens the backend on a directory of its own, and shows
each behaviour of those groups. A backend passes when all five groups hold. The tests of a
backend project run them all.

**How a conformance run is set up**

- For a backend of a runner, the test program is the test program of a run of `test-engine`:
  the backend is opened by a process that is supervised as a runner is, in a run directory that
  the test prepared.
- The commands of the tests are roles of one executable that the test program brings in the
  contents: it relies on nothing that an environment shows of itself.
- **The hidden paths are made for the run**: directories and files outside the run directory,
  each with a file whose content the test knows. The same commands are run once without them
  hidden, which shows that they are seen then.
- **Nothing that the commands need to start lies under a hidden path**: their loader and their
  libraries stay visible. Hiding them makes every command `Not_started`, which is what the
  contract says of it and shows nothing else.
- Where a line says "within its bound", the bound of the tests is 2,000 ms after `until`, on a
  host that does nothing else. It is a value of the tests, not a promise of the contract.

**The backend made for tests**, `tests/fake_backend.ml`, is what the tests of this project have
in the place of a backend.

- Its environments are plain directories under its `directory`. `start` copies the contents and
  places the staged directories; `read` and `export` work on those files; `stop` ends nothing.
  These do what the contract says.
- **It runs no program.** `run` gives what the test scripted for the command: an ending, a
  refusal or a failure, after writing the bytes that the test gives to each of the two
  descriptors. A command that the test did not script is a defect of the test.
- A test can script any other call too, to get an `Expired`, a `Lost` or a refusal where it
  wants one, and reads back the calls that were made. A recorded call holds a context, and so a
  function: a test compares the count of the calls or their fields, not their values whole.
- It hides nothing and isolates nothing. **It is no backend of a runner**, and no scenario can
  name it.
- It serves the tests of the [interface](native-interface.md), of the [library](library.md) and
  of the [runner](runner.md#checks), which need what an environment answers and not what a
  command does. **Of the conformance tests it is shown the groups Start, Read and export, and
  the first line of Time and loss**: they show that it keeps the contract where those tests
  lean on it. Where a line of these groups has a command change a file or a permission, the
  script of that command changes it. Run, Isolation and the second line of Time and loss need
  commands and processes: they are shown by the backends of a runner, in their own projects.

**Start**

- the files of the contents are there, at their paths, with their bytes and their execute bits;
  an environment without contents has an empty root;
- two starts of one name: a file that a command writes, changes or removes in one is as the
  contents have it in the other, and in a third started afterwards;
- a command that writes over, removes or replaces a file of the contents leaves the contents
  directory of the context byte for byte as it was;
- a staged directory appears at its path with its files, execute bits, directories and symbolic
  links; changes made afterwards in the environment it came from do not show;
- a path of the contents for a staged directory, and a path below a file of the contents, are
  `Refused (Exists _)` with the path given, and start nothing.

**Run**

- the arguments arrive as given: an empty one, one with spaces, one with a newline, one that
  starts with `-`;
- the environment of the command is exactly the map: an empty map gives an empty environment;
- the working directory is the one given, `.` and a directory below;
- the input arrives whole and then ends; without input the first read is the end;
- a status from 0 to 255 and a signal are reported as such;
- the two streams are in the two descriptors, whole and apart, for a command that writes 4 MiB
  to each, and for one that writes bytes that are no text;
- a command cannot read, shorten or overwrite what is in the two files: by what its standard
  output and its standard error are, by their names under `/proc/self/fd` where the environment
  has such names, or by truncating them; what an earlier command wrote is there unchanged
  afterwards, and so is what it wrote itself before it tried;
- a command has no descriptor above 2, no terminal, default actions for its signals;
- a process that the command left in the background, one that left its session and one that
  ignores every signal it can are ended when `run` returns: a later command finds none, and a
  file that they would write later is not written;
- a program that does not exist, one that is not executable and a working directory that does
  not exist are `Refused (Not_started _)`;
- `until` that comes during a command gives `Expired` within its bound, for a command that
  ignores every signal it can too; it leaves no process of the command, the streams hold what
  was written until then, and the environment runs a next command.

**Read and export**

- a file is read whole; an empty file; a file of exactly the bound, and one byte more is
  `Too_large`;
- a missing file, a path through a regular file, a directory, a symbolic link to a file and a
  path through a symbolic link are the refusals of the table;
- an exported directory holds what the environment has, a symbolic link as a link whose target
  is not copied; a named pipe inside is `Not_copied`; a missing directory is `No_directory`;
- **after a command took every permission from a file, from a directory and from the root of
  its environment**: `read` of the file, and of a file below the directory, is `No_access`;
  `export` of a directory that holds them is `No_access` with the path inside; a next command
  in that root is `Not_started`; none is `Lost`, and the modes are as the command left them.

**Isolation**

- a command finds no file of the contents directory, of the directory of the context, of
  another environment, nor the report or a stream file, at the paths that they have on the
  host; of the directories that lead to its own environment it finds at most the names;
- for each hidden path that exists, a directory, a file and one that is reached through a
  symbolic link: a command finds none of what the host has there, by its name or by listing,
  and its attempts to create a file there and to write the file fail. **With which error they
  fail is the system's**, and no part of what is shown;
- after `stop`, no process of the environment is left.

**Time and loss**

- each of the five functions that take `until`, called with it in the past, returns `Expired`
  and starts nothing;
- the process that calls the backend, killed in the middle of `start`, of `run` and of
  `export`, leaves no process once the supervisor has ended, and nothing outside the run
  directory.
