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
hosts read. The build configuration uses the restricted path made by
`bootstrap/tests/restrict-path.sh`. The toolchain root stays visible to the
requests that build inside an environment. The suite prints a verdict for every
selected case and a count.
Selectable case names are below; omit them to run all cases.

| Case | What it checks | M0007 |
|---|---|---|
| `usage` | Command and options; omissions, relative paths, duplicate/unknown options, revision and labels; output `mkdir` refusals. | Command contract |
| `config` | Missing file/final LF/header/limits/library; malformed lines and duplicates independently; precedence. | Command contract |
| `overlaps` | Every ordered pair of request directories in the CLI exclusion rule, with symlink equality and containment, including destinations not yet created and argument/configuration precedence. | Command contract |
| `work-directory` | Foreign files are refused before locking and leave a pre-existing run intact. A directory with only command-owned names is accepted; a regular file is refused. | Command contract |
| `signals` | An inherited ignored `SIGCHLD` does not break the build, package or run waits. A closed pipe ends the build process with `SIGPIPE`; a closed pipe at the command's own write ends the request with `Broken pipe`. | Command contract |
| `planning` | An earlier valid scenario does not run if the later one fails P2–P6. Exact located diagnostics and no test procedures called: a request that includes a nonterminating test is refused within 10 seconds, with a 20-second evaluation limit. | 1, 8 |
| `effects` | With and without its test file, the real build engine evaluates, summarizes and builds the same workspace identically. A pure test library is usable by a build file; a scenario namespace is refused. A package file and a test file that try to reach `test.native` are refused before a build starts. | 8 |
| `installed-evaluates` | Compare the installed engine's bundle exported on stdout, by bytes and digest, with the result of evaluating the same fixture workspace on the host. The report records the installed engine first, then the built engine. Both subsequent requests hit and restore the same tree; only the one on a different scratch path executes build actions. | 2, 8 |
| `ordered-steps` | The report has `zeta` before `alpha`, with each body's log between its own begin and end events. | 3 |
| `fresh-environments` | Three starts; compare the bytes emitted by each command with the expected views of each start, using offsets from the report. Check the absent file in start 2 and the read of the transferred directory in start 3. | 5 |
| `build-systemtest` | One request for all six build scenarios, including `witness-starts`, passes all thirteen tests in label and declaration order. A second request on the same scratch hits all thirteen and restores their files. | 2, 3, 5, 11 |
| `capability` | Absent on a miss, unstated, present, and absent on a hit; output layout, diagnostics, key equality and no supervision on a miss with capability absent or on a hit. | 6 |
| `corpus` | All eight [known-bad corpus rows](../../docs/verification.md#the-known-bad-corpus), including the exact assertion and cause, both deadlines, a sleeping command's helper and runner killed from outside, and a refused capability. Failed runs leave the existing pass index and store unchanged. A repeated failure still runs. | 7, 9, 10 |
| `cleanup` | Kill the command, check its processes and namespaces have ended within 5 seconds and its run directory still matches the live listing, then retry. Also kill the supervisor with the command alive and exhaust the runner's process memory. | 9 |
| `host-paths` | Probe every request path from inside the environment, as well as configured hidden paths. Check the resolved and deduplicated path list, root and `/proc` refusals, and lengths exactly at and one byte above the format bound. | 2 |
| `materialization` | The build subprocess receives exact arguments, an empty environment and `/dev/null`. Edit a source after the build report and verify that the runner uses the previously read bytes. Remove or corrupt a named artifact after the build report; the request fails and removes its run directory. During a live run compare the declaration, sources, runner artifacts and installed package root. | 2, 4 |
| `output-copy` | A synthetic runner writes an oversized statement, two streams, a declared report and an unlisted file. The class uses the bounded read; the copied files have all their original bytes, and the unlisted file is absent. | 7 |
| `reuse` | Every row of the [reuse table](../../docs/cli.md#what-a-second-request-does) together with the repeated failure in `corpus`. This includes the expansion of `step` and changes to `:grace-ms` and `:runner-memory-bytes`. | 4, 6, 7 |
| `distribution` | The five bundle files and their executable flags, the relocated witness, and the incomplete launcher. Repeat with one fault at a time and require exactly the named assertion at its authored place, with `distribution-builds` still passing. For each library separately, load it from its copy outside the moved bundle with loader diagnostics enabled. | 11 |

`observe.pl` reads the wire formats and syscall logs independently of the
product. Each request runs under the harness's child subreaper, which lists
its living descendants when the command ends, even when a tracer is still
collecting. The live snapshot obtains the supervisor from `WORK/run/supervision`, then follows the
live parent/child links in `/proc`. The helper has to have emitted its own
`first PID` record in the traced backend pipe. The observer verifies the start
time again after opening a PID descriptor, and signals through that descriptor.
In particular it never signals processes selected by command name. `strace`
starts its own tracees and never attaches to an existing host process.
The observer compares file and mount listings on every request. For a live
snapshot it keeps namespace descriptors until it has checked membership in
readable processes, so the kernel cannot reuse the recorded identities in
the meantime.
Traced requests check successful creations by the command, holder and supervisor;
publication to the CAS is checked against the store's documented temporary and
blob paths.

Controlled commands write to both streams, fork a background shell and block
on pipes in their environment until the observer acts. The live gate is
bounded by the scenario's 25-second operation timeout and 30-second soft
deadline. Time spent waiting for cold builds is allowed separately: 85 seconds
to find the gate and a 110-second watchdog for an invocation. `build-systemtest`
and `distribution` use a 240-second watchdog because a cold host build precedes
the builds inside the scenario. The two deadline
cases use a 3-second soft deadline plus a 3-second grace, with the
[two-sided bounds](../../docs/verification.md#time) measured from observation of
the supervision record. When all cases pass, the suite removes its own
directory, then removes `WORK` with `rmdir`. If `rmdir` fails, including when
`WORK` still contains other files, the suite reports why and exits 1 even
though every case passed. A case failure keeps the workspace, comparisons,
reports, traces, listings and case log under the printed evidence directory.

The exhaustive per-system-call supervision, pass index and process-backend
matrices have their own harnesses in the engine and backend projects. The
command suite exercises their externally visible contract with the restored
executables. It does not duplicate the [distribution checks of the handoff
replay and the build rule corpus](../../../build-systemtest/README.md#distribution).
It also does not exercise writable options that resolve to `/`, or the
unexpected-exception handler, which has no deterministic trigger in the
command's interface.
