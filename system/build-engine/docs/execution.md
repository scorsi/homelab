# Execution

How the build engine runs one action once it has missed in the action index. The planner closes
the operation and the engine generates its [canonical bytes](formats.md#action). The executor
uses the same ordered steps and declared outputs, with no rule interpretation. Inputs, consumed files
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
rechecks the [path exclusions](../../build-cli/docs/cli.md). It only removes the direct child `action`: if it
exists, it must be a real directory owned by the build user. A symlink or any other
non-directory at `SCRATCH/action` is left untouched and cleanup fails with `execution`,
without invoking the launcher. Within a real action directory, cleanup unlinks symlinks
without following them and refuses to descend into mounts (including bind mounts). The
walk uses open directory descriptors under Linux `/proc/self/fd` and `openat2` (Linux 5.6 or later).

Cleanup reads each directory to its end before it removes any of its entries. An error of the
system before the end is not the end: cleanup stops there, the action fails with `execution`
without invoking the launcher, and the message is `read directory DIRECTORY: ` and the system's,
`DIRECTORY` being its path, `SCRATCH/action` or below. Entries that were already removed stay
removed, and the next action cleans again.

This is coordination between build engines, not a filesystem sandbox: the caller must dedicate
scratch to the build engine and not separately modify it, its ancestors, or the protected paths
while the build is running. Do not alias protected paths into scratch via bind mounts. If a
launcher outlives a killed engine, stop it before reusing that scratch.

## Steps

1. Open the trace and wait for the exclusive scratch lock. After acquiring it, append
   `request KEY TRACE_NAME`, where `KEY` is the action key and `TRACE_NAME` is the backend's
   trace name. The trace name does not select a command or affect execution.
2. Verify that scratch matches the keyed root. Safely replace `SCRATCH/action` as described
   above, then create `SCRATCH/action/work` and `SCRATCH/action/out`. Materialize each input
   and consumed file at its action-relative path, creating parent directories, with mode
   `0755` if executable and `0644` otherwise.
   Paths must not collide, and no path may be a directory of another.
3. Run each step in order. Before each launcher invocation, rehash the launcher and refuse
   the action (`runner`) if its bytes do not match the action's `runner` reference. Other steps
   name a regular file from an earlier step or an executable mount. The format distinguishes
   these cases; a mounted program must have a known executable reference.
   Each step specifies its arguments, working directory, standard input
   (`/dev/null` or an action file), and fresh capture files for standard output and error.
   The file paths are relative to `SCRATCH/action`. Concatenate literal and path atoms for each
   argument, resolving path atoms and non-launcher `argv[0]` relative to the step's working
   directory. The working directory and capture parents are created if needed. Every step
   receives exactly the action's environment, not the engine's environment.
4. Stop at the first nonzero exit or signal, without publishing outputs. The `execution`
   diagnostic gives the status and the last 64 KiB of that step's standard error.
5. Only after all steps succeed, check that each declared output is a regular file at the
   specified path (or designated stream capture) and that its owner-execute bit matches
   the spec; otherwise `execution`. Publish each output as a blob.
6. Append `result KEY ok` or `result KEY error CODE` to the trace, where `CODE` is `runner`,
   `execution`, `store` or `corrupt`. Release the scratch lock.

Trace lines are written with one `write` each and end with LF. A failure of the tool never
ends the engine's process. Each build executes actions sequentially, with one request and one
result per action regardless of the number of steps.

## Known limitation: Zig's embedded Clang probes the host

The launchers keep temporary files, home directories and Zig caches in the current action's
working directory, not in the installed toolchain. This does not isolate filesystem reads.
With the explicit `x86_64-linux-gnu.2.41` target, `zig cc` 0.17.1 still invokes its embedded
Clang driver for C and assembly, including for runtime objects built on a cold link. Clang
constructs its Linux toolchain before compiling, running distro and GCC installation detection
even though Zig supplies the headers and drives LLD itself. This is separate from Zig's own
native path detection and from the trusted base shell and utilities.

On NixOS, `strace -f -e trace=%file` attributed successful opens of `/etc/os-release` and
`/etc/lsb-release` to the Clang subprocess. It also showed probes of `/etc/redhat-release`,
`/etc/debian_version`, `/etc/SuSE-release`, `/etc/gentoo-release`, `/etc/env.d/gcc`, `/opt/rh`,
`/lib`, `/lib/../lib64`, `/lib/x86_64-linux-gnu`, `/usr/lib`, `/usr/lib32`, `/usr/lib64`,
`/usr/libx32` and `/usr/lib/x86_64-linux-gnu`. The distro lookup can also fall back to
`/usr/lib/os-release` if opening `/etc/os-release` fails. These paths are not declared inputs.

An explicit Linux version in the target, `-nostdlibinc` and an empty `--sysroot` did not stop
the distro reads. `--gcc-toolchain` redirected some GCC probes for user source compilation
but did not stop distro detection or cover Clang subprocesses for bundled runtime objects.
The [pinned Zig bootstrap sources](https://ziglang.org/download/0.17.1/zig-bootstrap-0.17.1.tar.xz)
show the unconditional Linux driver lookup in `clang/lib/Driver/ToolChains/Linux.cpp` and
host paths in `clang/lib/Driver/Distro.cpp`, with no driver flag to disable it for Linux targets.
No masking is applied by the launcher.

As a check on this host, cold builds of a C object and stripped C, Rust and OCaml executables
produced byte-identical outputs when the existing release files and `/lib64` were bind-masked
with empty files and an empty directory in a private mount namespace. That check does not
establish independence from all host installations; the probes remain visible and the engine
does not provide a filesystem sandbox.

## Rust operations

The Rust backend uses the compile trace names `rlib`, `staticlib`, `bin` and `test-compile`.
Its launcher step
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
| `test-compile` | `--test` | `../test` |

- `FLAGS` are the action's flags in order.
- `CFGS` is a pair `--cfg`, `SETTING` for each declared feature (`feature="NAME"`) and
  cfg (`NAME` or `NAME="VALUE"`), in bytewise order of the argument `SETTING`. The value
  of a cfg is literal text; backslashes are doubled for rustc's string literal parser.
- For each **direct** Rust rlib, `EXTERNS` holds `--extern` and `ROLE=PATH`, ordered
  by `ROLE` (the exported crate name), since `--extern` order does not matter to rustc.
  No inherited rlib gets an `--extern`.
- The path under `work` for a direct dependency is `_outputs/ROLE/NAME`; inherited-only
  paths use `_outputs/_transitive/ROLE/NAME`. Mounts use crate roles and artifact names,
  not producer labels. The core assigns these paths; Rust gets directness from the typed
  dependency relation. Rust's link checks reject duplicate crate roles.
- `SEARCH` contains `-L` and `dependency=DIR` once for every directory holding a consumed
  Rust rlib, direct or inherited, in bytewise directory order. A directly linked rlib can
  also be needed transitively. All these files are already recorded in the closed action.
- For each consumed C ABI static archive, `LINKED` holds `-Clink-arg=PATH` in declared
  `:links` order, not producer-label or mount-path order. The core appends inherited
  artifacts after direct ones in [first-appearance order](rules.md); Rust libraries
  only forward rlibs. The encoder sorts the mount records separately, never the arguments.
  Artifact kinds, not file suffixes, select the argument forms.
- No other argument is added: the launcher chooses the linker and anything else that belongs to
  the toolchain, never the build engine.

`test-compile` produces an executable artifact named `test`. A separate action, `test-run`,
mounts that reference at `test` and runs it with `argv[0]` set to `../test` and `--test-threads=1`
for stable report order. It uses the same working directory, standard input and environment,
but only its `:run-srcs` are mounted under `work`. The run captures its streams to
`out/stdout` and `out/stderr`, the only exported test artifacts. It does not invoke rustc.
If the run fails, the validated compile entry remains reusable; recompilation to the same
executable reference does not invalidate a successful run.
