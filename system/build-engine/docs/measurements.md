# Build timing measurements

Two sets of local observations, each of the revisions it names; neither is a performance
requirement. The newer one comes first. The [2026-12-14 baseline](#baseline--2026-12-14) keeps its
numbers: they are those of another engine, language and synthetic layout.

## Common language — 2026-12-23

The build files moved from version 3 to the common language. This compares `a52aebf` (common
language) with `d97e827`, the last revision that reads version 3, on the same host (`shosai`,
Intel Core i5-1345U, `nproc` = 12, NixOS Linux 6.18.66 x86-64, everything on ext4). No CPU
pinning or page-cache flushing; the frequency governor was `powersave`, on mains power, and the
one-minute load average was between 0.5 and 1.5.

### Workloads and method

- **Repository:** `git archive` of each revision. `a52aebf`: 7 build files (8,209 bytes), 134
  directories including the root, 399 files; its bundle is 10,439 bytes. `d97e827`: 8 build files
  (11,797 bytes), 242 directories, 456 files; bundle 11,250 bytes. The two trees differ by more
  than their syntax, so these columns do not isolate the language.
- **Synthetic:** 1,000 packages at `foundation/p0000` to `foundation/p0999`, all of the product
  `synthetic`, each with a Rust library, static library and test target, one binding for the
  recursive glob and 13 Rust files (`src/lib.rs`, `src/parts/mod.rs` and `src/parts/p01.rs` to
  `p11.rs`). The baseline's layout, packages nested under another package's `src/`, is refused by
  both revisions, so this is a regeneration, not the same workload. The workspace also holds the
  catalog and pin records of `a52aebf`: 14,021 files in 3,008 directories. A build file is 897
  bytes in the common language (below, for `p0000`) and 736 bytes in version 3, converted as in
  [Converting from version 3](build-files.md#converting-from-version-3). Both engines evaluate
  their workspace to the same bundle, byte for byte (736,010 bytes, SHA-256
  `d3d47959b312cbbe28678a1a33474e7dbbe059978429fc2b8e194b955dfce6ad`), and `summarize`, which
  resolves all 3,000 targets, gives the same 3,227,014 bytes.
- **Engines:** *restored* is the engine that the handoff replay built with the engine of the same
  revision, run through its distribution launcher; *seed* is the bootstrap binary (engine 0),
  the kind of binary the baseline used for its totals.
- **Limits:** 60,000 ms and 1 GiB per file, and a depth of 10,000 for `a52aebf`. The common
  language configuration names `foundation/sexp-lang` relatively for the repository; for the
  synthetic workspace it names it, and the four projects of the `build.*` namespaces, by absolute
  paths in an extraction of `a52aebf`.
- **Timing:** `CLOCK_MONOTONIC` around `fork`/`exec`, CPU time (user and system) and peak
  resident set from `wait4`, under an empty environment. Cases were interleaved, after one
  unmeasured run of each. Peak RSS agreed within 3% with a separate run under GNU `time`.

```
(ns build
  {:project "p0000" :product "synthetic"}
  (:require [build.core :refer [deftarget glob]]
            [build.rust :refer [rust-library rust-staticlib rust-test]]))

(def srcs [(glob "src/**/*.rs")])

(deftarget lib
  (rust-library
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "2"
     :crate "p0000"
     :flags ["-Cpanic=unwind"]
     :root "src/lib.rs"
     :srcs srcs
     :links []}))

(deftarget ^{:export :public} build
  (rust-staticlib
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "2"
     :crate "p0000"
     :flags ["-Cpanic=unwind" "-Crelocation-model=pic"]
     :root "src/lib.rs"
     :srcs srcs
     :links []}))

(deftarget test
  (rust-test
    {:edition "2024"
     :features []
     :cfgs []
     :optimize "0"
     :crate "p0000"
     :flags []
     :root "src/lib.rs"
     :srcs srcs
     :run-srcs []
     :links []}))
```

### `evaluate`

Median and minimum milliseconds; 30 runs for the repository, 10 for the synthetic workload.

| Workload, engine | Wall median | Wall min | CPU median | CPU min | Peak RSS median (KiB) |
|---|---:|---:|---:|---:|---:|
| Repository, `d97e827`, restored | 9.3 | 6.8 | 8.6 | 6.0 | 5,748 |
| Repository, `a52aebf`, restored | 37.0 | 35.8 | 36.4 | 35.2 | 8,248 |
| Repository, `d97e827`, seed | 5.7 | 5.0 | 5.3 | 4.7 | 5,452 |
| Repository, `a52aebf`, seed | 37.6 | 35.1 | 37.2 | 34.9 | 7,786 |
| 1,000 packages, `d97e827`, restored | 1,672 | 1,627 | 1,669 | 1,621 | 12,594 |
| 1,000 packages, `a52aebf`, restored | 6,746 | 6,545 | 6,729 | 6,530 | 15,202 |
| 1,000 packages, `d97e827`, seed | 1,668 | 1,602 | 1,664 | 1,599 | 12,378 |
| 1,000 packages, `a52aebf`, seed | 6,756 | 6,703 | 6,734 | 6,683 | 14,692 |

A later session on the same day measured 7,257 ms (median of 7) for the restored `a52aebf` engine
on the synthetic workload, 8% more than the table: differences of that size between sessions are
not meaningful here. The `d97e827` synthetic time is not comparable with the baseline's 209 ms
(other layout, revision and engine); the difference was not investigated.

### Builds

Seven serial cold/warm pairs per case with the restored engines, as in the baseline: a new empty
store and an absent index, then the same build again with a new output directory. The repository
requests `content-addressed-store:archive` and `:test`, the synthetic workload `p0000:build` and
`:test`. Each cold build executed three actions (two compilations and the test run) and each
warm build hit the three, under the same keys. CPU time and peak RSS include the engine's child
processes; the peak is that of the largest single process.

| Workload, engine, state | Wall median | Wall min | CPU median | CPU min | Peak RSS median (KiB) |
|---|---:|---:|---:|---:|---:|
| Repository, `d97e827`, cold | 12,051 | 11,094 | 16,648 | 14,853 | 431,080 |
| Repository, `a52aebf`, cold | 12,081 | 11,079 | 16,680 | 14,787 | 433,088 |
| Repository, `d97e827`, warm | 182 | 176 | 180 | 171 | 8,116 |
| Repository, `a52aebf`, warm | 211 | 205 | 206 | 203 | 9,064 |
| 1,000 packages, `d97e827`, cold | 11,732 | 10,767 | 15,894 | 14,267 | 435,544 |
| 1,000 packages, `a52aebf`, cold | 17,690 | 16,225 | 21,827 | 19,829 | 430,704 |
| 1,000 packages, `d97e827`, warm | 2,161 | 2,100 | 2,152 | 2,087 | 18,032 |
| 1,000 packages, `a52aebf`, warm | 8,067 | 7,689 | 8,044 | 7,665 | 20,432 |

Cold builds are far slower than the baseline's with both engines; where that time goes was not
broken down. The baseline's table of build phases was not measured again: it remains that of
`5cb29d1`.

### Where `evaluate` spends its time at `a52aebf`

A probe, `a52aebf` with timers in `build_host.ml`, was built by the restored engine. It loads
`sexp-lang.core` on its own before the build file to time it apart, and gives the same bundle.
Its median total was within 5% of the stock engine's. Medians over 30 runs (repository) and 7
runs (synthetic) of each phase summed over a run's build files:

| Phase (ms) | Repository, 7 files | Per file | 1,000 packages | Per file |
|---|---:|---:|---:|---:|
| Index (first forms) | 1.5 | 0.21 | 203 | 0.20 |
| Budget start: full major collection and heap measurement | 2.3 | 0.33 | 2,864 | 2.86 |
| Create the evaluator | 0.2 | 0.03 | 26 | 0.03 |
| Evaluate `sexp-lang.core` | 26.6 | 3.79 | 3,993 | 3.99 |
| Evaluate the build file and the other modules | 2.0 | 0.28 | 172 | 0.17 |
| Collect targets | 0.03 | 0.004 | 4 | 0.004 |
| **Total of the command, probe** | **39.0** | | **7,282** | |

`sexp-lang.core` is evaluated again for every build file. It is 86% of the time spent on build
files in the repository, and 57% at 1,000 packages. The budget start is most of the rest there,
and grows with what earlier files retain: 0.33 ms per file at 7 files, 2.86 ms at 1,000. Module
files are read once per command, so the cost is evaluation, not input.

The limits do not show in these timings. On the synthetic workload, medians of 5 runs were 7,254
ms at the limits above, 7,282 ms with 256 MiB, 7,317 ms with 4 GiB, 7,285 ms with 600,000 ms and
7,281 ms with a depth of 1,000.

### Effects of evaluation

`strace -f -y -e trace=open,openat,openat2,execve,clone,clone3,fork,vfork` of the restored
`a52aebf` engine on its repository, under an empty environment:

- **`evaluate`:** one process, no `clone` or `fork`. Two `execve` calls replace its image: the
  distribution launcher, a shell script, then the dynamic loader that runs the engine; the seed
  binary makes one. In the workspace it opens 134 directories, the 7 build files and 7 files of
  `modules/`, and nothing else; not the catalog. Outside, it opens the configuration, the bundle
  it writes, the launcher, the engine and its libraries, the shell's libraries and `/dev/tty`
  (which failed).
- **`plan --product build`:** one process and the same two `execve` calls. In the workspace it
  opens the same directories, build files and modules, the catalog `toolchains.sexp`, the 10 pin
  records under `bootstrap/pins/` and 93 files that are declared inputs of targets, to hash them.
  Outside, it also opens the toolchain's launchers, drivers and pin records, and the action files
  it writes.

## Baseline — 2026-12-14

This is a measurement of `5cb29d1`, not a performance requirement or a change to the engine.
The host was `shosai` (Intel Core i5-1345U, `nproc` = 12, NixOS Linux 6.18.66 x86-64).
The work directory was on ext4. The workspace, store, index, scratch, traces and results
were all on that filesystem. No CPU pinning or OS page-cache flushing was used.

### Workloads and method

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

### Build costs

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

### What to investigate next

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
