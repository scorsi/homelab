# Acceptance suite

A suite that drives the build engine only through its [command line](../../docs/cli.md) and checks
the results against oracles that do not come from the build engine: independent invocation counters,
the store's test tool, and the same compiler commands run independently with the documented
[execution layout and arguments](../../../build-engine/docs/execution.md). The engine's trace must agree with them.

```sh
system/build-cli/tests/acceptance/run.sh BUILD_ENGINE RUSTC RUN STORE_TOOL WORK [--skip-directory-listing-errors] [CASE...]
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
The archived checkout uses its own language library and build vocabulary; fixture workspaces name
the checkout's library and vocabulary projects by absolute paths in configuration version 3.
Perl reads the compile index entry so `cas-test-tool` can fetch the internal test executable
without using the engine or comparing a copy left behind in scratch.

[`build-systemtest:distribution`](../../../build-systemtest/README.md#distribution) covers building,
restoring and running a relocatable OCaml bundle.

| Case | Checks | Source |
|---|---|---|
| `vectors` | Action bytes and keys equal the [known-answer vectors](../../../build-engine/tests/vectors/). | BUILD-ADR-0002 |
| `store` | Empty caches: three requests (static library, test compile, test run). Library and internal executable equal independent rustc builds, test exit and both streams match an independent execution (only libtest's summary duration is normalized), and host tools never run. Warm: zero requests, outputs restored. Embedded test input changed: only test compile and run execute. Build file comment changed: zero requests. Output removed from the store: only the library is rebuilt. Corrupt output/index: no execution request. | Criteria 2, 3; BUILD-ADR-0001, -0002; [execution](../../../build-engine/docs/execution.md) |
| `c-abi` | Build and run the store's C caller without an OCaml toolchain. Require separate compile/link and run actions on a cold build and no requests on a warm build. Refuse per-target toolchain selection and the removed `c-object` rule before execution. | [C ABI tests](../../../build-engine/docs/rules.md#c-abi-tests) |
| `exports` | The store's header is exported byte-for-byte, with no toolchain or action. Editing it changes its reference but not the archive's action key. A public export reaches Rust's header kind check; the same label is refused without an export or with only product visibility. | HOMELAB-ADR-0003, -0005; CONTENT-ADDRESSED-STORE-ADR-0003 |
| `store-layout` | With a warm action cache, removing `objects/blob` produces an `execution` error while opening the store, no cache hit and no launcher request. | CONTENT-ADDRESSED-STORE-ADR-0002; BUILD-ADR-0002 |
| `products` | Product selection builds all member targets, including tests, and reuses them from a declaration bundle. Public exports work across products and layers, and product exports work for siblings only. Duplicate export metadata, an exported definition marked as a target without a target value, inaccessible direct or forwarded artifacts, and invalid layer or layout are rejected before execution. A legal product move preserves action keys; switching a link to a newly exported target affects its consumers. | HOMELAB-ADR-0003, -0004 |
| `crate-chain` | Independent Rust invocations check compiled libraries, executable and test harness through transitive and direct externs, including explicit features/cfgs. Both test streams and exit status have an independent run oracle. An incomplete offline plan stays pending and the complete compile plan has the executed key. A second binary uses two native archives in declared order and matches an independent link; renaming an archive producer preserves the consumer's action bytes and cache hit. | [Command line](../../docs/cli.md), [Execution](../../../build-engine/docs/execution.md) |
| `live` | A watched file changes during an execution, or coverage is lost: the build fails, the attempt is rejected, its output stays in the store, and a retry requests the action again and succeeds. | Criterion 5; BUILD-ADR-0002 |
| `write-paths` | Check `build --out` and both commands' traces for equal paths, ancestors, descendants, and symlink aliases with existing and prospective paths. Require exact usage diagnostics in the documented order and identical filesystem snapshots after refusals. Outputs and traces beside the index remain valid. | [Paths of `build` and `artifacts`](../../docs/cli.md#the-paths-of-build-and-artifacts) |
| `directory-listing-errors` | Inject `EIO` into each `getdents64` call of a traced fixture build, including end-of-directory reads. Require a diagnostic naming the failed directory and no successful publication. Retry with the same store and index and compare the restored files to a clean build. Requires `strace` on `PATH`; `--skip-directory-listing-errors` explicitly skips it. | [Build files](../../../build-engine/docs/build-files.md#resolution-by-the-core), [Scratch cleanup](../../../build-engine/docs/execution.md#scratch-reservation-and-cleanup) |
| `scratch` | Overlaps, including a symlinked ancestor, a prospective output and a path retargeted between actions, leave protected files untouched. A cache-hit build finishes while another action holds scratch, and a contender using an alias runs only after that action's result. Killing an engine during an action leaves the next build able to replace the stale tree without following nested symlinks. A symlink at `SCRATCH/action` is refused without running the launcher. | [Execution](../../../build-engine/docs/execution.md#scratch-reservation-and-cleanup) |
| `toolchain-scope` | Omitting the root of a toolchain used by another package does not prevent planning or building the requested target. Covering both targets instead fails before emitting actions or requesting execution. | [Command line](../../docs/cli.md#configuration) |
| `toolchains` | In the same workspace and with the same catalog, roots, scratch and cache, change only the Rust link driver's bytes. The offline plan changes the Rust binary's key and leaves the independent C test's compile/link bytes unchanged. The next build runs only the Rust link action, produces a runnable binary and hits both C test actions under their original keys. A driver edit while linking rejects the provisional result and leaves the index unchanged. | [Toolchain identity](../../../build-engine/docs/formats.md#toolchain-identity) |
| `catalog-errors` | Bad fields, unsafe paths and symlinks, overlapping or missing members, a special file, a changed pin snapshot, a non-executable launcher and a missing target fail before any request. A valid change to the catalog target changes the action platform, Rust's `--target` argument and the key without editing a build file. | [Toolchain catalog](../../../build-engine/docs/formats.md#toolchain-catalog) |
| `ocaml-discovery` | Independently parse the pinned compiler's module report against hand-written names, and compare its bytes to the internal CAS artifact. Check offline pending/assumed stages, cold and warm execution, and a body edit with a different key but the same report. Refuse an incomplete report on a valid cache hit, oversized assumptions, unknown modules, cycles and name collisions. The boundary suite checks the backend graph and mounts against hand-written edges and uses a synthetic non-OCaml backend to exercise a follow-up action. | [OCaml discovery and compilation](../../../build-engine/docs/rules.md#ocaml-discovery-and-compilation) |
| `ocaml-compilation` | Compare every exported artifact of the witness with the pinned compiler run independently in the same layout. Count real launcher invocations for an equivalent body edit, changed native approximation, changed interface, comment edit, and both local and linked opaque producers. Prove that a separately compiled interface is enforced and a cycle through native CMXs is refused. | [OCaml discovery and compilation](../../../build-engine/docs/rules.md#ocaml-discovery-and-compilation) |
| `ocaml-native` | Build and measure a cold OCaml binary and test linked with `unix.cmxa`, three OCaml archives (one containing a Zig C stub) and the store's exported C archive. Independently compare native archives, both executables and the test streams. Changing only test export policy restores the same executable and logs without execution. Check that C symbol wrapping affects only the test link and reject malformed wrap declarations before execution. Exercise a forwarded CMI, ordered archives, a runtime-only edit, a header comment leaving the archive and link reusable, a meaningful header edit rebuilding the archive and link, and refusing to compile without the header link. | [OCaml archives, links and tests](../../../build-engine/docs/rules.md#ocaml-archives-links-and-tests) |
| `read-only-toolchains` | From an empty store and index, link the common language's OCaml evaluator test and a Rust binary with the bootstrap run bind-mounted read-only. Requires `mount` and `unshare`; explicitly skips if unprivileged user namespaces are unavailable. | BUILD-ADR-0003 |
| `summarize` | Compare independently decoded graph summaries to `affected` across edits; check relocation, declaration bundles, a build file selected as an input, and error atomicity. | [Graph summary](../../../build-engine/docs/formats.md#graph-summary) |
| `common-language` | Check configuration version 3, namespace visibility and layers, separate import and artifact cycle errors, a transitive library error and its full diagnostic chain, toolchain catalogs as data, unregistered native names, target values and exports, and watch coverage of an external library during execution. | [CLI configuration](../../docs/cli.md#configuration), [Build files](../../../build-engine/docs/build-files.md) |
| `data-files` | Restore data files byte for byte at their base names without execute bits. Cold and repeated builds execute nothing. Decode the artifact reports before and after a one-file edit: only that file's reference changes. Check the `files 2` summary identity and compare the two repository module exports against the live `.sexp` files under their respective `modules/` directories. | [Build files](../../../build-engine/docs/build-files.md#rules-and-fields), [Artifact report](../../../build-engine/docs/formats.md#artifact-report), [Graph summary](../../../build-engine/docs/formats.md#graph-summary) |

A failure prints `FAIL CASE: CHECK`. The evidence directory keeps each command's output, error,
status, the engine's trace and the launcher log.

To observe the `ocaml-native` case's first C stub compile with `strace`, set
`HLAB_ACCEPTANCE_STRACE` to its absolute executable path before running the case. The test
records file accesses, requires a successful open of the mounted `hlab-cas.h` and a pinned
OCaml header, and refuses accesses to the checkout or fixture workspace. This observation is
not a sandbox and is not required on hosts without `strace`. Use an untraced run for the cold
timing; the test prints elapsed wall time and the number of executable link requests.
