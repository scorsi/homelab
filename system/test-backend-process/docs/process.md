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
`mount_setattr` (Linux 5.12). **It covers the [supervision of the
run](../../test-engine/docs/runs.md#the-processes) as well**: a scenario of this backend
requires this capability and no other.

A host that is stated to have it and does not shows it at the first call that needs it:
supervision fails as [`test-engine` says](../../test-engine/docs/runs.md#failures), or `start`
and `run` return `Lost` with the diagnostic of the call.

## The backend's directory

Under the `directory` of the [context](../../test-runner/docs/backends.md#context):

| Path | Holds |
|---|---|
| `empty` | A regular file without content, read-only: what a hidden file shows. |
| `input` | The standard input of the command in progress. |
| `environments/S` | The root of the environment of start `S`, the starts of the backend counted from 1. |

`open_` creates `empty` and `environments`. Its errors are `CALL PATH: MESSAGE`, the failed
call, its path and the system's message.

## `start`

1. Create `environments/S`, with mode `0755`.
2. Copy the contents of the name into it, when it has any: each directory with mode `0755`, each
   regular file with its bytes and mode `0755` when its owner may execute it, `0644` otherwise.
   The contents directory is only read, with every directory read to its end.
3. Move each staged directory to its path, with `rename`, in bytewise order of the paths,
   after creating the directories that lead there.

- A staged directory whose path is a file or a directory that step 2 made is
  `Refused (Exists PATH)`. The environment of this start is abandoned: its number is not used
  again, and nothing else changes.
- An entry of the contents that is neither a directory nor a regular file, and any failed call,
  is `Lost`, `CALL PATH: MESSAGE` or `contents of NAME hold PATH, which is neither a file nor a
  directory`.
- `until` is looked at before each file: `Expired` abandons the environment likewise.
- **Each start has its own copy**, so two starts share no file, and nothing that a command does
  reaches the contents: a command cannot even [see them](#what-a-command-sees).

## A command

`run` makes three processes for one command, all descendants of the runner:

```
runner ── helper ── first ── command ── what the command starts
                    └──── the process namespace of the command ─────┘
          └──── the user and mount namespaces of the command ───────┘
```

- **The helper** makes a user namespace, a mount namespace and a process namespace with
  `unshare`, maps the user and the group of the runner to themselves, starts the first process
  and waits for it.
- **The first process** is process 1 of the command's process namespace. It asks to be killed
  when the helper ends, prepares [what the command sees](#what-a-command-sees), starts the
  command, waits for it, reports how it ended and exits. **When it exits, the kernel kills
  every process that the command left**, and its parent sees its end only after that.
- **The command** is process 2. It has the user of the runner and no capability: it can neither
  unmount nor remount what was prepared.

The command gets:

| | |
|---|---|
| Program and arguments | `execve` of the first argument, with the arguments as given. |
| Environment | Exactly the map of the command, in bytewise order of names. |
| Working directory | The root of its environment, then the directory of the command inside it. |
| Standard input | `/dev/null` when the input has no byte; otherwise the file `input`, which holds the bytes. |
| Standard output and error | The two descriptors that `run` was given. |
| Other descriptors | None. |
| Signals | Every action is the default; none is blocked. |
| File mode mask | `022`. |
| Limits | Those of the runner, but the soft limit of its data size, which is its hard limit: the [memory bound of the runner](../../test-runner/docs/runner.md#limits) is not the command's. |
| Session | The runner's: no terminal. |

How `run` ends:

| Case | Result |
|---|---|
| the command exited, or a signal ended it | its ending, once the helper has ended |
| the first argument cannot be executed, or the working directory entered | `Refused (Not_started MESSAGE)`, the system's message |
| `until` comes | the first process is killed, the helper waited for: `Expired` |
| a call of the helper or of the first process fails, or one of them is killed | `Lost`, `CALL PATH: MESSAGE` or `the command's helper was killed by signal N` |

In every case no process of the command is left when `run` returns, and its two streams are
whole.

### What a command sees

The first process prepares the mount namespace in this order. Each mount lives in that namespace
alone and ends with the command.

1. Every mount is made private, then **every mount is made read-only**.
2. Each [hidden path](#hidden-paths) is hidden, in their order.
3. The run directory is hidden like a hidden path that is a directory.
4. The root of the environment is shown again at its own path, writable.
5. A `/proc` of the command's process namespace is mounted on `/proc`.

What results:

- **The one place of the host that a command can write is the root of its environment.**
  Everywhere else is a read-only file system: `/tmp`, the home of the user and shared memory
  directories included. A device such as `/dev/null` still takes what is written to it.
- A command that needs a temporary directory is given one inside its environment, by a variable
  of its command.
- The command sees the file system of the host, read-only, but the hidden paths: its dynamic
  loader, its libraries and `/bin/sh` are the host's unless its environment brings them.
- `/proc` shows the processes of the command and no other.
- **The root of an environment is at its path on the host**, `…/environments/S` under the run
  directory, and that path is the working directory of a command. A command can learn where the
  run directory is; it cannot see what is in it.

### Hidden paths

The paths of the context, in their order, each looked at without following a symbolic link when
a command is prepared:

| The path is | It is hidden by |
|---|---|
| a directory | a new, empty, read-only file system mounted on it |
| a regular file, or anything else but a symbolic link | the file `empty` bound over it, read-only |
| absent, or under a path that was hidden before it | nothing: there is nothing to see |
| a symbolic link | nothing can be mounted on a link: `Lost`, `hidden path PATH is a symbolic link` |

- A hidden directory is empty, and nothing can be created in it. A hidden file reads as empty
  and cannot be written.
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
| nothing at the path | `Refused No_file` |
| a directory, a symbolic link in any component, or another type | `Refused Not_a_file` |
| more bytes than the bound | `Refused (Too_large N)`, nothing being read |
| a failed call | `Lost`, `CALL PATH: MESSAGE` |

It starts no process: the runner reads the directory of the environment itself.

## `export`

Copies the directory at the path, below the root of the environment, into the new directory
`into`: directories, regular files with their bytes and their execute bit, as `start` copies
contents, and symbolic links as links, with `symlinkat` and their targets unread. Every
directory is read to its end; no link is followed and no mount crossed.

| Case | Result |
|---|---|
| the path is not a directory, or a component is a symbolic link | `Refused No_directory` |
| an entry that is none of the three | `Refused (Not_copied ENTRY)` |
| `until` comes | `Expired` |
| a failed call | `Lost`, `CALL PATH: MESSAGE` |

## `stop`

Marks the environment ended. No process of it exists between two commands, so nothing is
killed; its directory stays where it is, and goes with the run directory.

## Limits

- The kernel and the file system of the host are shared: the hidden paths are hidden, not
  absent, and a command sees every other path that the user of the test command can read.
- The network, the host name, the time and the users of the host are the host's.
- A command sees where the run directory lies.
- Nothing bounds what a command writes in its environment, nor the memory or the processor time
  that it uses, beyond the timeout of its operation.

## Checks

What the tests of this project show. Each line names what it serves: a criterion of the
milestone M0007 (`M0007 n`) or a line of the Verification of TEST-ADR-0002 (`ADR-2`).

- the [conformance tests](../../test-runner/docs/backends.md#conformance-tests) pass, the
  backend being opened as process 2 of a namespace that `test-engine` made (`ADR-2` "The
  conformance tests pass on every backend");
- two starts from one declaration: a file written, changed and removed in one is as the contents
  have it in the other; the contents directory is byte for byte as before (`M0007 5`, `ADR-2`
  "Two starts");
- a directory exported from one environment and staged into another is seen there (`M0007 5`,
  "a directory passed explicitly is visible to the second");
- a command finds each hidden directory empty and each hidden file empty, and cannot write
  there: for the checkout, a toolchain directory, a store, a single file, and a path that does
  not exist (`M0007 2`, `ADR-2` "A command in a `process` environment finds the host paths
  empty");
- with the work directory hidden, a command sees, of it, only the directories that lead to its
  root: the inputs, the contents, another environment and the report are not there (`M0007 5`);
- a command cannot create a file in `/tmp`, in its home, in a shared memory directory or in
  another environment, and can in its root (`M0007 9`, "no … temporary file behind");
- a relocatable OCaml distribution placed in the contents runs with the toolchain that built it
  hidden, through its launcher and `/bin/sh` (`M0007 2`);
- the environment of a command is exactly its map; it has no capability, is process 2, sees
  only its own processes in `/proc`, and cannot unmount or remount anything (`ADR-2`
  "Backends");
- a background process, one that left its session and one that ignores its signals are gone
  when `run` returns, and after `Expired` (`M0007 9`);
- the helper killed, and the first process killed, during a command: `Lost`, and no process of
  the command is left (`M0007 9`);
- the runner killed during `start`, during a command and during `export`: once the supervisor
  has ended, no process, no namespace and no mount of the run is left, and nothing was written
  outside the run directory (`M0007 9`);
- a command is not bound by the memory bound of the runner (`ADR-2` "Limits");
- each call of the preparation of a command failed in turn: `Lost` with the name of the call,
  and no process left.
