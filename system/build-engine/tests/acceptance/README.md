# Acceptance suite (M0003)

A suite that drives the build engine only through its [command line](../../docs/cli.md) and checks
the results against oracles that do not come from the build engine: independent invocation counters,
the store's test tool, and the same compiler commands run independently with the documented
[execution layout and arguments](../../docs/execution.md). The engine's trace must agree with them.

```sh
system/build-engine/tests/acceptance/run.sh BUILD_ENGINE RUSTC RUN STORE_TOOL WORK [CASE...]
```

`BUILD_ENGINE` is the `hlab-build` executable, `RUSTC` is `RUN/rust/run.sh`, `RUN` is a bootstrap run,
`STORE_TOOL` is the store's `cas-test-tool`, and `WORK` is a directory outside the checkout. Every
path is absolute. The store cases use `git archive HEAD` of this checkout as the workspace and read
its committed `toolchains.sexp`; the invocation counter observes the real launcher's call to `env`
without changing the installed closure. Other cases use fixture catalogs with self-counting launchers.
Fixture build files are stored as `build.sexp.in` so the repository's own workspace never discovers them.

| Case | Checks | Source |
|---|---|---|
| `vectors` | Action bytes and keys equal the [known-answer vectors](../vectors/). | BUILD-ADR-0002 |
| `store` | Empty caches: `content-addressed-store:build` and `content-addressed-store:test` both requested; the static library equals an independent build and the test report an independent run; outputs readable through the store; failing host `rustc` and `cc` first on `PATH` never run. Unchanged rerun: zero requests, outputs restored. Test input changed: only `content-addressed-store:test` runs. Build file comment changed: zero requests. Output removed from the store: only `content-addressed-store:build` runs. Output corrupted: `store-corrupt`, zero requests. Index entry corrupted: `index-corrupt`, zero requests. | Criteria 2, 3; BUILD-ADR-0001, -0002; [execution](../../docs/execution.md) |
| `store-create` | Building with a missing store fails without creating it or requesting an action. Creation requires all options and rejects invalid paths or configuration and existing paths. A build into an explicitly created store succeeds; the store test tool verifies the instance before and after the build. | CONTENT-ADDRESSED-STORE-ADR-0002, -0003; [CLI](../../docs/cli.md#store-creation) |
| `store-layout` | With a warm action cache, removing `objects/blob` produces an `execution` error while opening the store, no cache hit and no launcher request. | CONTENT-ADDRESSED-STORE-ADR-0002; BUILD-ADR-0002 |
| `neighbours` | Other files planted beside a build file (including `BUILD` and case variants of `build.sexp`), `.git` entries and linked directories leave the evaluated bundle unchanged. | BUILD-ADR-0001 |
| `manifest-name` | `BUILD` alone adds no package to the evaluated bundle; a target can still select it as an input. | [Build language](../../docs/language.md#resolution-by-the-core) |
| `manifest-kind` | A symlink, directory or FIFO named `build.sexp` is a `graph` error naming the path for `evaluate`, `plan`, `affected` and `build`; no bundle or plan is emitted and no action is requested. | [Build language](../../docs/language.md#resolution-by-the-core) |
| `producer` | A producer changed without changing its output runs alone; its consumer and an independent target are reused. A hit stores no input; the next miss stores it before running. Changing the runner requests every action. | Criteria 3, 4 |
| `nested` | A nested package around an unchanged source: `affected` lists exactly `p:app`, `p:lib`, `sub:extra`. Adding a matching source keeps the bundle and changes the resolved key. | Criterion 4; BUILD-ADR-0001 |
| `links` | Each rule may link only what the build language allows: forbidden links are `graph` errors with no request, allowed ones build. | [Build language](../../docs/language.md) |
| `failure` | In one process: a failing compilation, its dependent skipped, then a successful action. | [execution](../../docs/execution.md) |
| `live` | A watched file changes during an execution, or coverage is lost: the build fails, the attempt is rejected, its output stays in the store, and a retry requests the action again and succeeds. | Criterion 5; BUILD-ADR-0002 |
| `scratch` | Overlaps, including a symlinked ancestor, a prospective output and a path retargeted between actions, leave protected files untouched. A cache-hit build finishes while another action holds scratch, and a contender using an alias runs only after that action's result. Killing an engine during an action leaves the next build able to replace the stale tree without following nested symlinks. A symlink at `SCRATCH/action` is refused without running the launcher. | [Execution](../../docs/execution.md#scratch-reservation-and-cleanup) |
| `crash` | Killed after each publication step: a later build hits only a renamed entry, otherwise runs again, and always returns the independently built output. | BUILD-ADR-0002 |
| `limits` | Each limit omitted; time exceeded; memory exceeded while reading or after a declaration: the right error, no request, no bundle. The oversized comment leaves the bundle unchanged with a larger memory limit. | BUILD-ADR-0001 |
| `language` | `require`, file I/O, the clock and `eval` are prohibited; iterating a glob is a runtime error; reader extensions and a wrong first line are syntax errors; a missing keyword is invalid. | BUILD-ADR-0001 |
| `toolchains` | Two binaries share a pinned compiler, Zig and runtime but have separate launchers and drivers. Only changing one driver's bytes changes one key in an offline plan, then invokes that driver in a single miss and produces a runnable binary. A driver edit while linking rejects the provisional result and leaves the index unchanged. | [Toolchain identity](../../docs/formats.md#toolchain-identity) |
| `catalog-errors` | Bad fields, unsafe paths and symlinks, overlapping or missing members, a special file, a changed pin snapshot, a non-executable launcher and the wrong platform fail before any request. | [Toolchain catalog](../../docs/formats.md#toolchain-catalog) |

A failure prints `FAIL CASE: CHECK`. The evidence directory keeps each command's output, error,
status, the engine's trace and the launcher log.
