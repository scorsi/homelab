# Execution

How the build engine runs one action once it has missed in the action index. The action bytes are those
of [formats](formats.md#action); execution uses exactly what they describe. Inputs, consumed
files and outputs go through the store ([`hlab-cas.h`](../../../foundation/content-addressed-store/include/hlab-cas.h)).
The result is provisional until the build validates it (BUILD-ENGINE-ADR-0002).

## Steps

1. Append `request KEY COMMAND` to the trace, where `KEY` is the action key and `COMMAND` is
   `rlib`, `staticlib`, `bin` or `test`.
2. Refuse the action (`runner`) if the bytes of the toolchain's launcher file do not have the
   action's `runner` reference.
3. Remove `SCRATCH/action` if it exists, then create `SCRATCH/action/work` and
   `SCRATCH/action/out`. Materialize every input and consumed file from the store at
   `work/PATH`, creating parent directories, with mode `0755` if executable and `0644` otherwise.
   Paths must not collide, and no path may be a directory of another.
4. Run the launcher with the argument vector below, working directory `SCRATCH/action/work`,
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
   `execution`, `store` or `corrupt`.

Trace lines are written with one `write` each and end with LF. A failure of the tool never
ends the engine's process. Executions are sequential.

## Argument vector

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
- For each consumed file whose name is `lib<C>.rlib`, in the action's order, `EXTERNS` holds
  `--extern` and `C=PATH`, two arguments. For each consumed file whose name is `lib<C>.a`, in the
  action's order, `LINKED` holds `-Clink-arg=PATH`. `PATH` is the consumed file's action path.
- No other argument is added: the launcher chooses the linker and anything else that belongs to
  the toolchain, never the build engine.
