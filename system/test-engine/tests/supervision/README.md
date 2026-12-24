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
other processes. The untraced S4 fixture needs unprivileged seccomp filters.
A mount test makes a bind mount only in its private mount namespace. The
build-action tests need the pinned OCaml toolchain and user, PID and IPC
namespaces; they call no external utilities.

## Cases

Line numbers refer to [`runs.md`, “Checks”](../../docs/runs.md#checks) at `7177e32`.

| Checks lines | Case | Where |
|---|---|---|
| 930–934 | Unstated and stated endings, disagreeing and malformed statements, missing and linked results: `supervision_test.ml`, `run_classes` | Build |
| 935 | All 15 rows and the statement precondition: `classification_test.ml`, `classify_checks`; `make_checks` also covers run fields | Build |
| 939–944 | Program inheritance, failed exec, bytewise depth-first input preflight and multiline exec diagnostic: `supervision_test.ml`, `inheritance`, `input_checks` | Build |
| 945–946 | Killed before the exec marker with and without a declared statement: `matrix.sh`, `run_kills`, `plain_preexec` | Host |
| 950–954 | Deadline and detached child, prewritten pass, and normal exit with a child: `supervision_test.ml`, `deadlines`; `matrix.sh`, `start_deadline` holds X4 before exec | Both |
| 958–962 | Large and small allocations over and under the bound; limit too low even for startup: `supervision_test.ml`, `memory_bound` | Build |
| 967–968 | Strict supervision record and live listing including detached child: `run.sh`, `started_live`; `list-run.pl` | Host |
| 969–975 | Kills at C/H/S/X steps, both sides of the ready handshake, supervisor after its report and holder after writing a successful outcome: `matrix.sh`, `run_kills`; `run.sh`, `kill_live`, `concurrent kill` | Host |
| 976–979 | Documented calls, one EIO at a time, ignored H4 closes and reason precedence: `trace-sites.pl`, `matrix.sh`, `run_faults`, `strace_unique_fault`, `precedence`, `prefer_start_report`; `wait_passive` shows a live wait kills nothing | Host |
| 980–983 | Handler, ignored and blocked signals, a signal to PID 1, and ignored `SIGCHLD`: `supervision_test.ml`, `inheritance`; `run.sh`, `signal_state` | Both |
| 984–985 | Repeated forks under a continuous signal sender: `supervision_test.ml`, `signals_during_forks`; bounded pre-clone witness: `matrix.sh`, `signal_before_clone` | Both |
| 986–987 | Signal to a dedicated command group leaves the holder in its own group and the live run intact: `run.sh`, `command_group_signal` | Host |
| 988–989 | Untraced S4 `EIO` and exact supervisor outcome: `matrix.sh`, `start_read_without_trace`; `fail-start-read.pl` | Host |
| 990–992 | Links or directories replacing `out`, `statement`, a result, `stdout` or `supervision`; a regular file replacing `stdout`: `supervision_test.ml`, `replaced_entries`; `matrix.sh`, `replacement`; `trace-sites.pl`, link audit | Both |
| 993 | Every creator in the normal run fixture stays under `RUN`: `trace-sites.pl`, run audit | Host |
| 998–1000 | Mode 000, target not followed, deep and wide trees, bounded descriptors and reopening at the 33rd level: `work_test.ml`, `directories`; `run.sh`, `descriptor_bound`; `trace-sites.pl`, `reopen`; `matrix.sh`, `reopen_fault` | Both |
| 1001–1002 | Bind mount and failed middle directory read: `run.sh`, `mounted_run`; `matrix.sh`, `mid_read` | Host |
| 1003–1004 | Contender queues for the lock before the command dies: `run.sh`, `concurrent kill` | Host |
| 1005–1007 | Stale records (including other versions, unreadable files, links, directories and pipes) and a reused PID: `work_test.ml`, `stale_directories` | Build |
| 1008–1011 | Program-created non-records and mismatched records: `supervision_test.ml`, `record_removal`; forged live identity, exact wait bound and I/O-error refusal: `matrix.sh`, `forged_wait`; unreadable and other-version records naming a live subject: `ignore_live_record` | Both |
| 1012–1014 | Closed result permissions fail; both original streams are restored to mode `0600`: `supervision_test.ml`, `permissions` | Build |
| 1015 | Non-directory `WORK/run` is refused and left untouched: `work_test.ml`, `directories` | Build |
| 1019–1021 | Lock wait, release, owner death and path replacement: `work_test.ml`, `acquire_waits`; `run.sh`, `concurrent` | Both |
| 1025–1027 | Statement vectors in `statement_test.ml`; live identities and record format in `list-run.pl`, `started_live` | Both |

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
which can be denied on systems using Yama. A syscall stop can go stale between
`waitpid` and `PTRACE_GET_SYSCALL_INFO` when the kernel is killing the tracee.
The controller requires the terminal wait status before considering it gone.

The handshake tests hold one tracee at an entry stop until another reaches its
specified entry or exit, then kill the selected tracee and release the peer
after the death is reported. The H9 and H11 cases thus exercise the holder's
actual `readlink` and start-pipe errors. S12-after-report and H15 stop at
`exit_group` entry; the tests check the outcome bytes as well as the non-pass
result. The start-deadline case holds X4 without letting the program reach the
marker. Killing at X6 means killing at the marker write's entry, before `x`
can be sent. The interval after the marker and before `execve` is not asserted.
Separate pairs give S4 an I/O error while the holder is stopped at H9, H10
or H11. The result and the exact outcome bytes must name the supervisor's
`read`. An inherited seccomp filter also fails the one-byte read from the
start-pipe descriptor without a tracer controlling the process schedule.
An error at C12's `pidfd_open` requires the command to reopen the boot ID
file, the first call of the wait.
The command-signal case observes the command's PID in its handler witness
before the C7 clone. The build fixture exercises repeated forks under signal
delivery without assuming that any particular arrival occupied an OCaml
runtime pending-signal slot.

The ordinary command trace reaches C12 with the supervisor already reaped.
A separate direct wait on a terminated, unreaped fixture subject exposes all
the wait calls and gives stable ranks. The live passive-wait case confirms
that a wait blocks until the supervisor ends and does not kill it. The direct
wait error cases confirm that the live subject remains and then release it
through its ordinary fixture gate. A different fixture has the program write
a record matching a separately owned live subject. The trace checks the
timeout passed to `pselect6` during removal; elapsed-time checks allow for the
rest of removal and for tracing. A separate injection there must report
the I/O error and leave the directory available for retry. The subject
must survive both cases. A mode-000 record and a record with another
version naming the same kind of subject must skip the wait entirely.

The two error cases explicitly different from a call-naming diagnostic are
H14 (`no outcome: the holder exited with status 1`) and S12
(`supervisor: exited with status 1`). A failed pipe-end close counts, and
read-only and return-time closes are outside the error matrix. The H4 closes
each get a separate positive check: injecting `EIO` does not replace the
successful outcome. The removal trace distinguishes the walker’s `RUN`
descriptor from the one already held by `prepare`, and requires both to be
closed. The boundary fixture descends through 33 directories below `RUN`;
the least-deep `work` descriptor must be evicted during the 33rd directory’s
setup, then reopened relative to `RUN` on the way back. The separate very
deep fixture exercises paths longer than one `openat2` pathname.
