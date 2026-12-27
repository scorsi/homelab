# The cases of the engine's command line

The scenarios that take the place of `system/build-cli/tests/acceptance/run.sh`, group by
group. **Each case of the script becomes one scenario of the same name**, whose tests are the
parts of the case. The script keeps a case until its scenario [fails where the script
fails](#when-a-group-leaves-the-script); this document is then what says what the case
shows, and the row of the script's README goes with the case.

Groups 1 to 4 and E are specified here. The others are named in [the order of the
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
  `repo/system/build-cli/tests/acceptance/fixtures/`, where they stay until the last group
  leaves the script; the language library and the vocabulary projects, which a fixture
  workspace names by their absolute paths; and, for the cases that build the repository
  itself, the workspace.
- **`host-config` gives two**: the root of the pinned Rust toolchain, the value of its line
  `toolchain-root rust`, called `RUN` below; and the `PATH` of an action, the value of its
  line `environment PATH`.
- **A run of these scenarios is made again when any file of the workspace changes**: the copy
  is an input. They are scenarios of the gate, not of a loop of edits.
- **No command is a line of `/bin/sh`.** A command is `built/hlab-build`, a verb of the box
  or of the inspector, the store's test tool, a program that a build restored, or the pinned
  compiler by its path. A test asks the box for the root of its environment once, and writes
  absolute paths itself.

<a id="three-rules"></a>**Three rules of every case**, each learned from a scenario that
passed and was wrong, or failed and was right:

1. **No assertion counts a marker, or looks for one, in a text that holds a path, a key or
   a digest.** The gate ran under a directory whose name held an `O`, and a test that
   counted the `O` of a plan failed there. A marker is looked for where the test put it: in
   the field, the operand or the line that holds it and nothing else. **A new scenario is
   run once under a directory whose name holds its markers**, before it is joined: its
   letters, and the words that it looks for in a diagnostic.
2. **Every judge has a control.** A judge is a definition that says whether what a command
   left is right: a comparison of bytes or of trees, the search of a diagnostic, a count of
   requests, the reading of a trace. A scenario that rests on one shows once, on what its
   own commands left, that the judge can say no: the same call on something known to be
   wrong. A judge that accepts everything passes every other row. The control is a step of
   the scenario, named `control` or `judge`, and its rows are in the section of the case.
3. **A row fails in its own words.** The message of an assertion is the first words of its
   row. A helper that cannot look at what a row needs, a file that is not there, a program
   that did not end, an entry that is not at its path, fails with those words too, which
   the test gives it: a test that stops before its assertion still says which sentence of
   this document is false.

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

**`evaluation fails with CODE`** means:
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
source that is longer than the limit cannot be held under it. **It is a limit of what is
tested, and nothing else shows the bound of the read today**: the native tests of
`build-engine:host` pass with a read that is not bounded.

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
| `(build-command case config tag options labels)` | The argument vector of a build of the case, from `built/hlab-build` on, with `traces/TAG.trace` and, for its output, `TAG.outputs`: what a verb `start` or `run` is given after its `--`. **`--trace`, `--index` or `--out` among `options` takes the place of the case's own**: the engine refuses an option given twice. |
| `(outputs case tag)` | `DIR/TAG.outputs`, where such a build restores: **not `TAG.out`**, which is the file of the standard output of a program `TAG` that the box started. |
| `(launch-count e case)` | How many times a launcher of the case was started: the lines of `LAUNCHES`, 0 when the file is not there. |
| `(entry-path case key)` | The path of the entry of a key in the index of the case: `INDEX/entries/HH/KEY`, `HH` being the first two characters of the key. |
| `(files-below e path)` | The paths of what is under `path` and is no directory; none when nothing is there. |
| `(waiting-toolchain e case)` | A second stand-in toolchain, `:waiting-toolchain`, and a second configuration that names it, `:waiting-config`, beside those of the case. Its launcher has [the lines that hold it](#the-launcher-that-waits). The configuration of the case is written before it is called; it writes the catalog of `ws/` only when there is none. |
| `(launcher-plan e case toolchain before after)` | Writes the plan of the launcher of that toolchain so that it **runs** the compiler and goes on: `count`, `before`, the two `argument` lines, `run RUN/rust/run.sh`, then `after`. |
| `(keep-tree e path)`, `(kept? e path)` | Copies the tree `path` to `path.kept`, and keeps the lines of `modes path`; then says whether `same-tree` finds the two the same **and whether `modes path` prints the same lines**, after removing the copy. |
| `(held-to e case tag before)` | [What every build is held to](#what-every-build-is-held-to), for a build that a verb of the box ran: `before` is the count of `LAUNCHES` that the test read before the command. |

- **`keep-tree` and `kept?` compare what the script's archive did**: names, kinds, bytes and
  the targets of links, by `same-tree`; and every mode bit of every entry, directories
  included, by [`modes`](../../test-testkit/docs/box.md#modes), which `same-tree` does not
  look at. A refusal that changes a mode and nothing else is
  seen: the script saw one, in 35 of its comparisons. The owner, the group and the times
  of an entry are not compared.
- **"Nothing under its output"**, in the cases below, is: `list` of the output directory of
  the build prints one line, its own, `absent` or `directory`. **An empty directory left
  there is something**: `files-below`, which passes over directories, does not show it, and
  the script, which looked for regular files, passed with one.
- `:signal` is a name in what `program` gives, `"SIGKILL"`, and a number in the result of a
  command of the runner. An engine that the box started has `PWD` and `SHLVL` in its
  environment, from the launcher of the box.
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
empty; and `P`, kept before the command, is the same after it, the mode of each of its
entries included.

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
- **A peer that exists has no read bit for its group**, set by the test before it keeps the
  layout: a refusal that gave a mode back to what it touched would then change one, which
  [the kept tree](#what-the-group-adds) sees.
- In `order`, a path that does not exist yet is the one that the script gave: the layouts
  are its own.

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
| `prospective` | `--scratch DIR/arena --out DIR/alias/action/new-out` | status 2; the line `error usage --scratch DIR/arena overlaps --out A/new-out`: **a path that does not exist yet is resolved through the link that leads to it**; no request; the three sentinels have their bytes, and `A/new-out` is not there |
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
list DIR/scratch/action/work/held
copy SHARED DIR/shared.then
copy LAUNCHES DIR/launches.then
write DIR/release ""
wait DIR/owner 90000
wait DIR/contender 90000
```

| Shows | By |
|---|---|
| the build before the two passed | `warm` exited with status 0, and executed `chain:gen` |
| the first compiler runs in the reserved directory | `held.then` is `DIR/scratch/action/work` and a line feed |
| **the tree of the first action is whole while the contender waits** | `work/held` was a file when `hit` had ended and the contender was alive: a contender that cleaned the scratch early would have taken it |
| **a contender publishes its input and then waits for the scratch**, also when it names it through a link | `INPUT` was absent, then came; the contender was `alive` when `hit` had ended |
| **a build that only hits does not wait** | `hit` exited with status 0 within its bound; `chain:gen` hit; no request; its library has the bytes of `warm`'s |
| nothing else ran while the first action held the scratch | `shared.then` is one line; `launches.then` has one line more than before the command |
| the two builds end well, one after the other | both exited with status 0; `SHARED` is four lines: `request K1 staticlib`, `result K1 ok`, `request K2 bin`, `result K2 ok`, `K1` the key that the owner executed for `chain:other`, `K2` the contender's for `chain:app`; two launches in all |
| the outputs are whole | `contender.outputs/chain/app/app` exits with status 0; the owner's library has the bytes of an independent compilation, as in [`crash`](#crash) |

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

The fixture `producer`; the builds ask for `chain:app` and `chain:other`. Two tests. **A
build that is rejected leaves nothing under its output, an empty directory included**, by
[the list of it](#what-the-group-adds): the script passed with an empty `chain/` there.

| Test | Does | Shows |
|---|---|---|
| `changed-during` | The launcher's plan has `once DIR/mutated`, `append WS/foundation/chain/main.rs // changed`, `end`: the first compiler changes a source while it runs. Build `b1`, then `b2` | `b1`: status 1; `inputs-changed`; `chain:gen` rejected, and not executed; nothing under its output; **the output of the rejected attempt is in the store**: the test tool reads the reference of the `rejected` line. `b2`: status 0, and it requests the key that was rejected: a rejected attempt is not published |
| `coverage-lost` | Build `b1` with `--test-fault watch-loss-after-request=1`, then `b2` | `b1`: status 1; `watch-coverage-lost`; `chain:gen` rejected. `b2`: status 0, with the rejected key requested |

### `live-mmap`

An empty workspace with a project `p`: a `rust-binary` `app` of `main.rs`, which prints `O`.
`waiting-toolchain`, which is the toolchain of every build of the case. The test compiles
`repo/system/build-cli/tests/acceptance/mmap-write.rs` once, with the pinned compiler alone:
a program that maps a file, changes one `O` to `N` through the mapping when `ready` is
there, creates `release`, and keeps the mapping until `done` is there. **Which `O`**: the
first of the file; or, given a sixth argument, a prefix, the byte right after that prefix,
with which the file must start and which an `O` must follow. A file that holds a path is
edited the second way: its path may hold an `O` of its own. Seven tests.

**The five edits of a file that the engine read**:

| Test | The file that changes, `W` | Prepared so |
|---|---|---|
| `driver` | `TOOLCHAIN/driver.plan` | A third stand-in, `driver`, is a member of the toolchain with its plan: `append DIR/driver-ran O`, then `exec RUN/rust/driver.sh`. The plan of `link` is `exec TOOLCHAIN/driver`. **The marker is the operand of the `append` line, and nothing else of the plan**: the writer is given the prefix `append DIR/driver-ran `, and the test requires that one line of the plan starts with it, and that this line is the prefix and `O` |
| `source` | `P/main.rs` | the same toolchain as `driver` |
| `module` | `P/modules/options.sexp` | It defines `output` as `"O"`; the build file requires it and has `:output options/output` |
| `manifest` | `P/build.sexp` | It has `:output "O"` |
| `catalog` | `ws/toolchains.sexp` | It ends with a comment line, `; O` |

| Step | Does | Shows |
|---|---|---|
| `planned` | `plan p:app` | status 0, and one key for the action of `p:app`, before the edit: a plan that gives none fails the test here |
| `edited` | One command: `start DIR/writer -- mmap-write W DIR/mapped DIR/ready DIR/release DIR/done`; `await-file DIR/mapped 10000`; `run DIR/b1 90000 --` a build of `p:app`; `write DIR/done ""`; `wait DIR/writer 10000` | the writer exited with status 0: the mapping was open during the build. The build: one request; status 1; `p:app` rejected **under the key planned**; nothing under its output; no entry in the index |
| `provisional` | Runs the program that the action left in `scratch/action/out` | it prints `O`: the attempt was of the bytes read first |
| `seen`, for `driver` and `source` | | `inputs-changed`; `DIR/driver-ran` is the line `N` for `driver`, **the action ran with the file as it had become**, and `O` for `source` |
| `named`, for the three others | Then writes the first bytes back, and builds `stable` | the diagnostic of `b1` is `error inputs-changed W changed after it was read`; `stable`: status 0; the line `executed p:app compile KEY`, the key planned; its output is there, executable |

**The two edits of a declaration bundle**, `bundle-replace` and `bundle-mmap`. The build file
has `:output "O"`, evaluated to `original.bundle`, then `:output "N"`, evaluated to
`alternate.bundle`; `plan --declarations` of each gives two keys that differ. `ACTIVE` is a
copy of the first, and the builds are given `--declarations ACTIVE`.

| Before either test shows anything | By |
|---|---|
| the two evaluations passed | each `evaluate` exited with status 0, and left its bundle, not empty |
| the two plans passed, each on its bundle | each `plan --declarations` exited with status 0, and gave one key for `p:app` |
| **a plan follows the bundle that it is given** | the two keys differ: a plan that read the build file instead would give one |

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

Common to both: the plan exited with status 0 and gave `K`, one key for the `compile` of
`chain:other`, before any build; status 1; `inputs-changed`; `K` requested; nothing under
the output.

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
- **The file that the glob names is an input of the action**, which the output of a real
  compiler does not show: `other.rs` does not use it. The script compared its output with
  bytes put together apart, its launcher having copied the two files. Here the plan of the
  launcher, for `clean`, has before its compiler `when-file
  T/scratch/action/work/extra/value.txt`, `mark DIR/glob-input-seen`, `end`; and **`clean`
  shows one thing more: `DIR/glob-input-seen` is there**. A glob that stops at the
  directory passes every other row: the retries are compared with `clean` itself.
- The count of listings is not fixed by this document: the case fails each that the clean
  build made, the ones that return 0 included.

## Group 4: the repository itself, and what the engine reads

The cases whose workspace is `repo/`, built with the pinned toolchains, and the cases that
look at what the engine opens and reads. `S` is `repo/foundation/content-addressed-store`.

### What the group adds

`build.cases` gains, by its owner:

| Definition | Gives, or does |
|---|---|
| `(pinned-toolchains e case roots)` | Writes the configuration of a case whose workspace is `repo/`: `:namespaces :workspace`, a `toolchain-root` line for each of `roots`, among `rust`, `c` and `ocaml`, each naming `RUN`, and the `PATH` of an action with [the count at `env`](#the-count-at-env) first. It also makes `DIR/link`, a stand-in whose plan is `exec RUN/rust/driver.sh`, for the independent compilations. |
| `(host-program e name)` | The absolute path of the first executable file of that name on the `PATH` of `host-config`; it fails the test when there is none. |
| `(traced e case tag calls rules arguments timeout)` | A program under the tracer, with `--output DIR/TAG.trace`, these calls and these rules: `{:run RESULT :lines LINES}`, the result of the tracer and the lines of the trace. |
| `(openings lines)` | The openings of a trace that succeeded, in the order of their returns, each as `[PLACE PATH]`: the place, a string, and the path that its descriptor leads to, the `N<TEXT>` of the result of an `open`, `openat`, `openat2` or `creat`, or `nil` for `N<>`. |

- `pinned-toolchains` gives the case to use: `:ws` is `repo/`, `:observe` holds [the count
  at `env`](#the-count-at-env), and `:toolchain` is `DIR`, where it creates `link`. Its
  configuration has the limits of the script: 60,000 ms, 1,073,741,824 bytes and a depth of
  10,000.

- **These scenarios state their own deadline**, with its reason: they compile the store, or
  the engine's own tests, with the pinned toolchains.
- The cases that place the tracer have the environment `case-traced` of group 3.

### The count at `env`

The launchers of the pinned toolchains start their compiler through `env`, by its name. The
case puts a stand-in of that name first on the `PATH` of an action: `DIR/observe/env`, whose
plan becomes the `env` of the host in every case, and first counts a launch when it is given
a compiler:

```
when-argument RUN/rust/distribution/bin/rustc
count LAUNCHES
exec ENV
end
when-argument RUN/ocaml/distribution/ocamlopt.opt
count LAUNCHES
exec ENV
end
when-argument work/tests/caller.c
count LAUNCHES
exec ENV
end
when-argument work/stub.c
count LAUNCHES
exec ENV
end
exec ENV
```

One start counts once, the first block that applies ending it. The two last are the C
compilations, which have no compiler of their own to name: the C launcher is counted by its
source, and not when another compiler starts it as a tool. **Nothing of the installed
toolchains is changed**, and every build of these cases is [held to its
count](#what-every-build-is-held-to).

### `store`

`pinned-toolchains` with `rust`. Every build asks for `content-addressed-store:archive` and
`content-addressed-store:test`. One test.

| Step | Does | Shows |
|---|---|---|
| `cold` | build `b1` | status 0; three requests: the archive, the compilation of the test, its run, each executed |
| `archive-oracle` | Reproduces the archive with the toolchain uncounted: the files `src/*.rs` of `S`, and `--edition=2024 --crate-name=content_addressed_store --crate-type=staticlib --target=TARGET -Copt-level=2 -Cpanic=unwind -Crelocation-model=pic src/lib.rs -o ../out/libcontent_addressed_store.a` | the library of the build has the bytes of the independent one; and so has the object that the test tool reads at the reference of its `output` line |
| `test-oracle` | Reads the entry of the compile key with `inspector index-entry`, and its one output with the test tool. Reproduces with the pinned compiler alone: the same sources and `tests/unit.rs`, `tests/canonical.rs`, `tests/import.rs`, `tests/canonical.tsv`, `tests/blake3-official.tsv`, and `--edition=2024 --crate-name=content_addressed_store --test --target=TARGET -Copt-level=0 src/lib.rs -o ../test`. Runs it as [`test-stages`](#test-stages) does | the stored executable has the bytes of the independent one, and is not in the output of the build; the independent run exits with status 0; the `stdout` of the build is its `stdout` but for the duration, and the `stderr` is equal |
| `unchanged` | build `b2` | status 0; no request; three hits; the same library and the same `stdout` restored |
| `test-input` | Adds a line feed to `S/tests/canonical.tsv`; build `b3` | status 0; two requests: the test compiled and run again; the archive hit |
| `comment` | Adds a comment line to `S/build.sexp`; build `b4` | status 0; no request |
| `control` | A copy of the library of `b1` whose last byte is changed, given to the comparison of the two oracles | the comparison says that the bytes differ: **a comparison that accepted a difference would pass every row above** |
| `output-removed` | Removes the object of the library from the store; build `b5` | **the object was a file at the path that its reference gives**, before it is removed; status 0; the archive executed again; the two actions of the test hit |
| `output-corrupt` | Changes the 41st byte of the new object; build `b6`. Then puts the library of `b5` in the store again, which repairs it | status 1; `store-corrupt`; no request |
| `index-corrupt` | Writes `garbage` in the entry of the archive's key; build `b7` | **the entry was a file at `INDEX/entries/HH/KEY`** before it is written, a row of its own: an entry that is elsewhere fails here, with these words, and not in a helper; status 1; `index-corrupt`; no request |

### `c-abi`

One test. `pinned-toolchains` with `rust` and `c`, and no OCaml root. `L` is the line of
`(c-test` in `S/build.sexp`. What the store's own `verify.sh` did with the caller after its
build is a scenario of the store,
[`callers`](../../../foundation/content-addressed-store/docs/scenarios.md#callers).

| Step | Does | Shows |
|---|---|---|
| `cold` | a build of `content-addressed-store:caller` | status 0; three requests: the Rust archive, the C compilation and link, the run; `cold.out/content-addressed-store/caller/test` is executable |
| `warm` | the build again | status 0; no request |
| `toolchain-field` | The map of the `c-test` form, on the line after `L`, gains `:toolchain :ocaml` as its first field; a build | the diagnostic `error evaluation-invalid S/build.sexp:L:3: c-test: unknown field :toolchain`: **no target chooses its toolchain**; no request |
| `old-rule` | `(c-test` becomes `(c-object`; a build | `error evaluation-analysis S/build.sexp:L:4: unresolved symbol: c-object`; no request |
| `control` | The search of each of the two diagnostics, in the standard error of the other step | it finds neither: **a search that took any text would pass the two rows above** |

### `store-layout`

`pinned-toolchains` with `rust`; every build asks for `content-addressed-store:archive`. One
test.

| Step | Does | Shows |
|---|---|---|
| `seed`, `cached` | two builds | status 0; then a hit |
| `broken` | Renames `STORE/objects/blob` away; a build | status 1; no request; standard output is empty: no hit is reported; a line of standard error starts with `error execution open store: store directory ` and holds `/objects/blob:` |

### `exports`

`pinned-toolchains` with `rust`. `H` is `S/include/hlab-cas.h`; the labels are
`content-addressed-store:header` and `content-addressed-store:archive`. One test.

| Step | Does | Shows |
|---|---|---|
| `header-plan` | `repo/toolchains.sexp` is moved away and the configuration has no `toolchain-root`. `plan` of the header | status 0; the directory of actions is empty; the object of `H` is not in the store: **data needs no toolchain, and a plan publishes nothing** |
| `header-build` | a build of the header | status 0; no request; the header restored with the bytes of `H`; its object is in the store; the reference of its `output` line is `blob`, the size of `H` and the hash that the test tool gives its bytes |
| `warm` | The store is kept, and **`STORE/objects`, `STORE/tmp` and every directory below them lose their write bits**; the build again; the modes are put back | status 0; the same bytes; the store is the same tree: **a restoration publishes nothing, an object that is there included**. Publishing it again would change no entry, only a time of `tmp/`, which the comparison of trees does not see: without its write bits it fails |
| `edited` | The catalog and the root are put back; `plan` of the archive. Then `H` has `HLAB_CAS_ABI_VERSION 6u` for `5u`; a build of the header; `plan` of the archive again | the build: status 0, no request, the new bytes, another reference. The two plans: status 0 each; the same key, and `compile.action` with the same bytes: **a header is no input of the archive** |
| `kind` | Every project of `repo/system/` loses its build file, but the engine and the three rule projects, which keep a first form alone. A new project, `system/header-consumer`, has a `rust-binary` that links the header. `plan header-consumer:main` | status 1; the line `error graph header-consumer:main: (bin) cannot link content-addressed-store:header: incompatible artifact hlab-cas.h`: the export was reached |
| `not-exported` | The header loses `^{:export :public}`; the plan again | status 1; the line `error graph header-consumer:main: dependency content-addressed-store:header is not exported` |
| `product-only` | It gets `^{:export :product}`; the plan again | status 1; the line `error graph header-consumer:main: dependency content-addressed-store:header has product visibility (content-addressed-store, not header-consumer)` |

### `consumers`

One test, on `repo/`, with no toolchain: [who asks](../../build-cli/docs/cli.md#the-consumer-check)
decides what `artifacts` refuses, before any action. **The configuration is the case's
own**, without any `toolchain-root` line: `write-config` of the support always writes one.
The copy gains one project, `infrastructure/high`, whose build file has its first form and
one public target, `top`. Each command is `artifacts` with the options of a build,
`--emit`, the consumer and one label; each has status 1, no request, and no report, **but
the last row, a wrong command line, whose status is 2**.

| Consumer | Label | The line, after `error graph ` |
|---|---|---|
| `--consumer sexp-lang` | `test-cli:runner` | `consumer sexp-lang: dependency test-cli:runner is in a higher layer (system/test-cli)`: **a project depends on nothing above it** |
| `--system-consumer sexp-lang` | `high:top` | `consumer sexp-lang: dependency high:top is in a higher layer (infrastructure/high)`: a test file of `foundation` reaches `system`, and nothing above |
| `--system-consumer sexp-lang` | `content-addressed-store:lib` | `consumer sexp-lang: dependency content-addressed-store:lib has product visibility (content-addressed-store, not sexp-lang)` |
| `--system-consumer sexp-lang` | `content-addressed-store:test` | `consumer sexp-lang: dependency content-addressed-store:test is not exported` |
| `--system-consumer nothing` | `test-cli:runner` | `unknown consumer project nothing` |
| `--outside-consumer bootstrap` | `content-addressed-store:lib` | `consumer bootstrap: dependency content-addressed-store:lib has product visibility (content-addressed-store)` |
| `--outside-consumer bootstrap` | `high:top` | `consumer bootstrap: dependency high:top is in a higher layer (infrastructure/high)` |
| `--outside-consumer sexp-lang` | `test-cli:runner` | `outside consumer sexp-lang is a project` |
| none; then `--consumer sexp-lang --system-consumer sexp-lang` | `test-cli:runner` | `error usage`, and `one consumer is required` |

**What the test does not show**: a label that is accepted, which would be built. The
scenarios of `foundation/` and of `bootstrap/` show it by running at all: the engine was
asked for their runner as a consumer of the system, and as one outside.

### `read-only-toolchains`

`pinned-toolchains` with `rust` and `ocaml`. One test.

| Step | Does | Shows |
|---|---|---|
| `read-only` | `box write RUN/probe x`, by a command that is expected to fail | status 1, and standard error holds "Read-only file system": the environment shows the root so |
| `control` | `box write DIR/probe x`, in the directory of the case | status 0, and the file has its byte: **the same verb writes where it may**, so the row above is of the root and not of the verb |
| `cold` | a build of `sexp-lang:eval` and `content-addressed-store-testkit:tool` | status 0; the link of the first and the compilation of the second executed: an OCaml link and a Rust link with a root that cannot be written |

The script mounted the root read-only itself, in a namespace. An environment does it for
every scenario; this one says so and builds the two links.

### `describe`

The workspace is `repo/`; the configuration has no `toolchain-root`; no store. `B` is
`repo/system/build-engine/docs/build-files.md`. Four tests.

**`reference`**: `repo/toolchains.sexp` becomes `not a catalog`, and
`repo/system/build-cli/build.sexp` gains a `]`. `describe` exits with status 0: **it
evaluates no body of a build file and reads no catalog**. Its output, read by `inspector
data`, is held to `B` and to the sources:

| What | Is |
|---|---|
| the first line | the native interface: the namespace `"build.native"`, and its natives in bytewise order of their names, the nine rules, `glob` and `target`, each with the arities `[1]`, and `[2]` for `target` |
| the nine lines after it | the rules, in the order `c-test`, `files`, `ocaml-binary`, `ocaml-library`, `ocaml-test`, `rust-binary`, `rust-library`, `rust-staticlib`, `rust-test` |
| **the backend of each rule** | its `:implementation`, that of its backend, and its `:toolchain`, the name of the backend, `c`, `ocaml` or `rust`, and none for `files` |
| the form of the output | each line is one datum that `inspector data` reads, and nothing else is on standard output |
| the rules of `B`, "Rules and fields" | those nine and no other; for each, the names of its fields, sorted, are those of the description |
| the fields of `B` | each field that a rule has is described there, and none is described that no rule has |
| the schema of each field | the type, the order and the values that the test holds in a table of its own, which takes from the text of `B` the values that `B` lists: the strings between `"` and the keywords. **A field for which `B` lists no value has, in `B`, the words that say what it takes**, which the table holds too |
| the lines after the rules | one for each namespace of `B`, "Vocabulary", in bytewise order |
| the definitions of a namespace | the names that `B` gives it; in the order of its source, with the line and the column that `inspector definitions` gives; `:source` the file of `B`; `:macro` true for `deftarget` alone; `:doc` a string that is not blank; `:arglists` one list of the right count of names for a function, 2 for `deftarget` and `program-links`, 1 for `glob` and for a rule, and none for a value |
| the values that `B` names in its table of shared values | those of the description that are no function |

**`checker`**: the judgement of `reference` is a function of the namespace, which gives the
first thing that differs. It is tried on nine inputs that differ by one thing, and must
name it; on the inputs as they are it finds nothing.

| Changed | In | It names |
|---|---|---|
| `:arities [1]` written `(1)` on the first line | the description | the native interface |
| two definitions of `build.c` swapped | the description | the order of `build.c` |
| the `:type` of `:distribution` of `ocaml-binary` | the description | that schema |
| every `:line` | the description | the place of `build.c/c-test` |
| a rule `c-library` added | `B` | the rule |
| a field `:other1` added to `ocaml-binary` | `B` | the fields of `ocaml-binary` |
| `"2025"` for `"2024"` in `:edition` | `B` | the schema of `:edition` of `rust-binary` |
| the description of `:distribution` taken out | `B` | the missing description |
| the `:doc` of one definition made of spaces alone | the description | that definition: **no other input changes a `:doc`**, and a checker that did not look at them named all eight |

**`relocated`**: the same bytes are printed for a copy of `repo/` at a path with a space,
and for an empty workspace with `:namespaces :fixture`.

**`refusals`**: `M` is `repo/system/build-engine/modules/zzz.sexp`. Each has the status 1 and
an empty standard output.

| The module, or the configuration | Standard error |
|---|---|
| `(ns build.zzz`, then `  (:require [build]))` | `error evaluation-load M:2:13: namespace build cannot be found: a namespace is PRODUCT.NAME`, then `  evaluating M` |
| `(ns build.zzz)`, then `(def ^{:doc (fn [] nil)} broken 0)` | `error evaluation-invalid M:2:26: broken: :doc must be data`, then `  evaluating M` |
| the same with `:arglists` | `error evaluation-invalid M:2:31: broken: :arglists must be data`, then `  evaluating M` |
| a configuration without each of its three limits, in turn | the diagnostic `error evaluation-limit-missing configuration requires every evaluation limit` |

### `evaluate-effects`

With the tracer. The workspace is `repo/`; no store. Each command is traced with the calls
`open`, `openat`, `openat2`, `creat`, `execve`, `execveat`, `clone`, `clone3`, `fork` and
`vfork`. One test.

**What a command may open**, which the test judges on the trace:

1. **It starts nothing**: the trace has the place `0` alone, and its `exec` lines are the
   launcher `built/hlab-build`, then the loader beside it.
2. **An opening that succeeded leads to an allowed path**: a file that the command was
   given; the directory `built/` and its five files; `/etc/ld.so.cache`, `/dev/null`,
   `/dev/tty`, `/proc/self/exe`; `/bin/sh`, by what it leads to, and what the shell itself
   opens when it starts, which the test learns from a trace of `/bin/sh` started with an
   empty input and no argument.
3. **In the workspace**, a directory, or a file `LAYER/PROJECT/build.sexp` or
   `LAYER/PROJECT/modules/…/NAME.sexp`, and nothing else.
4. **Each file that the command was given is opened**: the first three rules bound what
   may be opened, and a command that opened nothing would pass them. For `evaluate`, three
   files of the workspace that an evaluation cannot do without are required too:
   `foundation/content-addressed-store/build.sexp`, `foundation/sexp-lang/modules/core.sexp`
   and `system/build-engine/modules/engine.sexp`.

The evaluations of this case have a processor limit of 15,000 ms, not the 5,000 of the
other scenarios: the judge reads traces of some thousands of lines, and its own control
ran out of the smaller one. A traced command is started through the launcher of the box,
which needs `sh` and `realpath` of the `PATH` of `host-config`.

| Step | Does | Shows |
|---|---|---|
| `evaluate` | `evaluate --emit BUNDLE`, traced | status 0; the bundle is not empty; the judge finds nothing, the configuration and the bundle being the files given |
| `describe` | `describe`, traced | status 0; the judge finds nothing, the configuration alone being given: **the catalog is not opened** |
| `affected` | `affected --base-summary A --head-summary B`, traced, each the fourteen bytes of an empty summary | status 0; the judge finds nothing, with the two files given and no workspace |
| `judge` | The trace of `evaluate` with one opening more: of `repo/unrelated.txt`, then of `ROOT/NAME/unrelated.txt`. **And the trace of `affected` without the opening of its head summary** | the judge names each of the two openings; and the file that was given and not opened |

### `reader-limits`

An empty workspace; no store; with the tracer. The files are written with `write-bytes` and
`append-bytes`. One test.

| File | Bytes |
|---|---|
| `current.summary` | the header of a summary, version 1, of six bytes, and two empty lists, a count of four bytes each: fourteen bytes |
| `foreign.summary` | the header of a summary of version 2 and four NUL bytes, then `resize` to 268,435,456 |
| `small.summary`, `bulk.summary` | version 1; one project `p` of the product `p`; a list of `N` empty names, `N` being 2, then 1,600,000; an empty list |
| `small.bundle`, `bulk.bundle` | a bundle of one set at `foundation/p`, whose set has a list of `N` exports: one named `missing`, then empty names |

| Step | Does | Shows |
|---|---|---|
| `counts` | One command: `limit-data 67108864`; then, for `small` and for `bulk`, `affected --base-summary current.summary --head-summary F.summary` and `summarize --declarations F.bundle --emit F-result.summary` | for `bulk`, each: status 1; standard error holds `error graph DIR/bulk.KIND: `, and is what `small` printed with the name changed; standard output is empty; no summary is emitted: **a count is refused before a list of its length is made** |
| `foreign` | under the same limit, `affected --base-summary foreign.summary --head-summary current.summary` | status 0; standard output is `reason summary-format 2 1`: a summary of another version is read to its header |
| `prefix` | the same command under the tracer, `--calls read` | the reads of `foreign.summary` return ten bytes in all |
| `fault` | the same with a rule that fails the first of those reads, at its occurrence in `prefix` | the rule was applied; status 1; standard error holds `error graph DIR/foreign.summary: ` |

**Not carried**: the script failed a second read too, after the ten bytes. `prefix` holds
the reads of the file to ten bytes in all, the header and the four bytes after it: a reader
that read on would break that row, and there is no second read to fail.

## Group E: the engine's own formats, and its tests on the real toolchains

What takes the place of `system/build-engine/tests/`: the two shell checkers and the two
Perl programs of `vectors/` and `actions/`, and `boundary-real.sh`; and of the one check
that `system/build-cli/tests/verify.sh` made itself. `V` is
`repo/system/build-engine/tests/vectors`, whose fixtures stay: the workspace, `config.in`,
the table `expected.tsv`, and three fixture programs in `/bin/sh`.

**The vector workspace**, in a directory `W` of the case: a copy of `V/workspace` as
`W/workspace`, its `build.sexp.in` renamed and its `tool.sh` executable; `W/toolchain` with
copies of `V/launcher.sh` and `V/driver.sh`, executable, and `snapshot.sha256`, a copy of
`W/workspace/bootstrap/pins/vector/payload.sha256`; `W/config`, which is `V/config.in`, the
lines of `:namespaces :fixture`, and `toolchain-root rust W/toolchain`. `build.cases` gains
`(vector-workspace e case)` for it.

### `vectors`

Three tests.

**`plan`**: the engine's actions are those of the table. Each plan is `plan --scratch
/homelab-action-vector-scratch --emit-actions W/VARIANT.actions`, with the three
`--assume-output` of the script.

| Variant, in this order | Before it | Its labels |
|---|---|---|
| `base` | | `vectors:app`, `vectors:check` |
| `reordered_libraries` | the two `library` forms of the catalog are swapped | `vectors:stat` |
| `changed_library` | `"Extra"` becomes `"NewExtra"`; it is put back after | `vectors:stat` |
| `permuted` | the two globs of the build file are swapped, and the two `environment` lines of the configuration | `vectors:stat` |
| `producer` | `lib.rs` gains a comment line | `vectors:stat` |
| `renamed` | the target `lib` is renamed `renamed-lib`, with what links it | `vectors:stat` |

| Shows | By |
|---|---|
| **each row of `V/expected.tsv`** | for an action `run`: no file, and the line `pending LABEL run` in the plan of its variant; for another: `VARIANT.actions/vectors/TARGET/ID.action` has the bytes of the row, and the plan has `action LABEL ID KEY` |
| the order of a list is no part of an identity, and its content is | `vectors:stat`, `compile`: the same bytes for `base` and `reordered_libraries`, others for `changed_library` |
| neither is the order of globs or of environment lines; nor a change of a producer's source; nor its name | the same bytes for `base`, `permuted`, `producer` and `renamed`, and the same key in the last two; the action of `vectors:lib` in `producer` has the bytes and the key of `vectors:renamed-lib` in `renamed`, and other bytes than in `base` |

**`encoder`**: `inspector vectors` prints, byte for byte, `V/expected.tsv`.

**`decoded`**: each row of the table that has bytes is written to a file with `write-bytes`.

| Shows | By |
|---|---|
| the inspector reads every vector | `inspector action` exits with status 0 for each |
| the key is what the document says | the hash that the test tool gives `homelab-build-action-key`, a NUL byte and the bytes, is the key of the row |
| nothing of an action is left unread | `inspector reencode-action` gives the bytes back |
| the fields are those of the fixture | the lines of the action of `vectors:lib` in `base` are those that the test holds: the script's "documented decoded fields" are the reference |
| what the format refuses is refused | nine files made from two vectors by one change each, with the reason of each: a byte less, `truncated`; a byte more, `trailing bytes`; another version, `expected Action v2 header`; an atom tag that is none, `unknown argument atom tag`; no step, `empty step list`; two variables swapped, and one twice, `environment not strictly sorted by name`; two inputs swapped, `inputs not strictly sorted by path`; an executable byte of 2, `unknown executable flag` |

### `boundary-real`

`pinned-toolchains` with `rust` and `ocaml`; the workspace is `repo/`. One test.

| Step | Does | Shows |
|---|---|---|
| `built` | a build of `build-engine:boundary` and `build-engine:host` | status 0 |
| `host-repository` | Runs `OUT/build-engine/host/test --repository ROOT/repo` | status 0: the snapshots that the engine's test holds are those of the workspace as it is |
| `reports` | Copies the fixture `ocaml-discovery/system/ocaml-witness` to `W/work`. Runs the pinned OCaml compiler, `-depend -modules work/a.ml work/a.mli work/b.ml work/c.ml work/internal/types.ml`, in `W`, and keeps its standard output; then again with `let x = 17` for `let x = 1` in `work/a.ml` | two reports of the compiler itself |
| `boundary` | The vector workspace in `W`, and a new store `W/store`. Runs `OUT/build-engine/boundary/test W RUN/rust/run.sh PATH V/expected.tsv repo/system/build-engine/tests/fixtures/ocaml-discovery.sexp.in` and the two reports, with an empty environment | status 0: the engine's boundary test passes with the real compilers behind its backends |

## The order of the groups

| Group | Cases of the original script | Needs, beyond the groups before it |
|---|---|---|
| 1 | `neighbours`, `manifest-name`, `manifest-kind`, `nested`, `limits`, `language` | the box; `build.cases` |
| 2 | `links`, `store-create`, `producer`, `failure`, `test-stages`, `crash` | the stand-in; `inspector index-entry` |
| 3 | `write-paths`, `scratch`, `live`, `live-mmap`, `blocked-report`, `index-size`, `directory-listing-errors` | several verbs in one start of the box, and programs beside it; plan lines that wait and that write; the tracer, for the last |
| 4 | `store`, `c-abi`, `exports`, `consumers`, `store-layout`, `read-only-toolchains`, `describe`, `evaluate-effects`, `reader-limits` | the count at `env`; `inspector data` and `definitions`; the tracer; bytes and a limit of data, of the box |
| 5 | `products`, `crate-chain`, `toolchain-scope`, `toolchains`, `catalog-errors`, `common-language`, `summarize`, `affected-summary`, `artifacts`, `data-files` | `inspector report` and `summary` |
| 6 | `ocaml-discovery`, `ocaml-compilation`, `ocaml-native` | the pinned OCaml compiler as an oracle |
| E | `vectors`, and the scenario `boundary-real` | `inspector action`, `reencode-action` and `vectors` |

Groups 5 and 6 are not specified yet: each gets its section here, and the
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

### Removed groups

| Group | Verified revision | Both | Shell alone | Scenario alone | Neither | Shell `PASS` lines removed |
|---|---|---:|---:|---|---|---:|
| [1](#group-1-what-the-engine-reads) | `afff491d80abc33afd2f5bd184670c6ac484f3aa`; the two source-size probes were rerun on `2056be2e0df2cf2a38d579d348e7b2677db68e82` with the fixture correction from `2983bb78ef1c70d0f87fa8fd7d9f2e4cbd52204b` | 21 | 0 | 1: `nested-before` | 1: `limits-source-size` | 168 |
| [2](#group-2-what-runs-and-what-is-reused) | `2056be2e0df2cf2a38d579d348e7b2677db68e82` | 26 | 0 | 3: `producer-host-compiler`, `stages-failure-directory`, `crash-exit-code` | 1: `producer-cold` | 145 |
| [3](#group-3-paths-and-what-runs-together) | `0fd4c535c152ab9cd139195fc37f30e4d49b6888` | 75 | 0 | 1: `live-empty-child-on-rejection` | 0 | 959 |
| [4](#group-4-the-repository-itself-and-what-the-engine-reads) | `59e741fe973a62fef377afad8f33369614bafae0` for six cases; `ad60e1de48adf7a67811c9a6edde73feb65598fb` for `store` and `c-abi` | 71 | 0 | 0 | 1: `de-native-order` | 164 |

For `limits-source-size`, the bounded read mistakenly accepted an oversized source.
The evaluation budget still refused it with the same diagnostic, so neither test could
tell which limit refused it.

For `producer-cold`, compiling the constant-returning producer without the declared
optimization level still produced the same archive bytes. Both tests caught the separate
`producer-cold-bytes` probe that changed those bytes.

For `de-native-order`, changing the registration order is unobservable because `describe`
sorts the natives by name. `de-def-omitted` replaced `de-def-removed`: it omits the same
definition in the description without making the workspace fail to plan the scenario.
