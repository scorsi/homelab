# The cases of the engine's command line

The scenarios that take the place of `system/build-cli/tests/acceptance/run.sh`, group by
group. **Each case of the script becomes one scenario of the same name**, whose tests are the
parts of the case. The script keeps a case until its scenario [fails where the script
fails](#when-a-group-leaves-the-script); this document is then what says what the case
shows, and the row of the script's README goes with the case.

Groups 1 to 3 are specified here. The others are named in [the order of the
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
| `(listing e paths)` | The lines of `box list`, each as `[path kind]`. A line is cut where its end is one of the five things that the box says: a path may hold spaces, but not the text ` link `. |
| `(inspector e arguments)` | The result of `tools/inspector` with these arguments, which must have exited with status 0. |
| `(relative case path)` | An absolute path of the environment as a path from its root, which is what `read-file` takes. |
| `(action-environment e case)` | The environment of an action of the case: `PATH`, as its configuration has it, and `LC_ALL`. |
| `(object-path case reference)` | Where the store of the case keeps an object: `STORE/objects/KIND/HH/b3:HEX`, from its reference. |
| `(present? e path)` | Whether something is at the path. |
| `(start-case e name)` | Creates `ROOT/NAME/` with `ws/`, `scratch/` and `traces/`, and gives the case: a map of the absolute paths `:dir`, `:ws`, `:store`, `:index`, `:scratch`, `:traces`, `:config`, `:toolchain`, `:launches`, `:host`. Nothing else is created: no store, no index. |
| `(add-fixture e case fixture)` | Overlays the fixture of that name on `ws/`, then renames each `build.sexp.in` of `ws/` to `build.sexp`. |
| `(stand-in-toolchain e case lines)` | Makes [the stand-in toolchain](#the-stand-in-toolchain) of the case, the plan of its launcher having `lines` before its `exec`, and writes its catalog as `ws/toolchains.sexp`. Called again, when `:toolchain` is there, it writes the plan again and nothing else. |
| `(write-config e case fields)` | Writes the configuration of the case. `fields` has every key: `:time-ms`, `:memory-bytes`, `:depth`, each a number or `nil` for a line that is left out; `:namespaces`, `:fixture` or `:workspace`; `:toolchain-root`, a path. |
| `(create-store e case)` | `cas-test-tool create STORE 1 b3 none`. |
| `(engine e case arguments timeout)` | The result of `built/hlab-build` with these arguments, an empty environment and no input, started at the root. It asserts nothing; the case is taken so that every definition has it. |
| `(build e case tag options labels timeout)` | A build of the labels with a trace and an output directory of its own, `traces/TAG.trace` and `TAG.out`, and [what every build is held to](#what-every-build-is-held-to). It gives `:run`, the result; `:trace`, the text of the trace, empty when there is none; `:requests`, the keys of its `request` lines in order; `:launches`, the number of lines that the build added to the count; `:out`, the path. |
| `(actions run)` | The lines `executed`, `hit`, `failed` and `rejected` of a report, each as `[verb label action key]`. |
| `(key-of run verb label action)` | The key of that line, or `nil`. For a plan, `verb` is `action`. |
| `(diagnostic run)` | The first line of standard error. |
| `(error-code run)` | The word after `error ` in that line, or `nil`. |
| `(reproduce e case compiler package files arguments)` | [An independent compilation](#an-independent-compilation), and its result. `compiler` is `:uncounted` or `:pinned`; its time is that of a build. |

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

### The deadline of a case

**Two values, each one definition of `test.sexp`**: 60,000 ms for a scenario none of whose
tests starts a compiler, and 240,000 ms for every other, whatever the number of its
compilations. A deadline is a bound that a passing test does not come near, and it is not
tuned for each case: three values had appeared in ten scenarios. A scenario that needs more
states its own, with the reason, as those that build with the pinned toolchains do.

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

### Where a diagnostic is looked for

**An error code is that of the first line of standard error**: `error-code` and `diagnostic`
read that line. The script took a code on any line; the engine writes its diagnostic first,
and a case that looks elsewhere says so in its row.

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
catalog, and requires no launch. **`neighbours` is the exception**: its workspace is
`repo/`, with the catalog of the repository, which an evaluation does not read; its
configuration names the place of a stand-in that is not made. Of the six, `manifest-kind`
alone creates a store, for its build.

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

**What `source-size` does not tell apart**: a source that is refused where it is read, at
one byte more than the limit, from one that is read to that byte and refused when the heap
is measured. Both are the same diagnostic, and no command line can show the difference: a
source that is longer than the limit cannot be held under it. The bound of the read is
shown from inside, by `build-engine:host`, "reading the file is bounded even when its first
form is small" and "a module one byte longer than the memory limit".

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
| `hit-stores-nothing` | Removes from the store the object of `other.rs`, at its `object-path`, from the size of the file and the hash that the test tool gives its bytes, and which was there; build `b2b` | status 0; no request; the object is still absent |
| `miss-stores` | Adds a comment line to `other.rs`; build `b2c` | status 0; one request; `chain:other` executed; the object of the new bytes is in the store. **That it is stored before the action runs is not seen here**: [`scratch`, `concurrent`](#scratch) sees it, where an input comes while its action still waits |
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
| `killed` | `build --test-fault index-kill=STEP:1 chain:other`, by `engine` | the command was ended by `SIGKILL`, as [the fault](../../build-cli/docs/cli.md#test-faults) says; the trace has one request; standard output is empty: nothing is reported before the directories are synced |
| `next` | build `b2` of `chain:other`; reproduces it with the toolchain uncounted: `other.rs`, and `--edition=2024 --crate-name=chain_other --crate-type=staticlib --target=TARGET -Copt-level=2 other.rs -o ../out/libchain_other.a` | status 0; the library has the bytes of the independent one; `chain:other` is **hit after `renamed`, executed after `written` and `synced`**: the rename is the commit point |

## Group 3: paths, and what runs together

The cases that refuse a path, hold a compiler, start two engines, or kill one. What runs
together runs in **one command**: one start of the box with [several
verbs](../../test-testkit/docs/box.md#for-group-3-of-the-engines-cases-what-runs-together),
whose programs write their status and their streams in files that the test reads after it.
One case places the tracer.

### What the group adds

`directory-listing-errors` alone has one content more, in an environment `case-traced` that
is `case` with it:

| At | Content | From |
|---|---|---|
| `tracer/` | [the tracer](../../test-testkit/docs/tracer.md#in-an-environment): `tracer/tracer` | `test-testkit:tracer` |

`build.cases` gains, by its owner:

| Definition | Gives, or does |
|---|---|
| `(together e steps timeout)` | One start of the box with these verbs, each a vector, joined by `;`. It must have exited with status 0; the result has what its verbs that look printed. |
| `(program e name)` | What a program of `start` or `run` left, read back: a map with `:exit` or `:signal`, from `NAME.status`, and `:stdout` and `:stderr`, from the two files: the shape of a result, so that `actions`, `diagnostic` and `error-code` take it. |
| `(build-command case config tag options labels)` | The argument vector of a build of the case, from `built/hlab-build` on, with `traces/TAG.trace` and `TAG.out`: what a verb `start` or `run` is given after its `--`. |
| `(waiting-toolchain e case)` | A second stand-in toolchain, `:waiting-toolchain`, and a second configuration that names it, `:waiting-config`, beside those of the case. Its launcher has [the lines that hold it](#the-launcher-that-waits). |
| `(launcher-plan e case toolchain before after)` | Writes the plan of the launcher of that toolchain so that it **runs** the compiler and goes on: `count`, `before`, the two `argument` lines, `run RUN/rust/run.sh`, then `after`. |
| `(keep e path)`, `(kept? e path)` | Copies the tree `path` to `path.kept`; then says whether `same-tree` finds the two the same, after removing the copy. |
| `(held-to e case tag before)` | [What every build is held to](#what-every-build-is-held-to), for a build that a verb of the box ran: `before` is the count of `LAUNCHES` that the test read before the command. |

- `(keep …)` compares names, kinds, bytes, the owner-execute bit and the targets of links.
  The script compared an archive, which had every mode bit too: the others are not compared.
- A time that a verb is given, `MS`, is a bound that a loaded host does not reach: 10,000 for
  a file that a program creates at its start, 90,000 for a build.

### The launcher that waits

The lines that `waiting-toolchain` puts before the `exec` of its launcher, `DIR` being
`:dir` of the case:

```
here held
pid DIR/launcher.pid
mark DIR/ready
wait DIR/release 60000
when-file DIR/cancel
exit 0
end
```

A compiler that is started writes where it is, says that it is there, and waits to be let
go; let go with `cancel` there, it ends without compiling and without touching its
directory.

### `write-paths`

The fixture `producer`. A build `seed` of `chain:gen`, status 0, gives a store and an index
with something in them. Each layout below is a directory `P` of its own with `P/traces/`;
unless the layout says otherwise the command is given `P/store`, `P/index`, `P/scratch`,
`P/traces/build` and, for its output, `P/out`. Four tests.

**A refusal**, in the tables, is: the command for `chain:other` exits with status 2;
standard error is `error usage ` and the text, one line and nothing else; standard output is
empty; and `P`, kept before the command, is the same after it.

**`refused`**, 78 layouts: for each row, each state and each relation but a child of a trace
file that exists, which is no path.

| Command | Writer | Protected |
|---|---|---|
| `build` | `--out` | `--trace`, `--store`, `--index` |
| `build` | `--trace` | `--store`, `--index` |
| `artifacts --consumer chain` | `--emit` | `--trace` |
| `artifacts --consumer chain` | `--trace` | `--store`, `--index` |

| Relation | The protected path, `PEER` | The writer's path, `REAL` |
|---|---|---|
| `equal`, `writer-alias`, `protected-alias` | `P/protected/NAME`, `NAME` being `store`, `index` or `trace` | the same path |
| `parent` | `P/protected/parent/NAME` | `P/protected/parent` |
| `child` | `P/protected/NAME` | `PEER/child`; `PEER/format` for a trace in an index |

| State | What is there before the command |
|---|---|
| `present` | `PEER` exists: a copy of the store of `seed`; or a copy of its index, with a copy of its store at `P/store`; or a file `existing trace`, with a new store at `P/store` |
| `absent` | `PEER` does not exist. A new store is at `P/store`, unless the store is what is protected |

- **The aliases**: with `absent`, a link `P/alias` to `protected`, and the alias is
  `P/alias/NAME`; with `present`, a link `P/alias` to `PEER`, and the alias is `P/alias`.
  `writer-alias` gives the writer the alias; `protected-alias` gives it to the protected
  option.
- **The text** is `--WRITER REAL overlaps --PROTECTED PEER`, the two paths resolved, whatever
  was given. For `--emit` on the file of the trace itself, `equal` and the two aliases, it
  is `--emit GIVEN is the file of --trace`, the path as given.

**`order`**: where two rules of [the table of the
command](../../build-cli/docs/cli.md#the-paths-of-build-and-artifacts) apply, the first is
the one reported.

| Layout | The text |
|---|---|
| `artifacts`: the trace is `P/store/trace`; `--emit` is the same file through a link `P/alias` to `.` | `--emit P/alias/store/trace is the file of --trace` |
| `--out` is `P/store`; the trace is `P/store/trace` | `--out P/store overlaps --trace P/store/trace` |
| `--out` is `P/protected`, which holds the store and the index | `--out P/protected overlaps --store P/protected/store` |
| `--out` is `P/index`, the index itself; the trace is `P/store/trace` | `--out P/index overlaps --index P/index` |
| the trace is `P/protected`, which holds the store and the index | `--trace P/protected overlaps --store P/protected/store` |
| the workspace is a copy, `P/ws`; the index is `P/ws/index`; the trace is `P/ws/index/format` | `--trace P/ws/index/format overlaps --index P/ws/index` |

**`dangling`**: a new store; `P/dangling` is a link to `missing`. Given as `--out`, then as
`--trace`, each is a refusal with `P/dangling: No such file or directory`.

**`beside`**: a new store; nothing is refused.

| Step | Does | Shows |
|---|---|---|
| `build` | a build of `chain:other` with `--out P/index-out` | status 0; `P/index-out/chain/other/libchain_other.a` and the trace are files that are not empty |
| `artifacts` | `artifacts --consumer chain --emit P/index-report --trace P/traces/artifacts chain:gen` | status 0; the report and the trace are not empty |

### `scratch`

The fixture `producer`. Five tests.

**`overlap`**: `A` is `DIR/arena/action`, with a file `sentinel` in `A`, in `A/action` and in
`A/inside/action`; `DIR/alias` is a link to `DIR/arena`.

| Step | Does | Shows |
|---|---|---|
| each of `workspace`, `store`, `index`, `out`, `trace`, with each of four scratch paths: `A`; `DIR/arena`; `A/inside`; `DIR/alias/action/inside` | a build of `chain:other` whose option of that name is `A`, or `A/trace` for the trace | status 2; a line of standard error starts with `error usage --scratch ` and holds ` overlaps --OPTION `; no request; `A/sentinel` has its bytes; and so has `SCRATCH/action/sentinel`, but when the scratch is `DIR/arena` |
| `prospective` | `--scratch DIR/arena --out DIR/alias/action/new-out` | status 2; the line `error usage --scratch DIR/arena overlaps --out A/new-out`: **a path that does not exist yet is resolved through the link that leads to it**; no request |
| `trace-file` | `A/trace` is a file with the bytes of the sentinel; `--scratch A/trace --trace A/trace` | status 2; the line `error usage --scratch A/trace overlaps --trace A/trace`; the file has its bytes |

**`recheck`**: the plan of the launcher runs the compiler, then `link DIR/scratch/action/out
DIR/retargeted.out`, then `exit 0`: the first action makes the output path of the build lead
into its own directory.

| Step | Does | Shows |
|---|---|---|
| `retargeted` | a build of `chain:gen` and `chain:other` with `--out DIR/retargeted.out`, by `engine` | `chain:gen` executed; `chain:other` failed; a line of standard error starts with `error execution chain:other: --scratch ` and holds ` overlaps --out `: **the paths are checked again before each action**; one launch; `DIR/retargeted.out/libchain_gen.a` is not empty: the first action's directory was not removed |

**`concurrent`**: a build `warm` of `chain:gen`, status 0, then `waiting-toolchain`.
`SHARED` is `DIR/traces/shared.trace`, which two builds are given; `INPUT` is the object of
`main.rs` in the store. One command:

```
start DIR/owner -- build, waiting configuration, --index DIR/owner.index, --trace SHARED,
                   chain:other
await-file DIR/ready 10000
list INPUT
copy DIR/scratch/action/work/held DIR/held.then
link DIR DIR/alias
start DIR/contender -- build, --scratch DIR/alias/scratch, --trace SHARED, chain:app
await-file INPUT 10000
run DIR/hit 10000 -- build, --trace DIR/traces/hit.trace, chain:gen
alive DIR/contender.pid
copy SHARED DIR/shared.then
copy LAUNCHES DIR/launches.then
write DIR/release ""
wait DIR/owner 90000
wait DIR/contender 90000
```

| Shows | By |
|---|---|
| the first compiler runs in the reserved directory | `held.then` is `DIR/scratch/action/work` and a line feed |
| **a contender publishes its input and then waits for the scratch**, also when it names it through a link | `INPUT` was absent, then came; the contender was `alive` when `hit` had ended |
| **a build that only hits does not wait** | `hit` exited with status 0 within its bound; `chain:gen` hit; no request; its library has the bytes of `warm`'s |
| nothing else ran while the first action held the scratch | `shared.then` is one line; `launches.then` has one line more than before the command |
| the two builds end well, one after the other | both exited with status 0; `SHARED` is four lines: `request K1 staticlib`, `result K1 ok`, `request K2 bin`, `result K2 ok`, `K1` the key that the owner executed for `chain:other`, `K2` the contender's for `chain:app`; two launches in all |
| the outputs are whole | `contender.out/chain/app/app` exits with status 0; the owner's library has the bytes of an independent compilation, as in [`crash`](#crash) |

**`recovery`**: `waiting-toolchain`. One command:

```
start DIR/killed -- build, waiting configuration, --trace DIR/traces/killed.trace, chain:other
await-file DIR/ready 10000
write DIR/store/sentinel "protected" and a line feed
link DIR/store DIR/scratch/action/work/link
signal DIR/killed SIGKILL
wait DIR/killed 10000
copy DIR/traces/killed.trace DIR/killed.then
list DIR/scratch/action/work/held
write DIR/cancel ""
run DIR/recovered 15000 -- build, --trace DIR/traces/recovered.trace, chain:other
alive DIR/launcher.pid
write DIR/release ""
```

| Shows | By |
|---|---|
| the engine was killed inside its action | `killed` was `signaled SIGKILL`; `killed.then` is one line, a request; `held` was a file |
| **the next build takes the scratch without waiting for the old compiler** | `recovered` exited with status 0 within 15 s; the old launcher was `alive` after it |
| **it replaces the stale tree and follows no link of it** | after the command: one request in its trace; `work/held` and `work/link` are absent; `store/sentinel` has its bytes; its library has the bytes of `scratch/action/out/libchain_other.a` |
| a hit leaves the scratch alone | a build `recovered-hit`: status 0; no request; `scratch/action/out/libchain_other.a` is still there; the same library |

**`symlink`**: `DIR/store/sentinel`; `DIR/scratch/action` is a link to the store.

| Step | Does | Shows |
|---|---|---|
| `planted` | a build of `chain:other`, by `engine` | status 1; the line `error execution chain:other: DIR/scratch/action must be a real directory owned by the build user`; one request, whose `result` line ends with `error execution`; no launch; nothing under its output; the link is still a link; the sentinel has its bytes |

### `live`

The fixture `producer`; the builds ask for `chain:app` and `chain:other`. Two tests.

| Test | Does | Shows |
|---|---|---|
| `changed-during` | The launcher's plan has `once DIR/mutated`, `append WS/foundation/chain/main.rs // changed`, `end`: the first compiler changes a source while it runs. Build `b1`, then `b2` | `b1`: status 1; `inputs-changed`; `chain:gen` rejected, and not executed; nothing under its output; **the output of the rejected attempt is in the store**: the test tool reads the reference of the `rejected` line. `b2`: status 0, and it requests the key that was rejected: a rejected attempt is not published |
| `coverage-lost` | Build `b1` with `--test-fault watch-loss-after-request=1`, then `b2` | `b1`: status 1; `watch-coverage-lost`; `chain:gen` rejected. `b2`: status 0, with the rejected key requested |

### `live-mmap`

An empty workspace with a project `p`: a `rust-binary` `app` of `main.rs`, which prints `O`.
`waiting-toolchain`, which is the toolchain of every build of the case. The test compiles
`repo/system/build-cli/tests/acceptance/mmap-write.rs` once, with the pinned compiler alone:
a program that maps a file, changes its first `O` to `N` through the mapping when `ready`
is there, creates `release`, and keeps the mapping until `done` is there. Seven tests.

**The five edits of a file that the engine read**:

| Test | The file that changes, `W` | Prepared so |
|---|---|---|
| `driver` | `TOOLCHAIN/driver.plan` | A third stand-in, `driver`, is a member of the toolchain with its plan: `append DIR/driver-ran O`, then `exec RUN/rust/driver.sh`. The plan of `link` is `exec TOOLCHAIN/driver`. The test requires that the plan holds one `O` |
| `source` | `P/main.rs` | the same toolchain as `driver` |
| `module` | `P/modules/options.sexp` | It defines `output` as `"O"`; the build file requires it and has `:output options/output` |
| `manifest` | `P/build.sexp` | It has `:output "O"` |
| `catalog` | `ws/toolchains.sexp` | It ends with a comment line, `; O` |

| Step | Does | Shows |
|---|---|---|
| `planned` | `plan p:app` | the key of the action, before the edit |
| `edited` | One command: `start DIR/writer -- mmap-write W DIR/mapped DIR/ready DIR/release DIR/done`; `await-file DIR/mapped 10000`; `run DIR/b1 90000 --` a build of `p:app`; `write DIR/done ""`; `wait DIR/writer 10000` | the writer exited with status 0: the mapping was open during the build. The build: one request; status 1; `p:app` rejected **under the key planned**; nothing under its output; no entry in the index |
| `provisional` | Runs the program that the action left in `scratch/action/out` | it prints `O`: the attempt was of the bytes read first |
| `seen`, for `driver` and `source` | | `inputs-changed`; `DIR/driver-ran` is the line `N` for `driver`, **the action ran with the file as it had become**, and `O` for `source` |
| `named`, for the three others | Then writes the first bytes back, and builds `stable` | the diagnostic of `b1` is `error inputs-changed W changed after it was read`; `stable`: status 0; the line `executed p:app compile KEY`, the key planned; its output is there, executable |

**The two edits of a declaration bundle**, `bundle-replace` and `bundle-mmap`. The build file
has `:output "O"`, evaluated to `original.bundle`, then `:output "N"`, evaluated to
`alternate.bundle`; `plan --declarations` of each gives two keys that differ. `ACTIVE` is a
copy of the first, and the builds are given `--declarations ACTIVE`.

| Test | The command | Shows |
|---|---|---|
| `bundle-replace` | `start DIR/changed --` the build; `await-file DIR/ready 10000`; `replace DIR/replacement ACTIVE`, the replacement being a copy of the second bundle; `write DIR/release ""`; `wait DIR/changed 90000` | `inputs-changed` |
| `bundle-mmap` | as `edited` above, with `ACTIVE` for `W` | the diagnostic is `error inputs-changed ACTIVE changed after it was read` |

Both then show: `ACTIVE` has the bytes of `alternate.bundle`; the attempt was rejected under
the key of the first bundle, as in `edited`; and, the first bundle copied back, a build
`stable` exits with status 0, executes that key, and restores `p/app/O`, executable.

### `blocked-report`

The fixture `producer`; `waiting-toolchain`, the toolchain of the case. `plan chain:other`
gives the key `K`; `ENTRY` is `DIR/index/entries/HH/K`. Two tests, each one command, in which
the build of `chain:other` is `start-blocked DIR/b1`: **its standard output is full**.

| Test | After `await-file DIR/ready 45000` | Shows, beyond the common |
|---|---|---|
| `before` | `list ENTRY`; `append WS/foundation/chain/other.rs` a comment line; `write DIR/release ""`; `drain DIR/b1`; `wait DIR/b1 45000` | the entry was `absent` at the edit; `chain:other` rejected; the entry is absent after; `DIR/index/tmp` is empty: **a change before the commit leaves nothing** |
| `report` | `write DIR/release ""`; `await-blocked DIR/b1 45000`; `list ENTRY`; the same `append`; `drain DIR/b1`; `wait DIR/b1 45000` | the entry was a file at the edit: **the engine commits before it reports**; `chain:other` executed is in the report that was drained; the entry is still a file |

Common to both: status 1; `inputs-changed`; `K` requested; nothing under the output.

### `index-size`

The fixture `producer`. One test.

| Step | Does | Shows |
|---|---|---|
| `seed` | a build of `chain:other`; `ENTRY` is the entry of its key, copied to `DIR/valid` | status 0 |
| `oversized` | `resize ENTRY 268435456`; then one command: `limit-address-space 402653184`; `run DIR/large 90000 --` the build | status 1; standard error holds `error index-corrupt ENTRY:`; no request: **an entry is not read whole to learn that its length is wrong**. The limit leaves room for the heap that the runtime reserves and none for the entry |
| `symlink` | Removes the entry; `link DIR/valid ENTRY`; a build | status 1; `error index-corrupt ENTRY:`; no request: a link to the right bytes is no entry |

### `directory-listing-errors`

The fixture `producer`, with the tracer. `ws/foundation/chain` gains `extra/value.txt`, and
its `chain:other` the source `(glob "extra/**")`. A **trial** is a directory `T` with a new
store, and a stale tree in its scratch: `T/scratch/action/sentinel` and
`T/scratch/action/stale/sentinel`. Every build of the case is of `chain:other`, on `T`. One
test.

| Step | Does | Shows |
|---|---|---|
| `clean` | `tracer/tracer --output DIR/clean.trace --calls getdents64,inotify_add_watch --` the build | status 0. **The listings**: the `getdents64` calls of the trace, in order, each with the directory of its first argument and what it returned. There is one at least, and every one is at the place `0`: a listing by another process of the engine would not be reached |
| `classified` | | each listing has its code: `watch-coverage-lost` when its directory is the one that the last `inotify_add_watch` before it named, until a listing of it returns 0 or another directory is listed; `graph` otherwise |
| `failed`, for the `K`th listing, each in a new trial | the same build with `--rule 0:getdents64:K:error=EIO` | the trace has the rule applied, on that directory, and no `unused` line; status 1; standard error is one line: `error execution chain:other: read directory D: Input/output error` for a directory `D` of the scratch, `error CODE D: Input/output error` otherwise; the report has no `executed`, `hit` or `output` line and the trace of the build no `result … ok`; no launch; a directory of the scratch still has its `sentinel` |
| `retried`, after each | the build again, not traced, on the same trial, to another output | status 0; `chain:other` executed with the key of `clean`; the output is the same tree as that of `clean` |

- **The script's launcher copied its inputs and listed nothing**, since `strace` failed the
  `K`th call of every process. The rule of the tracer is of one place, so the compiler runs
  as in the other cases, and its own listings are not counted.
- The count of listings is not fixed by this document: the case fails each that the clean
  build made, the ones that return 0 included.

## The order of the groups

| Group | Cases of the script | Needs, beyond the groups before it |
|---|---|---|
| 1 | `neighbours`, `manifest-name`, `manifest-kind`, `nested`, `limits`, `language` | the box; `build.cases` |
| 2 | `links`, `store-create`, `producer`, `failure`, `test-stages`, `crash` | the stand-in; `inspector index-entry` |
| 3 | `write-paths`, `scratch`, `live`, `live-mmap`, `blocked-report`, `index-size`, `directory-listing-errors` | several verbs in one start of the box, and programs beside it; plan lines that wait and that write; the tracer, for the last |
| 4 | `store`, `c-abi`, `exports`, `store-layout`, `read-only-toolchains`, `data-files`, `describe`, `evaluate-effects`, `reader-limits` | the count of the pinned launchers; `inspector report` and `description`; the tracer |
| 5 | `products`, `crate-chain`, `toolchain-scope`, `toolchains`, `catalog-errors`, `common-language`, `summarize`, `affected-summary`, `artifacts` | `inspector summary` |
| 6 | `ocaml-discovery`, `ocaml-compilation`, `ocaml-native` | the pinned OCaml compiler as an oracle |
| with `build-engine/tests` | `vectors` | `inspector action` and the encoder of the table |

Groups 4 to 6 and the last row are not specified yet: each gets its section here, and the
contracts that it needs in [`box.md`](../../test-testkit/docs/box.md) and in [the inspector's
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
