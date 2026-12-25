# The cases of the engine's command line

The scenarios that take the place of `system/build-cli/tests/acceptance/run.sh`, group by
group. **Each case of the script becomes one scenario of the same name**, whose tests are the
parts of the case. The script keeps a case until its scenario [fails where the script
fails](#when-a-group-leaves-the-script); this document is then what says what the case
shows, and the row of the script's README goes with the case.

Groups 1 and 2 are specified here. The others are named in [the order of the
groups](#the-order-of-the-groups) and are specified before they are written.

**The scenario `NAME` has the namespace `build.case.NAME`**, in `tests/modules/case/NAME.sexp`,
which one author owns; its tests have the names that this document gives them. `test.sexp`
gains one `defscenario` for it, with the deadline that its builds need and the reason.

## What a case is given

One environment, `case`, the same for every scenario of this document. `test.sexp` has it as
one definition that each scenario names.

| At | Content | From |
|---|---|---|
| `built/` | the engine under test, as it is built: `built/hlab-build` | the target `build-cli:hlab-build` |
| `box/` | [the box](../../test-testkit/docs/box.md): `box/box` | `test-testkit:box` |
| `tools/` | [the inspector](../../build-testkit/README.md#the-inspector): `tools/inspector` | `build-testkit:inspector` |
| `store-tool/cas-test-tool` | the store's test tool | `content-addressed-store-testkit:tool` |
| `repo/` | the workspace of the request | `:request :workspace` |
| `host-config` | the build configuration of the request | `:request :build-config` |

- **The engine is the one that the request built**, not an installed one: these are cases of
  the command. What an installed engine does is
  [`installed-evaluates`](../README.md#installed-evaluates).
- **`repo/` gives three things**: the fixtures, under
  `repo/system/build-cli/tests/acceptance/fixtures/`, where they stay while the script uses
  them; the language library and the vocabulary projects, which a fixture workspace names by
  their absolute paths; and, for the cases that build the repository itself, the workspace.
- **`host-config` gives two**: the root of the pinned Rust toolchain, the value of its line
  `toolchain-root rust`, called `RUN` below; and the `PATH` of an action, the value of its
  line `environment PATH`.
- **A run of these scenarios is made again when any file of the workspace changes**: the copy
  is an input. They are scenarios of the gate, not of a loop of edits.
- **No command is a line of `/bin/sh`.** A command is `built/hlab-build`, a verb of the box
  or of the inspector, the store's test tool, a program that a build restored, or the pinned
  compiler by its path. A test asks the box for the root of its environment once, and writes
  absolute paths itself.

## The support namespace

`tests/modules/cases.sexp`, the namespace `build.cases`: what the script's first 280 lines
were. It has one owner; a case uses it and does not copy it. `e` is a started environment;
`ROOT` is its root.

| Definition | Gives, or does |
|---|---|
| `(root e)` | `ROOT`: what `box root` printed. |
| `(box e arguments)` | The result of `box/box` with these arguments, which must have exited with status 0. |
| `(listing e paths)` | The lines of `box list`, each as `[path kind]`, `kind` being the rest of the line. |
| `(start-case e name)` | Creates `ROOT/NAME/` with `ws/`, `scratch/` and `traces/`, and gives the case: a map of the absolute paths `:dir`, `:ws`, `:store`, `:index`, `:scratch`, `:traces`, `:config`, `:toolchain`, `:launches`, `:host`. Nothing else is created: no store, no index. |
| `(add-fixture e case fixture)` | Overlays the fixture of that name on `ws/`, then renames each `build.sexp.in` of `ws/` to `build.sexp`. |
| `(stand-in-toolchain e case lines)` | Makes [the stand-in toolchain](#the-stand-in-toolchain) of the case, the plan of its launcher having `lines` before its `exec`, and writes its catalog as `ws/toolchains.sexp`. Called again, it writes the plan again and nothing else. |
| `(write-config e case fields)` | Writes the configuration of the case. `fields` has every key: `:time-ms`, `:memory-bytes`, `:depth`, each a number or `nil` for a line that is left out; `:namespaces`, `:fixture` or `:workspace`; `:toolchain-root`, a path. |
| `(create-store e case)` | `cas-test-tool create STORE 1 b3 none`. |
| `(engine e case arguments timeout)` | The result of `built/hlab-build` with these arguments, an empty environment and no input. It asserts nothing. |
| `(build e case tag options labels timeout)` | A build of the labels with a trace and an output directory of its own, `traces/TAG.trace` and `TAG.out`, and [what every build is held to](#what-every-build-is-held-to). It gives `:run`, the result; `:trace`, the text of the trace, empty when there is none; `:requests`, the keys of its `request` lines in order; `:launches`, the lines that the build added to the count; `:out`, the path. |
| `(actions run)` | The lines `executed`, `hit`, `failed` and `rejected` of a report, each as `[verb label action key]`. |
| `(key-of run verb label action)` | The key of that line, or `nil`. For a plan, `verb` is `action`. |
| `(diagnostic run)` | The first line of standard error. |
| `(error-code run)` | The word after `error ` in that line, or `nil`. |
| `(reproduce e case compiler package files arguments)` | [An independent compilation](#an-independent-compilation), and its result. |

- **`:namespaces :fixture`** writes `language-library ROOT/repo/foundation/sexp-lang` and one
  `namespace-project` line for each of `build-engine`, `build-rules-c`, `build-rules-ocaml`
  and `build-rules-rust` of `ROOT/repo/system/`. **`:namespaces :workspace`** writes
  `language-library foundation/sexp-lang`, for a case whose workspace is `repo/` itself.
- The configuration has, after the limits and the namespaces: `toolchain-root rust` and the
  path; `environment PATH HOST:PATH`, `HOST` being `:host` of the case and `PATH` that of
  `host-config`; `environment LC_ALL C`.
- **`:host` holds two stand-ins, `rustc` and `cc`**, whose plans are `count
  ROOT/NAME/host-tool-ran` and `exit 99`: a compiler of the host that an action would find
  on its `PATH` before the toolchain's. `start-case` makes them.

### The stand-in toolchain

`:toolchain` of a case, a root that the configuration names for `rust`:

| File | Is |
|---|---|
| `launcher`, `link` | copies of the launcher `box/box`: two [stand-ins](../../test-testkit/docs/box.md#standing-for-another-program) |
| `box-real`, `ld-linux-x86-64.so.2`, `libc.so.6`, `libm.so.6` | the four other files of the box |
| `launcher.plan` | `count LAUNCHES`; the lines that the case gives; `argument -Clinker=TOOLCHAIN/link`; `argument -Clinker-flavor=gcc`; `exec RUN/rust/run.sh` |
| `link.plan` | `exec RUN/rust/driver.sh` |

- **The catalog** is the one of the script: one toolchain `rust`, host `x86_64-linux`,
  target `x86_64-unknown-linux-gnu`, bound, launcher `launcher`, no pin and no library. Its
  members are the eight files.
- **Each start of the launcher adds one line to `LAUNCHES`**, before the compiler runs and
  whatever becomes of it: the count does not rest on the engine.
- A plan that differs by one `#` line is another launcher for the engine: its bytes are part
  of the identity of the toolchain.

### What every build is held to

`build` asserts, for each build, with the tag in the message:

1. **The launches are the requests**: the lines added to `LAUNCHES` are as many as the
   `request` lines of the trace whose action is not `test-run`, which starts an executable
   of the store and no launcher.
2. **What the report says ran is what was requested**: the keys of its `executed`, `failed`
   and `rejected` lines are those of the `request` lines, each once.
3. **No hit was requested**: no key of a `hit` line is in a `request` line.
4. **No compiler of the host ran**: `ROOT/NAME/host-tool-ran` is absent.

### An independent compilation

The oracle of an output: the pinned compiler, started by the test with the arguments that
[`execution.md`](../../build-engine/docs/execution.md) gives the action, in the layout that
it gives it.

1. `scratch/action` of the case is removed and made again with `work/` and `out/`.
2. Each file of `files` is copied from `package`, the directory of the project in `ws/`, to
   the same path under `work/`.
3. `compiler` is run in `work/` with `arguments`, an environment of `PATH`, as the
   configuration has it, and `LC_ALL=C`, and no input.

`compiler` is one of two, which a case names: **the toolchain uncounted**, `RUN/rust/run.sh
-Clinker=TOOLCHAIN/link -Clinker-flavor=gcc`, for what the launcher of the case would be
given; or **the pinned compiler alone**, `RUN/rust/run.sh`. The directory is the one that the
engine used, so that a path in the output is the same; a case therefore takes what it wants
of the engine's `scratch/action` before it reproduces.

## Group 1: what the engine reads

No compiler is started. Each case has the stand-in toolchain, since a plan reads the
catalog, and requires no launch.

**`evaluation fails with CODE`**, in the tables below, is the script's `evaluation_fails`:
`build bad:x` exits with status 1, its diagnostic has the code, and it makes no request;
`evaluate --emit FILE` exits with status 1, with the code, and `FILE` is absent.

**The project `bad`**, for `limits` and `language`: `ws/foundation/bad/build.sexp`, which
requires `deftarget` and `glob` of `build.core` and `rust-staticlib` of `build.rust` on its
lines 1 and 2, declares the target `x` on lines 3 to 5, a `rust-staticlib` of `x.rs` with the
crate `bad_x`, and has the form of the case on line 6; and `x.rs`.

### `neighbours`

The workspace is `repo/` itself, with `:namespaces :workspace`; `S` is
`repo/foundation/content-addressed-store`. One test.

| Step | Does | Shows |
|---|---|---|
| `clean` | `evaluate`, to `clean.bundle` | status 0 |
| `planted` | Plants: `S/build.sexp.orig` and `S/build.sexp~`, each the first form of a project `other`; `S/cache/build.sexp.bin`, which is no build file; a directory `S/.git/build.sexp`; copies of `S/build.sexp` as `S/BUILD`, `S/Build.sexp`, `repo/mixed/Build.sexp`, `repo/upper/BUILD.SEXP` and, outside the workspace, `outside/build.sexp`; a link `S/linked-directory` to `outside`. Then `evaluate`, to `planted.bundle` | status 0; **the bundle has the bytes of `clean.bundle`**: nothing found beside a build file is read |
| `comment` | Adds a comment as the second line of `S/build.sexp`; `evaluate`, to `comment.bundle` | status 0; the same bytes: a place in the source is no part of a declaration |

### `manifest-name`

An empty workspace. One test.

| Step | Does | Shows |
|---|---|---|
| `empty` | `evaluate`, to `empty.bundle` | status 0 |
| `build-alone` | Writes `ws/foundation/p/BUILD`: a build file of a project `p` with one `rust-library`, `old`, whose root and only source is `BUILD`. `evaluate`, to `planted.bundle` | status 0; the bytes of `empty.bundle`: `BUILD` alone adds no project |
| `selected` | Copies `BUILD` to `build.sexp`; `plan p:old` | status 0; the plan has an action for `p:old`: a file named `BUILD` is an input like another |

### `manifest-kind`

The fixture `producer`. Three tests, `symlink`, `directory` and `fifo`:
`ws/foundation/bad/build.sexp` is a link to `../chain/build.sexp`, a directory, or a named
pipe.

| Step | Does | Shows |
|---|---|---|
| `evaluate` | `evaluate --emit bad.bundle` | status 1; standard error has the line `error graph ROOT/NAME/ws/foundation/bad/build.sexp: build file is not a regular file`; `bad.bundle` is absent |
| `plan` | `plan --emit-actions p1.actions chain:other` | status 1; the same line; `p1.actions` is absent |
| `affected` | `affected --base ws --head ws` | status 1; the same line |
| `build` | a build of `chain:other` | status 1; the same line; no request |

A pipe that the engine opened would hold it: the test's timeout is what ends that fault.

### `nested`

The fixture `nested/base`. `head/` is a copy of `ws/` with the fixture `nested/head-overlay`
over it, its `build.sexp.in` renamed. One test.

| Step | Does | Shows |
|---|---|---|
| `nested-project` | `affected --base ws --head head` | status 1; the line `error graph foundation/p/lib/sub/build.sexp: project sub must be at <layer>/sub` |
| `before` | `evaluate` to `before.bundle`; `plan p:lib` | the key of `p:lib` |
| `after` | Writes `ws/foundation/p/lib/added.rs`; `evaluate` to `after.bundle`; `plan p:lib` | **the same bundle and another key**: a glob is declared as a pattern and resolved when planned; the plan has its action |

### `limits`

An empty workspace with the project `bad`, line 6 empty unless said. Four tests.

| Test | Does | Shows |
|---|---|---|
| `missing-limit` | A configuration without its time limit, then one without its memory limit | each: evaluation fails with `evaluation-limit-missing`. For the first, the diagnostic of the build is `error evaluation-limit-missing configuration requires every evaluation limit`: no place in a build file |
| `time` | Line 6 is `(loop* [n 0] (recur (+ n 1)))`; a time limit of 1,000 ms | evaluation fails with `evaluation-time-limit`; standard error of the build has the line `error evaluation-time-limit ROOT/NAME/ws/foundation/bad/build.sexp: evaluation exceeded its time limit` |
| `memory` | Line 6 is `(loop* [text "x"] (recur (str text text)))`; a time limit of 600,000 ms and a memory limit of 134,217,728 bytes | evaluation fails with `evaluation-memory-limit` |
| `source-size` | `evaluate` to `small.bundle`. Then the build file gains a comment of 3 MiB, `;`, 3,145,728 times `x` and a line feed. With a memory limit of 1,048,576 bytes; then `evaluate` to `large.bundle` with one of 67,108,864 | status 0 first; evaluation fails with `evaluation-memory-limit`: **reading the source counts**; then status 0 and the bytes of `small.bundle` |

### `language`

An empty workspace with the project `bad`. Five tests; `FILE` is
`ROOT/NAME/ws/foundation/bad/build.sexp`, and "both diagnostics" are that of the build and
that of `evaluate`.

| Test | Line 6, or the change | Shows |
|---|---|---|
| `prohibited` | each of `(require system)`, `(open-input-file "x.rs")`, `(current-seconds)`, `(eval (quote (+ 1 2)))`, in a case of its own | evaluation fails with `evaluation-analysis`; both diagnostics are `error evaluation-analysis FILE:6:2: ` and, for `require` and `eval`, `NAME is not supported: code is loaded only by the ns form`, for the two others `unresolved symbol: NAME` |
| `glob-iteration` | each of `(count (glob "*.rs"))`, `(map (fn [p] p) (glob "*.rs"))` | evaluation fails with `evaluation-runtime` |
| `reader-extension` | `#reader base (+ 1 2)` | evaluation fails with `evaluation-syntax`; both diagnostics are `error evaluation-syntax FILE:6:1: tagged literals are not supported: #reader` |
| `first-form` | lines 1 and 2 become `(ns other {:project "bad" :product "bad"})` | evaluation fails with `evaluation-invalid`; both are `error evaluation-invalid FILE:1:1: a build file starts with (ns build {:project "NAME" :product "NAME"} ...)` |
| `missing-field` | ` :crate "bad_x"` is taken out | evaluation fails with `evaluation-invalid`; both are `error evaluation-invalid FILE:4:3: rust-staticlib: missing field :crate` |

## Group 2: what runs, and what is reused

The compiler is started through the stand-in toolchain, and every build is [held to its
count](#what-every-build-is-held-to). `TARGET` is `x86_64-unknown-linux-gnu`.

### `links`

An empty workspace with a project `l`: a target `dep` of the rule `DEP`, and a target `user`
of the rule `USER` that links it. Each pair in a case of its own. Two tests.

| Test | `DEP`, linked by `USER` | Shows |
|---|---|---|
| `refused` | `rust-binary` by `rust-binary`; `rust-test` by `rust-binary`; `rust-staticlib` by `rust-library`; `rust-staticlib` by `rust-staticlib` | the build of `l:user` exits with status 1, a `graph` error, and no request |
| `allowed` | `rust-library` by `rust-binary`; `rust-staticlib` by `rust-binary`; `rust-library` by `rust-staticlib`; `rust-library` by `rust-library` | status 0 |

### `store-create`

The fixture `producer`; no store is created by the test before the step that says so. One
test.

| Step | Does | Shows |
|---|---|---|
| `missing-store` | a build of `chain:other` | status 1; a line of standard error starts with `error execution open store:`; no request; **neither the store nor the index was created** |
| `missing-option` | `store-create` without each of `--store`, `--layout-version`, `--algorithm`, `--encoding`, in turn | status 2; the line `error usage missing --OPTION` |
| `refused` | `store-create` with a relative `--store`; with `--layout-version 4294967297`; with `--layout-version 2` | status 2 and a `usage` error, twice; then status 1 and the line `error execution create store: unsupported store configuration`. The store is absent after the three |
| `created` | `store-create`, whole; then again | status 0, and the store's test tool verifies the instance (`verify STORE check`); then status 1, a line that starts with `error execution create store:` |
| `first-build` | a build of `chain:other` | status 0; one request; the test tool verifies the instance again |

### `producer`

The fixture `producer`; every build asks for `chain:app`, `chain:gen` and `chain:other`. One
test.

| Step | Does | Shows |
|---|---|---|
| `cold` | build `b1`; runs `b1.out/chain/app/app`; reproduces `chain:gen` with the toolchain uncounted: `gen.rs`, and `--edition=2024 --crate-name=chain_gen --crate-type=staticlib --target=TARGET -Copt-level=2 gen.rs -o ../out/libchain_gen.a` | status 0; three requests; the program exits with status 0; **the library of the build has the bytes of the independent one** |
| `producer-changed` | Adds a comment line to `gen.rs`; build `b2` | status 0; one request; `chain:gen` executed under another key, with the same output bytes; `chain:app` and `chain:other` hit |
| `hit-stores-nothing` | Removes from the store the object of `other.rs`, whose path the test makes from the size of the file and the hash that the test tool gives its bytes, and which was there; build `b2b` | status 0; no request; the object is still absent |
| `miss-stores-first` | Adds a comment line to `other.rs`; build `b2c` | status 0; one request; `chain:other` executed; the object of the new bytes is in the store |
| `runner-changed` | Writes the plan of the launcher again with a `#` line; build `b3` | status 0; **three requests**: the launcher is part of every key |

### `failure`

The fixture `failing`; the build asks for `f:app` and `f:good`. Two tests.

| Test | Does | Shows |
|---|---|---|
| `failing-tool` | a build | status 1, an `execution` error; `f:bad` failed; the line `skipped f:app`; `f:good` executed, **after the failure and in the same process**: the `result` lines of the trace are that of `f:bad`, `error`, then that of `f:good`, `ok` |
| `signalled-tool` | The plan of the launcher has `when-argument --crate-name=f_bad`, `say about to terminate`, `signal SIGTERM`, `end`. A build | status 1; `f:bad` failed; `skipped f:app`; `f:good` executed; standard error holds `error execution f:bad: terminated by signal SIGTERM (15)\n` and `\nabout to terminate\n`, the two `\n` being a backslash and an `n`, as a diagnostic writes a line feed |

### `test-stages`

The fixture `test-stages`; `P` is `ws/foundation/staged`, and every build asks for
`staged:check`. One test.

| Step | Does | Shows |
|---|---|---|
| `failing-run` | build `bad` | status 1; two requests; `compile` executed and `run` failed; nothing under `bad.out` |
| `stored-executable` | Keeps the two files of `scratch/action/out`, `stdout` and `stderr`. Reads the entry of the compile key with `inspector index-entry`, and the object of its one output with the test tool. Reproduces with the pinned compiler alone: `test.rs` and `compile-only.txt`, and `-Clinker=TOOLCHAIN/link -Clinker-flavor=gcc --edition=2024 --crate-name=staged --test --target=TARGET -Copt-level=0 test.rs -o ../test` | the entry has the key of its name and one output, `test`, executable; **the object has the bytes of the independent executable** |
| `independent-run` | Makes `scratch/action/work` again with `runtime.txt` alone, and runs `../test --test-threads=1` there, in the environment of an action | a status that is not 0, which standard error of the build names, `exited with status N`; the kept `stdout` is that of this run but for the duration on its line `test result:`; the kept `stderr` is equal |
| `runtime-only` | Writes `ready` and a line feed to `P/runtime.txt`; build `fixed` | status 0; `compile` hit with the first key; one request; `run` executed with another key than the failed one; `scratch/action/work/compile-only.txt` is absent; `fixed.out/staged/check/stderr` is not empty |
| `compile-only` | Writes another content to `P/compile-only.txt`; build `recompiled` | status 0; one request; `compile` executed with a new key, **whose entry has the same reference**; `run` hit with the key that `fixed` executed; `scratch/action/work/runtime.txt` is absent; `fixed.out/staged/check` and `recompiled.out/staged/check` are the same tree |
| `compile-failure` | Writes a `test.rs` that does not compile; build `broken` | status 1; `compile` failed; one request: no run; nothing under `broken.out` |

### `crash`

The fixture `producer`. Three tests, `written`, `synced` and `renamed`: the step of [the
publication of an index entry](../../build-engine/docs/formats.md#index-directory) after
which the engine is killed.

| Step | Does | Shows |
|---|---|---|
| `killed` | `build --test-fault index-kill=STEP:1 chain:other`, by `engine` | the command was ended by a signal; the trace has one request; standard output is empty: nothing is reported before the directories are synced |
| `next` | build `b2` of `chain:other`; reproduces it with the toolchain uncounted: `other.rs`, and `--edition=2024 --crate-name=chain_other --crate-type=staticlib --target=TARGET -Copt-level=2 other.rs -o ../out/libchain_other.a` | status 0; the library has the bytes of the independent one; `chain:other` is **hit after `renamed`, executed after `written` and `synced`**: the rename is the commit point |

## The order of the groups

| Group | Cases of the script | Needs, beyond the groups before it |
|---|---|---|
| 1 | `neighbours`, `manifest-name`, `manifest-kind`, `nested`, `limits`, `language` | the box; `build.cases` |
| 2 | `links`, `store-create`, `producer`, `failure`, `test-stages`, `crash` | the stand-in; `inspector index-entry` |
| 3 | `write-paths`, `scratch`, `live`, `live-mmap`, `blocked-report`, `index-size`, `directory-listing-errors` | several verbs in one start of the box; plan lines that wait; the tracer in an environment |
| 4 | `store`, `c-abi`, `exports`, `store-layout`, `read-only-toolchains`, `data-files`, `describe`, `evaluate-effects`, `reader-limits` | the count of the pinned launchers; `inspector report` and `description`; the tracer |
| 5 | `products`, `crate-chain`, `toolchain-scope`, `toolchains`, `catalog-errors`, `common-language`, `summarize`, `affected-summary`, `artifacts` | `inspector summary` |
| 6 | `ocaml-discovery`, `ocaml-compilation`, `ocaml-native` | the pinned OCaml compiler as an oracle |
| with `build-engine/tests` | `vectors` | `inspector action` and the encoder of the table |

Groups 3 to 6 are not specified yet: each gets its section here, and the contracts that it
needs in [`box.md`](../../test-testkit/docs/box.md) and in [the inspector's
README](../../build-testkit/README.md#what-is-to-come), before its scenarios are written.

## When a group leaves the script

1. **A verifier who wrote neither side injects errors**, one at a time, in a scratch copy:
   in the engine for what a case shows of it, in the scenario for an assertion that could be
   dropped. The list is written before the scenarios are: one error for each row of the
   tables above, and those that the reviews of the script recorded for the case.
2. **Both sides are run on each error.** An error that the script finds and the scenario
   does not keeps the case in the script. One that neither finds is recorded as a limit, in
   this document.
3. **The names of the group then leave the script's list `all`, with their functions and
   whatever nothing else of the script calls**, and their rows leave the script's README.
   The script is run once more on what is left: it must pass, with a count of `PASS` lines
   that the removal states.
4. The fixtures stay under `system/build-cli/tests/acceptance/fixtures/` until the last
   group is gone. They then move to `system/build-systemtest/fixtures/acceptance/`, and
   `build.cases` is the one place that names their directory.
