# Test command acceptance

```sh
run.sh HLAB-BUILD HLAB-PACKAGE TEST-COMMAND TOOLCHAINS CAS-TEST-TOOL WORK [CASE...]
```

Give absolute paths to the restored launchers with their runtime siblings,
the pinned bootstrap toolchain directory, and a directory outside the
checkout and toolchains. Use a Linux x86-64 host with unprivileged user, PID,
IPC and mount namespaces, and with `strace`, Perl and the base shell utilities
available. Setup is part of each check: lack of a fixture, trace or required
host capability fails the case. The suite archives the current `HEAD` and makes
a disposable workspace for each case. It adds `corpus-systemtest` to those
workspaces and renames its `*.fixture` declarations to the names that their
hosts read. The suite prints a verdict for every selected case and a count.
Selectable case names are below; omit them to run all cases.

| Case | What it checks | M0007 |
|---|---|---|
| `usage` | Command and options; omissions, relative paths, duplicate/unknown options, revision and labels; output `mkdir` refusals. | Command contract |
| `config` | Missing file/final LF/header/limits/library; malformed lines and duplicates independently; precedence. | Command contract |
| `overlaps` | Every ordered pair of request directories in the CLI exclusion rule, with symlink equality and containment, including destinations not yet created and argument/configuration precedence. | Command contract |
| `work-directory` | Foreign files are refused before locking and leave a pre-existing run intact. A directory with only command-owned names is accepted; a regular file is refused. | Command contract |
| `signals` | An inherited ignored `SIGCHLD` does not break the build, package or run waits. A closed pipe ends the build process with `SIGPIPE`; a closed pipe at the command's own write ends the request with `Broken pipe`. | Command contract |
| `planning` | An earlier valid scenario does not run if the later one fails P2–P6. Exact located diagnostics for missing/inaccessible targets, missing/unheld tests, unknown operation, arity, undeclared environment, namespace/backend refusals, a top-level call without a capability, absent artifact and absent package. | 1, 8 |
| `effects` | With and without its test file, the real build engine evaluates, summarizes and builds the same workspace identically. A pure test library is usable by a build file; a scenario namespace is refused. A package file and a test file that try to reach `test.native` are refused before a build starts. | 8 |
| `installed-evaluates` | The cold report records two successful evaluations: the installed engine first, then the built engine. A second request with the same scratch and a duplicate label executes no build action. A request on another scratch path runs the builds again. Both subsequent requests start no test and restore the same tree. The trace checks the command's own opens against the build index, scratch and trace. | 2, 8 |
| `ordered-steps` | The report has `zeta` before `alpha`, with each body's log between its own begin and end events. | 3 |
| `fresh-environments` | Three starts, the independent initial state and explicit transfer checked by the scenario; the report records the missing file and the read from the transferred directory. | 5 |
| `build-systemtest` | One request for all four build scenarios passes in bytewise label order. A second request on the same scratch hits all four and restores their files. | 2, 3, 5, 11 |
| `capability` | Absent on a miss, unstated, present, and absent on a hit; output layout, diagnostics, key equality and no supervision on a miss with capability absent or on a hit. | 6 |
| `corpus` | All eight [known-bad corpus rows](../../docs/verification.md#the-known-bad-corpus), including the exact assertion and cause, both deadlines, a sleeping command's helper and runner killed from outside, and a refused capability. Failed runs leave the existing pass index and store unchanged. A repeated failure still runs. | 7, 9, 10 |
| `cleanup` | Kill the command and retry immediately on its work directory; kill the supervisor; exhaust the runner's process memory. Confirm the fixture was live before acting and check reports, files, lock, recorded processes and mounts after the endings. | 9 |
| `host-paths` | Check the complete materialized path list (resolved, sorted, deduplicated and with missing paths omitted), the empty directory/file seen through symlinks and directly, root and `/proc` refusals, and lengths exactly at and one byte above the format bound. | 2 |
| `materialization` | The build subprocess receives exact arguments, an empty environment and `/dev/null`. Edit a source after the build report and verify that the runner uses the previously read bytes. Remove or corrupt a named artifact after the build report; the request fails and removes its run directory. During a live run compare the declaration, sources, runner artifacts and installed package root. | 2, 4 |
| `output-copy` | A synthetic runner writes an oversized statement, two streams, a declared report and an unlisted file. The class uses the bounded read; the copied files have all their original bytes, and the unlisted file is absent. | 7 |
| `reuse` | Every row of the [reuse table](../../docs/cli.md#what-a-second-request-does) together with the repeated failure in `corpus`: compare the exact set of changed keys or rerun verdicts, including helper, scenario macro, core, field, independently rebuilt identical artifact, changed artifact and package, runner rebuild, paths, eviction and corrupt pass entry. | 4, 6, 7 |
| `distribution` | The relocated command and intentionally incomplete distribution, with each observable moved shell fault injected independently: wrong invocation name, changed argument, dropped empty argument, either library's missing init trace, and incorrect status, stdout or diagnostic for the incomplete bundle. | 11 |

`observe.pl` reads the three wire formats and syscall logs independently of the
product. It obtains the supervisor from `WORK/run/supervision`, then follows the
live parent/child links in `/proc`. The helper has to have emitted its own
`first PID` record in the traced backend pipe. The observer verifies the start
time again after opening a PID descriptor, and signals through that descriptor.
In particular it never signals processes selected by command name. `strace`
starts its own tracees and never attaches to an existing host process.
The cleanup cases check the independently recorded process identities, treating
a reaped or dead zombie as gone, and inspect mounts and files under the work
directory. A process seen in a live command must have its own mount namespace
with the expected mounts under the work directory.

Controlled commands write to both streams, fork a background shell and block
on pipes in their environment until the observer acts. The live gate is
bounded by the scenario's 25-second operation timeout and 30-second soft
deadline. Time spent waiting for cold builds is allowed separately: 85 seconds
to find the gate and a 110-second watchdog for an invocation. The two deadline
cases use a 3-second soft deadline plus a 3-second grace; the observer leaves
10 seconds of extra margin for scheduling and collection. Success removes the
suite directory. A failure keeps the workspace, byte comparisons, reports,
traces, listings and the case log under the printed evidence directory.

The exhaustive per-system-call supervision, pass index and process-backend
matrices have their own harnesses in the engine and backend projects. The
command suite exercises their externally visible contract with the restored
executables. It does not duplicate the handoff replay or the distribution
checks that [stay in the build shell suite](../../../build-systemtest/README.md#distribution).
It also does not exercise writable options that resolve to `/`, or the
unexpected-exception handler, which has no deterministic trigger in the
command's interface.
