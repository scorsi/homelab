# Native interface

The reference of `test.native`, the one native namespace of the runner (TEST-ADR-0002,
"Capabilities"). It is a [native
interface](../../../foundation/sexp-lang/docs/language.md#native-interfaces), without version,
that OCaml hosts take from `Test_native.interface`. Scenarios do not require it: they require
[`test.scenario`](library.md), which binds its names.

Every operation takes a capability value first, and does nothing without one. The interface
exists in a host that hands none, the test command while it plans: every operation is then
unreachable.

## Conventions

- **An operation means the same on every [backend](backends.md).** No argument and no result is
  a path of the host, a process number or anything that one backend alone can give.
- An **environment path** is a path [of the format](formats.md#names), relative to the root of
  the environment: where its contents are placed. `.` is the root.
- A **timeout** is an exact integer of milliseconds, from 1 to 86,400,000. It has no default:
  every operation that reaches an environment or waits takes one, the last argument, since
  reaching an environment may wait on some backend.
- Counts, statuses, sizes and times are exact integers. No operation takes or gives a double.
- A string is valid UTF-8, as every string of the language. Bytes that are not text are given
  in lowercase hexadecimal.

### Capabilities

| Kind | Prints as | Handed | Revoked |
|---|---|---|---|
| environment | `#<capability environment NAME>` | to a parameter named `NAME`, an environment of the scenario | when the procedure has ended |
| started environment | `#<capability started NAME#S>` | by `start`; `S` is its [start number](formats.md#events) | by `end`, or when the procedure has ended |
| directory | `#<capability directory NAME#S:PATH>` | by `directory` | when its started environment is |
| log | `#<capability log>` | to a parameter named `log` | when the procedure has ended |
| clock | `#<capability clock>` | to a parameter named `clock` | when the procedure has ended |

"When the procedure has ended" is after its last `finally` block: a capability is valid through
the [grace period](runner.md#deadlines). Loading creates none.

### Errors

The checks of an operation are made in this order, and the first that fails is the error.

| # | Check | Category | Message |
|---|---|---|---|
| 1 | The count of arguments. | `:arity` | the core's |
| 2 | The kind of each argument, left to right; a capability must be of the kind expected and not revoked. | `:type`, `:capability` | `NAME: argument N: expected WHAT, got TYPE`; `capability NAME is revoked` |
| 3 | The value of each argument, left to right. | `:test/invalid` | `NAME: TEXT`, the texts of each operation |
| 4 | The operation itself. | see each operation | |

- **A capability that is revoked is refused as revoked, whatever its kind was**: nothing else is
  known of it any more. `capability NAME is revoked` is the error of the language, `NAME` being
  what follows `capability` in its printing.
- `N` counts from 1. `TYPE` is as
  [the kernel](../../../foundation/sexp-lang/docs/kernel.md#argument-errors) writes it,
  and for a capability of another kind its printing, as in
  `run: argument 1: expected a started environment, got #<capability log>`.
- `WHAT` is `an environment`, `a started environment`, `a directory`, `the log`, `the clock`,
  `a string`, `a keyword`, `a map` or `an integer`.
- A timeout that is not from 1 to 86,400,000 is `NAME: the timeout is N ms, not from 1 to
  86400000`.
- A string that must be an environment path and is not one is `NAME: "TEXT" is not an environment
  path`, the string in its canonical printing.
- **A timeout that ends** is the error `:test/timeout`, `NAME: not done after N ms`, with the
  data `{:operation "NAME" :timeout-ms N}`. What the operation had started is ended first.
- Every error of the tables is an ordinary error, which `try` catches. Its data is `{}` unless
  given.

Two ends of an operation are not errors and are caught by nothing:

- **The soft deadline** ends an operation in progress, which then raises the
  [cancellation](runner.md#deadlines). What the operation had started is ended first.
- **An environment that is [lost](backends.md#failures)** ends the evaluation at once: no `catch`
  sees it and no `finally` runs.

## Operations

| Name | Arguments | Result | Waits |
|---|---|---|---|
| [`start`](#start) | `environment directories timeout` | a started environment | yes |
| [`end`](#end) | `started timeout` | `nil` | yes |
| [`run`](#run) | `started command timeout` | a map | yes |
| [`read-file`](#read-file-and-read-bytes) | `started path timeout` | a string | yes |
| [`read-bytes`](#read-file-and-read-bytes) | `started path timeout` | a string | yes |
| [`directory`](#directory) | `started path` | a directory | no |
| [`log`](#log) | `log message` | `nil` | no |
| [`begin-step`](#steps) | `log name` | `nil` | no |
| [`end-step`](#steps) | `log name outcome` | `nil` | no |
| [`now`](#now-and-sleep) | `clock` | an integer | no |
| [`sleep`](#now-and-sleep) | `clock duration` | `nil` | yes |

Each native has exactly the arity of its arguments. Each operation that waits writes an
`operation` event before it begins and a `done` event when it ends
([report](formats.md#events)); `log` and the steps write their own events; `directory` and `now`
write none.

### `start`

`(start environment directories timeout)` starts an environment of the scenario and gives it
started. **Every start gives a new environment**: its files are the contents of its declaration,
and nothing that another start or another environment did.

- `directories` is a map. Each key is a string, an environment path other than `.`: where a
  directory appears in the new environment. Each value is a directory capability. `{}` passes
  nothing.
- The content of each directory is **copied** as it is when `start` is called: its files with
  their execute bit, its directories and its symbolic links, which are copied as links. The two
  environments share nothing afterwards.

The checks of `directories` and what follows them, in this order:

| Category | Message | When |
|---|---|---|
| `:test/invalid` | `start: directories: expected a map from paths to directories` | a key is not a string or a value is not a directory capability, for any entry |
| `:test/invalid` | `start: "TEXT" is not an environment path` | a key is no environment path; the first in canonical order |
| `:test/invalid` | `start: "." is the root of the environment` | a key is `.` |
| `:test/invalid` | `start: "PATH" lies inside "OTHER"` | one key is a directory of another; the first such key in canonical order |
| `:test/no-directory` | `start: PATH of NAME#S is not a directory` | a directory passed does not exist or is not a directory |
| `:test/not-copied` | `start: PATH of NAME#S holds "ENTRY", which is neither a file, a directory nor a symbolic link` | a directory passed holds something else; `ENTRY` is a path inside it |
| `:test/no-access` | `start: PATH of NAME#S holds "ENTRY", which its permissions close` | permissions close a directory passed, or something inside it; `ENTRY` is a path inside it, `.` for the directory itself |
| `:test/exists` | `start: "PATH" is in the contents of the environment` | a key is the path of a file or of a directory of the contents, or lies below a file of them |

- The timeout is checked after `directories`, and the `operation` event is written after it.
- **The directories are copied before the environment is made**, in canonical order of their
  keys: what a directory passed is or holds is refused before the contents are looked at.

### `end`

`(end started timeout)` ends a started environment: nothing of it runs any more and its state is
gone. The capability and the directories taken from it are revoked, also when `end` raises.
Ending is never needed: what a procedure leaves started ends with the run.

### `run`

`(run started command timeout)` runs one command in a started environment and gives how it
ended. `command` is a map of exactly these keys:

| Key | Value | Is |
|---|---|---|
| `:arguments` | a vector of one or more strings | The argument vector. The first is also the path of the program: absolute, or relative to the working directory. **Nothing is searched.** |
| `:directory` | a string, an environment path | The working directory. |
| `:environment` | a map from strings to strings | The environment of the command, **exactly**: nothing is added. A name is not empty and holds no `=`. |
| `:input` | a string or `nil` | The bytes of standard input; `nil` and `""` both give an input that is at its end. |

- No string of the command holds U+0000. `:input` has at most 1,048,576 bytes.
- The command has no descriptor but its standard input, output and error, every signal at its
  default action, and no terminal.
- **What a command starts does not outlive it.** When the command ends, every process that it
  started and that is left is ended, before `run` returns. The state of an environment between
  two commands is its files.
- **What was recorded of a command is out of the reach of every command**: none can read the
  output of an earlier one, nor change what the [stream
  files](formats.md#streams-of-an-environment) hold, of another or of itself.
- An absolute path names what the environment shows there, which depends on the backend: with
  [`process`](../../test-backend-process/docs/process.md), the file system of the host.

The result is a map of exactly these keys:

| Key | Value |
|---|---|
| `:exit` | The exit status, an integer from 0 to 255, or `nil` when a signal ended the command. |
| `:signal` | The number of the signal that ended the command, or `nil` when it exited. |
| `:stdout` | The standard output as a string, or `nil` when it is not valid UTF-8 or has more than 1,048,576 bytes. |
| `:stderr` | The same for standard error. |
| `:stdout-bytes` | The size of the standard output, in bytes. |
| `:stderr-bytes` | The same for standard error. |

- A command that exits with a status other than 0, or that a signal ends, is a result and not an
  error.
- The streams are whole in the [stream files](formats.md#streams-of-an-environment) of the
  environment, whatever their size and their bytes. The bound of 1,048,576 bytes is that of a
  string that a procedure compares and that the evaluation holds in its memory.

| Category | Message | When |
|---|---|---|
| `:test/invalid` | `run: command: expected exactly :arguments, :directory, :environment and :input` | a key is missing or another is there |
| `:test/invalid` | `run: KEY: expected WHAT` | a value of another kind: `a vector of strings`, `a string`, `a map from strings to strings`, `a string or nil` |
| `:test/invalid` | `run: :arguments is empty` | |
| `:test/invalid` | `run: "NAME" is not the name of an environment variable` | an empty name or one with `=`; the first in canonical order |
| `:test/invalid` | `run: KEY holds a NUL character` | U+0000 in a string of the command; the first key in the order of the table |
| `:test/invalid` | `run: :input has N bytes, more than 1048576` | |
| `:test/invalid` | `run: "TEXT" is not an environment path` | `:directory` is no environment path |
| `:test/not-started` | `run: "PROGRAM": MESSAGE`, with the data `{:program "PROGRAM"}` | the program could not be executed or the working directory entered; `MESSAGE` is the system's |

The rows are checked in this order: a `:directory` that holds U+0000 is the row of the NUL
character, not that of the path.

### `read-file` and `read-bytes`

`(read-file started path timeout)` gives the content of a file of the environment as a string.
`(read-bytes started path timeout)` gives it in lowercase hexadecimal, two digits for each byte:
it is how a procedure compares a file that is not text.

- The file is a regular file at that path. No symbolic link is followed, in any component.
- **A file has at most 1,048,576 bytes**, for both: the bound is on the bytes of the file, as
  for the streams. The string that `read-bytes` gives then has at most 2,097,152 characters.
- The permissions of the environment are kept: a file that its owner could not read there is
  not read, on any backend.

| Category | Message | When |
|---|---|---|
| `:test/invalid` | `NAME: "." is not a file` | the path is `.` |
| `:test/no-file` | `NAME: "PATH" does not exist` | nothing is at the path, or a component of it is not a directory |
| `:test/not-a-file` | `NAME: "PATH" is not a regular file` | a directory, a symbolic link in any component, or anything else |
| `:test/no-access` | `NAME: "PATH" is closed by its permissions` | the permissions of the file, or of a directory that leads to it, close it to its owner |
| `:test/too-large` | `NAME: "PATH" has N bytes, more than 1048576`, with the data `{:bytes N}` | |
| `:test/not-text` | `read-file: "PATH" is not valid UTF-8` | `read-file` only |

A `read-file` of a file that is not text ends its operation with an error like the others: its
`done` event is `error`, not `ok`.

### `directory`

`(directory started path)` names a directory of a started environment, to pass it to a
[`start`](#start). It reads nothing: the directory is looked at when it is passed. `.` is the
whole environment.

### `log`

`(log log message)` writes a `log` event. `message` is a string;
[the report](formats.md#report) cuts it at 4,096 bytes.

### Steps

`(begin-step log name)` begins a step and `(end-step log name outcome)` ends it. A step is a
named span of a procedure that the report shows with its start and its end, in the order in
which they happened: steps are never sorted. A procedure writes them with the macro
[`step`](library.md#step), not with these two.

- `name` is a string of 1 to 255 bytes. `outcome` is `:returned` or `:raised`.
- Steps nest. `end-step` ends the innermost step that is in progress, and its name must be that
  step's.
- A step that the soft deadline, a limit or a lost environment interrupts has no end in the
  report.

| Category | Message | When |
|---|---|---|
| `:test/invalid` | `NAME: the name of a step has 1 to 255 bytes` | |
| `:test/invalid` | `end-step: expected :returned or :raised` | |
| `:test/step` | `end-step: "NAME" is not the step in progress, which is "OTHER"` | the innermost step has another name |
| `:test/step` | `end-step: no step is in progress` | |

### `now` and `sleep`

`(now clock)` is the time since the runner started its clock, in milliseconds: an exact integer
on a monotonic clock. **It never passes the soft deadline**: from the deadline on, through the
grace period, it is `:soft-deadline-ms` of the [declaration](formats.md#declaration-of-a-run).

`(sleep clock duration)` waits `duration` milliseconds, an integer from 1 to 86,400,000, and
gives `nil`. The soft deadline ends it like any operation that waits. It is how a procedure
waits for what it cannot be told of: a loop that only reads the clock spends the processor time
of the evaluation.

| Category | Message | When |
|---|---|---|
| `:test/invalid` | `sleep: the duration is N ms, not from 1 to 86400000` | |

## Conformance

The tests of the interface run against `Test_native.interface` with a [backend made for
tests](backends.md#conformance-tests) and check, for each operation: each arity that is refused;
each kind of argument; each message of its table, in the order of the table where two apply; a
revoked capability, of the kind expected and of another; and that nothing is written, started
or read when a check fails, by the count of the calls that the backend received. They are part
of the [checks](runner.md#checks) of the runner.
