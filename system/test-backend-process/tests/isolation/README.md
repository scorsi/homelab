# Process backend isolation and fault checks

Run on x86-64 Linux, with `unprivileged-namespaces`, Perl, GNU `find` and
`timeout`, and `strace` with syscall injection and `--kill-on-exit`:

```
sh system/test-backend-process/tests/isolation/run.sh ENGINE CONFIG /absolute/new/work
```

The suite builds and restores `test-backend-process:isolation` and
`test-backend-process:relocatable-probe` from `git archive HEAD` using the
given engine and configuration. Commit the tree before running it. The
relocation check first verifies visibility, then hides the actual OCaml
toolchain, archived checkout and build store. The pinned-loader command
must give `Not_started`; the bundled command must run via `/bin/sh`.
The in-build suite keeps the pinned loader visible and hides fixtures.

## Death and cleanup

`processes.pl` inventories the run by the recorded supervision identity,
namespace IDs and descendant relationships. It rechecks identity before a
pidfd kill and checks the live inventory before allowing the runner to exit
after helper or first-process death. The suite kills:

- the runner after the staged rename during `start`, or after a link has been
  created during `export`, holding the relevant syscall at its exit;
- the runner, helper or first process during `run`, with a detached child live;
- the helper at H6, before it tells the runner the number of the first process.

`start` and `export` run in the runner. Runner deaths require a signaled
infrastructure error; helper and first-process deaths require their distinct
`Lost` texts. The H6 fixture also forces an ordinary helper exit with status
37, to test the missing-report diagnostic independently of a signal.

Cases compare host `/proc/self/mountinfo`, inspect remaining run processes
and namespace members, and compare the names, bytes, modes and change times
of outside fixtures. The full `strace` baselines and death traces audit
successful file-writing calls. These checks do not snapshot unrelated host
filesystems or inspect all namespaces held open by unrelated processes.
Success removes `WORK`; failure leaves it and names the evidence.

## Syscall matrix

`trace-plan.pl` transcribes `docs/process.md`, “What a tracer sees”:
the `open_`, `start`, `read`, `export` and copy sequences, R1–R13, H1–H8,
F1–F10 and K1–K6. `trace-call.pl` records each syscall's role, rank, path
and pipe identity in a real supervised operation. `compare-*` aligns each
process's ordered calls with the plan. It reports every missing or extra
entry and emits cases only for aligned documented sites. A difference
fails the comparison even when an aligned fault can still be tested.
To print the expected plan alone:

```
perl trace-plan.pl run normal /example/work/run /example/fixtures
```

The fixtures give the copy a nested directory and short files, an export
a symlink, and `start` a staged directory under a missing parent. Other
runs exercise empty input, timeout teardown, the first process killed
before mount preparation, and draining after the helper has ended.
The runner's polling, pipe traffic, and the cleanup of children can
repeat; the plan matches the documented calls in their corresponding
blocks rather than assuming a scheduler-dependent count. For these blocks
the replay counts occurrences within the documented step and pipe as well
as recording their raw rank. Every poll is compared, and the fault is
injected on the first poll of each documented waiting step. The drain
fixture lets the helper end before
failing the first R10 poll, so R12 has bytes to copy. A bounded timeout
exercises teardown; a pair of simulated `pidfd_send_signal` failures
exercises the fallback `kill`.

The matrix uses `EIO` for general faults and `EACCES` on the source side
of `export`. The latter must give `No_access` with the relative path.
K5/K6 require `Not_started`; `open_` returns its own error. The rows whose
failures the document excludes are still compared. A failed report write
that cannot report itself is checked through the helper's exit diagnostic.

The unique `mount` and `mount_setattr` calls use
`strace -f -e inject=CALL:error=EIO:when=N`. As in
`test-engine/tests/supervision`, the H3 cross-check uses the same mechanism.
For H3 only, the holder spends its first injection count on a test-local
`unshare(0)`.
For calls shared by several roles, the tracer uses the same ptrace
interface as `test-engine/tests/supervision/inject-call.pl` and follows
only its own fixture. `strace`'s `when=N` count is per tracee but its
rule applies to all of them. A simulated `close` fault retires the fd
first, as Linux does when close reports an I/O error.

The tables do not specify paths for the two read-only closes in a copy,
or how many poll and read calls a particular scheduling produces. The
matcher compares the close calls in place and leaves their path order
unspecified. It checks the optional fourth `dup3` of K1. The two
signal-mask calls written in R4 are in addition to the libc calls around
`clone` described above the tables. The plan treats the R13 pidfds as
read-only handles; their closes are compared and are not injected.
The fallback assumptions are explicit in the plan: H6 is covered by the
rule for H1–H7 failures; H8 and F10 cannot report their own failed write.
F10 still ends with status zero, and an expired run takes precedence over
the helper's diagnostic.
