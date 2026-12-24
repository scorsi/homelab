# Supervision acceptance

From the checkout containing the implementation and tests:

```sh
sh system/test-engine/tests/supervision/run.sh /absolute/hlab-build /absolute/config /absolute/work
```

The suite builds `test-engine:supervision` from `git archive HEAD` using the
specified engine and configuration, then drives its restored `test` executable.
The other build-action targets are `test-engine:classification`, `test-engine:work`
and `test-engine:statement`. The suite prints `PASS` and `FAIL` lines, returns
nonzero on failure, and prints the pathname of the private evidence directory.
It removes that directory on success.

The host must be x86-64 Linux, with readable `/proc` identities for descendants,
`strace` with syscall numbering and injection, core Perl, a POSIX shell and the
Linux base utilities (`unshare`, `timeout`, `mount` and `umount` included).
The suite needs unprivileged user, PID, IPC and private mount namespaces and
permission to trace its own children. It does not need permission to attach to
other processes. A mount test makes a bind mount only in its private mount
namespace. The build-action tests need the pinned OCaml toolchain and user,
PID and IPC namespaces; they call no external utilities.

## Cases

Line numbers refer to [`runs.md`, “Checks”](../../docs/runs.md#checks) at `c991673`.

| Checks lines | Case | Where |
|---|---|---|
| 876–880 | Unstated and stated endings, disagreeing and malformed statements, missing and linked results: `supervision_test.ml`, `run_classes` | Build |
| 881 | All 15 rows and the statement precondition: `classification_test.ml`, `classify_checks`; `make_checks` also covers run fields | Build |
| 885–890 | Program inheritance, failed exec, bytewise depth-first input preflight and multiline exec diagnostic: `supervision_test.ml`, `inheritance`, `input_checks` | Build |
| 891–892 | Killed before the exec marker with and without a declared statement: `matrix.sh`, `run_kills`, `plain_preexec` | Host |
| 896–900 | Deadline and detached child, prewritten pass, and normal exit with a child: `supervision_test.ml`, `deadlines`; `matrix.sh`, `start_deadline` holds X4 before exec | Both |
| 904–908 | Large and small allocations over and under the bound; limit too low even for startup: `supervision_test.ml`, `memory_bound` | Build |
| 913–914 | Strict supervision record and live listing including detached child: `run.sh`, `started_live`; `list-run.pl` | Host |
| 915–921 | Kills at C/H/S/X steps, both sides of the ready handshake, supervisor after its report and holder after writing a successful outcome: `matrix.sh`, `run_kills`; `run.sh`, `kill_live`, `concurrent kill` | Host |
| 922–925 | Documented calls, one EIO at a time, and reason precedence: `trace-sites.pl`, `matrix.sh`, `run_faults`, `strace_unique_fault`, `precedence`; `wait_passive` shows a live wait kills nothing | Host |
| 926–929 | Handler, ignored and blocked signals, a signal to PID 1, and ignored `SIGCHLD`: `supervision_test.ml`, `inheritance`; `run.sh`, `signal_state` | Both |
| 930–932 | Links or directories replacing `out`, `statement`, a result, `stdout` or `supervision`; a regular file replacing `stdout`: `supervision_test.ml`, `replaced_entries`; `matrix.sh`, `replacement`; `trace-sites.pl`, link audit | Both |
| 933 | Every creator in the normal run fixture stays under `RUN`: `trace-sites.pl`, run audit | Host |
| 938–940 | Mode 000, target not followed, deep and wide trees, bounded descriptor usage: `work_test.ml`, `directories`; `run.sh`, `descriptor_bound` | Both |
| 941–942 | Bind mount and failed middle directory read: `run.sh`, `mounted_run`; `matrix.sh`, `mid_read` | Host |
| 943–944 | Contender queues for the lock before the command dies: `run.sh`, `concurrent kill` | Host |
| 945–947 | Stale records (including links and directories), a reused PID, and non-directory `WORK/run`: `work_test.ml`, `stale_directories`, `directories` | Build |
| 951–953 | Lock wait, release, owner death and path replacement: `work_test.ml`, `acquire_waits`; `run.sh`, `concurrent` | Both |
| 957–959 | Statement vectors in `statement_test.ml`; live identities and record format in `list-run.pl`, `started_live` | Both |

## Trace evidence

`trace-sites.pl` expands **What a tracer sees**, including the parent and child
calls around `clone`, and the documented wait and removal tables. It compares
each process's calls in order, within the driver's phase markers, and reports
the role, position, expected call and observed call for mismatches. Loop counts
follow the kernel's returned batches and EOF. For removal, the order between
siblings is immaterial, but every fixture entry must be visited once. No libc
name is substituted for a traced syscall. Runtime calls excluded by the
specification do not count as sites in the matrix. The trace supplies syscall
numbers and concrete fixture paths; ranks are counted through the documented
sequence, including calls that are outside the error matrix.

The fixed H3 case uses `strace -f -e inject=unshare:error=EIO:when=1`. For shared
syscalls, `inject-call.pl` selects the documented role and occurrence among its
own tracees. A `strace -f` rule would apply the same `when=` to every role,
including multiple readers, writers and closers. The injector preserves
Linux's descriptor retirement when returning `EIO` from `close`. For lock and
wait witnesses, it confirms that its own tracee is asleep in the expected
syscall. This avoids reading `/proc/PID/syscall` from a sibling `grep` process,
which can be denied on systems using Yama.

The handshake tests hold one tracee at an entry stop until another reaches its
specified entry or exit, then kill the selected tracee and release the peer
after the death is reported. The H9 and H11 cases thus exercise the holder's
actual `readlink` and start-pipe errors. S12-after-report and H15 stop at
`exit_group` entry; the tests check the outcome bytes as well as the non-pass
result. The start-deadline case holds X4 without letting the program reach the
marker. Killing at X6 means killing at the marker write's entry, before `x`
can be sent. The interval after the marker and before `execve` is not asserted.

The ordinary command trace reaches C12 with the supervisor already reaped.
A separate direct wait on a terminated, unreaped fixture subject exposes all
the wait calls and gives stable ranks. The live passive-wait case confirms
that a wait blocks until the supervisor ends and does not kill it. The direct
wait error cases confirm that the live subject remains and then release it
through its ordinary fixture gate. The stale-record tests use mismatches and
non-records; they make no assertion about a deliberately forged match to a live
process.

The two error cases explicitly different from a call-naming diagnostic are
H14 (`no outcome: the holder exited with status 1`) and S12
(`supervisor: exited with status 1`). A failed pipe-end close counts, and
read-only and return-time closes are outside the matrix. The H4 map files are
written files, so the suite treats their closes as failures and uses the path
by which each file was opened. The waits and cleanup use separate traces for
branches the ordinary run cannot reach.
