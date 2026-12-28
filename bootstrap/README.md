# Bootstrap toolchains on x86_64 Linux

The bootstrap fetches pinned, verified toolchains into an explicit work directory, then builds
the content-addressed store with Rust and the build engine with OCaml (HOMELAB-ADR-0006).
`zig` is used only as `zig cc` and `zig ar`. Nothing is installed on the host.

## Prerequisites and work directory

Prerequisites: POSIX `sh`, Linux coreutils (`dirname`, `realpath`, `mkdir`, `mktemp`, `sha256sum`,
`mv`, `rm`, `cp`, `cat`, `chmod`, `env`, `uname`), `curl` with HTTPS and a CA bundle, `tar` with
`--strip-components`, and `xz`. The commands are run directly; no compiler, Nix or package manager
is needed on `PATH`.

Set `work` to a private directory outside the checkout. It holds downloaded archives and a fresh
`run.*` directory per invocation. The work directory may be new; its parent and existing contents
must be trusted. The archive cache is `WORK/cache/sha256/<digest>`. Each invocation checks a
private copy before extracting it into a fresh run directory. A changed pin gets a new cache key;
a bad entry for the current digest is refused until you inspect or remove it. Run directories are
not reused; remove unwanted runs to reclaim space. Do not move a run directory: launchers and
linked programs refer to its absolute paths.

## Build the bootstrap chain

```sh
bootstrap/tools/build.sh "$work" zig-x86_64-linux rust-x86_64-linux ocaml-x86_64-linux
```

This fetches the three toolchains and the C runtime into one run directory, then runs the
internal steps:

- `steps/content-addressed-store.sh` builds the store's static library with the pinned `rustc`,
  with the options of the store's `archive` target, and prints its path. The store's test kit
  belongs to [its own verification command](../foundation/content-addressed-store/README.md).
- `steps/hlab-build.sh` holds the recipe for the first `hlab-build` (engine 0). It compiles
  the OCaml modules with the pinned `ocamlopt`, then links them with `zig cc` against the C
  stubs and the store's static library. It writes `build-engine/hlab-build` and its pinned C
  runtime in `build-engine/lib` within the run directory and prints the engine's path.

The bootstrap builds only the seed library and engine, not the test executables. Use the
[commands of the store](../foundation/content-addressed-store/README.md#build-and-check) and the
[build verifier](../system/build-cli/README.md#verification) with that engine to build the
repository's manifest targets and replay their restored test artifacts.

`bootstrap/tests/build-replay.sh "$work"` replays the chain from a clean checkout on a restricted
`PATH`, checks containment, and has the produced `hlab-build` evaluate the checkout's `build.sexp` files.

## Replay the engine handoff

From a clean checkout on x86_64 Linux, choose an absolute, private `work` directory outside
the checkout and run:

```sh
bootstrap/tests/handoff-replay.sh "$work"
```

In addition to the bootstrap prerequisites, the replay uses Git, GNU file and text utilities
(including `find`, `diff` and `cmp`), Perl, `flock`, `strace` with tracing of child
processes, also into new namespaces, permitted, and `mount`, `umount` and `unshare` with
unprivileged user, PID, IPC and private mount namespaces available for the acceptance suites,
subordinate user and group IDs with `newuidmap` and `newgidmap` for the store's ownership program,
the `process` backend and the external suites of the test product. Before it builds anything,
the replay checks that the programs named here are present, and tries the rest: each kind of
namespace, a bind mount in a private one, and `strace` with the options that it is given,
following a child into new namespaces and failing one of its calls, and an unprivileged
`seccomp` filter, which `checks supervision` sets. The replay's own build observations and the
package acceptance suite use `strace` and Perl. The build acceptance suite uses Perl and
only uses `strace` when the optional `ocaml-native` observation is enabled. The suites of the
test product start neither: they have a tracer of their own, and need the namespaces and the
permission to trace a child. `flock` is for a test executable of that product that they start.
`checks supervision` needs Linux 6.9 or later, to signal a process group by a descriptor.
A process must be allowed to trace its children: where the kernel has Yama,
`/proc/sys/kernel/yama/ptrace_scope` is 0 or 1. The suites of `checks` trace what they start, and
so do the scenarios that place the tracer. Allow
several GiB for toolchains, stores, outputs and suite fixtures. The bootstrap may fetch pinned
archives; it verifies them even when reusing `WORK/bootstrap/cache`.

Nothing may change a directory that leads to the toolchains while the gate runs: the engine then
stops with `error inputs-changed DIRECTORY`. The daily cleaning of `/tmp` does it to a gate that
works under `/tmp`; such a failure names a directory above the work directory, and the gate is run
again.

The script prints the evidence directory (`WORK/handoff-replay.*`), records the revision and
platform, and archives `HEAD` into a fresh workspace. It uses `restrict-path.sh` to run the seed
bootstrap with only the base tools and failing compiler tripwires on `PATH`. The following
commands describe the build sequence. In them, `e` is the printed evidence directory, `run` is
the printed bootstrap run, and `workspace` is the archive at `"$e/workspace"`. The script
writes `"$e/config"` with `build-engine-config 3`, the three explicit evaluation limits,
`language-library foundation/sexp-lang`, `toolchain-root` entries for `rust`, `ocaml` and `c`
pointing to `run`, and the restricted action `PATH` and `LC_ALL=C`.

```sh
# These are the commands performed by the script; use new output/store paths
# if repeating them by hand. Store parents must exist; index paths start absent.
init_store() {
    "$1" store-create --store "$2" --layout-version 1 --algorithm b3 --encoding none
}
build_products() {
    env -i "$1" build --config "$e/config" --workspace "$workspace" \
        --store "$2" --index "$3" --scratch "$e/scratch" \
        --trace "$e/traces/$4" --out "$e/$4.out" --product build \
        content-addressed-store:archive content-addressed-store:caller content-addressed-store:header \
        content-addressed-store:lib content-addressed-store:test \
        content-addressed-store-testkit:ownership content-addressed-store-testkit:tool \
        content-addressed-store:ocaml-binding content-addressed-store:ocaml-binding-test
}

engine0=$run/build-engine/hlab-build
init_store "$engine0" "$e/S1"
build_products "$engine0" "$e/S1" "$e/I1" generation-1
engine1=$e/generation-1.out/build-cli/hlab-build/hlab-build

init_store "$engine1" "$e/S2"
build_products "$engine1" "$e/S2" "$e/I2" generation-2
engine2=$e/generation-2.out/build-cli/hlab-build/hlab-build

build_language() {
    stage=$1; shift
    env -i "$engine1" build --config "$e/config" --workspace "$workspace" \
        --store "$e/S-language" --index "$e/I-language" --scratch "$e/scratch" \
        --trace "$e/traces/$stage" --out "$e/$stage.out" "$@"
}
init_store "$engine1" "$e/S-language"
build_language language sexp-lang:TARGET...  # the fourteen test targets of the language
build_language language-product --product sexp-lang

"$e/verifier/system/build-cli/tests/verify.sh" "$engine1" "$run" "$e/suites"
(cd "$e/ownership/work" && env -i PATH="$PATH" LC_ALL=C \
    "$e/generation-2.out/content-addressed-store-testkit/ownership/ownership")

build_package() {
    env -i "$engine1" build --config "$e/config" --workspace "$workspace" \
        --store "$e/S-package" --index "$e/I-package" --scratch "$e/scratch" \
        --trace "$e/traces/$1" --out "$e/$1.out" --product package
}
init_store "$engine1" "$e/S-package"
build_package package
build_package package-warm
"$e/verifier/system/package-cli/tests/acceptance/run.sh" "$engine1" \
    "$e/package.out/package-cli/hlab-package/hlab-package" "$run" \
    "$e/generation-1.out/content-addressed-store-testkit/tool/cas-test-tool" "$e/suites"

build_test() {
    stage=$1; shift
    env -i "$engine1" build --config "$e/config" --workspace "$workspace" \
        --store "$e/S-package" --index "$e/I-package" --scratch "$e/scratch" \
        --trace "$e/traces/$stage" --out "$e/$stage.out" "$@"
}
build_test test-observed LABEL...  # each target of the product but box-units and tracer-units
build_test test-product --product test
build_test test-product-warm --product test
"$e/test-product.out/test-testkit/checks/checks" acceptance "$engine1" \
    "$e/package.out/package-cli/hlab-package/hlab-package" \
    "$e/test-product.out/test-cli/command/test-command" "$run" \
    "$e/generation-1.out/content-addressed-store-testkit/tool/cas-test-tool" \
    "$e/test-product.out/test-testkit/tracer/tracer" "$workspace" "$e/external/work/acceptance"
# then the external suites of the test product, subcommands of the restored
# test-testkit:checks, then the scenarios of the gate:
"$e/test-product.out/test-cli/command/test-command" run --config "$e/gate/test-config" \
    --workspace "$workspace" --revision REVISION --hlab-build "$engine1" --build-config "$e/config" \
    --hlab-package "$e/package.out/package-cli/hlab-package/hlab-package" \
    --package-config "$e/gate/package-manager-config" --store "$e/S-package" --index "$e/I-package" \
    --passes "$e/gate/passes" --scratch "$e/scratch" --trace "$e/traces/gate" \
    --work "$e/gate/work" --out "$e/gate/out" $(cat "$workspace/bootstrap/gate.labels")
# then the same request for hidden.labels, with $e/hidden in the place of $e/gate:
# hidden/test-config is gate/test-config and one line more, `hidden-path $run`

build_products "$engine2" "$e/S2" "$e/I2" warm
```

- The seed (`engine0`) builds the two products from manifests, including the tests and its own
  replacement. `build` itself restores each requested output into the new `--out`; it is not an
  installation step. The CLI currently accepts one `--product`, so the replay explicitly names
  the nine targets of the store's product, those of the store and the two of its testkit. A
  subsequent `--product content-addressed-store` build checks that this list covered the whole
  product.
- The restored launcher and its four siblings (`hlab-build-real`, `ld-linux-x86-64.so.2`,
  `libc.so.6`, `libm.so.6`) form `engine1`. It rebuilds the same targets with an independent, empty
  store and absent index. The engine's reports and request/result trace must show that every
  action ran, with no hits. The workspace, toolchain roots and absolute scratch path are held
  fixed: action keys include the scratch path, and some non-distribution artifacts may depend
  on it. The boundary test keeps scratch-dependent fixture reports in its own work directory.
  Each execution recreates its private action directory.
- The replay compares all restored files from the two builds, including all five distribution
  files, without rewriting artifact bytes. If `content-addressed-store/test/stdout` differs, it
  compares a copy with only the final Rust libtest `finished in N.NNs` value normalized. The
  Rust runner uses one test thread; no test lines are reordered. Original logs and an inventory
  of comparison results remain in the evidence directory. Nothing runs the
  [witness](../system/build-testkit/README.md) that a generation restores: it is checked by this
  comparison alone, and what its launcher does is shown on the bundles that the scenarios and
  `checks acceptance` build for themselves.
- `engine1` then builds the fourteen native test targets of the language, by name, from an empty
  store of its own: each must run and pass, and a build of the whole product `sexp-lang` must have
  nothing left to execute. They [come before every
  scenario](../system/test-cli/docs/verification.md#what-comes-before-the-scenarios), whose runner
  evaluates its tests with that language and cannot judge it.
- The verifiers run from a separate checkout of the archived revision (`verifier`). The build
  verifier rebuilds from `engine1`, then runs the remaining shell acceptance cases with the
  engine it rebuilt. The removed [groups of cases](../system/build-systemtest/docs/cases.md#removed-groups)
  run in the gate request below, including directory-listing faults, read-only toolchains and
  tracing the files the engine reads.
  The engine's action vectors and its boundary test on the real compilers are the scenarios
  `build-systemtest:vectors` and `build-systemtest:boundary-real` of the same request.
- The Rust, C and OCaml tests of the store ran in both generations. Its [ownership
  program](../foundation/content-addressed-store/docs/scenarios.md#the-one-native-case-ownership),
  which `engine1` built in the second, is then run outside an action, with the `PATH` of the
  host: it must end with status 0 and print one line, that import ignores owner and group. A
  host that cannot give a process a second owner fails the step.
- `engine1` then builds the `package` product from an empty store of its own: the library
  `system/package-manager`, its six unit suites, each of which must run and pass, the tool of `system/package-testkit`, and
  `package-cli:hlab-package`. The only hits reuse an action that the same build has executed, as
  the compilation of the test support that the suites share. A second request executes nothing
  and restores identical files.
- The [package acceptance suite](../system/package-cli/README.md#verification) runs from the
  verification checkout with `engine1`, the restored `hlab-package`, the bootstrap run and the
  restored store test tool, its system call fault matrix included. It checks candidates and
  installation, and runs the installed tools with the checkout, workspace, bootstrap run and
  building store hidden. The [package scenarios](../system/package-systemtest/docs/cases.md#removed-shell-checks)
  in the gate cover the removed checks, including that `hlab-build` gives the same bundles,
  summaries, actions and outputs with and without package files.
- `engine1` then builds the `test` product on the store and index of the package stage, in two
  requests: every target but `test-testkit:box-units` and `test-testkit:tracer-units`, under `strace`,
  then the product, which
  has only those two left to execute. Their tests trace their own children, and a process has one
  tracer at most: the launches of those targets are not counted, and a process that they started
  without a request would not be seen. Their requests, their reported actions and their hits are
  checked as those of the other targets. Every unit suite of the five
  projects must run and pass, and a hit may only reuse an action of the package stage or of these
  requests. The product and its repetition must each restore exactly the targets that the five
  build files declare, each a directory with the files that its rule exports, by their type and
  executable flag; the repetition executes nothing and restores identical files.
- The [test acceptance suite](../system/test-cli/docs/verification.md#the-acceptance-suite) is
  the subcommand `acceptance` of the restored `test-testkit:checks`. It is given `engine1`, the
  restored `hlab-package`, `test-command`, store test tool and tracer, the bootstrap run, and the
  workspace that they were built from. Its nineteen cases, the known-bad corpus among them, take
  about twenty minutes.
- The [external suites of the `test` product](../system/test-cli/docs/verification.md#the-handoff-replay)
  follow, one step each and none skipped. The nine are subcommands of the same
  [`test-testkit:checks`](../system/test-testkit/docs/checks.md), which build nothing: they take
  the executables restored with the product, and read data in the verification checkout:
  - `supervision` fails each call of its matrix in turn, and kills the program, the supervisor,
    the holder and the command at its steps; it looks for what is left behind.
  - `passes` fails each call of its matrix on the index of passes and kills the process there; it
    also checks the modes and mounts in the index.
  - `small` fails or delays a read of the workspace, and reads one with a mount under a `modules/`
    directory; it fails chosen calls of a request, and one read of the output of `hlab-package`.
  - `runner` kills the runner during its load and at each kind of operation, fails or delays its
    writes, and delays a call of its load.
  - `isolation` checks what a command of the `process` backend sees, fails each call of its matrix
    in turn, and kills the processes of the backend and the runner.
  - `vectors` encodes the binary vectors again and compares them with the committed files, and
    `formats` reads the committed vectors with the readers of the suites.
  - `tracer` checks the tracer that these suites use, by its command line.
  - `labels` checks that each scenario of the workspace, in a `test.sexp` of a project's directory
    or of a directory of the root as `bootstrap/`, is in one of two lists: `gate.labels`, of
    the scenarios that the gate asks for, and `on-demand.labels`, of those that are asked for by
    hand, for a need of the network or of a tool that the host of the gate need not have, or by
    the second request below. A new scenario is added to one of them.
- A suite of `test-testkit:checks` has passed when it ends with status 0 and the last line of its
  standard output is `N passed, 0 failed`, `N` being the number of cases that its document gives
  and that the script states: a suite that lost a case fails. The status of a shell suite is
  its whole contract: the replay keeps its log but reads no line in it.
- The restored `test-command` is then asked for every scenario of `gate.labels`, in one request,
  with `engine1`, the restored `hlab-package` and an index of passes of its own. It must end with
  status 0 and print a `pass` line for each scenario, and no line of another class. It is not
  started under `strace`: a scenario of the list places the tracer, and a process has one tracer.
  Some of the scenarios take the place of cases of the shell suites that the replay still runs:
  those of the build tool and of the package manager. Those of the store
  took the place of all of its shell suite but the one check that its ownership program makes. The
  labels `bootstrap:NAME` are of the [scenarios of the bootstrap](./tests/README.md).
- A second request asks for the scenarios of `hidden.labels`, which must run without the
  toolchains: its test configuration is that of the first with one line more, `hidden-path RUN`,
  and its work directory and passes are its own ([the hidden
  request](../system/test-cli/docs/gate.md#the-hidden-request)). Such a scenario fails where it
  sees the toolchains, so its label is in `on-demand.labels` and not in `gate.labels`.
- The warm build uses `engine2` and the second store and index. No action may execute, restored
  files must match exactly, and the set of object names must be unchanged. Counting objects
  alone cannot detect a deduplicated write, so a syscall trace of the store's publication links
  must show no attempt, including for the explicitly requested `hlab-cas.h` source export.
- Seven edits follow, one stage each: `test-source`, `manifest-comment`, `interface`,
  `header-comment`, `header-semantic`, `rust-test-convention` and `ocaml-library-convention`.
  Each edit starts from a separate archive and copies of the warm store and index. The Rust test
  edit recompiles and reruns that test; a manifest comment runs nothing; exposing an existing
  name in an OCaml interface rebuilds the interface and its dependent compile, archive, link
  and test actions. A header comment recompiles its C consumers; unchanged stub objects allow
  archives, links and test runs to hit. A volatile read of the same ABI version changes the
  relevant generated code without introducing an incompatible ABI; affected archives, links
  and test runs execute again. The edits request the build product and the store's targets, not
  the `package` and `test` products: which of their targets an edit affects is checked by the
  `affected` lists below.
- The last two edits change a convention that build files share, in a module of the build
  vocabulary, and no build file. `rust-test-convention` changes the optimization level that
  `build.rust` gives to Rust tests: the store's test is compiled and run again.
  `ocaml-library-convention` changes the compiler flags that `build.ocaml` gives to OCaml
  libraries: the units and archives of the six libraries that `--product build` builds, the
  store's OCaml binding among them, are compiled again, with the programs and tests that
  contain them, but neither the dependency discovery nor the C stubs. Both edits also update
  the copy of the module that the engine's tests read, so the `boundary` and `host` tests run
  again.
- For each edit, `engine2` writes the graph summary of the edited workspace, and the replay checks
  that `affected` on the two summaries and `affected` on the two workspaces both give the expected
  list. For convention edits it also checks which targets' declarations changed with an independent
  decoder. The OCaml convention's affected list includes the language tests and the `package` and
  `test` products, their tests included, which are outside `--product build`.
- For each edit, the replay compares the exact action set against its expected set. It
  independently checks `strace` process launches of the pinned launchers and top-level mounted
  test executables against the requests. A launch that succeeds counts, whether the engine, a
  thread of it or a process in between makes it, and by whatever path it names the executable.
  A test may start its own executable again: a start by a process
  that already runs the mounted test executable, or that descends from one, does not count. A
  test does not invoke a compiler launcher: that would count, and fail the check. The
  archive of an OCaml library with C stubs, the engine's, the store's binding, the package
  manager's, the test engine's, the `process` backend's or the tracing library of the testkit,
  invokes the OCaml launcher twice. The
  requests for the `package` and `test` products are checked in the same way.

This demonstrates a process-level handoff on the running host, not the offline recovery VM or
power-loss resilience. A restricted `PATH` is not a filesystem sandbox and the engine is not
a sandbox. See the [Zig host metadata probes](../system/build-engine/docs/execution.md#known-limitation-zigs-embedded-clang-probes-the-host).

## Run the bootstrap gate

From a clean checkout on x86_64 Linux, choose a fresh, absolute, private `work` directory
outside the checkout and run:

```sh
bootstrap/gate.sh "$work"
```

The [gate design](../system/test-cli/docs/gate.md) lists the nine steps and host requirements.
The gate builds from `HEAD`, prints one line for each completed step and keeps both streams in
`WORK/STEP.log`. Status 0 means every step passed; status 1 names the first failed step and its
log; status 2 is a refusal before any step starts. The handoff replay remains the pre-merge check.

## Fetch one toolchain

```sh
bootstrap/tools/fetch.sh "$work" zig-x86_64-linux
bootstrap/tools/fetch.sh "$work" rust-x86_64-linux zig-x86_64-linux
bootstrap/tools/fetch.sh "$work" ocaml-x86_64-linux zig-x86_64-linux
```

Each command prints the absolute launcher paths (`RUN/zig/run.sh`, `RUN/rust/run.sh`,
`RUN/ocaml/run.sh`) and the C runtime policy. Rust and OCaml need the named Zig pin: `zig ar`
unpacks the verified Debian packages and `zig cc` links.

Zig keeps its local and global caches in `.zig-cache/` under the current working directory,
not under its installed toolchain directory. Run launchers directly from private work directories.
The bootstrap uses its own build directories; the build engine recreates the working directory
for every action, so a link cannot reuse cache entries from a previous action.

- **Rust**: the official `rustc` and `rust-std` archives for `x86_64-unknown-linux-gnu`. The
  launcher runs `rustc` through the pinned loader with an explicit `--sysroot` and no inherited
  environment besides `PATH`. It passes the installed `rust/driver.sh` as linker. The driver
  invokes pinned Zig and sets the pinned ELF loader and library search path on linked programs.
- **OCaml**: Debian Trixie's prebuilt `ocamlopt` 5.3.0 and its standard library. The launcher
  sends `gcc`, `as` and `ld` to the pinned `zig cc`, and `ar` to `zig ar`. Its `--hlab-cc`
  entry sends C compilation directly to `zig cc` with the installed OCaml include directory.
- **C ABI tests**: the `c` toolchain uses `RUN/zig/c-run.sh`, which links with pinned `zig cc`
  and the pinned glibc runtime without consulting the OCaml toolchain.
- **C runtime**: the Debian loader and the shared libraries these compilers and the programs they
  link need. Source the policy to link a program against it:

  ```sh
  GLIBC_RUNTIME_DIR=/absolute/path/to/run/glibc-runtime
  . "$GLIBC_RUNTIME_DIR/env.sh"
  ```

  `GLIBC_TARGET` is the `zig cc` target, `GLIBC_LOADER` the absolute ELF interpreter path and
  `GLIBC_LIBDIR` the library search path. Rust's GNU target asks for `-lgcc_s` when linking; pass
  `-lunwind` instead, Zig's bundled LLVM unwinder.

Only the selected files are extracted from Debian packages; no maintainer script is extracted or
run. This is not a package manager or a sandbox: ordinary execution does not restrict filesystem
access.

## Commands and toolchain scripts

`tools/fetch.sh WORK PIN ...`, `tools/update.sh WORK PIN ...` and `tools/build.sh WORK PIN...`
select toolchains by exact pin name. An omitted or unknown pin is an error. Each toolchain keeps
its preparation code in `toolchains/<toolchain>/fetch.sh`, execution in
`toolchains/<toolchain>/run.sh` and pin authentication in `toolchains/<toolchain>/update.sh`.

`tools/common.sh` provides mirror fallback, checksum verification and atomic pin publication.
Fetch copies the pin files from a single directory generation before downloading anything for
that pin. If an update removes that generation before the copy completes, fetch fails; retry
after the update. Do not edit pin files in place during a fetch. Fetch never changes pins.

Pin format (v1), under `pins/PIN/`: the main artifact is named `archive`; secondary artifacts use
their package names. Each has a `.url` list and a `.sha256` manifest.

- `.url`: ordered HTTPS URLs, one per line (`file:///` also supported for local fixtures). No
  comments, blank lines, whitespace, redirects or shell expansion. Download errors advance to the
  next URL; verification errors stop immediately.
- `.sha256`: one lowercase SHA-256 digest, two spaces, the local file name, newline. The file name
  is independent of the mirror.

An update verifies the downloaded artifacts, then creates all the pin's files from that invocation.
Replacing an existing pin needs GNU `mv --exchange --no-copy` and a filesystem supporting atomic
directory exchange. Neither script commits changes. After an interrupted update, rerun the same
command. A `SIGKILL` can leave a `.pin.*` directory in `bootstrap/pins/`; once no update is
running, inspect and remove it manually. These operations use atomic renames; process
interruption tests do not establish durability across power loss.

## Change or reproduce a pin

Every verification tool is an explicit absolute path; the bootstrap never looks one up.

### Zig

Pass `/absolute/path/to/minisign SIGNATURE_URL ARCHIVE_URL...` after the pin name. The first
archive URL must end in the intended `zig-x86_64-linux-<version>.tar.xz` file name. After
minisign verifies both signatures against `toolchains/zig/zig.pub`, the update checks the
authenticated comment byte for byte: `timestamp:<decimal>`, `file:<exact filename>` and
`hashed`. The timestamp is not a freshness policy: the caller chooses the release.

```sh
url=https://ziglang.org/download/0.17.1/zig-x86_64-linux-0.17.1.tar.xz
bootstrap/tools/update.sh "$work" zig-x86_64-linux "$minisign" "$url.minisig" "$url"
git diff --exit-code -- bootstrap/pins
```

### Rust

Pass `/absolute/path/to/gpgv RUSTC_URL RUST_STD_URL`. Each archive's detached signature
(`URL.asc`) is verified against `toolchains/rust/rust-key.gpg`, the Rust release signing key
(fingerprint `108F 6620 5EAE B0AA A8DD 5E1C 85AB 96E6 FA1B E5FE`, published at
<https://static.rust-lang.org/rust-key.gpg.ascii>). Review that trust root independently before
updating. A signature does not name its file, so the update also requires every entry of the
archive to sit under the release directory the URL names.

```sh
dist=https://static.rust-lang.org/dist
bootstrap/tools/update.sh "$work" rust-x86_64-linux "$gpgv" \
    "$dist/rustc-1.95.0-x86_64-unknown-linux-gnu.tar.xz" \
    "$dist/rust-std-1.95.0-x86_64-unknown-linux-gnu.tar.xz"
git diff --exit-code -- bootstrap/pins
```

`bootstrap/tests/rust-update-replay.sh "$work" "$gpgv"` reproduces the pin, then checks that a
tampered archive and a genuine archive offered under another release name are refused with the pin
unchanged.

### C runtime and OCaml

Pass `gpgv` and a Debian archive keyring as explicit absolute paths. Use only a keyring whose
applicable archive keys have been independently approved; the repository does not supply or
download one. The update verifies the Trixie `InRelease`, reads the signed size and SHA-256 of
`main/binary-amd64/Packages.xz`, and matches exact package names, architectures, versions and pool
paths in that index before accepting any package. It does not choose a version from the index. The
updater also needs `awk` and coreutils `wc`. The Debian Snapshot URL identifiers locate the files;
they are not the verification digests.

```sh
snapshot=https://snapshot.debian.org/file
release=$snapshot/484bd29ebf2e1869e0d7014fe0146a417052b4f2
index=$snapshot/1d45c3b255924f8d511b2b33a4ff3e777ce136a7
bootstrap/tools/update.sh "$work" glibc-runtime-x86_64-linux "$gpgv" "$keyring" "$release" "$index" \
    "$snapshot/2814165ecd61dee3d64ca4dedfbe47fc9da5e3d1" \
    "$snapshot/366df9ca4cd9a1009c147a612e6526be145a4732" \
    "$snapshot/71f2f41f5570ca3482ffb5db97b34f46c6f42b65" \
    "$snapshot/bdc0b54ff7f971ecd56ae54aea604d2ab0e47aaf"
bootstrap/tools/update.sh "$work" ocaml-x86_64-linux "$gpgv" "$keyring" "$release" "$index" \
    5.3.0-3 "$snapshot/72711dcd798a0bf91e29bb739eb1128b702690c8" \
    "$snapshot/edc249259777ff2ab09539b5973e4de28d6f76ec" \
    "$snapshot/429f43ff5b068ff554b52872d46add1e0a700b4f"
git diff --exit-code -- bootstrap/pins
```

For a new release, review the extraction paths against the package contents, then replay the
candidate before adoption: authentication alone does not establish runtime compatibility.

## Replays and checks

The gate's [`bootstrap:pins` scenario](tests/README.md#pins) replaces `tests/pins-check.sh`.

| Command | Checks |
|---|---|
| `tests/zig-check.sh WORK MINISIGN` | Local fixtures: missing arguments and prerequisites, URL fallback, cache reuse, tampered archives and signatures, interrupted cache and pin publication. A fixture compiler must not run. |
| `tests/zig-replay.sh WORK` | The real Zig archive on a restricted `PATH`; a corrupted cache is refused. |
| `tests/rust-replay.sh WORK` | Rust compiles, links and runs a program and a test on a restricted `PATH`. |
| `tests/ocaml-replay.sh WORK` | OCaml compiles and runs a native program on a restricted `PATH`. |
| `tests/build-replay.sh WORK` | The whole chain from a clean checkout, with containment checks. |
| `tests/handoff-replay.sh WORK` | Three-generation handoff, restored suites, the package and test products and their acceptance suites, warm reuse and targeted invalidation. |
| `tests/rust-update-replay.sh WORK GPGV` | The Rust pin reproduction and its refusals. |

Restricted `PATH` holds only the prerequisites and failing `zig`, `rustc`, `ocamlopt`, `cc` and
`gcc`; none may run. Cache locations, unused `HOME`/`TMPDIR` and Git status are observable
containment checks, not a filesystem sandbox or a system-call trace.
