# Execution

How the build engine runs one action once it has missed in the action index. The action bytes are those
of [formats](formats.md#action); execution uses exactly what they describe. Inputs, consumed
files and outputs go through the store ([`hlab-cas.h`](../../../foundation/content-addressed-store/include/hlab-cas.h)).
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
   `request KEY COMMAND`, where `KEY` is the action key and `COMMAND` is `rlib`, `staticlib`,
   `bin` or `test`.
2. Refuse the action (`runner`) if the bytes of the toolchain's launcher file do not have the
   action's `runner` reference.
3. Safely replace `SCRATCH/action` as described above, then create `SCRATCH/action/work` and
   `SCRATCH/action/out`. Materialize every input and consumed file from the store at
   `work/PATH`, creating parent directories, with mode `0755` if executable and `0644` otherwise.
   Paths must not collide, and no path may be a directory of another.
4. Run the launcher with the backend's argument vector, working directory `SCRATCH/action/work`,
   standard input `/dev/null`, standard output and error captured to `SCRATCH/action/stdout` and
   `SCRATCH/action/stderr`, and exactly the action's environment. Nothing is inherited from
   the engine's process. The path `SCRATCH/action/work` is the same for every action, so outputs
   that embed it stay reproducible.
5. A nonzero exit or a signal is an `execution` failure; its diagnostic gives the status and the
   last 64 KiB of standard error. For `test`, step 4 compiles the test executable to
   `SCRATCH/action/test`; then run it with no argument, the same working directory, standard
   input and environment, and capture its streams to `out/stdout` and `out/stderr`. A nonzero
   exit or a signal of the test executable is also an `execution` failure.
6. Every declared output must be a regular file in `out/`; otherwise `execution`. Publish each
   output as a blob; its executable flag is the owner-execute bit of the file.
7. Append `result KEY ok` or `result KEY error CODE` to the trace, where `CODE` is `runner`,
   `execution`, `store` or `corrupt`. Release the scratch lock.

Trace lines are written with one `write` each and end with LF. A failure of the tool never
ends the engine's process. Each build executes actions sequentially.

## Rust argument vector

The Rust backend builds the following vector; the executor supplies the launcher as `argv[0]`.

```
LAUNCHER --edition=EDITION --crate-name=CRATE CRATE-TYPE --target=PLATFORM -Copt-level=OPTIMIZE
  FLAGS... EXTERNS... LINKED... ROOT -o OUTPUT-PATH
```

| Command | `CRATE-TYPE` | `OUTPUT-PATH` |
|---|---|---|
| `rlib` | `--crate-type=rlib` | `../out/lib<crate>.rlib` |
| `staticlib` | `--crate-type=staticlib` | `../out/lib<crate>.a` |
| `bin` | `--crate-type=bin` | `../out/OUTPUT` |
| `test` | `--test` | `../test` |

- `FLAGS` are the action's flags in order.
- For each consumed Rust rlib, in the action's order, `EXTERNS` holds `--extern` and
  `ROLE=PATH`, two arguments. For each consumed C ABI static archive, in the action's order,
  `LINKED` holds `-Clink-arg=PATH`. `ROLE` is the exported crate name; `PATH` is the
  consumed file's action path. Neither argument form is selected by the file name.
- No other argument is added: the launcher chooses the linker and anything else that belongs to
  the toolchain, never the build engine.
