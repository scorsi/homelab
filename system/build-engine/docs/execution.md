# Execution

How the build engine runs one action once it has missed in the action index. The backend supplies
the [canonical action bytes](formats.md#action) and the corresponding closed operation: ordered
steps and declared outputs, with no rule interpretation at execution. Inputs, consumed files
and outputs go through the store ([`hlab-cas.h`](../../../foundation/content-addressed-store/include/hlab-cas.h)).
The result is provisional until the build validates it (BUILD-ADR-0002).

## Scratch reservation and cleanup

At build start, the engine opens the effective scratch directory to pin its identity, without
locking it. On a cache miss it takes a blocking, exclusive Linux `flock` (`LOCK_EX`, retried
on `EINTR`) on that directory descriptor. There is no separate lock file. Action executions
on the same scratch, including through a symlink alias, are serialized. The lock is held from
the trace request through scratch preparation, execution, output publication to the store
and the trace result, then released before validation or index publication. The descriptor
is close-on-exec, and the kernel releases the lock if the engine dies.

An engine holds at most one scratch lock at a time. While holding it, it waits only for its
own action's I/O and children, never for another lock or build phase. Evaluation, graph
resolution, input hashing, index lookups, validation, index publication and output restoration
can proceed concurrently with an action in another build. A cache hit neither locks nor
cleans scratch.

The next action replaces any stale tree after acquiring the lock. Before cleaning, the
engine verifies that the scratch path still names the directory opened at build start and
rechecks the [path exclusions](cli.md). It only removes the direct child `action`: if it
exists, it must be a real directory owned by the build user. A symlink or any other
non-directory at `SCRATCH/action` is left untouched and cleanup fails with `execution`,
without invoking the launcher. Within a real action directory, cleanup unlinks symlinks
without following them and refuses to descend into mounts (including bind mounts). The
walk uses open directory descriptors under Linux `/proc/self/fd` and `openat2` (Linux 5.6 or later).

This is coordination between build engines, not a filesystem sandbox: the caller must dedicate
scratch to the build engine and not separately modify it, its ancestors, or the protected paths
while the build is running. Do not alias protected paths into scratch via bind mounts. If a
launcher outlives a killed engine, stop it before reusing that scratch.

## Steps

1. Open the trace and wait for the exclusive scratch lock. After acquiring it, append
   `request KEY COMMAND`, where `KEY` is the action key and `COMMAND` is the operation's
   trace name. The trace name does not select a command or affect execution.
2. Refuse the action (`runner`) if the bytes of the toolchain's launcher file do not have the
   action's `runner` reference.
3. Safely replace `SCRATCH/action` as described above, then create `SCRATCH/action/work` and
   `SCRATCH/action/out`. Materialize every input and consumed file from the store at
   `work/PATH`, creating parent directories, with mode `0755` if executable and `0644` otherwise.
   Paths must not collide, and no path may be a directory of another.
4. Run each step in order. A step names the verified launcher or a regular file produced by an
   earlier step inside `SCRATCH/action`, not a mounted input. A later use of the launcher checks
   its reference again. Each step specifies its arguments, working directory, standard input
   (`/dev/null` or an action file), and fresh capture files for standard output and error.
   The file paths are relative to `SCRATCH/action`. Every step receives exactly the action's
   environment, not the engine's environment.
5. Stop at the first nonzero exit or signal, without publishing outputs. The `execution`
   diagnostic gives the status and the last 64 KiB of that step's standard error.
6. Only after all steps succeed, check that each declared output is a regular file at the
   specified action-relative path; otherwise `execution`. Publish each output as a blob;
   its executable flag is the owner-execute bit of the file.
7. Append `result KEY ok` or `result KEY error CODE` to the trace, where `CODE` is `runner`,
   `execution`, `store` or `corrupt`. Release the scratch lock.

Trace lines are written with one `write` each and end with LF. A failure of the tool never
ends the engine's process. Each build executes actions sequentially, with one request and one
result per action regardless of the number of steps.

## Rust operations

The Rust backend uses the trace names `rlib`, `staticlib`, `bin` and `test`. Its launcher step
runs in `SCRATCH/action/work`, with standard input `/dev/null` and captures `stdout` and `stderr`
in `SCRATCH/action`. The stable working directory is unchanged for reproducible outputs that
embed it. The backend builds the following vector; the executor supplies the launcher path as
`argv[0]`.

```
LAUNCHER --edition=EDITION --crate-name=CRATE CRATE-TYPE --target=PLATFORM -Copt-level=OPTIMIZE
  FLAGS... CFGS... EXTERNS... SEARCH... LINKED... ROOT -o OUTPUT-PATH
```

| Command | `CRATE-TYPE` | `OUTPUT-PATH` |
|---|---|---|
| `rlib` | `--crate-type=rlib` | `../out/lib<crate>.rlib` |
| `staticlib` | `--crate-type=staticlib` | `../out/lib<crate>.a` |
| `bin` | `--crate-type=bin` | `../out/OUTPUT` |
| `test` | `--test` | `../test` |

- `FLAGS` are the action's flags in order.
- `CFGS` is a pair `--cfg`, `SETTING` for each declared feature (`feature="NAME"`) and
  cfg (`NAME` or `NAME="VALUE"`), in bytewise order of the argument `SETTING`. The value
  of a cfg is literal text; backslashes are doubled for rustc's string literal parser.
- For each **direct** Rust rlib, `EXTERNS` holds `--extern` and `ROLE=PATH`, ordered
  by `ROLE` (the exported crate name). No inherited rlib gets an `--extern`.
- `SEARCH` contains `-L` and `dependency=DIR` once for every directory holding a consumed
  Rust rlib, direct or inherited, in bytewise directory order. A directly linked rlib can
  also be needed transitively. All these files are already recorded in the closed action.
- For each consumed C ABI static archive, in the action's path order, `LINKED` holds
  `-Clink-arg=PATH`. `PATH` is the consumed file's action path. Artifact kinds, not file
  suffixes, select the argument forms.
- No other argument is added: the launcher chooses the linker and anything else that belongs to
  the toolchain, never the build engine.

The `test` operation adds a second step that runs the produced `test` file with `argv[0]` set to
`../test` and no further arguments. It uses the same working directory, standard input and
environment as the launcher step, but captures its streams to `out/stdout` and `out/stderr`.
These two files are the declared test outputs. Both steps still form one action under one v1 key.
