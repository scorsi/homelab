# Acceptance suite

A suite that drives the build engine only through its [command line](../../docs/cli.md) and checks
the results against oracles that do not come from the build engine: independent invocation counters,
the store's test tool, and the same compiler commands run independently with the documented
[execution layout and arguments](../../../build-engine/docs/execution.md). The engine's trace must agree with them.

```sh
system/build-cli/tests/acceptance/run.sh BUILD_ENGINE RUSTC RUN STORE_TOOL WORK [CASE...]
```

[`../verify.sh`](../verify.sh) runs the full suite with the engine and `cas-test-tool` restored
from their manifest targets. To replay individual cases, use the `Rebuilt engine:` and
`Store test tool:` paths it prints (the store's [verification](../../../../foundation/content-addressed-store/README.md#build-and-check)
also prints a restored `cas-test-tool`). Keep the rebuilt engine with its sibling runtime files.
`RUSTC` is `RUN/rust/run.sh`, `RUN` is the absolute bootstrap run directory, and `WORK` is a private
directory outside the checkout. Every path is absolute. The store cases use `git archive HEAD`
of this checkout as the workspace and read
its committed `toolchains.sexp`; the invocation counter observes the real launcher's call to `env`
without changing the installed closure. Other cases use fixture catalogs with self-counting launchers.
Fixture build files are stored as `build.sexp.in` so the repository's own workspace never discovers them.
Perl reads the compile index entry so `cas-test-tool` can fetch the internal test executable
without using the engine or comparing a copy left behind in scratch.

| Case | Checks | Source |
|---|---|---|
| `vectors` | Action bytes and keys equal the [known-answer vectors](../../../build-engine/tests/vectors/). | BUILD-ADR-0002 |
| `store` | Empty caches: three requests (static library, test compile, test run). Library and internal executable equal independent rustc builds, test exit and both streams match an independent execution (only libtest's summary duration is normalized), and host tools never run. Warm: zero requests, outputs restored. Embedded test input changed: only test compile and run execute. Build file comment changed: zero requests. Output removed from the store: only the library is rebuilt. Corrupt output/index: no execution request. | Criteria 2, 3; BUILD-ADR-0001, -0002; [execution](../../../build-engine/docs/execution.md) |
| `c-abi` | Build and run the store's C caller without an OCaml toolchain. Require separate compile/link and run actions on a cold build and no requests on a warm build. Refuse the OCaml toolchain and the removed `c-object` rule before execution. | [C ABI tests](../../../build-engine/docs/rules.md#c-abi-tests) |
| `exports` | The store's header is exported byte-for-byte, with no toolchain or action. Editing it changes its reference but not the archive's action key. A cross-project alias resolves to a C header (rejected by Rust), must be explicit, and never widens visibility. | HOMELAB-ADR-0003, -0005; CONTENT-ADDRESSED-STORE-ADR-0003 |
| `store-create` | Building with a missing store fails without creating it or requesting an action. Creation requires all options and rejects invalid paths or configuration and existing paths. A build into an explicitly created store succeeds; the store test tool verifies the instance before and after the build. | CONTENT-ADDRESSED-STORE-ADR-0002, -0003; [CLI](../../docs/cli.md#store-creation) |
| `store-layout` | With a warm action cache, removing `objects/blob` produces an `execution` error while opening the store, no cache hit and no launcher request. | CONTENT-ADDRESSED-STORE-ADR-0002; BUILD-ADR-0002 |
| `neighbours` | Other files planted beside a build file (including `BUILD` and case variants of `build.sexp`), `.git` entries and linked directories leave the evaluated bundle unchanged. | BUILD-ADR-0001 |
| `manifest-name` | `BUILD` alone adds no package to the evaluated bundle; a target can still select it as an input. | [Build language](../../../build-lang/docs/language.md#resolution-by-the-core) |
| `manifest-kind` | A symlink, directory or FIFO named `build.sexp` is a `graph` error naming the path for `evaluate`, `plan`, `affected` and `build`; no bundle or plan is emitted and no action is requested. | [Build language](../../../build-lang/docs/language.md#resolution-by-the-core) |
| `producer` | A producer changed without changing its output runs alone; its consumer and an independent target are reused. A hit stores no input; the next miss stores it before running. Changing the runner requests every action. | Criteria 3, 4 |
| `nested` | A new nested project is rejected. Adding a matching source without a new project keeps the bundle and changes the resolved key. The boundary suite separately checks exclusion of nested package inputs by the resolver. | BUILD-ADR-0001; HOMELAB-ADR-0004 |
| `links` | Each rule may link only what the build language allows: forbidden links are `graph` errors with no request, allowed ones build. | [Build language](../../../build-lang/docs/language.md) |
| `products` | Product selection builds all member targets, including tests, and reuses them from a declaration bundle. Public aliases work across products and layers, and product visibility works for siblings only. Missing or invalid aliases, duplicate names, private direct or forwarded links, and invalid layer or layout are rejected before execution. A legal product move preserves action keys; alias retargeting affects consumers through their resolved edges. | HOMELAB-ADR-0003, -0004 |
| `crate-chain` | Independent Rust invocations check compiled libraries, executable and test harness through transitive and direct externs, including explicit features/cfgs. Both test streams and exit status have an independent run oracle. An incomplete offline plan stays pending and the complete compile plan has the executed key. A second binary uses two native archives in declared order and matches an independent link; renaming an archive producer preserves the consumer's action bytes and cache hit. | [Command line](../../docs/cli.md), [Execution](../../../build-engine/docs/execution.md) |
| `test-stages` | A failed run matches the standalone harness's failure and preserves compilation. Changing only a declared runtime file hits compile and executes run. Changing only a declared, unused compile input requests a new compile but its executable ref is identical and the original run hits. A compile failure makes no run request. | [Rust operations](../../../build-engine/docs/execution.md#rust-operations) |
| `failure` | In one process: a failing compilation, its dependent skipped, then a successful action. | [execution](../../../build-engine/docs/execution.md) |
| `live` | A watched file changes during an execution, or coverage is lost: the build fails, the attempt is rejected, its output stays in the store, and a retry requests the action again and succeeds. | Criterion 5; BUILD-ADR-0002 |
| `scratch` | Overlaps, including a symlinked ancestor, a prospective output and a path retargeted between actions, leave protected files untouched. A cache-hit build finishes while another action holds scratch, and a contender using an alias runs only after that action's result. Killing an engine during an action leaves the next build able to replace the stale tree without following nested symlinks. A symlink at `SCRATCH/action` is refused without running the launcher. | [Execution](../../../build-engine/docs/execution.md#scratch-reservation-and-cleanup) |
| `crash` | Killed after each publication step: a later build hits only a renamed entry, otherwise runs again, and always returns the independently built output. | BUILD-ADR-0002 |
| `limits` | Each limit omitted; time exceeded; memory exceeded while reading or after a declaration: the right error, no request, no bundle. The oversized comment leaves the bundle unchanged with a larger memory limit. | BUILD-ADR-0001 |
| `language` | `require`, file I/O, the clock and `eval` are prohibited; iterating a glob is a runtime error; reader extensions and a wrong first line are syntax errors; a missing keyword is invalid. | BUILD-ADR-0001 |
| `toolchain-scope` | Omitting the root of a toolchain used by another package does not prevent planning or building the requested target. Covering both targets instead fails before emitting actions or requesting execution. | [Command line](../../docs/cli.md#configuration) |
| `toolchains` | Two binaries share a pinned compiler, Zig and runtime but have separate launchers and drivers. Only changing one driver's bytes changes one key in an offline plan, then invokes that driver in a single miss and produces a runnable binary. A driver edit while linking rejects the provisional result and leaves the index unchanged. | [Toolchain identity](../../../build-engine/docs/formats.md#toolchain-identity) |
| `catalog-errors` | Bad fields, unsafe paths and symlinks, overlapping or missing members, a special file, a changed pin snapshot, a non-executable launcher and the wrong platform fail before any request. | [Toolchain catalog](../../../build-engine/docs/formats.md#toolchain-catalog) |
| `ocaml-discovery` | Independently parse the pinned compiler's module report against hand-written names, and compare its bytes to the internal CAS artifact. Check offline pending/assumed stages, cold and warm execution, and a body edit with a different key but the same report. Refuse an incomplete report on a valid cache hit, oversized assumptions, unknown modules, cycles and name collisions. The boundary suite checks the backend graph and mounts against hand-written edges and uses a synthetic non-OCaml backend to exercise a follow-up action. | [OCaml discovery and compilation](../../../build-engine/docs/rules.md#ocaml-discovery-and-compilation) |
| `ocaml-compilation` | Compare every exported artifact of the witness with the pinned compiler run independently in the same layout. Count real launcher invocations for an equivalent body edit, changed native approximation, changed interface, comment edit, and both local and linked opaque producers. Prove that a separately compiled interface is enforced and a cycle through native CMXs is refused. | [OCaml discovery and compilation](../../../build-engine/docs/rules.md#ocaml-discovery-and-compilation) |
| `ocaml-native` | Build and measure a cold OCaml binary and test linked with `unix.cmxa`, three OCaml archives (one containing a Zig C stub) and the store's exported C archive. Independently compare native archives, both executables and the test streams. Changing only test export policy restores the same executable and logs without execution. Check that C symbol wrapping affects only the test link and reject malformed wrap declarations before execution. Exercise a forwarded CMI, ordered archives, a runtime-only edit, a header comment leaving the archive and link reusable, a meaningful header edit rebuilding the archive and link, and refusing to compile without the header link. | [OCaml archives, links and tests](../../../build-engine/docs/rules.md#ocaml-archives-links-and-tests) |
| `distribution` | Restore a relocatable OCaml binary and compare its five files with a build from a different scratch root, store and index. Check file types and modes, pinned runtime bytes, ELF headers, and absence of embedded build paths. Copy the bundle to a path with spaces and library-list separators; run it with the original build paths bind-masked, check its arguments and loaded libraries, and refuse a missing bundled DSO. Requires `mount` and unprivileged user and mount namespaces (`unshare -Urm`). | [OCaml archives, links and tests](../../../build-engine/docs/rules.md#ocaml-archives-links-and-tests) |
| `read-only-toolchains` | From an empty store and index, link an OCaml test and a Rust binary with the bootstrap run bind-mounted read-only. Requires `mount` and `unshare`; explicitly skips if unprivileged user namespaces are unavailable. | BUILD-ADR-0003 |

A failure prints `FAIL CASE: CHECK`. The evidence directory keeps each command's output, error,
status, the engine's trace and the launcher log.

To observe the `ocaml-native` case's first C stub compile with `strace`, set
`HLAB_ACCEPTANCE_STRACE` to its absolute executable path before running the case. The test
records file accesses, requires a successful open of the mounted `hlab-cas.h` and a pinned
OCaml header, and refuses accesses to the checkout or fixture workspace. This observation is
not a sandbox and is not required on hosts without `strace`. Use an untraced run for the cold
timing; the test prints elapsed wall time and the number of executable link requests.
