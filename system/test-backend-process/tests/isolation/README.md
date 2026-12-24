# Process backend isolation and fault checks

Run on Linux from the host, with a working `unprivileged-namespaces` capability,
Perl, GNU `find` and `timeout`, and `strace` with syscall injection and `--kill-on-exit`:

```
sh system/test-backend-process/tests/isolation/run.sh ENGINE CONFIG /absolute/new/work
```

The suite builds `test-backend-process:isolation` and
`test-backend-process:relocatable-probe` from `git archive HEAD` using the given
engine and configuration. Commit the tree to test before running it. The
restored `isolation/test` has two external driver modes: `--drive` uses
`Test_run` and preserves its records for inspection, and `--relocate` runs the
bundled OCaml probe with the configured OCaml toolchain root, the archived
checkout, and the build store hidden after a control run verifies visibility.
The same toolchain-bound executable must fail to start as a command with that path
hidden before the relocatable launcher is tried. The in-build conformance run
hides only its fixtures: its copied native helper still needs the absolute
pinned loader and libraries. Its fixture called `toolchain` is a marked host
directory; the relocation check hides the actual toolchain.

The outside tracer starts the entire program, including the supervisor. It
does not attach to an existing process. `processes.pl` reads the seven-line
supervision record, checks boot and process identity, and inventories processes
by their PID, user or IPC namespace and by descent. This catches the helper
and command in their nested namespaces as well as a child that left its
session. The live inventory is captured before a kill. For helper and first
process deaths the suite also checks the live inventory **after `run` returns
and before the supervisor could perform its own cleanup**. The driver
acknowledges the result only after that check. The runner is killed:

- after `start` has moved a staged directory, with `rename` delayed on exit;
- while a command and its detached child are live;
- after `export` has created a link, with `symlinkat` delayed on exit.

`start` and `export` run in the runner, so neither has a helper to kill.
The helper and the first process are separately killed during the command.
The expected runner outcome is signal 9 and infrastructure error (a program
that states its class, killed without a statement). The expected `run` result
for either command-preparation process death is `Lost the command's helper
was killed by signal 9`.

Every death and fault compares host `/proc/self/mountinfo`, checks for remaining
processes and namespace members, and compares the names, bytes, modes and
change times of outside fixtures and the entries of the work directory.
The full baseline and death traces also
check successful file-writing calls and paths; the allowed external writes are
the driver's evidence streams and user namespace maps. These checks do not
enumerate or snapshot unrelated host filesystems or other processes' open
namespace descriptors. Success removes `WORK`; failure leaves it and names
the evidence.

## Injection sites

`sites.tsv` lists cases derived from `docs/process.md` and the Linux interface,
before taking a trace:

| Source | Sites |
|---|---|
| `start`, steps 1–3, and `Test_linux.names` | New environment directory, contents listing and staged-directory rename. |
| `A command`, helper | `unshare` of the command's namespaces. |
| `What a command sees`, steps 1–5, and `Hidden paths` | Private mounts, read-only attributes, directory and file masks, run mask, writable root, proc mount. |
| `A command`, program and working directory | `chdir` and `execve` refusals. |
| `read`, and `open_beneath` in `test_process_linux.mli` | `openat2` of the requested file. |
| `export`, `Test_linux.names`, and link functions in `test_process_linux.mli` | Directory listing, `readlinkat` of a link and `symlinkat` of its copy. |

This is an x86-64 Linux matrix. The path narrows `strace -f -P PATH -e
inject=CALL:error=EIO:when=N` to the intended occurrence rather than letting an
identically numbered call in the supervisor absorb the fault. The injection
must fire exactly once, be in the runner when the site is a runner operation,
and give the documented result with `Input/output error`. The full normal
trace for each operation reports named role/call pairs it never saw and other
calls it saw. That comparison is an inventory, not the source of fault sites.

The prose does not give a per-process syscall table for `process`. In
particular it does not prescribe the copy loop's open, read, write and close
sequence, the syscalls for constructing a writable chain inside a masked
directory, or the helper protocol's descriptor and wait calls. The Linux
interface adds names for mount and file primitives, but does not assign
every primitive to a process or prescribe how libc lowers it (e.g. `open`
versus `openat`, `getrlimit` and `setrlimit` versus `prlimit64`). The matrix
assumes a path-bearing call as written, with the first matching occurrence
where the document describes one action. It intentionally reports failed
selection rather than treating a call it did not inject as covered.

Pathless calls cannot be selected with `-P`. Bare
`-f -e inject=unshare:…:when=1` also faults the holder's first `unshare`
before the backend exists. In that case only, a test-local link wrapper
adds an `unshare(0)` in the holder to consume its first injection count.
The trace must show the probe fault and the helper's `CLONE_NEWNS` fault
in different processes. The holder's actual namespace call is unchanged.
Other pathless setup/wait/descriptor calls shared with supervision are not
in the matrix. For path-filtered faults, the check identifies
the runner by host PID; the documented mount, exec and cwd paths select the
other roles, but a path-filtered trace alone does not establish their complete
ancestry. The full traces and live inventories are kept as separate evidence.
