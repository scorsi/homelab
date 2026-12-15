# Build timing baseline — 2026-12-14

This is a measurement of `5cb29d1`, not a performance requirement or a change to the engine.
The host was `shosai` (Intel Core i5-1345U, `nproc` = 12, NixOS Linux 6.18.66 x86-64).
The work directory was on ext4. The workspace, store, index, scratch, traces and results
were all on that filesystem. No CPU pinning or OS page-cache flushing was used.

## Workloads and method

- **Repository:** `git archive 5cb29d1`, with one manifest (1,282 bytes), 48 directories
  including the root and 152 regular files. Each build requested the store's static library
  (now `content-addressed-store:archive`) and `content-addressed-store:test`.
- **Synthetic:** 1,000 packages generated outside the checkout: 250 parents with three
  nested packages each underneath `src/`. Each manifest was 893 bytes, with a Rust
  library, static library and test target, a helper binding and recursive
  `src/**/*.rs` globs. Each package had 13 Rust files. The engine discovered and
  resolved all 3,000 targets; each build requested only `p0000:build` and `p0000:test`,
  comparable in shape to a focused build in a large workspace. The synthetic code
  is much cheaper to compile than the repository's store.
- Seven serial repetitions per workload and binary. Every pair starts with a newly
  created empty store and absent index (**cold**), then repeats the build against that
  store and index (**warm**) with a new output directory. Verified two execution
  requests per cold run, two hits per warm run, and identical action keys. Toolchain
  artifacts, compiler/linker caches and the kernel's filesystem caches were not
  cleared. Evaluation limits were 60,000 ms and 1 GiB per file.
- End-to-end times use `process.hrtime.bigint()` around each child process; phase times use
  the engine's `CLOCK_MONOTONIC` clock. The stock bootstrap binary supplied the end-to-end
  control. A separate binary from a temporary copy of the same revision recorded
  phases on standard error; a stock build has no profiling option. This isolated
  per-file evaluation, budget collections and the cache phases directly instead of
  estimating them by subtraction across `evaluate`, `plan` and `build`. The probe
  retained the same action keys and produced byte-identical declaration bundles.

## Build costs

Median wall-clock milliseconds across seven samples per column. Bold totals are from
the stock binary. Indented rows are already included in their parent phase; phase
medians need not sum to the median total. Dashes mean the phase did not run.

| Phase | Repository cold | Repository warm | 1,000 packages cold | 1,000 packages warm |
|---|---:|---:|---:|---:|
| **Total, stock** | **1,746.230** | **145.051** | **615.511** | **423.951** |
| Total, probe | 1,742.089 | 149.835 | 614.003 | 430.387 |
| Directory watch registration | 0.774 | 0.775 | 30.561 | 31.471 |
| Package-path discovery | 0.627 | 0.596 | 24.579 | 24.335 |
| Manifest watch registration | 0.002 | 0.002 | 2.328 | 2.390 |
| File evaluation | 0.489 | 0.499 | 181.865 | 180.815 |
| ↳ `Gc.full_major` at budget start | 0.306 | 0.313 | 76.976 | 76.884 |
| Input-tree scan | 0.611 | 0.568 | 26.467 | 26.246 |
| Graph and glob resolution | 0.063 | 0.065 | 15.367 | 15.441 |
| Graph order and target coverage | 0.003 | 0.003 | 1.132 | 1.155 |
| Selected input watch registration and checks | 0.068 | 0.061 | 0.045 | 0.044 |
| Input hashing | 0.795 | 0.813 | 0.257 | 0.221 |
| Open index | 2.248 | 0.021 | 3.751 | 0.023 |
| Index lookup | 0.009 | 69.282 | 0.006 | 67.225 |
| ↳ Verify cached outputs | — | 69.237 | — | 67.189 |
| Publish inputs on misses | 54.829 | — | 49.314 | — |
| Execute | 1,605.788 | — | 194.337 | — |
| ↳ Rust launcher processes | 843.950 | — | 101.051 | — |
| ↳ Run test executable | 670.657 | — | 1.005 | — |
| Publish index entries | 3.039 | — | 3.410 | — |
| Restore requested outputs | 71.423 | 70.944 | 70.672 | 69.669 |

Package-path discovery locates the manifests before evaluation. Input-tree scanning is
the later snapshot of the workspace used for glob and input resolution. File evaluation
includes opening, reading and closing the manifests but not adding their watches. Input
hashing covers selected inputs, not the launcher hash or action-key encoding. Execution
includes the compiler and test processes, staging inputs, trace handling and publishing
outputs to the store. Small untimed costs include process startup, configuration,
store open, action encoding, watch checks and reporting.

Dividing file-evaluation time by file count gives about 489/499 μs per repository
manifest and 182/181 μs per synthetic manifest (cold/warm). Budget-start collections
took about 77 μs per synthetic manifest, or 42% of the evaluation phase. No
allocation-ceiling collection was triggered in these workloads at the stated limits.
The instrumented build medians were within 3.3% of the stock medians, but small phases
remain sensitive to timer overhead and scheduling.

The standalone `evaluate` command was measured separately, also seven times per
workspace and binary. It starts with a full input tree and does not establish watches or
build actions.

| `evaluate` phase (ms) | Repository | 1,000 packages |
|---|---:|---:|
| **Total, stock** | **6.197** | **209.184** |
| Total, probe | 6.110 | 210.671 |
| Input-tree scan | 0.720 | 34.018 |
| Manifest path collection from the tree | 0.021 | 0.576 |
| File evaluation | 0.473 | 165.518 |
| ↳ `Gc.full_major` at budget start | 0.285 | 67.843 |

## What to investigate next

- **Large workspaces:** file evaluation was the largest single measured warm phase
  (181 ms out of 430 ms in the probe, including 77 ms in budget-start collections).
  Profile across several workspace sizes and retained-heap limits before designing
  a cheaper per-file baseline. A prototype must still count retained interpreter
  allocations and prove that one file's declarations or heap use cannot consume
  another file's budget. Do not remove the collection simply because it is visible here.
- **Warm builds returning large outputs:** repository index lookup and restoration
  together consumed about 94% of the probe's warm wall time (median of per-run shares).
  The static archive alone was about 22 MB. The lookup is not primarily reading index
  metadata: [`Index.lookup`](../src/index.ml) calls `Store.contains`, which
  [reads and verifies](../../../foundation/content-addressed-store/src/verify.rs) the
  cached object. [Materialization](../../../foundation/content-addressed-store/src/filesystem.rs)
  then reads and verifies the object again. Investigate a verified, staged restoration
  that avoids the duplicate read for requested outputs while preserving the distinction
  between missing objects and corruption, and all validation for consumed outputs.
- **Cold repository builds:** the two Rust launcher invocations and the test program
  alone took roughly 844 ms and 671 ms, respectively. Input hashing was below 1 ms
  in this workload; it is not the first place to look for cold-build savings.

These are local observations from two selected actions per workspace, not a throughput
claim for compiling 3,000 targets or a measurement of uncached storage I/O. No
optimizations or changes to watch coverage were made for this baseline.
