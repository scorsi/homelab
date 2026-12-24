# Supervision acceptance

From the checkout containing the test-engine implementation and tests:

```sh
sh system/test-engine/tests/supervision/run.sh /absolute/hlab-build /absolute/config /absolute/work
```

Use the pinned build engine and its configuration for this checkout. The suite
archives `HEAD` and builds `test-engine:supervision` from the archive, then drives
its restored `test` executable. The other build-action targets are
`test-engine:classification`, `test-engine:work` and `test-engine:statement`.
The tests exit nonzero on failure. The suite prints `PASS` and `FAIL` lines and
preserves its private evidence directory under `WORK` on failure. It removes
that directory on success.

The host must be x86-64 Linux, with readable `/proc` identities for descendants,
`strace` with syscall numbering and injection, Perl, a POSIX shell and the Linux
base utilities (including `unshare`, `timeout`, `mount` and `umount`). It needs
permission to create user, PID, IPC and private mount namespaces without
privilege and to trace its own children. The mount case makes a bind mount only
in a private mount namespace. The build-action tests need the pinned OCaml
toolchain and the same user/PID/IPC namespace support; they call no external
utilities. Neither group treats missing support as a passing case.

## Cases

The lines refer to [`runs.md`, “Checks”](../../docs/runs.md#checks) at `2c7f9e0`.

| Checks line | Case | Where |
|---|---|---|
| 574: no statement, exit 0/3 or signal | `supervision_test.ml`, `run_classes` | Build |
| 575–577: rows 7–12 and mismatches, missing, truncated and linked statement | `supervision_test.ml`, `run_classes` | Build |
| 578: missing or linked result file | `supervision_test.ml`, `run_classes` | Build |
| 579: every classification row without a process | `classification_test.ml`, `classify_checks` | Build |
| 583–586: inherited process state | `supervision_test.ml`, `inheritance` | Build |
| 587–588: failed exec and input preflight | `supervision_test.ml`, `input_checks` | Build |
| 592–593: deadline and detached child | `supervision_test.ml`, `deadlines` | Build |
| 594: pass written before a timeout | `supervision_test.ml`, `deadlines` | Build |
| 595–596: exit before deadline, child gone | `supervision_test.ml`, `deadlines` | Build |
| 600–601: large/small allocations under a bound they exceed | `supervision_test.ml`, `memory_bound` | Build |
| 602: same allocating programs fit a higher bound | `supervision_test.ml`, `memory_bound` | Build |
| 607–608: independent live listing including a detached child | `run.sh`, `started_live`; `list-run.pl` | Host |
| 609–612: kill tracees, then check result and resources | `run.sh`, `kill_live` and `concurrent kill`; `matrix.sh`, `run_kills` | Host |
| 613–615: inject failed calls, diagnose and check resources | `matrix.sh`, `run_faults`, `strace_unique_fault`; see limits below | Host |
| 616: trace file creation under `RUN` | `trace-sites.pl`, `run` audit | Host |
| 621–623: mode 000, target not followed, deep/wide trees; bounded descriptors at depth | `work_test.ml`, `directories`; `run.sh`, `descriptor_bound` lowers `RLIMIT_NOFILE` | Both |
| 624–625: mount and a failed middle directory read | `run.sh`, `mounted_run`; `matrix.sh`, `mid_read` | Host |
| 626–627: next `acquire` after a command dies | `run.sh`, `concurrent kill` | Host |
| 628–629: stale records | `work_test.ml`, `stale_directories` | Build |
| 630: non-directory `WORK/run` | `work_test.ml`, `directories` | Build |
| 634–635: lock waits and then proceeds | `work_test.ml`, `acquire_waits`; `run.sh`, `concurrent release/kill` | Both |
| 636: replacement while waiting for lock | `run.sh`, `concurrent replace` | Host |
| 640: statement vectors | `statement_test.ml` (separate corpus) | Build |
| 641–642: real record matches wire format and live identities | `list-run.pl`; `run.sh`, `started_live` | Host |
| Run fields (the tables at lines 108–145) | `classification_test.ml`, `make_checks` | Build |

## Trace evidence and limits

`trace-sites.pl` reads the C/H/S/X call lists from `runs.md`. The traces supply
Linux syscall numbers, call ordinals and repeated operations, not the list of
required table entries or their diagnostic names. Separate traces cover an
ordinary run, the six wait steps with a live supervisor, and removal. The audit
reports missing table entries and unlisted calls in the traced library phases.
Call names such as `fork`/`clone`, `waitpid`/`wait4`, and `getrlimit`/`prlimit64`
are resolved for Linux. A vDSO `clock_gettime` does not produce a syscall stop.
When absent in the trace, the audit reports it as unobservable. Such a call
cannot be faulted by syscall injection.

The suite uses `strace -f -e inject=unshare:error=EIO:when=1` for the unique H2
call. For shared syscalls, `inject-call.pl` uses syscall-entry stops on the
suite's own tracees to select the documented role and occurrence. `strace -f`
applies the same `when=` rule to every tracee, so a plain `when=N` on `read`,
`close`, or `wait4` can fault a second process. For `close`, the fixture
preserves Linux's descriptor retirement when reporting `EIO`. The injector logs
the selected PID and stop and takes an independent listing at the run's return
when the record exists. It checks traced identities when a fault occurs before
there is a complete record.

`SIGKILL` is delivered at the first traceable call of each reached step.
For C5–C9 those are stops in the command. The holder, supervisor and program
are tested both at their H/S/X steps and during the command's C7 wait. There is
no program to kill at C5 before the fork or after C8 EOF and the supervisor
wait; the matrix does not manufacture those combinations. The concurrent
command case queues the next `acquire` before killing its predecessor.
Killing the supervisor at S1 or S2 can race the holder's H7 reads. The case
requires an infrastructure error with a reason; the document does not say
which reason takes priority in that race.

Some trace sites have no documented injected-error oracle: C13 `close`, S2
`close`/`read`, and the reap in S9. X2 `sigaction` and X3 `umask` are explicitly
non-failing, and `getppid` and `_exit` have no ordinary error return. These
sites are audited when visible; the matrix identifies them as `NO ERROR
ORACLE`. H10 and the S10 outcome write explicitly produce a lost outcome in a
normal fixture. The wait and removal sections name operations in prose; their
individual descriptor calls and libc aliases are not enumerated as a table.
A failure before a direct wait has signaled its live supervisor can leave that
supervisor alive. That case first checks the wait diagnostic, then explicitly
finishes the fixture and checks for residue.
