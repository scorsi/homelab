# The cases of the engine's command line

The scenarios that took the place of `system/build-cli/tests/acceptance/run.sh`, group by
group. **Each case of the script became one scenario of the same name**, whose tests are the
parts of the case. The script kept a case until its scenario [failed where the script
failed](#when-a-group-leaves-the-script), and [is removed](#what-leaves-with-the-last-group):
this document is what says what each case shows.

Every group is specified here; [the order of the groups](#the-order-of-the-groups) says
what each needs.

**The scenario `NAME` has the namespace `build.case.NAME`**, in `tests/modules/case/NAME.sexp`,
which one author owns; its tests have the names that this document gives them. `test.sexp`
gains one `defscenario` for it, with the deadline that its builds need and the reason.

## What a case is given

One environment, `case`. Its contents are the same for every scenario of this document but
the copy of the workspace, **which each scenario states for itself**.

| At | Content | From |
|---|---|---|
| `built/` | the engine under test, as it is built: `built/hlab-build` | the target `build-cli:hlab-build` |
| `box/` | [the box](../../test-testkit/docs/box.md): `box/box` | `test-testkit:box` |
| `tools/` | [the inspector](../../build-testkit/README.md#the-inspector): `tools/inspector` | `build-testkit:inspector` |
| `store-tool/cas-test-tool` | the store's test tool | `content-addressed-store-testkit:tool` |
| `repo/` | what the scenario reads of the workspace of the request | `:request :workspace`, with [the lists of the scenario](#what-a-case-copies) |
| `host-config` | the build configuration of the request | `:request :build-config` |

- **The engine is the one that the request built**, not an installed one: these are cases of
  the command. What an installed engine does is
  [`installed-evaluates`](../README.md#installed-evaluates).
- **`host-config` gives two things**: the root of the pinned Rust toolchain, the value of its
  line `toolchain-root rust`, called `RUN` below; and the `PATH` of an action, the value of its
  line `environment PATH`. **Its bytes are in the key of every run of these scenarios**: a
  change of one line of the build configuration of the host runs them all again.
- **No command is a line of `/bin/sh`.** A command is `built/hlab-build`, a verb of the box
  or of the inspector, the store's test tool, a program that a build restored, or the pinned
  compiler by its path. A test asks the box for the root of its environment once, and writes
  absolute paths itself.
- **The root of an environment holds no space and no punctuation but `.`, `_` and `-`.** A
  plan line of the box cuts a path at its first space, and the support cuts the lines of
  `list` and of a trace at a space, at `<` and at `"`: under a root that held one, a search
  for what must not be there would find nothing and pass. So `root` refuses such a root,
  and a scenario fails at its first step instead. A work directory is chosen of those
  bytes; [the rule of markers](#three-rules) is of the letters and the words that a root of
  those bytes can hold.

### What a case copies

**A scenario copies what it reads of the workspace, and states it**
([what a copy names](../../test-engine/docs/test-files.md#what-a-copy-names)): of the files of
the repository, the key of its runs holds those of its copy, those of its closure and those
that its artifacts were built from. It is run again when one of them changes, and when the
build configuration of the host does, and for no other change of the repository. **A file
that a test reads and that its scenario did not name is not in `repo/`**: the test fails
there, in the words of its row.

`test.sexp` has one definition for each list that several scenarios share, which each names;
no scenario has a list that it did not state.

| Definition | Names | For |
|---|---|---|
| `vocabulary` | the projects `sexp-lang`, `build-engine`, `build-rules-c`, `build-rules-ocaml` and `build-rules-rust` | a fixture workspace, which names the language library and the vocabulary projects by their absolute paths under `repo/`: [`:namespaces :fixture`](#the-support-namespace) |
| `with-store` | `vocabulary` and `content-addressed-store` | a case whose workspace is `repo/`: `build-engine` links the store, and [the whole graph of a workspace is resolved](#the-whole-graph) |
| `pinned` | no name: the content `{:directory "repo" :request :toolchains}`, [the catalog and the pins of the workspace](../../test-engine/docs/test-files.md#the-toolchains-of-a-workspace) | a build with the pinned toolchains: the engine holds each root to those pins (TEST-ADR-0002, "Toolchains"). It is a content beside the copy, not a list of it |
| `build-system` | the eight projects that the engine is and is built from, each by its name: `build-cli`, `build-engine`, `build-rules-c`, `build-rules-ocaml`, `build-rules-rust`, `sexp-lang`, `content-addressed-store`, `content-addressed-store-testkit` | [`handoff`](#handoff), whose subject is the build system building itself. **No scenario of this document names a layer, and none names every project** |

- **No scenario of this document names the entry `bootstrap`**: of it a case has the pins, by
  `pinned`, and nothing else. [The seed is in no
  copy](../../test-engine/docs/test-files.md#the-seed-is-in-no-copy) of a scenario that is
  asked with the workspace. The name `bootstrap` that `consumers` gives the engine as an
  outside consumer is a name, and reads nothing.
- **A fixture is named by its name**: `:fixtures ["producer"]` is
  `system/build-systemtest/fixtures/producer/` in `repo/`, whole. The support's `add-fixture`
  overlays it from there. A scenario names the fixtures that its tests overlay, and no other:
  an edit of one fixture runs again the scenarios that name it, and no other: no scenario of
  this document copies this project whole.
- **A case behind [the stand-in toolchain](#the-stand-in-toolchain) names neither catalog
  nor pins**: it has no content `pinned`, and writes its own catalog, and its own pin where
  it has one. One that starts the pinned compiler as an oracle, by its path in `RUN`, reads
  nothing of the workspace for it.
- **A case that reads a file of another project names that project**: the vectors of the
  engine, `system/build-engine/tests/vectors/`, come with `build-engine`.
- <a id="the-whole-graph"></a>**The engine resolves the graph of the whole workspace before it
  builds, plans or answers anything**: a target of a copy that links a project which the copy
  lacks is refused, `error graph LABEL: unknown project NAME in NAME:TARGET`, whatever was
  asked. So a copy that is a workspace holds every project that a build file of it links. An
  evaluation and `describe` resolve no graph.
- <a id="no-more-than-it-needs"></a>**A scenario copies no more than it needs, so that it
  runs only when it must** (the owner, 2026-12-29). A case whose workspace is `repo/` names
  the projects that it reads: a workspace that holds the projects of a build, and those that
  their build files require, is evaluated and built as the whole is.
- **No scenario copies the whole of the repository**, and none copies this project whole: a
  case of this document that is written or edited, and a fixture of a case, are inputs of
  the scenarios that hold them and of no other.
- **What still runs a scenario again without need**: a file of a project that it names and
  that it does not read: a document, a README, and, in `content-addressed-store` and
  `sexp-lang`, which have both code and scenarios, their test file, their scenario namespaces
  and their fixtures. The unit of a copy is the project; a copy of what the build files of a
  project declare, and no more, is a selection that the test command would compute from the
  build graph, which is not made.
- The section of each case has a line **Copies**, with its lists: it is what a reviewer holds
  the `defscenario` to.

<a id="three-rules"></a>**Three rules of every case**, each learned from a scenario that
passed and was wrong, or failed and was right:

1. **No assertion counts a marker, or looks for one, in a text that holds a path, a key or
   a digest.** A run was made under a directory whose name held an `O`, and a test that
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
   **A control shows that a judge can say no; it does not prove the judge.** It tries one
   wrong thing, the nearest to what a mistake of the product would leave, and a judge that
   would take a second one passes it. What closes that is to need no judge: **where a row
   gives a text whole, the assertion is an equality with that text, and an equality has no
   control**. A search is kept for what cannot be whole: the words of a compiler, a line
   with a place that this document does not fix.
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
| `(root e)` | `ROOT`: what `box root` printed. **It fails the test for a root that holds a byte outside letters, digits, `.`, `_`, `-` and `/`**, with those words. |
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

**The bound of one build** is the same kind of number: 60,000 ms for a build behind the
stand-in, and 180,000 ms for one that compiles a project of the repository with the pinned
toolchains. `store` was given the first and reached it under a load of 13 to 15, with a
build that takes less alone: a bound ends what hangs, and measures nothing.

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
2. **What the report says ran is what was requested, in the order in which it was
   requested**: the keys of its `executed`, `failed` and `rejected` lines, in the order of
   the report, are the keys of the `request` lines, in the order of the trace.
3. **No hit was requested**: no key of a `hit` line is in a `request` line.
4. **No compiler of the host ran**: `ROOT/NAME/host-tool-ran` is absent.
5. **The trace is requests, each with its result**: its lines go by two, `request KEY NAME`
   and then `result KEY ok` or `result KEY error CODE` with the same key, and it has no
   other line; the result is `ok` for the key of an `executed` or of a `rejected` line, and
   an error for the key of a `failed` line.
6. **A build that passes reports nothing that failed**: when its status is 0, its report
   has no `failed`, `skipped` or `rejected` line.

- **Rules 2, 5 and 6 are what `bootstrap/tests/handoff-replay.sh` asked of each of its
  builds, and no case did.** [The engine runs one action at a time, with one request and
  one result each](../../build-engine/docs/execution.md#steps), and reports in the order of
  the events. That was shown on fixtures alone: the four lines of `SHARED` in
  [`scratch`](#scratch), the two results of [`failure`](#failure), and the traces that the
  engine's own test compares whole. The three rules hold it of every build of every case,
  those of the repository included.
- **Rule 1 knows one kind by its name, `test-run`, and holds every other to one start of a
  compiler.** The replay refused a request of a kind that it did not know, because it had
  a table of the starts of each kind; the support has none. A kind that it never met is
  counted as the others are, and one that starts no compiler, or two, fails the rule. A
  kind under another name passes, rightly: the name selects nothing.
- A `rejected` attempt has `ok` in the trace: its action ran and passed, and the build then
  refused what it gave.
- **A build that is ended inside an action** has a request without its result. Such a build
  is given neither to `build` nor to `held-to`: a case that kills the engine starts it by
  `engine` and reads the trace itself, as [`crash`](#crash) does.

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

**Copies**: `with-store`: the workspace that it evaluates is `repo/`, and the store's build
file is the one that it reads and plants beside. No catalog: an evaluation reads none.

The workspace is `repo/` itself, with `:namespaces :workspace`; `S` is
`repo/foundation/content-addressed-store`. One test.

| Step | Does | Shows |
|---|---|---|
| `clean` | `evaluate`, to `clean.bundle` | status 0 |
| `planted` | Plants: `S/build.sexp.orig` and `S/build.sexp~`, each the first form of a project `other`; `S/cache/build.sexp.bin`, which is no build file; a directory `S/.git/build.sexp`; copies of `S/build.sexp` as `S/BUILD`, `S/Build.sexp`, `repo/mixed/Build.sexp`, `repo/upper/BUILD.SEXP` and, outside the workspace, `outside/build.sexp`; a link `S/linked-directory` to `outside`. Then `evaluate`, to `planted.bundle` | status 0; **the bundle has the bytes of `clean.bundle`**: nothing found beside a build file is read |
| `comment` | Adds a comment as the second line of `S/build.sexp`; `evaluate`, to `comment.bundle` | status 0; the same bytes: a place in the source is no part of a declaration |

### `manifest-name`

**Copies**: `vocabulary`, for its fixture workspace.

An empty workspace. One test.

| Step | Does | Shows |
|---|---|---|
| `empty` | `evaluate`, to `empty.bundle` | status 0 |
| `build-alone` | Writes `ws/foundation/p/BUILD`: a build file of a project `p` with one `rust-library`, `old`, whose root and only source is `BUILD`. `evaluate`, to `planted.bundle` | status 0; the bytes of `empty.bundle`: `BUILD` alone adds no project |
| `selected` | Copies `BUILD` to `build.sexp`; `plan p:old` | status 0; the plan has an action for `p:old`: a file named `BUILD` is an input like another |

### `manifest-kind`

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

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

**Copies**: `vocabulary`, for its fixture workspace; the fixture `nested`, which holds the
two trees.

The fixture `nested/base`. `head/` is a copy of `ws/` with the fixture `nested/head-overlay`
over it, its `build.sexp.in` renamed. One test.

| Step | Does | Shows |
|---|---|---|
| `nested-project` | `affected --base ws --head head` | status 1; the line `error graph foundation/p/lib/sub/build.sexp: project sub must be at <layer>/sub` |
| `before` | `evaluate` to `before.bundle`; `plan p:lib` | the key of `p:lib` |
| `after` | Writes `ws/foundation/p/lib/added.rs`; `evaluate` to `after.bundle`; `plan p:lib` | **the same bundle and another key**: a glob is declared as a pattern and resolved when planned; the plan has its action |

### `limits`

**Copies**: `vocabulary`, for its fixture workspace.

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

**Copies**: `vocabulary`, for its fixture workspace.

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

**Copies**: `vocabulary`, for its fixture workspace.

An empty workspace with a project `l`: a target `dep` of the rule `DEP`, and a target `user`
of the rule `USER` that links it. Each pair in a case of its own. Two tests.

| Test | `DEP`, linked by `USER` | Shows |
|---|---|---|
| `refused` | `rust-binary` by `rust-binary`; `rust-test` by `rust-binary`; `rust-staticlib` by `rust-library`; `rust-staticlib` by `rust-staticlib` | the build of `l:user` exits with status 1, a `graph` error, and no request |
| `allowed` | `rust-library` by `rust-binary`; `rust-staticlib` by `rust-binary`; `rust-library` by `rust-staticlib`; `rust-library` by `rust-library` | status 0 |

### `store-create`

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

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

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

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

**Copies**: `vocabulary`, for its fixture workspace; the fixture `failing`.

The fixture `failing`; the build asks for `f:app` and `f:good`. Two tests.

| Test | Does | Shows |
|---|---|---|
| `failing-tool` | a build | status 1, an `execution` error; `f:bad` failed; the line `skipped f:app`; `f:good` executed, **after the failure and in the same process**: the `result` lines of the trace are that of `f:bad`, `error`, then that of `f:good`, `ok` |
| `signalled-tool` | The plan of the launcher has `when-argument --crate-name=f_bad`, `say about to terminate`, `signal SIGTERM`, `end`. A build | status 1; `f:bad` failed; `skipped f:app`; `f:good` executed; standard error holds `error execution f:bad: terminated by signal SIGTERM (15)\n` and `\nabout to terminate\n`, the two `\n` being a backslash and an `n`, as a diagnostic writes a line feed |

### `test-stages`

**Copies**: `vocabulary`, for its fixture workspace; the fixture `test-stages`.

The fixture `test-stages`; `P` is `ws/foundation/staged`, and every build asks for
`staged:check`. One test.

| Step | Does | Shows |
|---|---|---|
| `failing-run` | build `bad` | status 1; two requests; `compile` executed and `run` failed; nothing under `bad.out` |
| `stored-executable` | Keeps the two files of `scratch/action/out`, `stdout` and `stderr`. Reads the entry of the compile key with `inspector index-entry`, and the object of its one output with the test tool. Reproduces with the pinned compiler alone: `test.rs` and `compile-only.txt`, and `-Clinker=TOOLCHAIN/link -Clinker-flavor=gcc --edition=2024 --crate-name=staged --test --target=TARGET -Copt-level=0 test.rs -o ../test` | the entry has the key of its name and one output, `test`, executable; **the object has the bytes of the independent executable** |
| `independent-run` | Makes `scratch/action/work` again with `runtime.txt` alone, and runs `../test --test-threads=1` there, in the environment of an action | a status that is not 0, which standard error of the build names, `exited with status N`; the kept `stdout` is that of this run but for the duration on its line `test result:`; the kept `stderr` is equal |
| `runtime-only` | Writes `ready` and a line feed to `P/runtime.txt`; build `fixed` | status 0; `compile` hit with the first key; one request; `run` executed with another key than the failed one; `scratch/action/work/compile-only.txt` is absent; `fixed.out/staged/check/stderr` is not empty; `scratch/action/work/starts` is the one line `start`: **a run starts its executable once** |
| `compile-only` | Writes another content to `P/compile-only.txt`; build `recompiled` | status 0; one request; `compile` executed with a new key, **whose entry has the same reference**; `run` hit with the key that `fixed` executed; `scratch/action/work/runtime.txt` is absent; `fixed.out/staged/check` and `recompiled.out/staged/check` are the same tree |
| `compile-failure` | Writes a `test.rs` that does not compile; build `broken` | status 1; `compile` failed; one request: no run; nothing under `broken.out` |

- **The test of the fixture counts its own starts**: the first thing that
  `read_runtime_data` does is to add the line `start` to the file `starts` of its working
  directory, which it creates when it is not there. A scratch is made again for each
  action, so what is there after `fixed` is of its one execution, the run. **No other row
  sees how many times a program that is no compiler is started**: the count of [what every
  build is held to](#what-every-build-is-held-to) is of launchers, and a run that is
  started twice leaves the same captures.

### `crash`

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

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
| `(together e steps timeout)`, `(together e steps timeout rows)` | One start of the box with these verbs, each a vector, joined by `;`. It must have exited with status 0; the result has what its verbs that look printed. `rows` is triples `[verb operand row]`: **when the start fails, the row is that of the verb and the operand that the box named in its diagnostic**, and the failure has its words. A `run` whose time is over is named by `wait`. |
| `(with-row row observe)` | What `observe`, a function of no argument, gives; a failure inside it has the words of the row before its own. |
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
- **One command may serve several rows**, and it stops at the first verb that fails: the
  rows after it are not looked at, and the failure is of the row of that verb, which may
  come before the one that a mistake breaks. A contender that never publishes its input
  fails at the wait for that input, in the words of that row.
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

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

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

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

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

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

The fixture `producer`; the builds ask for `chain:app` and `chain:other`. Two tests. **A
build that is rejected leaves nothing under its output, an empty directory included**, by
[the list of it](#what-the-group-adds): the script passed with an empty `chain/` there.

| Test | Does | Shows |
|---|---|---|
| `changed-during` | The launcher's plan has `once DIR/mutated`, `append WS/foundation/chain/main.rs // changed`, `end`: the first compiler changes a source while it runs. Build `b1`, then `b2` | `b1`: status 1; `inputs-changed`; `chain:gen` rejected, and not executed; nothing under its output; **the output of the rejected attempt is in the store**: the test tool reads the reference of the `rejected` line. `b2`: status 0, and it requests the key that was rejected: a rejected attempt is not published |
| `coverage-lost` | Build `b1` with `--test-fault watch-loss-after-request=1`, then `b2` | `b1`: status 1; `watch-coverage-lost`; `chain:gen` rejected. `b2`: status 0, with the rejected key requested |

### `live-mmap`

**Copies**: `vocabulary`, for its fixture workspace; the fixture `mmap-write.rs`, the
program that writes.

An empty workspace with a project `p`: a `rust-binary` `app` of `main.rs`, which prints `O`.
`waiting-toolchain`, which is the toolchain of every build of the case. The test compiles
`mmap-write.rs` of the fixtures once, with the pinned compiler alone:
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

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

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

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

The fixture `producer`. One test.

| Step | Does | Shows |
|---|---|---|
| `seed` | a build of `chain:other`; `ENTRY` is the entry of its key, copied to `DIR/valid` | status 0 |
| `oversized` | `resize ENTRY 268435456`; then one command: `limit-address-space 402653184`; `run DIR/large 90000 --` the build | status 1; standard error holds `error index-corrupt ENTRY:`; no request: **an entry is not read whole to learn that its length is wrong**. The limit leaves room for the heap that the runtime reserves and none for the entry |
| `symlink` | Removes the entry; `link DIR/valid ENTRY`; a build | status 1; `error index-corrupt ENTRY:`; no request: a link to the right bytes is no entry |

### `directory-listing-errors`

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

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

**Copies**: `with-store`: `repo/` is the workspace, and the store what it builds; `pinned`,
for the compiler.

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

**Copies**: `with-store`: `repo/` is the workspace, and the store what it builds; `pinned`,
for the two compilers.

One test. `pinned-toolchains` with `rust` and `c`, and no OCaml root. `L` is the line of
`(c-test` in `S/build.sexp`. What the store's own `verify.sh` did with the caller after its
build is a scenario of the store,
[`callers`](../../../foundation/content-addressed-store/docs/scenarios.md#callers).

| Step | Does | Shows |
|---|---|---|
| `cold` | a build of `content-addressed-store:caller` | status 0; three requests: the Rust archive, the C compilation and link, the run; `cold.out/content-addressed-store/caller/test` is executable |
| `warm` | the build again | status 0; no request |
| `toolchain-field` | The map of the `c-test` form, on the line after `L`, gains `:toolchain :ocaml` as its first field; a build | the first line of standard error **is** `error evaluation-invalid S/build.sexp:L:3: c-test: unknown field :toolchain`: **no target chooses its toolchain**; no request |
| `old-rule` | `(c-test` becomes `(c-object`; a build | the first line **is** `error evaluation-analysis S/build.sexp:L:4: unresolved symbol: c-object`; no request |

**The two diagnostics are compared whole, and so have no control**: `S` and `L` are what
the test knows, and nothing of the line is left to a search. A search with a control let
through a line with another code, which differs from both; an equality lets nothing
through. A build of this case is given 180,000 ms, as those of [`store`](#store), and its
deadline is that of a case that compiles: it reached a bound of 90,000 ms twice under a
load of 12 to 15, with a build of 34 s.

### `store-layout`

**Copies**: `with-store`: `repo/` is the workspace, and the store what it builds; `pinned`,
for the compiler.

`pinned-toolchains` with `rust`; every build asks for `content-addressed-store:archive`. One
test.

| Step | Does | Shows |
|---|---|---|
| `seed`, `cached` | two builds | status 0; then a hit |
| `broken` | Renames `STORE/objects/blob` away; a build | status 1; no request; standard output is empty: no hit is reported; a line of standard error starts with `error execution open store: store directory ` and holds `/objects/blob:` |

### `exports`

**Copies**: `with-store`: `repo/` is the workspace, and the header and the archive are the
store's; `pinned`: the catalog, which it moves away and back, and the pins, for the plans of
the archive.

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

**Copies**: `with-store`, the projects of the consumer and of three of the labels;
`test-cli`, for `test-cli:runner`, and `test-engine`, `test-runner` and
`test-backend-process`, which it links.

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

**Copies**: `with-store`, for `sexp-lang:eval` and what the tool links, and
`content-addressed-store-testkit`, whose `tool` it builds; `pinned`, for the two compilers.

`pinned-toolchains` with `rust` and `ocaml`. One test.

| Step | Does | Shows |
|---|---|---|
| `read-only` | `box write RUN/probe x`, by a command that is expected to fail | status 1, and standard error **is** the one line `box: write RUN/probe: Read-only file system`: the environment shows the root so. The line is compared whole: "Permission denied" is another answer, of a root that could be written by another |
| `control` | `box write DIR/probe x`, in the directory of the case | status 0, and the file has its byte: **the same verb writes where it may**, so the row above is of the root and not of the verb |
| `cold` | a build of `sexp-lang:eval` and `content-addressed-store-testkit:tool` | status 0; the link of the first and the compilation of the second executed: an OCaml link and a Rust link with a root that cannot be written |

The script mounted the root read-only itself, in a namespace. An environment does it for
every scenario; this one says so and builds the two links.

### `describe`

**Copies**: `vocabulary`, which is what it describes, with the reference in `build-engine`;
and `build-cli`, whose build file it breaks. No catalog: it writes the one that must not be
read.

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
| the `:doc` of one definition, `build.c/strict-flags`, made of three spaces | the description | that definition: **no other input changes a `:doc`**, and a checker that did not look at them named all eight |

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

**Copies**: `with-store`: the three files that it asks to be opened are of
`content-addressed-store`, `sexp-lang` and `build-engine`. No catalog of the repository: the
test writes its own.

With the tracer. The workspace is `repo/`; no store. **The test first writes two sentinels in
it**, `toolchains.sexp`, which is no catalog, and `bootstrap/pins/sentinel/MANIFEST.sha256`,
which is no pin: the judge sees the openings that succeed, so that a file must be there for its
opening to be found. Each command is traced with the calls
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

**The evaluations of this case have a processor limit of 60,000 ms, not the 5,000 of the
other scenarios, and its deadline is the 240,000 ms of a case that compiles.** The judge
reads traces of some thousands of lines, each with a path of the environment: its cost
grows with the length of the root. With 15,000 ms it passed under a root of 86 bytes, and
a variant of it ran out under a longer one: that limit measured where the request was
made. A limit is a bound that ends an evaluation that does not end, as a deadline is; four
times what was seen leaves the judge to say what it finds. A traced command is started through the launcher of the box,
which needs `sh` and `realpath` of the `PATH` of `host-config`.

| Step | Does | Shows |
|---|---|---|
| `evaluate` | `evaluate --emit BUNDLE`, traced | status 0; the bundle is not empty; the judge finds nothing, the configuration and the bundle being the files given |
| `describe` | `describe`, traced | status 0; the judge finds nothing, the configuration alone being given: **the catalog is not opened** |
| `affected` | `affected --base-summary A --head-summary B`, traced, each the fourteen bytes of an empty summary | status 0; the judge finds nothing, with the two files given and no workspace |
| `judge` | The trace of `evaluate` with one opening more: of `repo/unrelated.txt`, then of `ROOT/NAME/unrelated.txt`. **And the trace of `affected` without the opening of its head summary**, the `enter` line and the `exit` line of the opening that succeeded | the judge names each of the two openings; and the file that was given and not opened |

### `reader-limits`

**Copies**: `vocabulary`, for its fixture workspace.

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

### What the controls of group 4 do not show

Each control tries one wrong thing. A judge that was made to take another passed, in
three cases where the row cannot be an equality:

| Case | The control gives the judge | A judge that passes it and is wrong |
|---|---|---|
| `store` | a copy whose last byte is changed | one that would not see a difference at the first byte |
| `describe` | a `:doc` of three spaces | one that would take a definition with no `:doc` at all |
| `evaluate-effects` | a trace without the opening of the second file given | one that would not require the first |

They are written here and not closed: a comparison of bytes is the inspector's, which its
own scenario holds to a difference at any offset; the two others are a second input of
the same kind for whoever changes those judges.

## Group 5: products, catalogs, and what the engine writes for another program

The cases of the graph and of its refusals, of the catalog, and of the two files that the
engine writes for a reader that is not the engine: the graph summary and the artifact
report. **A file of the engine is read by [the
inspector](../../build-testkit/README.md#a-summary-a-bundle-and-a-report), never by the
engine**, and what a test compares is the lines that the inspector printed.

**A text that a row of groups 5 and 6 gives is a whole line**, the first of standard error
when it is a diagnostic, **unless the row says "starts with", "ends with" or "holds"**: it
is then a part, and what it leaves out is a place, a path, or the words of a compiler. An
end that a row gives is the whole end, from its first byte to the end of the line: a row
gave `: expected a relative path` once, which was the start of one.

### What the group adds

`build.cases` gains, by its owner:

| Definition | Gives, or does |
|---|---|
| `(plan e case tag options labels timeout)` | `plan` with the configuration, the workspace and the scratch of the case, `--emit-actions DIR/TAG.actions`, these options and labels: `{:run RESULT :actions DIR/TAG.actions}`. It asserts nothing. An option `--config`, `--workspace` or `--emit-actions` among `options` takes the place of the case's own. |
| `(artifacts e case tag consumer labels timeout)` | `artifacts` with the six paths of a build of the case, `--emit DIR/TAG.report` and the trace `traces/TAG.trace`, `consumer` being the two arguments of one consumer; it is [held as a build is](#what-every-build-is-held-to). It gives `:run`, `:trace`, `:requests`, `:launches` and `:report`, the path. |
| `(artifacts-command case tag consumer labels without)` | The argument vector of that command, without the option named `without`, or whole for `nil`: for a command line that is wrong, which `engine` is given. |
| `(summarize e case tag workspace options timeout)` | `summarize --config CONFIG --workspace WORKSPACE --emit DIR/TAG.summary` and the options: `{:run RESULT :summary DIR/TAG.summary}`. |
| `(summary e path)` | What `inspector summary` printed of the file, which it must have read: `{:projects [...] :targets {LABEL ENTRY}}`. An entry has `:implementation`, the text; `:place`, the offset of that text in the file; `:declaration`, its `rule` line and the lines of its fields; `:dependencies`, the labels in order; `:inputs`, each as `[PATH EXECUTABLE REF]`; and `:lines`, every line of the entry but its `places` line. |
| `(changed base head)` | The labels, sorted, that one of two summaries read so lacks, or whose `:lines` differ. |
| `(declared base head)` | Those of them that one lacks, or whose `:declaration` differs. |
| `(closure base head labels)` | The labels, sorted, that are `labels` or have one of the closure among their `:dependencies` in either summary: [the comparison](../../build-engine/docs/formats.md#graph-summary) of the format, made a second time. |
| `(bundle e path)` | What `inspector bundle` printed of the file, which it must have read: for each label `PROJECT:TARGET`, its `rule` line and the lines of its fields, which are a `:declaration` of `summary`. |
| `(report e path)` | The lines that `inspector report` printed of the file, which it must have read. |
| `(reference e path)` | The text of the reference of a regular file: `blob,SIZE,b3:HEX`, the size that `list` prints and the hash that the store's test tool gives its bytes. |
| `(same-bytes? e a b)` | Whether `inspector same` printed `same` for the two files. |
| `(refused-whole e case built)` | Of what `build` gave: the first of the six things of [a build that is refused whole](#a-build-that-is-refused-whole) that is not so, in its own words, or `nil`. A test asserts `nil`, and fails with those words. |
| `(pinned-fixture e case roots)` | As [`pinned-toolchains`](#what-the-group-adds-1), for a case whose workspace is a fixture: the configuration has `:namespaces :fixture`; `ws/toolchains.sexp` is a copy of `repo/toolchains.sexp` and `ws/bootstrap/pins` a copy of `repo/bootstrap/pins`. `:ws` stays that of the case. |
| `(private-rust-root e case)` | [A root of the Rust toolchain that the case may change](#a-root-of-the-rust-toolchain-that-a-case-may-change), `:toolchain` of the case, and the configuration that names it for `rust` and `RUN` for `c`. |

- **`changed`, `declared`, `closure`, `same-bytes?` and `refused-whole` are judges**: a
  scenario that rests on one has, in one of its tests, a step `control` or a row in which
  the judge must say no. The search of a diagnostic by its two ends, or of a phrase in
  standard error, is one too.
- **Two entries are the same bytes when their lines are the same**: the inspector prints
  every field of an entry, each in one writing, and its `places` line alone, which is of
  the file and not of the entry, is left out.
- A reference that a test computes is of the file as it is when the test reads it: a test
  that edits a source computes after the edit.

### A build that is refused whole

For a workspace that the engine must refuse before it does anything, on a store that is
new and with no index:

1. the build exits with status 1;
2. its trace has no line;
3. the index has no entry: `INDEX/entries` is absent, or no file is below it;
4. nothing was stored: no file is below `STORE/objects`;
5. its standard output is empty;
6. [nothing is under its output](#what-the-group-adds).

The label that such a build asks for is of a target that is valid by itself: the workspace
is refused, not the request.

### A root of the Rust toolchain that a case may change

The root of the pinned toolchains cannot be written. `private-rust-root` makes `TC`,
`DIR/toolchain`, in which every file that the catalog declares for `rust` is a regular
file of the case, and every payload a link into `RUN`:

| At | Is |
|---|---|
| `TC/rust/run.sh` | a copy of `RUN/rust/run.sh`: the launcher, whose bytes no step changes |
| `TC/rust/driver.sh`, with the four other files of the box beside it | a [stand-in](../../test-testkit/docs/box.md#standing-for-another-program): the link driver |
| `TC/rust/driver.sh.plan` | its plan, which the case writes |
| `TC/rust/driver-real.sh` | a copy of `RUN/rust/driver.sh`, which the plan ends by becoming; no member |
| `TC/rust/distribution/` | a directory with two links, `bin` and `lib`, to those of `RUN/rust/distribution` |
| `TC/zig/run.sh`, `TC/glibc-runtime/env.sh` | copies |
| `TC/zig/distribution`, `TC/glibc-runtime/lib` | links to those of `RUN` |
| `TC/pins/` | a copy of `RUN/pins` |

- **The catalog** is `repo/toolchains.sexp` with one member more for `rust`,
  `(file "rust/driver.sh.plan")`, after `(file "rust/driver.sh")`: the plan is then bytes
  of the identity of `rust`, and of no other toolchain. `ws/bootstrap/pins` is a copy of
  `repo/bootstrap/pins`.
- **The configuration** has the limits of a pinned one, `:namespaces :fixture`,
  `toolchain-root rust TC`, `toolchain-root c RUN`, and the `PATH` of an action with [the
  count at `env`](#the-count-at-env) first, whose plan has one block more, before the
  others, for the argument `TC/rust/distribution/bin/rustc`.
- **No directory that leads to a declared file is a link**, which the catalog refuses; the
  links are below `distribution` and `lib`, which the engine neither walks nor watches.
- **Not verified by reading**: that the pinned `rustc` and `zig` run through such links.
  If one does not, the payload is copied with `copy`, as the script did, and this section
  says so.

### `products`

**Copies**: `vocabulary`, for its fixture workspace; the fixture `products`.

The fixture `products`; the stand-in toolchain. Two tests.

**`selection`**, one case:

| Step | Does | Shows |
|---|---|---|
| `product` | build `--product kit kit-tool:main` | status 0; seven requests, one of them a `test-run`: six launches; `kit-tool:check run` executed; `OUT/kit-tool/main/kit-tool` exits with status 0: it links a public and a product export; `OUT/outside` is absent; `OUT/kit-lib/secret/libkit_secret.rlib` is a file that is not empty: **a product is every target of its members, the private ones included** |
| `bundle` | `evaluate`, to `kit.bundle`; build `--declarations kit.bundle --product kit` | status 0, twice; no request; `kit-tool:check run` hit |
| `plan` | `plan --product kit` | status 0; an `action` line for the `compile` of `kit-lib:alternate`, which nothing links, and of `kit-tool:check`; the line `pending kit-tool:check run`; `p1.actions/outside` is absent |
| `external` | build of `outside:main` | status 0; one request; `OUT/outside/main/outside` exits with status 0: a public export is used across a product and a layer |
| `moved` | `ws/` is copied to `base/`; `kit-lib` and `kit-tool` move to `ws/system/`. Build `--product kit outside:main`; `affected --base base --head ws` | status 0; no request; `outside:main` hit under the key that `external` executed: **a product that moves whole keeps its keys**. `affected`: status 0, and an empty standard output |
| `exported` | `alternate` gets `^{:export :public}`; `kit-lib:core` becomes `kit-lib:alternate` in the build files of `kit-tool` and of `outside`. `affected`, then `affected --product kit` | status 0, and exactly `affected kit-tool:main` and `affected outside:main`; status 0, and exactly `affected kit-tool:main` |
| `removed` | The build file of `outside` is removed; `affected --product outside` | status 0; the line `affected outside:main`: a product that only the base declares is selected |
| `unknown` | build `--product unknown` | status 1; a `graph` error; no request |

**`refused`**: each change in a case of its own, on the fixture. The build `--product kit`
exits with status 1, has the diagnostic of the row, and makes no request. `LIB` is
`ws/foundation/kit-lib/build.sexp`, as an absolute path; `L` is the label of a target that
has the edge.

| Problem | The change | The diagnostic |
|---|---|---|
| `unexported` | `core` loses its export | `error graph L: dependency kit-lib:core is not exported` |
| `private` | `kit-tool` links `kit-lib:secret` for `kit-lib:core` | `error graph kit-tool:main: dependency kit-lib:secret is not exported` |
| `outside-product` | `outside` links `kit-lib:sibling` | `error graph outside:main: dependency kit-lib:sibling has product visibility (kit, not outside)` |
| `unknown-project` | `kit-tool` links `missing:core` | `error graph kit-tool:main: unknown project missing in missing:core` |
| `unknown-target` | `kit-tool` links `kit-lib:missing` | `error graph kit-tool:main: unknown target kit-lib:missing` |
| `unknown-export-target` | `LIB` gains the line `(def ^{:build/target true :export :public} missing nil)` | `error evaluation-invalid LIB:N:44: missing is marked as a target but its value is not a target value named missing`, `N` the number of that line |
| `duplicate-project` | `kit-lib` is copied to `ws/system/` | starts with `error graph duplicate project kit-lib at ` |
| `duplicate-export` | `core` has `^{:export :public} ^{:export :product}` | `error evaluation-syntax LIB:N:31: duplicate metadata key: :export`, `N` the line of `core` |
| `duplicate-target` | the line of `core` is added again at the end of `LIB` | `error evaluation-analysis LIB:N:31: core is already defined in this namespace`, `N` that last line |
| `transitive-private` | `core` links `kit-lib:secret` | `error graph L: dependency kit-lib:secret is not exported`: an artifact that a library forwards is checked for who receives it |
| `transitive-product` | `core` links `kit-lib:sibling` | `error graph outside:main: dependency kit-lib:sibling has product visibility (kit, not outside)` |
| `split-product` | `kit-lib` moves to `ws/infrastructure/` | starts with `error graph product kit spans layers: ` |
| `higher-layer` | `kit-lib` and `kit-tool` move to `ws/applications/` | `error graph outside:main: dependency kit-lib:core is in a higher layer (applications/kit-lib)` |
| `wrong-directory` | `kit-lib` is renamed `ws/foundation/wrong` | `error graph foundation/wrong/build.sexp: project kit-lib must be at <layer>/kit-lib` |
| `wrong-depth` | `kit-lib` moves to `ws/kit-lib` | `error graph kit-lib/build.sexp: project kit-lib must be at <layer>/kit-lib` |
| `unknown-layer` | `kit-lib` moves to `ws/packages/` | `error graph packages/kit-lib/build.sexp: project kit-lib must be at <layer>/kit-lib` |
| `control` | none: the diagnostic of `private` | the match of the row `unexported` does not take it |

Where a row says `L`, the test requires `error graph `, a label of the workspace, `: ` and
the text to the end of the line: two targets have the edge, and which is named first is
not of this document.

### `crate-chain`

**Copies**: `vocabulary`, for its fixture workspaces; the fixtures `crate-chain` and
`native-link-order`.

The stand-in toolchain; `TARGET` as in group 2. Three tests. An oracle directory, `O`, is
`DIR/oracle`: the sources of the project, and, under `O/_outputs/`, what the independent
compilations made, at the paths where an action mounts them. Each
[reproduction](#an-independent-compilation) has `O` as its package.

**`chain`**: the fixture `crate-chain`; `P` is `OUT/crate-chain` of the first build.

| Step | Does | Shows |
|---|---|---|
| `cold` | build `chain` of `crate-chain:a`, `:b`, `:c`, `:app` and `:test` | status 0; six requests |
| `a` | Reproduces, uncounted: `a.rs`, and `--edition=2018 --crate-name=a --crate-type=rlib --target=TARGET -Copt-level=0 --cfg feature="x" --cfg mode="fixture" --cfg special a.rs -o ../out/liba.rlib`. The library is kept as `O/_outputs/a/liba.rlib` and as `O/_outputs/_transitive/a/liba.rlib` | `P/a/liba.rlib` has the bytes of the independent one: **the features and the cfgs are arguments, in this order** |
| `b` | `b.rs`, `_outputs/a/liba.rlib`, and `--edition=2021 --crate-name=b --crate-type=rlib --target=TARGET -Copt-level=0 --extern a=_outputs/a/liba.rlib -L dependency=_outputs/a b.rs -o ../out/libb.rlib`; kept as `_outputs/b/libb.rlib` and `_outputs/_transitive/b/libb.rlib` | `P/b/libb.rlib` has the same bytes |
| `c` | `c.rs`, `_outputs/b/libb.rlib`, `_outputs/_transitive/a/liba.rlib`, and `--edition=2024 --crate-name=c --crate-type=rlib --target=TARGET -Copt-level=0 --extern b=_outputs/b/libb.rlib -L dependency=_outputs/_transitive/a -L dependency=_outputs/b c.rs -o ../out/libc.rlib`; kept as `_outputs/c/libc.rlib` | `P/c/libc.rlib` has the same bytes: **what a dependency links is mounted apart, and is on the search path alone** |
| `app` | `app.rs`, `_outputs/c/libc.rlib`, `_outputs/_transitive/a/liba.rlib`, `_outputs/_transitive/b/libb.rlib`, and `--edition=2024 --crate-name=app --crate-type=bin --target=TARGET -Copt-level=0 --extern c=_outputs/c/libc.rlib -L dependency=_outputs/_transitive/a -L dependency=_outputs/_transitive/b -L dependency=_outputs/c app.rs -o ../out/app` | `P/app/app` has the same bytes; it exits with status 0 and prints `42` and a line feed |
| `test` | Reads the entry of the `compile` key of `crate-chain:test` with `inspector index-entry`, and its one output with the test tool. Reproduces with the pinned compiler alone: the files of `c`, and `-Clinker=TOOLCHAIN/link -Clinker-flavor=gcc --edition=2024 --crate-name=c --test --target=TARGET -Copt-level=0 --extern b=_outputs/b/libb.rlib -L dependency=_outputs/_transitive/a -L dependency=_outputs/b c.rs -o ../test`. Runs it as [`test-stages`](#test-stages) does, in a directory with no file | the entry has one output, `test`, executable; the object has the bytes of the independent executable; the independent run exits with status 0; `P/test/stdout` is its `stdout` but for the duration, and `P/test/stderr` is equal |
| `offline` | `plan` of `crate-chain:c` with `--assume-output crate-chain:b libb.rlib 0 REF`, the reference of the `output` line of `b`; then with that of `a` too | status 0, and the line `pending crate-chain:c compile`: **an output that is linked through another must be assumed too**; then the line `action crate-chain:c compile KEY`, the key that `cold` executed |
| `shared` | `c` links `[a b]`; build of `crate-chain:c` | status 0; one request; `scratch/action/work/_outputs/a/liba.rlib` is a file that is not empty, and `scratch/action/work/_outputs/_transitive/a/liba.rlib` is absent: an output that is reached twice is mounted once, where the direct link puts it |
| `control` | A copy of `P/a/liba.rlib` whose last byte is changed, given to the comparison of the oracles | the comparison says that the bytes differ |

**`conflict`**: the fixture; the forms of `ws/duplicate.sexp` are put before the target `c`
in the build file, and `c` links `[b other-b]`. A build of `crate-chain:c`: status 1; the
line `error graph crate-chain:c: duplicate linked crate name a from crate-chain:other-a`; no
request.

**`native-link-order`**: the fixture of that name. The plan of the launcher has, before its
`exec`, `arguments DIR/launcher-arguments`, [which records what the launcher was
given](../../test-testkit/docs/box.md#for-group-5-of-the-engines-cases-the-arguments-of-a-stand-in).
`PEER` is `_outputs/archive_peer/libarchive_peer.a`, `NATIVE` is
`_outputs/archive_native/libarchive_native.a`.

| Step | Does | Shows |
|---|---|---|
| `linked` | build of `native:archive`, `peer:archive` and `consumer:app` | status 0; three requests; `OUT/consumer/app/app` exits with status 0; **the lines of `DIR/launcher-arguments` that start with `-Clink-arg=` are two, `-Clink-arg=PEER` then `-Clink-arg=NATIVE`**: the order that the build file declares, which is not that of the names |
| `archives` | For `native` and for `peer`, reproduces, uncounted: `lib.rs` of the project, and `--edition=2024 --crate-name=archive_NAME --crate-type=staticlib --target=TARGET -Copt-level=0 lib.rs -o ../out/libarchive_NAME.a`; kept under `O/_outputs/` | each archive of the build has the bytes of the independent one |
| `binary` | `main.rs`, `PEER`, `NATIVE`, and `--edition=2024 --crate-name=app --crate-type=bin --target=TARGET -Copt-level=0 -Clink-arg=PEER -Clink-arg=NATIVE main.rs -o ../out/app` | the program of the build has the bytes of the independent one |
| `renamed` | `plan` of `consumer:app` with `--assume-output` of the two archives, by the references of their `output` lines. Then the project `native` becomes `z-native`: its directory, its `:project`, and the label in the build file of `consumer`. The plan again, with `z-native:archive` | each plan: status 0, and an `action` line for `consumer:app`; the two `compile.action` have the same bytes; the second plan has the line `action consumer:app compile KEY`, the key that `linked` executed: **the name of a producer is no part of what consumes it** |
| `reused` | build of `consumer:app` | status 0; no request; `consumer:app` hit |

**Not carried**, in `chain`: the script compiled `c` once without `-L dependency=` for the
library `a` and required the error of the compiler. It is a fact of the compiler, which no
command of the engine can make false; that the engine gives the argument is the equality
of the bytes of `c`. Nor is the status of an independent compilation a row: one that fails
fails the step that needs it, in that step's words.

### `toolchain-scope`

**Copies**: `vocabulary`, for its fixture workspace; the fixtures `producer` and
`toolchains`.

The fixtures `producer` and `toolchains`, one over the other; the stand-in toolchain, whose
catalog gains a second toolchain, `c`, with the fields of `rust`: the same launcher and the
same members. The configuration names a root for `rust` alone. One test.

| Step | Does | Shows |
|---|---|---|
| `missing-root` | build of `chain:other` and `p:control`; `plan` of the same | each: status 1; the line `error toolchain c: missing toolchain-root configuration`. The build makes no request; `missing-root.actions` is absent |
| `one-tool` | `plan` of `chain:other`; build of `chain:other` | status 0, twice; one request; the key of the plan is the key executed: **a root is asked for the toolchains of what is covered, and no other** |

### `toolchains`

**Copies**: `vocabulary`, for its fixture workspace; the fixture `toolchains`; `pinned`,
which the support copies into that workspace.

The fixture `toolchains`: `p:app`, a Rust binary, and `p:control`, a C test.
[`private-rust-root`](#a-root-of-the-rust-toolchain-that-a-case-may-change); every plan
and every build asks for `p:app` and `p:control`. `PROBE` is
`TC/rust/distribution/identity-probe`, which holds `before` and a line feed: a file of the
installed tree that is no member. One test.

**The plan of the driver**, for a name `N`: `append DIR/drivers-ran N`; for a driver that
waits, `mark DIR/N-ready` and `wait DIR/N-release 60000`; then `exec
TC/rust/driver-real.sh`. The name is the operand of the `append` line and nothing else of
the plan.

**The driver is two declared files, and each is edited alone**: `driver.sh`, the file that
the compiler starts, and its plan. An edit of `driver.sh` is bytes added at its end, which
change what the engine measures and nothing of what the file does. The script edited
`driver.sh`; a case that edited the plan alone passed with a toolchain whose identity had
lost `driver.sh`.

| Step | Does | Shows |
|---|---|---|
| `planned` | The driver is `app-old`, which waits. `plan`, to `before.actions` | status 0 |
| `initial` | One command: `start DIR/initial --` the build; `await-file DIR/app-old-ready 90000`; `append PROBE` a line; `write DIR/app-old-release ""`; `wait DIR/initial 90000` | status 0; three requests: the two compilations and the run of the control; `DIR/drivers-ran` is the line `app-old`: the declared driver linked; the keys executed for `p:app` and for the `compile` of `p:control` are those of `planned`: **a file of the installed tree that is no member changes no key and stops no build**; the `run` of `p:control` executed |
| `warm` | the build | no request; the three actions hit under the keys of `initial` |
| `offline` | `driver.sh` gains a line at its end, and nothing else changes: `plan`, to `driver-only.actions`. Then the plan of the driver becomes that of `app-new`, which does not wait: `plan`, to `offline.actions` | after `driver.sh` alone: **the key of `p:app` is there and is another**, and that of `p:control` is the same. After the plan: `TC/rust/run.sh` has the bytes of `RUN/rust/run.sh`; status 0; the key of `p:app` is another again, neither of the two before; that of `p:control` is the same, and its `compile.action` has the bytes of that of `planned`: **a toolchain is the files that the catalog declares for it**; no launch; `DIR/drivers-ran` is one line: a plan starts nothing |
| `changed` | the build | `p:app` executed under the key of `offline`; the two actions of `p:control` hit under their keys; one request; `DIR/drivers-ran` is `app-old`, `app-new`; `OUT/p/app/app` prints `linked with the measured toolchain`; `scratch/action/work/.zig-cache/global` is a directory, and `TC/zig/global-cache` is absent: the caches of the linker are of the action |
| `control` | | `same-bytes?` says no of the `compile.action` of `p:app` in `planned` and in `offline`; and `kept?` says no of the index once `changed` has added an entry to it |
| `again` | Writes `scratch/action/work/.zig-cache/global/previous-action`; the build | the three hit under the same keys; no request; `DIR/drivers-ran` is two lines |
| `live-driver` | A second stand-in, `TC/rust/driver.sh.wait`, a copy of `driver.sh`, has the plan of `app-live`, which waits; the plan of `driver.sh` is `exec TC/rust/driver.sh.wait`: the driver has become another program when it waits, and its own file can be written. `plan` gives the key of `p:app` under it, and the test makes the directory `entries/HH` of that key: **the engine may make it before it rejects an action, and an empty directory is no entry**. Then the index is [kept](#what-the-group-adds). One command: `start DIR/live --` the build; `await-file DIR/app-live-ready 90000`; `append TC/rust/driver.sh` a line, `# driver edited while linking`: **the file of the driver itself**; `write DIR/app-live-release ""`; `wait DIR/live 90000` | status 1; `inputs-changed`; `p:app` rejected; one request and one launch; `scratch/action/work/.zig-cache/global/previous-action` is absent: an action starts in a new directory; nothing under its output; the index is the same tree; `TC/rust/run.sh` still has the bytes of `RUN/rust/run.sh` |

The builds that a verb of the box starts are [held as the others
are](#what-the-group-adds), by `held-to`. The script's last check, that no compiler of
the host ran, is the fourth thing that every build is held to.

**Not shown here**: that a toolchain is measured again before a result is published. The
edit of `live-driver` raises an event of the file system, and the event alone refuses the
attempt. [`live-mmap`, `driver`](#live-mmap) changes a declared file of a toolchain through
a mapping, which raises none: that row is the one of the second measurement.

### `catalog-errors`

**Copies**: `vocabulary`, for its fixture workspace; the fixture `producer`.

The fixture `producer`; the stand-in toolchain; `CATALOG` is `ws/toolchains.sexp` and `T`
is `:toolchain` of the case. Two tests.

**`refused`**: for each row, the catalog of the support with one change, then a build of
`chain:other`: status 1; no request; **the diagnostic starts with `error toolchain ` and
ends with the text of the row**: between the two is a place, of the catalog or of a file.
What a row creates is removed, and a mode put back, before the next.

| Problem | The change | The diagnostic ends with |
|---|---|---|
| `missing` | `(location bound)` is taken out | `: missing field location` |
| `unknown` | `(extra)` after `(uses)` | `: unknown field extra` |
| `duplicate` | `(uses)` twice | `: duplicate field uses` |
| `escape` | the member `"../link"` | `: expected a relative path without empty, '.' or '..' components` |
| `tree` | `(tree "link")` for `(file "link")` | `: expected (file PATH)` |
| `overlap` | a member more, `(file "link/child")` | `: overlapping members link and link/child` |
| `missing-member` | the member `"missing"` for `"link"` | `/missing: No such file or directory` |
| `symlink`, `directory`, `special` | a member more, `(file "alias")`, `T/alias` being a link to `link`, a directory, or a named pipe | `/alias: expected a regular glue file` |
| `pin` | `ws/bootstrap/pins/sample/archive.sha256` is 64 `0`, two spaces, `archive.tar.xz` and a line feed; `T/snapshot` the same with a last digit `1`; the catalog has `(pins (pin "bootstrap/pins/sample/archive.sha256" "snapshot"))` | `bootstrap/pins/sample/archive.sha256`, and it holds `/snapshot: pin snapshot mismatch against ` |
| `launcher` | `T/launcher` has the mode `600` | `launcher: launcher is not executable` |
| `target` | the `(target …)` field is taken out | `: missing field target` |
| `control` | none: the diagnostic of `unknown` | the match of the row `missing` does not take it |

**`platform`**: the catalog of the support, and `plan` of `chain:other`; then its target
becomes `another-target`, and the plan again.

| Shows | By |
|---|---|
| a target of the catalog needs no field of a build file | the second plan exits with status 0 |
| it is part of the key | each plan gives one key for `chain:other`, and the two differ |
| it is the platform of the action, and an argument of the compiler | `inspector action` of the second `compile.action` prints `platform "another-target"`, and one argument of its step that is one atom, the literal `--target=another-target` |

### `common-language`

**Copies**: `vocabulary`, for its fixture workspaces, `sexp-lang` being also what `imports`
copies; the fixtures `producer` and `crate-chain`.

Nine tests, each a part of the script's case; "refused whole" is [a build that is refused
whole](#a-build-that-is-refused-whole), asked for `chain:other` unless said. Where a row
gives a diagnostic it is the first line of standard error, whole. `CONFIG`, `WS`, `DIR` are
the absolute paths of the case.

**`config`**: the fixture `producer`; no store. Each row is the configuration of the case
with one change, then `evaluate --emit DIR/PROBLEM.bundle`: the status and the diagnostic
of the row, and no bundle.

| Problem | The change | Status | The diagnostic |
|---|---|---|---|
| `version-2` | the first line is `build-engine-config 2` | 2 | `error config CONFIG: malformed or duplicate line 1` |
| `no-depth` | no `eval-depth-limit` line | 1 | `error evaluation-limit-missing configuration requires every evaluation limit` |
| `no-library` | no `language-library` line | 2 | `error config CONFIG: missing language-library` |
| `relative-project` | a last line `namespace-project system/extra` | 2 | `error config CONFIG: malformed or duplicate line N`, `N` the number of that line |
| `missing-project` | a last line `namespace-project DIR/system/missing` | 1 | `error graph DIR/system/missing: No such file or directory` |
| `inside-workspace` | `WS/system/extra` is a directory, and a last line names it | 1 | `error graph WS/system/extra: external project inside the workspace` |

Then, with the configuration as it was: `plan` of `chain:other`, status 0. `WS` gains
`foundation/sexp-lang`: a copy of `repo/foundation/sexp-lang/modules` and a build file of
one form, `(ns build {:project "sexp-lang" :product "sexp-lang"})`; the configuration has
`language-library foundation/sexp-lang`; the plan again, status 0. **The two plans print
the same standard output, and their `compile.action` have the same bytes**: where the
library lies is no part of an action. `same-bytes?` says no of that action and of the
configuration: the control of the comparisons of this scenario.

**`imports`**: the fixture `producer`, each row in a case of its own. `WS` gains a project
`client`, in `system/`, whose build file is `(ns build {:project "client" :product
"client"}` and the require of the row on its second line; and a project `provider`, of the
product `bench`, in `system/` unless said, with the modules of the row. `C` is the build
file of `client`, `M` the directory `modules` of `provider`. Each is refused whole.

| Problem | The modules, and the require | The diagnostic |
|---|---|---|
| `higher-layer` | `provider` is in `infrastructure/`; `api.sexp` is `(ns bench.api {:export :public})`; `(:require [bench.api])` | `error evaluation-load C:2:13: namespace bench.api cannot be required from build: bench.api is in layer infrastructure, above what project client in system may require` |
| `hidden-namespace` | `api.sexp` is `(ns bench.api)`; the same require | `error evaluation-load C:2:13: namespace bench.api cannot be required from build: bench.api is private to project provider` |
| `private-name` | `api.sexp` is `(ns bench.api {:export :public})` and `(def ^:private secret 1)`; `(:require [bench.api :refer [secret]])` | `error evaluation-analysis C:2:32: secret is private to bench.api` |
| `import-cycle` | `api.sexp` is `(ns bench.api {:export :public}` and `  (:require [bench.middle]))`; `middle.sexp` is `(ns bench.middle` and `  (:require [bench.api]))`; `(:require [bench.api])` | `error evaluation-load M/middle.sexp:2:13: cyclic require: bench.api -> bench.middle -> bench.api` |
| `artifact-cycle` | the fixture `crate-chain` instead, no project added: its target `a` links `"crate-chain:b"`; the build asks for `crate-chain:a` | `error graph cycle in target graph`: a cycle of artifacts is another error than a cycle of requires |

**Not a row here**: a private name that is written with its namespace, `api/secret` for a
namespace required as `api`, in the place of the `:refer` of `private-name`. It is the
language's to refuse, and [the bar of the language is its native
tests](../../../foundation/sexp-lang/docs/scenarios.md#the-bar): `sexp-lang:modules` has the
case, `private-by-the-full-name`, and fails under that mistake, as `sexp-lang:host` does.

**`library-error`**: the fixture `producer`. `client` requires `bench.middle`;
`middle.sexp` is public and requires `bench.leaf`; `leaf.sexp` is the four lines of the
script: `(ns bench.leaf)`, a macro `fail-now` that expands to `(first 42)`, a function
`fail` that calls it, and the call `(fail)`. `L` is `M/leaf.sexp`.

| Step | Does | Shows |
|---|---|---|
| `evaluate` | `evaluate --emit DIR/library.bundle` | status 1; no bundle, though a project that is valid was read first; **standard error is the seven lines**: `error evaluation-runtime L:2:32: first: argument 1: expected a sequence, got integer`; `  in first (L:2:32)`; `  expanding fail-now (L:3:24)`; `  in fail (L:4:1)`; `  required by bench.middle (M/middle.sexp:2:13)`; `  required by build (C:2:13)`; `  evaluating C` |
| `build` | a build | refused whole; the same seven lines |

**`catalog`**: the fixture `producer`; the stand-in toolchain; `CATALOG` is
`WS/toolchains.sexp`.

| Step | Does | Shows |
|---|---|---|
| `commented` | `plan` of `chain:other`. Then the catalog gains a first line that is a comment, a second, `#_ (ignored symbol)`, and a last that is a comment; the plan again | status 0, twice; the same standard output; the same bytes of `compile.action`: a catalog is data, and what the reader discards is no part of an identity |
| `quote` | the catalog of the script, on four lines, which is the support's with its last two lines joined, and a fifth line, `'(toolchain rust)` | refused whole; `error toolchain CATALOG:5:1: not a data value: quote` |
| `wrong-header` | its first form is `(toolchain-catalog 3)` | refused whole; `error toolchain CATALOG:1:1: expected (toolchain-catalog 2) as the first form` |
| `unclosed` | a fifth line, `(toolchain rust` | refused whole; `error toolchain CATALOG:5:1: unexpected end of input: unclosed ( opened here` |
| `required` | the catalog of the support; `client` requires `client.toolchains` | refused whole; `error evaluation-load C:2:13: namespace client.toolchains cannot be found: no project of product client has modules/toolchains.sexp`: no namespace is the catalog |

**`catalog-validation`**: the fixture `producer`. `LONG` is `a/` 39,999 times and `z`,
79,999 bytes, which the test writes with `append`.

| Step | Does | Shows |
|---|---|---|
| `discarded` | The memory limit is 2,097,152 bytes. The catalog of the support, a fifth line `#_ "LONG"`, a sixth `(component later (members) (pins) (extra))` | refused whole; `error toolchain CATALOG:6:35: unknown field extra`: a string that is discarded is read, and costs no more than its bytes |
| `charged` | the fifth line is `(component unused (members (file "LONG")) (pins))` | refused whole; `error toolchain CATALOG: reading the catalog exceeded its memory limit`: **the work on a path is charged, in a component that nothing uses too**, and before the later form is refused |
| `locations` | In a case of its own, the ordinary limits. For each of `:bad`, `false`, `nil`, `42`, `"bad"`, `Bad`: the catalog of the support, then `(component`, the token on a line of its own after three spaces, `   (members)`, `   (pins))` | refused whole; `error toolchain CATALOG:5:1: expected identifier`, and `error toolchain CATALOG:6:4: invalid name Bad` for `Bad`: a name that is no symbol is refused at the form, a symbol that is no name at itself |

**`native`**: the fixture `producer`, two cases; `client` has the build file of the row.

| The build file, after its first line | The diagnostic, the build being refused whole |
|---|---|
| `  (:require [build.unregistered-native]))` | `error evaluation-load C:2:13: namespace build.unregistered-native cannot be found: no project of product build has modules/unregistered-native.sexp` |
| `  (:require [build.native :as native]))`, then `(native/unregistered-rule {})` | `error evaluation-analysis C:3:2: unresolved symbol: native/unregistered-rule` |

**`targets`**: an empty workspace with a project `equal`, in `foundation/`: `same.rs`, and
the build file of the script, nine lines: the `ns` form on four, which requires `deftarget`,
`rust-library` and `build.native` as `native`; a definition `shared`, a `rust-library` of
`same.rs`, on three; `(deftarget alpha shared)` and `(deftarget beta shared)`. `E` is that
file.

| Step | Does | Shows |
|---|---|---|
| `equal` | `plan --product equal`; `summarize` | status 0; an `action` line for each of `equal:alpha` and `equal:beta`; the two `compile.action` have the same bytes: **two names of one value are two targets of one action**; status 0, and each of the two entries of the summary has one input, `same.rs` |
| `unnamed-target` | Two lines more, the tenth and the eleventh: a target `consumer`, `(deftarget consumer` then its `rust-library` of `same.rs`, which links `shared`, as the script's `link_target` writes it | refused whole, for `equal:alpha`; `error evaluation-invalid E:11:3: rust-library: field :links: a target value that deftarget has not named cannot be referenced` |
| `unbound-target` | A tenth line `(def ghost (native/target "ghost" shared))`, then `consumer` on the eleventh and the twelfth, which links `ghost` | refused whole; `error evaluation-invalid E:11:12: consumer references the target value ghost, which no deftarget of this build file binds` |
| `invalid-export` | A tenth line `(deftarget ^{:export :private} private-export shared)` | refused whole; `error evaluation-invalid E:10:32: private-export: :export must be :product or :public` |

**`watch`**: the fixture `producer`; the stand-in toolchain. `X` is
`DIR/external/system/conventions`, a project outside the workspace: a build file of one
form, of the product `conventions`, and `modules/options.sexp`, `(ns conventions.options
{:export :public})` and `(def flags [])`. The build file of `chain` requires it as
`options`, and `other` has `:flags options/flags`. The configuration gains
`namespace-project X`. The plan of the launcher has `once DIR/mutated`, `append
X/modules/options.sexp ; changed by the compiler launcher`, `end`.

| Step | Does | Shows |
|---|---|---|
| `planned` | `plan` of `chain:other` | status 0, and one key, `K` |
| `changed` | a build | the last line of the module is the comment: the compiler changed it; status 1; `error inputs-changed WS changed during the build`, which names the workspace and not the module: the change of the module is the row before; `chain:other` rejected under `K`; no entry in the index; nothing under its output: **a library outside the workspace is watched while an action runs** |
| `stable` | a build | status 0; the line `executed chain:other compile K`: a comment changes no key. **`refused-whole` of this build names its status**: the control of every refusal of the scenario |

**`external-candidate`**: as `watch`, with two projects of the product `conventions`
outside the workspace: `provider`, which has `modules/options.sexp`, and `alternate`, at
`A`, which is not there. The configuration names both. The plan of the launcher has `once
DIR/mutated`, `append A/modules/options.sexp (ns conventions.options {:export :public}) (def
flags [])`, `end`.

| Step | Does | Shows |
|---|---|---|
| `missing-project` | a build | refused whole; `error graph A: No such file or directory` |
| `planned` | `A/modules/` is created, and `A/build.sexp`, one form, of the product `conventions`; `plan` | status 0, and one key, `K`: the one project that has the module provides it |
| `appeared` | a build | `A/modules/options.sexp` is a file that is not empty; status 1; `error inputs-changed WS changed during the build`; one request; `chain:other` rejected under `K`; nothing under its output; no entry in the index: **a module that appears where a require would have looked is a change** |
| `ambiguous` | `plan` | `error evaluation-load WS/foundation/chain/build.sexp:5:13: namespace conventions.options cannot be found: modules/options.sexp is in projects alternate and provider of product conventions` |

### `summarize`

**Copies**: `with-store`: `repository` summarizes `repo/`, in which the store has targets of
the four backends, the archive that `control` names among them; the fixture `crate-chain`,
for the others. No catalog: a summary reads none.

No store and no compiler. Five tests. A summary is compared with another by its bytes,
`same-bytes?`, or by its entries, [`changed`, `declared` and
`closure`](#what-the-group-adds-2); what `affected` prints is compared with what those
give.

**The workspace of `edits` and of `refusals`**: the fixture `crate-chain`, with
`extras/first.rs`; `b` has the sources `["b.rs" (glob "extras/*.rs")]`; `b.rs` ends with a
blank line and `// base`, and has the mode `644`; `ws/toolchains.sexp` is the line
`unreadable as a toolchain catalog`.

**`edits`**:

| Step | Does | Shows |
|---|---|---|
| `base` | `summarize`, to `base.summary` | status 0: **a summary needs no catalog** |
| `relocated` | `ws/` is copied to `DIR/second workspace`; `summarize` of it | status 0; the bytes of `base.summary`: a summary holds nothing of where the workspace lies |
| `from-bundle` | `evaluate` of `ws/`, to `declarations.bundle`; the build file of the copy becomes `not a build file`; `summarize --declarations` of the copy | status 0, twice; the bytes of `base.summary`: with a bundle no build file is evaluated |
| each of the four edits below, on a copy of `ws/`, `H` | `summarize` of `H`; `affected --base ws --head H` | status 0, twice; `changed` of the two summaries is the one label of the row; `closure` from it is the labels of the row; **standard output of `affected` is `affected ` and each label of that closure, and nothing else** |
| `control` | `same-bytes?` of `base.summary` and of the summary of `bytes`; `changed` of `base.summary` and itself; `closure` of the two summaries of `bytes` from `crate-chain:a` | the bytes differ; no label; the five labels of the project: **each judge says no, and says more for more** |

| Edit | The change | Changed | The closure |
|---|---|---|---|
| `bytes` | `// base` becomes `// head` in `b.rs`: the same length | `crate-chain:b` | `app`, `b`, `c`, `test` |
| `executable` | `b.rs` has the mode `744` | `crate-chain:b` | the same |
| `glob` | a new file, `extras/second.rs` | `crate-chain:b` | the same |
| `declaration` | `c` has `:optimize "1"` | `crate-chain:c` | `app`, `c` |

**`selected-build-file`**: two workspaces outside the case's, `self-base` and `self-head`,
each with one project `self`, in `foundation/`: `lib.rs`, and a build file whose one
target, `source`, is a `rust-library` with the sources `["lib.rs" (glob "*.sexp")]`. The
build file of `self-head` ends with a comment line more.

| Shows | By |
|---|---|
| both are evaluated and summarized | `evaluate` and `summarize` of each: status 0, four times |
| a comment changes no declaration | the two bundles have the same bytes |
| **and changes the summary, where the build file is a source** | `changed` of the two summaries is `self:source` |
| the build file is an input like another | the inputs of `self:source`, in each summary, are `build.sexp` then `lib.rs` |

**`refusals`**: on the workspace above. Each leaves no summary: none that is new, the file of
`existing` being the one that was there.

| Step | Does | Shows |
|---|---|---|
| `existing` | `DIR/existing.summary` is `existing data` and a line feed; `summarize`, to it | status 2; a `usage` error; the file has its bytes |
| `unknown-dependency`, `cycle`, `missing-input` | on a copy of `ws/`: `a` links `"crate-chain:unknown"`; `a` links `"crate-chain:b"`; `b.rs` is moved away | status 1; a `graph` error; no summary |
| `missing-source` | on a copy of `ws/`: `b` has one literal source more, `"absent.rs"`, where nothing is | status 1; a `graph` error; no summary: **a source that is not the root of its crate is required as the root is**. `missing-input` takes away `b.rs`, which is the root |
| `no-time`, `no-memory` | the configuration without that limit | status 1; `error evaluation-limit-missing configuration requires every evaluation limit`; no summary |

**`bundle-exports`**: an empty workspace with `foundation/p/header.h`. Three bundles,
written with `write-bytes` from [the format](../../build-engine/docs/formats.md#declaration-bundle):
one package, `foundation/p`, whose set has the project and the product `p`, one target,
`x`, of the rule `files`, with the fields `kind`, the atom `c-header`, `role`, the string
`header`, and `srcs`, a list of the one string `header.h`; and a list of exports, each
public.

| The exports | `summarize --declarations` shows |
|---|---|
| `x` | status 0; a summary that is not empty. `inspector bundle` reads the bundle and prints that target and that export: the two refusals below are of the exports, not of bytes that are no bundle |
| `y` | status 1; a `graph` error; no summary: an export names a target of its set |
| `x`, twice | the same |

**`repository`**: the workspace is `repo/`, with `:namespaces :workspace`.

| Step | Does | Shows |
|---|---|---|
| `summarized` | `summarize`, to `repository.summary` | status 0; **every entry has the identity of the backend of its rule**: `c 1` for a rule whose name starts with `c-`, `files 2` for `files`, `ocaml 2` for `ocaml-`, `rust 1` for `rust-`, and a rule of another name fails the row; each of the four has one target at least |
| `declarations` | `evaluate`, to `repository.bundle`, read by [`inspector bundle`](../../build-testkit/README.md#a-summary-a-bundle-and-a-report) | status 0; the labels of the bundle are those of the summary; for each, the `rule` line and the lines of the fields are those of its entry: **a summary holds the declaration as it was evaluated, and no other field** |
| `control` | the comparison of `declarations`, given the lines of the bundle with one field of `content-addressed-store:archive` taken out | it names that label |

### `affected-summary`

**Copies**: `vocabulary`, for its fixture workspaces; the fixtures `crate-chain` and
`producer`.

Seven tests. **A comparison of summaries** is `affected --base-summary A --head-summary B`
and no other option, started by `engine`: an empty environment, no configuration, no
workspace.

**The workspace of the first six**: the fixtures `crate-chain` and `producer`, without
store. The project `crate-chain` gains `extras/initial.rs` and `modules/options.sexp`,
`(ns crate-chain.options)` and `(def optimize "0")`; its build file requires that namespace
as `options`; `b` has the sources `["b.rs" (glob "extras/*.rs")]`; `c` has `:optimize
options/optimize`. `summarize` of it, status 0, gives `base.summary`. `THROUGH-B` is the
four lines `affected crate-chain:app`, `:b`, `:c`, `:test`; `THROUGH-C` the two of `:app`
and `:c`.

**`edits`**: for each row, on a copy `H` of `ws/`: `summarize` of `H`; `affected --base ws
--head H`; the comparison of `base.summary` and of the summary of `H`. Each of the three
has status 0; **the two reports are the same text, which is that of the row**.

| Edit | The change | The report |
|---|---|---|
| `bytes` | `b.rs` gains a comment line | `THROUGH-B` |
| `executable` | `b.rs` has its owner-execute bit | `THROUGH-B` |
| `glob` | a new file, `extras/new.rs` | `THROUGH-B` |
| `declaration` | `c` has `:optimize "1"` | `THROUGH-C` |
| `module` | `"0"` becomes `"1"` in `options.sexp` | `THROUGH-C`: a value that a module gives is a field of who uses it |
| `comment` | `options.sexp` gains a comment line | empty |

**`products`**: the comparison of `base.summary` and of the summary of `module`, with
`--product`.

| `--product` | Shows |
|---|---|
| `crate-chain` | status 0; `THROUGH-C` |
| `chain` | status 0; an empty report: the filter is of the report, and `chain` has nothing affected |
| `absent` | status 1; `error graph unknown product absent`; standard output is empty |

**`implementation`**: `implementation.summary` is a copy of `base.summary` in which the
identity of `crate-chain:b` is `rust 9`: `patch`, at the `:place` that `summary` gives,
with the six bytes of that text.

| Shows | By |
|---|---|
| the copy is a summary that differs by that identity alone | `summary` reads it; `changed` of the two is `crate-chain:b`, whose `:implementation` is `rust 9`, and `declared` is empty |
| **an identity that changes affects the target and what links it** | the comparison: status 0; `THROUGH-B`. One engine that evaluates two workspaces cannot show it: it has one identity for a rule |

**`foreign`**: `foreign.summary`, written with `write-bytes`: the header of a summary of
version 37; one project, `retired`, of the product `chain`, with one target, `old`; then
the byte `ff`, which is no list.

| Base, head | Shows |
|---|---|
| `foreign.summary`, `base.summary` | status 0; standard output is `reason summary-format 37 1`, then `affected ` and each of `chain:app`, `chain:gen`, `chain:other`, `crate-chain:a`, `crate-chain:app`, `crate-chain:b`, `crate-chain:c`, `crate-chain:test`, `retired:old`: **of another version the projects are read, and nothing after them** |
| the same, with `--product chain` | status 0; the reason, then `chain:app`, `chain:gen`, `chain:other` and `retired:old`: the product is that of either summary |
| `base.summary`, `foreign.summary`, without and with `--product chain` | the same two reports, with `reason summary-format 1 37` |

**`invalid`**: three files: `not-summary`, the line `not a summary`; `truncated`, the first
ten bytes of `base.summary`, by `copy` and `resize`; `absent`, which is not there. Each as
the base, then as the head, with `base.summary` on the other side.

| Shows | By |
|---|---|
| a file that is no summary is refused, and named | status 1; the diagnostic starts with `error graph DIR/NAME: `; standard output is empty: six comparisons |
| the base is read first | `not-summary` as the base and `absent` as the head: the diagnostic starts with `error graph DIR/not-summary: ` |

**`usage`**: each has status 2 and a `usage` error.

| Command lines | Count |
|---|---|
| `affected` with each subset of `--config CONFIG`, `--base WS`, `--head WS`, `--base-summary base.summary`, `--head-summary base.summary`, in this order, but the two that are whole: the first three, and the last two | 30 |
| a comparison of `base.summary` with itself and `--product chain`, then one of `--base-summary`, `--head-summary` and `--product chain` a second time | 3 |
| a comparison in which one of the two paths is `base.summary`, relative | 2 |

**`transitive-convention`**: a store and the stand-in toolchain. The workspace of the
script: `convention-library`, of the product `convention`, whose module `shared.sexp`,
exported to the product, requires `options.sexp`, private, and gives its `settings`,
`{:cfgs []}`, as `shared-fields`; and `convention-user`, of the same product, with four
`rust-library`: `alpha` and `beta`, which merge `shared-fields`; `dependent`, which links
`alpha`; `unrelated`. Three versions, in order, each kept as a copy `ws-VERSION`: `base`;
`field`, in which `options.sexp` has `:cfgs ["changed"]`; `comment`, in which it gains a
comment line.

| For each version | Shows |
|---|---|
| `evaluate`; `summarize --declarations` of that bundle; `summarize` of the workspace | status 0, three times; the two summaries have the same bytes |
| for `field` and `comment`, against the version before: `changed`, `declared`, `closure` | `field`: changed and declared `convention-user:alpha` and `:beta`; the closure adds `:dependent`. `comment`: nothing: **a module that a module requires reaches the fields of who uses the first** |
| `affected` on the two workspaces, and the comparison of the two summaries | status 0, twice; each report is `affected ` and the labels of that closure, and nothing else |
| a build `--product convention` | status 0; the `executed` lines are, sorted: the `compile` of the four targets for `base`; of `alpha`, `beta` and `dependent` for `field`; none for `comment`: **what is affected is what runs** |

And, after the three: the bundles of `field` and of `comment` have the same bytes, and so
have their summaries. The bundle of `field` has other bytes than that of `base`, by the same
comparison.

### `artifacts`

**Copies**: `with-store` and `build-testkit`, whose `witness` `distribution` builds in
`repo/`; `pinned`, for its compiler.

Three tests. A report is read by `report` of the support; a row gives its lines.

**`distribution`**: [`pinned-toolchains`](#what-the-group-adds-1) with `ocaml`; the
workspace is `repo/`. `W` is `build-testkit:witness`, a relocatable binary of one source
that links nothing of the workspace; the consumer is `--consumer build-engine`,
a project of the same product that the copy holds. That a systemtest project may ask for an
artifact of the visibility `:product` is shown by each scenario of `test.sexp` that names one:
[`witness-starts`](../README.md#witness-starts) is given this same `W`.

| Step | Does | Shows |
|---|---|---|
| `first` | `artifacts` of `W` | status 0; `W link` executed; no line of standard output starts with `output `; the inspector reads the report |
| `second` | the same, to another report | status 0; no request; the two reports have the same bytes |
| `restored` | a build of `W` | status 0; no request; its `hit` lines have the labels, the actions and the keys of the `executed` lines of `first`: asking for artifacts changes no key |
| `control` | a copy of the first report whose last byte is changed | `same-bytes?` says no of the two |
| `lines` | The references of the five files that the build restored, by `reference` | the report is: `consumer "build-engine"`; `targets 1`; `target "build-testkit:witness" producer "ocaml" "x86_64-unknown-linux-gnu"`; `artifacts 5`; then, each with its `requirements` line, the artifacts of the table, in this order, each with the reference of its restored file |

| Artifact | Kind | Role | Executable | Requirements |
|---|---|---|---|---|
| `ld-linux-x86-64.so.2` | `opaque "ocaml" "distribution-runtime"` | its name | 1 | none |
| `libc.so.6`, `libm.so.6` | the same | its name | 0 | none |
| `witness` | `executable` | `witness` | 1 | five: `beside` each of `ld-linux-x86-64.so.2`, `libc.so.6`, `libm.so.6`, `witness-real`, then `capability "posix-shell" "/bin/sh"` |
| `witness-real` | `opaque "ocaml" "distribution-elf"` | `witness` | 0 | none |

No artifact has an ABI. **The script asked for `build-cli:hlab-build`**, which is every
library of the engine and the store's archive, minutes of compilation for the same five
kinds: the witness is the rule and the distribution, on one file.

**`consumer`**: an empty workspace with the four projects of the script, and a store; no
toolchain is used. `artifact-owner`, in `system/`, of the product `sample`, has four
targets of the rule `files`, each of the kind `:c-header` and the role `headers`: `zeta`,
public, of `headers/z.h` and `headers/a "é.h`; `alpha`, public, of the second; `sibling`,
exported to its product, of the first; `private`, of the first. `artifact-reader`, in
`system/`, is of the product `sample`; `other-reader`, in `system/`, of `reader-system`;
`lower-reader`, in `foundation/`, of `reader`. The two headers are `Z` and `A`, each with a
line feed. `R` is `DIR/TAG.report` of a command.

| Step | Does | Shows |
|---|---|---|
| `sorted` | `artifacts --consumer artifact-reader` of `artifact-owner:zeta`, `:sibling`, `:alpha` and `:zeta` again | status 0; no request; **the report has three targets, `alpha`, `sibling`, `zeta`, each `producer none`**, with one artifact, one, and two: `"a \"\xc3\xa9.h"` and `"z.h"`, in this order where both are, each `kind opaque "c" "header" role "headers" abi "c" executable 0`, with the reference of its source and `requirements 0`; the test tool reads each of the two references in the store |
| `emit-paths` | the twelve commands of the table below, each with a scratch and a trace of its own, `DIR/PROBLEM.scratch` and `DIR/traces/PROBLEM.trace`, for `artifact-owner:alpha`; the store and the index are [kept](#what-the-group-adds) before them | each: status 2; the diagnostic is `error usage ` and the text; neither its scratch nor its trace is there. After the twelve: `DIR/index-that-does-not-exist`, `DIR/store-that-does-not-exist`, `DIR/outer` and `WS/report` are absent; `DIR/occupied` has its bytes; the store and the index are the same trees |
| `refused` | the seven commands of the second table | each: status 1; `R` is absent; no request; the diagnostic is `error graph ` and the text |
| `command-line` | The command for `artifact-owner:alpha` without each of `--config`, `--workspace`, `--store`, `--index`, `--scratch`, `--trace`, `--consumer`, `--emit`, then without label; then with `--consumer Bad` | each: status 2; `R` is absent; no request; a `usage` error. Without label the diagnostic is `error usage expected a target label`; with `Bad`, `error usage invalid consumer name` |
| `aliases` | `DIR/scratch-alias` and `DIR/traces-alias` are links to `DIR/scratch` and to `DIR/traces`. Four commands, whose `--emit` is `DIR/scratch/report`; the file of their own trace; `DIR/scratch-alias/report`; `DIR/traces-alias/NAME.trace`, their trace by the link | each: status 2; nothing at `--emit`; no trace. The first: `error usage --scratch DIR/scratch overlaps --emit DIR/scratch/report`; the second: `error usage --emit EMIT is the file of --trace`; the two others: a `usage` error |
| `graph-first` | A project `graph-fault`, in `foundation/`, whose one target, a `rust-binary`, links `"absent:target"`. `artifacts --consumer absent` of `artifact-owner:alpha` | status 1; `R` is absent; no request; `error graph graph-fault:broken: unknown project absent in absent:target`: **the graph of the whole workspace is resolved before the consumer is looked at**. **A cycle is of the graph too**: with `graph-fault` gone and a project `cycle-fault` in its place, whose two `rust-library`, `one` and `two`, link each other, the same command has status 1, no report, no request, and `error graph cycle in target graph`, not the unknown consumer |

`emit-paths`, `S` and `I` being `DIR/store` and `DIR/index`, which `sorted` left;
`DIR/index-link` and `DIR/store-link` are links to them, `DIR/occupied` is `kept` and a
line feed, and `DIR/occupied-link` a link to it:

| Problem | `--emit`, and what else differs | Text |
|---|---|---|
| `absent-index` | `X/format`, `--index X`, `X` being `DIR/index-that-does-not-exist` | `--emit X/format overlaps --index X` |
| `present-index` | `I/format` | `--emit I/format overlaps --index I` |
| `store` | `S/new-report` | `--emit S/new-report overlaps --store S` |
| `index-alias` | `DIR/index-link/aliased-report` | `--emit I/aliased-report overlaps --index I` |
| `store-before-index` | `S/conflicting-report`, `--index S` | `--emit S/conflicting-report overlaps --store S` |
| `trace-before-store` | `S/trace-report`, which is `--trace` too | `--emit S/trace-report is the file of --trace` |
| `absent-store` | `Y/new-report`, `--store Y`, `Y` being `DIR/store-that-does-not-exist` | `--emit Y/new-report overlaps --store Y` |
| `store-alias` | `S/report-behind-alias`, `--store DIR/store-link` | `--emit S/report-behind-alias overlaps --store S` |
| `contains-absent-index` | `DIR/outer`, `--index DIR/outer/index` | `--emit DIR/outer overlaps --index DIR/outer/index` |
| `workspace` | `WS/report` | `WS/report must lie outside the workspace` |
| `existing-file` | `DIR/occupied` | `DIR/occupied already exists` |
| `existing-symlink` | `DIR/occupied-link` | `DIR/occupied already exists` |

`refused`:

| Consumer | Labels | Text |
|---|---|---|
| `absent` | `artifact-owner:alpha` | `unknown consumer project absent` |
| `artifact-reader` | `absent:alpha` | `consumer artifact-reader: unknown project absent in absent:alpha` |
| `artifact-reader` | `artifact-owner:absent` | `consumer artifact-reader: unknown target artifact-owner:absent` |
| `artifact-reader` | `artifact-owner:private` | `consumer artifact-reader: dependency artifact-owner:private is not exported` |
| `other-reader` | `artifact-owner:sibling` | `consumer other-reader: dependency artifact-owner:sibling has product visibility (sample, not reader-system)` |
| `lower-reader` | `artifact-owner:alpha` | `consumer lower-reader: dependency artifact-owner:alpha is in a higher layer (system/artifact-owner)` |
| `artifact-reader` | `artifact-owner:private`, `absent:alpha` | `consumer artifact-reader: unknown project absent in absent:alpha`: the labels are checked in bytewise order |

- **"No request"**, for a command that is refused: its trace is not there, or has no
  `request` line. The script made the file before the command; the test does not.
- The steps of `consumer` are one test: each needs the workspace, and `emit-paths` the
  index that `sorted` left. A step that fails says its row.

**`action-failure`**: an empty workspace, a store and the stand-in toolchain; a project
`broken`, in `system/`, whose `rust-binary`, `bad`, has `compile_error!("intentional
failure");` in its source. `artifacts --consumer broken` of `broken:bad`: status 1; one
request; `R` is absent.

### `data-files`

**Copies**: `with-store`, for the two exports that `repository` asks for, of `sexp-lang` and
`build-engine`, and `build-cli`, the consumer that it asks as. No catalog: a target of files
needs none.

No compiler. Two tests.

**`payload`**: an empty workspace and a store. A project `payload`, in `foundation/`, has
one target, `fixture`, of the rule `files`, of the kind `:data` and the role `fixtures`,
with the sources `["a/z" "b/B.h"]`. `a/z` is `unchanged` and a line feed; `b/B.h` is the
four bytes `41 00 ff 0a`, with the mode `700`.

| Step | Does | Shows |
|---|---|---|
| `cold`, `warm`, and `edited`, after `b/B.h` became `42 00 ff 0a` | a build of `payload:fixture` | status 0; no request; `OUT/payload/fixture` holds two entries, `B.h` and `z`, regular files; each has the bytes of its source; **neither has an execute bit**, by `modes`: data is restored by its base name, and is not a program whatever its source's mode |
| `cold` and `edited`, after the build | `artifacts --consumer payload` of `payload:fixture` | status 0; no request; the report is `consumer "payload"`, `targets 1`, `target "payload:fixture" producer none`, `artifacts 2`, then `B.h` and `z`, each `kind opaque "files" "data" role "fixtures" abi absent executable 0`, the reference of its source as it is then, and `requirements 0` |
| `one-reference` | the two reports | the line of `z` is the same in both; that of `B.h` differs by its reference alone |
| `control` | | `same-bytes?` says no of the two sources, `a/z` and `b/B.h` |
| `identity` | `summarize` | status 0; the identity of `payload:fixture` is `files 2` |

**`repository`**: the workspace is `repo/`, with a configuration of `:namespaces
:workspace` and a store of the case. `artifacts --consumer build-cli` of
`sexp-lang:library-modules` and `build-engine:vocabulary-modules`.

| Shows | By |
|---|---|
| the two exports are visible to `build-cli` | status 0 |
| **each target exports the modules of its project, all of them and nothing else** | for `build-engine` and `repo/system/build-engine/modules`, then for `sexp-lang` and `repo/foundation/sexp-lang/modules`: the regular files below the directory whose name ends with `.sexp`, by `list`, are one at least; the artifacts of the target are one for each, by its base name, in bytewise order, each `kind opaque "files" "data" role "modules" abi absent executable 0` with the reference of that file and `requirements 0`. The report has `consumer "build-cli"` and the two targets, `producer none`, in that order |

The build files name their modules one by one; the test lists the directories: a module
that a build file forgets fails it.


## Group 6: OCaml, with the pinned compiler as the oracle

The three cases of the OCaml backend. Each has the pinned toolchains, by
[`pinned-fixture`](#what-the-group-adds-2) or [`pinned-toolchains`](#what-the-group-adds-1),
and every build is [held to its count](#what-every-build-is-held-to) by [the count at
`env`](#the-count-at-env): **a number of requests in a row is also the number of starts of
a compiler**, a test's run apart. `L` is `ocaml-witness:library` and `PEER`
`ocaml-witness:peer`.

### What the group adds

`build.cases` gains, by its owner:

| Definition | Gives, or does |
|---|---|
| `(reproduce-in e case mounts program arguments)` | An independent step in the layout of an action: `scratch/action` of the case is removed and made again with `work/` and `out/`; each of `mounts`, `[FROM TO]`, is copied, `TO` being a path below `scratch/action`; `program` is run **in `scratch/action`**, with `arguments`, the environment of an action and no input. It gives the result. |
| `(ocaml-witness e name)` | A new case with [the witness](#what-the-group-adds-3) of `ocaml-discovery`, `pinned-fixture` with `rust` and `ocaml`, and a store: the case, with `:project`, the directory `P`. |
| `(executed-of built label)` | The action names of the `executed` lines of that label, in the order of the report. |
| `(requests-of-kind built kind)` | How many `request` lines of the trace of a build end with that kind, as `ocaml-depend`. |
| `(reference-of built label output)` | The reference of the `output` line of that label and that name, or `nil`. |

- The compiler of an oracle is `RUN/ocaml/run.sh`, the launcher of the toolchain, started
  by the test. Its C compiler and its archiver are the same file with `--hlab-cc` and
  `--hlab-ar` first: what the catalog declares, and no path of the pinned C library
  written a second time in a test.
- **The witness of `ocaml-discovery` and `ocaml-compilation`**: the fixture
  `ocaml-discovery`, whose project `ocaml-witness` gets as its build file
  `repo/system/build-engine/tests/fixtures/ocaml-discovery.sexp.in`: `peer`, a library of
  `peer.ml`, and `library`, of `a.mli`, `a.ml`, `b.ml`, `c.ml` and `internal/types.ml`,
  which links `peer` and declares `unix`. `P` is the directory of the project.

### `ocaml-discovery`

**Copies**: `vocabulary`, for its fixture workspaces, `build-engine` having also the
template of its build file; the fixture `ocaml-discovery`; `pinned`, which the support
copies into that workspace.

`pinned-fixture` with `rust` and `ocaml`. Three tests.

**`sources`**: the sources of `peer` are `(glob "peer.ml")`, no list. A build of `L`: status
1; no request.

**`reports`**:

| Step | Does | Shows |
|---|---|---|
| `oracle` | `P` is copied to `DIR/oracle/work`. In `DIR/oracle`, the pinned compiler with `-depend -modules work/a.ml work/a.mli work/b.ml work/c.ml work/internal/types.ml`; its standard output is the oracle report | **the oracle is what the test holds**: five records, `work/FILE:` and names, whose names, sorted, are `Types` for `a.ml` and for `a.mli`; `A`, `Peer` for `b.ml`; `B`, `List`, `Unix` for `c.ml`; none for `internal/types.ml` |
| `pending` | `plan` of `L` | status 0; no launch; the line `pending L discover`, and an `action` line for `L discover` |
| `cold` | a build of `L` | status 0; two requests of the kind `ocaml-depend`; the key executed for `L discover` is the key of the plan; the entry of that key, by `inspector index-entry`, has one output, `modules.dep`, plain, whose object has **the bytes of the oracle report**; `OUT/ocaml-witness/library/modules.dep` is absent: the report is internal |
| `warm` | a build | status 0; no request; `L discover` hit under the same key |
| `control` | a copy of the oracle report whose last byte is changed, given to the comparison of `cold` | the bytes differ |
| `assumed` | `plan` of `L` with `--store` and `--assume-report L discover REF --assume-report PEER discover PEER-REF`, the references of the two entries | status 0; an `action` line for `PEER ml-peer`; the line `pending L ml-b`; no launch |
| `undeclared-unix` | `library` declares no `:stdlib-libraries`; the same plan; the build file is put back | status 1; the line `error discovery L discover/modules.dep: c.ml: OCaml module Unix requires "unix" in #:stdlib-libraries`; no launch |
| `body` | `let x = 1` becomes `let x = 17` in `a.ml`; a build | status 0; one request of the kind `ocaml-depend`; `L discover` executed under another key, **whose entry has the same reference**: a body that names no other module gives the same report |
| `malformed` | The oracle report without its record of `work/c.ml` is put in the store with `cas-test-tool put-blob`. The entry of the key of `body` is written again by hand, with `write-bytes`, from [the format](../../build-engine/docs/formats.md#index-entry): that key, one output `modules.dep`, plain, the reference of the new blob, and the checksum that the test tool gives the bytes before it, which are written to a file whose `reference` the support takes: a command is given no bytes on its input. A build | `inspector index-entry` reads the entry, with that key and that reference: the entry is valid; status 1; no request; the line `error discovery L discover/modules.dep: malformed OCaml report: missing record for c.ml`; nothing under its output: **a hit does not excuse a report from being checked** |
| `oversized` | the plan of `assumed`, the reference of `L` having the size 18446744073709551615 | status 1; the line `error discovery L discover/modules.dep: report exceeds 1 MiB`; `oversized.actions` is absent: a size is refused before a report is read |

**`refused`**, on a case of its own:

| Step | Does | Shows |
|---|---|---|
| `unknown` | `c.ml` gains `let invalid = Unknown_module.x`; a build of `L` | status 1; the line `error discovery L discover/modules.dep: c.ml: unknown OCaml module Unknown_module` |
| `cycle` | `c.ml` is put back; `b.ml` gains `let cycle () = C.use ()`; a build | status 1; the line `error discovery L discover/modules.dep: OCaml module dependency cycle: b.ml -> c.ml -> b.ml` |
| `collision` | `internal/A.ml` is a copy of `a.ml`, and a source of `library`, after `a.ml`; a build | status 1; no request; the line `error graph L: OCaml module A is defined by both a and internal/A` |

### `ocaml-compilation`

**Copies**: `vocabulary`, for its fixture workspaces, `build-engine` having also the
template of its build file; the fixture `ocaml-discovery`; `pinned`, which the support
copies into that workspace.

`pinned-fixture` with `rust` and `ocaml`. Two tests.

**`witness`**. The independent compilations are `reproduce-in`, with the source at
`work/SOURCE`, the mounts of the table, taken from `DIR/oracle/artifacts`, and the pinned
compiler; after each, the `.cmi`, `.cmx` and `.o` of `out/` go to `DIR/oracle/artifacts`.

| Source | Mounts, each from the artifact of that name | Arguments |
|---|---|---|
| `peer.ml` | | `-c -S -o out/peer.cmx work/peer.ml` |
| `internal/types.ml` | | `-c -S -o out/types.cmx work/internal/types.ml` |
| `a.mli` | `work/_outputs/Types/types.cmi` | `-c -I work/_outputs/Types -o out/a.cmi work/a.mli` |
| `a.ml` | `work/a.cmi`, `work/_outputs/Types/types.cmi`, `work/_outputs/Types/types.cmx` | `-c -S -intf-suffix .cmi -I work -I work/_outputs/Types -o out/a.cmx work/a.ml` |
| `b.ml` | `work/_outputs/A/a.cmi`, `…/A/a.cmx`, `…/Peer/peer.cmi`, `…/Peer/peer.cmx`, `…/Types/types.cmi` | `-c -S -I work/_outputs/A -I work/_outputs/Peer -I work/_outputs/Types -o out/b.cmx work/b.ml` |
| `c.ml` | `work/_outputs/A/a.cmi`, `…/B/b.cmi`, `…/B/b.cmx`, `…/Peer/peer.cmi`, `…/Types/types.cmi` | `-c -S -I +unix -I work/_outputs/A -I work/_outputs/B -I work/_outputs/Peer -I work/_outputs/Types -o out/c.cmx work/c.ml` |

| Step | Does | Shows |
|---|---|---|
| `cold` | build `cold` of `L` and `PEER` | status 0; ten requests: two scans, six compilations, two archives; the `executed` lines of `L` are, in order, `discover`, `ml-types`, `mli-a`, `ml-a`, `ml-b`, `ml-c`, `archive`: what a unit needs is compiled before it |
| `oracle` | the six compilations | for each of `peer`, `types`, `a`, `b`, `c`, and each of `.cmi`, `.cmx`, `.o`: **the file of the build has the bytes of the independent one**, under `OUT/ocaml-witness/peer/` for `peer` and `…/library/` for the others; `OUT/ocaml-witness/library/a.s` is absent |
| `control` | a copy of `a.cmx` of the build whose last byte is changed, given to that comparison; and the search of the phrase of `incompatible` in the standard error of `cold` | the bytes differ; the phrase is not found |
| `warm` | the build | status 0; no request |
| `folded` | `(1+0)` becomes `(2-1)` in `a.ml`; a build of `L`, as every build below | status 0; `L` executed `discover`, `ml-a`; two requests; `mli-a` hit; `ml-a` has another key than in `cold`; the references of `a.cmx` and of `a.o` are those of `cold`: **what is reused downstream follows the bytes that the compiler wrote, not the source** |
| `inline` | `(2-1)` becomes `(2+1)` | status 0; `L` executed `discover`, `ml-a`, `ml-b`, `ml-c`, `archive`; five requests; `mli-a` hit; the references of `a.cmx`, `a.o` and `b.o` are others than in `folded`; that of `a.cmi` is the same |
| `interface` | `a.mli` gains `val marker : int` | status 0; `L` executed `discover`, `mli-a`, `ml-a`, `ml-b`, `ml-c`, `archive`; six requests; the reference of `a.cmi` is another; `ml-types` hit |
| `comment` | `a.mli` gains a blank line and a comment | status 0; `L` executed `discover`, `mli-a`; two requests; the reference of `a.cmi` is that of `interface` |
| `opaque`, `opaque-body` | `library` has `:flags ["-opaque"]`; a build. Then `(2+1)` becomes `(2+2)`; a build | status 0, twice; the second: `L` executed `discover`, `ml-a`, `archive`; three requests; the reference of `a.o` is another than in `opaque`: an opaque unit is no input of who uses it |
| `external-native` | `let x = 2` becomes `let x = 3` in `peer.ml` | status 0; `L` executed `ml-b`, `archive`; five requests: **a unit that is opaque still reads the `.cmx` of a library that it links** |
| `external-opaque`, `external-opaque-body` | `peer` has `:flags ["-opaque"]`; a build. Then `let x = 3` becomes `let x = 4`; a build | status 0, twice; the second: `L` executed nothing; three requests |
| `incompatible` | `let marker = 7` becomes `let marker = false` in `a.ml` | status 1; **a line of the compiler** holds `does not match the interface "work/a.cmi"`: the engine writes what the compiler said in one line of its own, each line feed as `\n`, and the test cuts that line there before it looks: the interface that was compiled apart is the one enforced; nothing under its output |

**`native-cycle`**, on a case of its own: `library` alone, of `b.ml`, `b.mli`, `c.ml` and
`c.mli`, links nothing and declares no library; each interface is `val x : unit -> int`;
`b.ml` is `let x () = C.x ()` and `c.ml` is `let x () = B.x ()`. A build of `L`: status 1;
the line `error discovery L discover/modules.dep: OCaml module dependency cycle: b.ml ->
c.ml -> b.ml`; `L` executed `discover` and nothing else: **interfaces do not hide a cycle of
implementations**, which is found before any compilation.

### `ocaml-native`

**Copies**: `with-store`: `repo/` is the workspace, and the witness links the store; the
fixture `ocaml-native`; `pinned`, for the compilers.

The workspace is `repo/`, with one project more: the fixture `ocaml-native`, overlaid by
the test, which renames the one `build.sexp.in` of `repo/system/ocaml-witness`: `add-fixture`
would rename those of the fixtures that the copy holds. `pinned-toolchains` with `rust`
and `ocaml`: the stub is compiled by the OCaml toolchain. `APP` is `ocaml-witness:program`, `TEST` `ocaml-witness:test`, `BRIDGE`
`ocaml-witness:bridge`; `H` is `repo/foundation/content-addressed-store/include/hlab-cas.h`;
`U` is `OUT/ocaml-witness` of the build `cold`, and `C` `OUT/content-addressed-store` of it.
Two tests.

**It builds one target of the repository with a pinned compiler:
`content-addressed-store:archive`**, by Rust, which the fixture links: the C interface of
the store is what the case is about. Its deadline is its own, 300,000 ms: that archive
alone took some thirty seconds in [`store-layout`](#store-layout), and the test then makes
nine OCaml actions, two links, four independent links and seven builds more.

**`native`**:

| Step | Does | Shows |
|---|---|---|
| `cold` | a build of `APP`, `TEST`, `ocaml-witness:support`, `:clock`, `BRIDGE`, `content-addressed-store:header` and `:archive` | status 0; two requests of the kind `ocaml-link`, one for each executable; three of the kind `ocaml-archive`; `BRIDGE ml-bridge` executed: the interface of `Types`, which `clock` forwards, lets `bridge` compile |
| `archives` | The oracles below | for each of `support`, `clock`, `bridge`: `U/NAME/NAME.cmxa` and `U/NAME/NAME.a` have the bytes of the independent ones; `U/bridge/c-stub-stub.o` is absent |
| `program` | The link oracle for `program` | `U/program/witness` has the bytes of the independent link; it prints `ABI 5 (header 5); clock 42` |
| `test` | The link oracle for `witness_test`. The entry of the `link` key of `TEST`, by `inspector index-entry`. The independent executable is run in a directory that holds `expected.txt` alone, in the environment of an action | the entry has one output, `test`, executable, whose object has the bytes of the independent link; `U/test/stdout` and `U/test/stderr` are those of the independent run; `U/test/test` is absent |
| `control` | a copy of `U/program/witness` whose last byte is changed, given to the comparison; and the search of each of the three phrases of `order`, `undeclared-header` and `inherited-name` in the standard error of the two other steps | the bytes differ; no phrase is found where it is not expected |
| `warm` | a build of `APP` and `TEST` | no request |
| `restorable` | `:executable :internal` becomes `:restorable`; a build of `TEST` | status 0; no request: **what a target exports is no part of a key**; `OUT/ocaml-witness/test/test` has the bytes of the independent link and is executable; `stdout` and `stderr` are restored with the same bytes |
| `test-input` | `expected.txt` becomes `05`; a build of `TEST` | status 0; `TEST link` hit; one request, the run: no launch |
| `header-comment` | `H` gains a comment; a build of `APP` and `BRIDGE` | status 0; one request, the stub; `BRIDGE archive` and `APP link` hit: an object that does not change stops the change |
| `header-byte` | `HLAB_CAS_ABI_VERSION 5u` becomes `6u` in `H`; the build | status 0; three requests; `BRIDGE stub-0`, `BRIDGE archive` and `APP link` executed; the program prints `ABI 5 (header 6); clock 42`: the archive of the store did not change, the header did |
| `order` | The links of the two executables start with `[clock support bridge`; a build of `APP` | status 1; one request; `APP link` failed under a key that is not the one that `header-byte` executed: **the order of the archives is part of the key**; standard error holds `"Types" referenced from "Clock"` |
| `undeclared-header` | `bridge` links `[clock]`; a build of `BRIDGE`; the build file is put back | status 1; standard error holds `'hlab-cas.h' file not found`: **a header that is not linked is not found**, though the workspace holds it |
| `inherited-name` | `bridge.ml` gains `let undeclared = Types.answer`; a build of `BRIDGE` | status 1; standard error holds `bridge.ml: unknown OCaml module Types`: an interface that is forwarded serves signatures, and is no name of the source |

The oracles, each `reproduce-in`; a mount `U/…` or `C/…` is a file that the build
restored, and one without a directory is of `DIR/oracle`, where each oracle leaves what it
made:

| Oracle | Mounts | Program and arguments |
|---|---|---|
| the stub | `stub.c` of the project at `work/stub.c`; `C/header/hlab-cas.h` at `work/_outputs/content_addressed_store/hlab-cas.h` | `RUN/ocaml/run.sh --hlab-cc -c -O2 -g0 -Wall -Wextra -Werror -I work/_outputs/content_addressed_store -o out/c-stub-stub.o work/stub.c` |
| an archive, for `support` and `types`, `clock` and `clock`, `bridge` and `bridge`, `ROLE` being `Types`, `Clock`, `Bridge` | `U/NAME/STEM.cmx` and `.o` at `work/_units/ROLE/` | `RUN/ocaml/run.sh -a -o out/NAME.cmxa work/_units/ROLE/STEM.cmx` |
| for `bridge`, after it and without remaking the directory | `c-stub-stub.o` at `work/_stubs/` | `RUN/ocaml/run.sh --hlab-ar r out/bridge.a work/_stubs/c-stub-stub.o` |
| the unit of a link, `STEM` being `program` or `witness_test` | `STEM.ml` of the project at `work/`; `U/bridge/bridge.cmi` and `.cmx` at `work/_outputs/Bridge/`; `U/clock/clock.cmi` at `work/_outputs/Clock/`; `U/support/types.cmi` at `work/_outputs/Types/` | `RUN/ocaml/run.sh -c -S -I work/_outputs/Bridge -I work/_outputs/Clock -I work/_outputs/Types -o out/STEM.cmx work/STEM.ml` |
| the link, `ROLE` being `Program` or `Witness_test`, `EXE` `witness` or `test` | the `.cmxa` and the `.a` of the three archive oracles at `work/_outputs/NAME/`; `C/archive/libcontent_addressed_store.a` at `work/_outputs/content_addressed_store/`; `STEM.cmx` and `.o` of the unit oracle at `work/_units/ROLE/` | `RUN/ocaml/run.sh -ccopt -s -o out/EXE -I +unix unix.cmxa work/_outputs/support/support.cmxa work/_outputs/clock/clock.cmxa work/_outputs/bridge/bridge.cmxa work/_outputs/content_addressed_store/libcontent_addressed_store.a work/_units/ROLE/STEM.cmx -cclib -lunwind -cclib -lutil -cclib -lrt -cclib -pthread -cclib -lm -cclib -ldl`, and for `test`, last, `-ccopt -Wl,--wrap=hlab_cas_abi_version` |

**`wrap-symbols`**, on a case of its own, with a new store: the field `:wrap-symbols` of
`test` is taken out; is `["symbol" "symbol"]`; is `["symbol,--other-option" "symbol;exit"]`.
Each build of `TEST`: status 1; an `evaluation-invalid` error; no request.

**Not carried**: the script printed the time of the cold build, which is a measure and no
check. Its three checks under `HLAB_ACCEPTANCE_STRACE` were made only when that variable named a
`strace`: they are not carried, by the owner's decision of 2026-12-27.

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

**Copies**: `vocabulary`: `build-engine` holds the vectors, and the vector workspace names
the five.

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

- **The assertions of `encoder` and of `decoded` are equalities**, with the table and with
  the reason of each refusal, whole: they are no judges, and [have no
  control](#three-rules).
- **The two rows of `plan` after the first follow from it**: every row of the table is
  compared with its bytes, and the table has those equalities. They say what the table
  means; under a mistake the first row fails before them.
- **Not carried**: the byte offset that the Perl decoder gave before a reason, `FILE: offset
  N`, which the script required. The inspector [states
  none](../../build-testkit/README.md#an-action-and-the-known-answer-table): a reason is what
  a test compares, and an offset was a help to whoever read a failure.

### `boundary-real`

**Copies**: `with-store`: `repo/` is the workspace; it builds two tests of `build-engine`,
which link the store and the language, and gives them the vectors and the repository inputs
of that project; the fixture `ocaml-discovery`, for the reports; `pinned`, for the
compilers.

`pinned-toolchains` with `rust` and `ocaml`; the workspace is `repo/`. One test.

| Step | Does | Shows |
|---|---|---|
| `built` | a build of `build-engine:boundary` and `build-engine:host` | status 0 |
| `host-repository` | Runs `OUT/build-engine/host/test --repository ROOT/repo` | status 0: the snapshots that the engine's test holds are those of the workspace as it is |
| `reports` | Copies the fixture `ocaml-discovery/system/ocaml-witness` to `W/work`. Runs the pinned OCaml compiler, `-depend -modules work/a.ml work/a.mli work/b.ml work/c.ml work/internal/types.ml`, in `W`, and keeps its standard output; then again with `let x = 17` for `let x = 1` in `work/a.ml` | two reports of the compiler itself |
| `boundary` | The vector workspace in `W`, and a new store `W/store`. Runs `OUT/build-engine/boundary/test W RUN/rust/run.sh PATH V/expected.tsv repo/system/build-engine/tests/fixtures/ocaml-discovery.sexp.in` and the two reports, with an empty environment | status 0: the engine's boundary test passes with the real compilers behind its backends |
| `control` | The boundary test again, in a new `W`, with the second report without its line of `work/internal/types.ml`; then a line added to the snapshot of `string.sexp` in the workspace, and `host-repository` again | a status other than 0, and the standard error has `malformed OCaml report: missing record for internal/types.ml`; status 1, and the standard output has the `FAIL` line of the check of the snapshots and `string.sexp`, and ends with ` checks, 1 failures` |

### `hidden-runs`

**The engine that the workspace builds evaluates and plans where no toolchain is seen.** It
is a relocatable program: it starts with its own loader and its own C runtime, and needs
nothing of a toolchain root to read a workspace and to plan it. The scenario shows it where
the roots are hidden, with a plan held to the known answer.

**It is `:asked :by-name`**, and asked with a test configuration of its own: its verdict
depends on what the configuration hides, which no key holds. That configuration is the
host's with one line `hidden-path ROOT` more for each distinct toolchain root that the build
configuration names ([the host](../../test-cli/docs/host.md#the-three-configurations)); an
environment then has an empty directory where each root was
([`process.md`](../../test-backend-process/docs/process.md#hidden-paths)). **Asked with the
host's own configuration it fails at its first row**, whose words say what to do. A request
without a label does not ask for it, and prints its label.

**Copies**: the projects `sexp-lang`, `build-engine`, `build-rules-c`, `build-rules-ocaml` and
`build-rules-rust`, for the vector workspace and for `V`, which `build-engine` holds.

The environment `case`; [the vector workspace](#group-e-the-engines-own-formats-and-its-tests-on-the-real-toolchains),
`W`, whose toolchain is a fixture that nothing starts. One test. **It starts three programs
and no other: the engine, the box and the inspector, each a relocatable distribution.** The
store's test tool is linked with the C library of the hidden root, and does not start there.

| Step | Does | Shows |
|---|---|---|
| `hidden` | `list ROOT/.`, which follows a root that is named by a link, for each distinct root that a line `toolchain-root` of `host-config` names | `ROOT` is a directory, and the list has no line below it: **nothing of a toolchain is seen**. A root that is not a directory, or at which nothing is, fails the row in other words, `the toolchain root ROOT is not a directory: the build configuration names no root that could be hidden`. Where a root is seen the row fails, `the toolchain root ROOT is seen: ask with a configuration that hides it`, and nothing after it is looked at |
| `evaluated` | `evaluate --emit W/hidden.bundle` | status 0; a bundle that is not empty |
| `planned` | `plan --scratch /homelab-action-vector-scratch --emit-actions W/hidden.actions vectors:lib` | status 0; the line `action vectors:lib compile KEY`, the key of the row `base`, `vectors:lib`, `compile` of `V/expected.tsv`; `hidden.actions/vectors/lib/compile.action` has the bytes of that row, which the test writes with `write-bytes`: **a plan without the toolchains is the known answer**, the one that [`vectors`](#vectors) holds the engine to where they are seen |
| `from-bundle` | the plan again, with `--declarations W/hidden.bundle`, to `W/bundle.actions` | status 0; the standard output of `planned`; the two directories of actions are the same tree |
| `control` | `same-bytes?` of the action and of the bundle | it says no |

- A mistake of the rule of a relocatable program, an engine linked with the loader of the
  toolchains, fails `evaluated`.
- **No row is of the engine of the seed**: no test judges what the seed made
  (HOMELAB-ADR-0011).
- That an evaluation opens no file of a toolchain where they are seen is
  [`evaluate-effects`](#evaluate-effects).
- **When toolchains are packages**, an environment has the toolchains that its scenario
  states, and this scenario is one whose environment has none: it is then asked with the
  workspace, and needs no configuration of its own.
- Its deadline is the 60,000 ms of a case that starts no compiler.

## `handoff`

**An engine builds the build system and what it is built from, the engine that this build
restores builds them again, and the two builds are the same; a third build on the second
store executes nothing; and seven edits each execute the actions, and affect the targets,
that they must.** It is what `bootstrap/tests/handoff-replay.sh` asserted of the engine once
it had one, on the build product, the store and the language. One scenario, of one test,
`handoff`: each part needs the stores of the part before, and a test starts from nothing.

**It is run again when the build system changes** (the owner, 2026-12-29): of the projects of
the repository, its copy holds those of the engine and no other. [What runs it
again](#what-runs-handoff-again) is listed whole below.

**It lives here, with the engine's cases, by the owner's decision of 2026-12-28, and he is
not sure that it is the right place**: the other was the bootstrap's test file. The place
may be looked at again, so this section stays written to move as it is: it names the
support by its definitions, and nothing of it depends on the sections around it.

### What it is given

The environment `case` of the engine's cases: the built engine, `built/hlab-build`; the
box; the inspector; the store's test tool; the copy of the workspace, `repo/`; the build
configuration of the request, `host-config`. The case is `pinned-toolchains` of `build.cases`
with `rust`, `c` and `ocaml`: the workspace is `repo/`, and the launches are counted by the
stand-in at `env`.

**Copies**: `build-system`; `pinned`; the fixture `handoff`.

| Project | Why it is in the copy |
|---|---|
| `build-cli`, `build-engine`, `build-rules-c`, `build-rules-ocaml`, `build-rules-rust` | the engine, its rules and its command: what the scenario builds twice and edits |
| `sexp-lang` | the language library, which the engine links and which every build file is written with |
| `content-addressed-store` | the store, whose binding and whose archive the engine links; five of the edits are in it or follow from it |
| `content-addressed-store-testkit` | two of the ten labels, and the row `whole-store`, which holds the ten to the product: four files |

- **`--product build` is the product as the copy holds it**: the five projects of the first
  row. `build-testkit`, the tools of the cases, and `build-systemtest`, which holds tests and
  fixtures alone, are not in the copy: no build file of the eight names a target of either,
  and no list of `F` does.
- <a id="what-runs-handoff-again"></a>**What runs it again** is a change of one of these, and of
  nothing else:
  - a file of one of the eight projects, or of its fixture, `handoff`;
  - the catalog or a pin;
  - the bytes of a tool that it is given: the engine that the request built, the box, the
    inspector, the store's test tool, the runner. A source of another project counts only when
    it changes those bytes;
  - the build configuration of the host, whose bytes it is given;
  - its own declaration, and the modules that it loads: `build.case.handoff` and what that
    requires, `build.cases` among them.
- **The unit is the project**: a document or a test of one of the eight runs it again too.

| Name | Is |
|---|---|
| `G1` | `built/hlab-build`: the engine that the request built |
| `G2` | `DIR/g1.out/build-cli/hlab-build/hlab-build`: the engine that the first build restores |
| `LABELS` | `--product build`, and ten labels: `content-addressed-store:archive`, `:caller`, `:canonical-table`, `:header`, `:lib`, `:test`, `:ocaml-binding`, `:ocaml-binding-test`, `content-addressed-store-testkit:ownership` and `content-addressed-store-testkit:tool`. The engine takes one `--product`: the store's product is asked by its targets |
| `S1`, `I1`; `S2`, `I2` | two stores and two indexes, `DIR/s1`, `DIR/i1`, `DIR/s2`, `DIR/i2`, each new when its build starts |
| `F` | `repo/system/build-systemtest/fixtures/handoff/`, the fixture `handoff`: the lists of the edits |

- **One scratch directory serves every build of the test**, that of the case: the path of
  the scratch is in every key, and what an action writes may hold it.
- **Every build is held to [what every build is held
  to](#what-every-build-is-held-to)**: its launches are its requests; what it reports as
  run is what it requested, in that order; no hit was requested; no compiler of the host
  ran; its trace is requests, each with its result; and, when it passes, it reports no
  `failed`, `skipped` or `rejected` line. **No row below says the last again**: the
  support asserts it once, of the three warm builds as of the others. The C sources that the OCaml launcher compiles are counted by their paths in
  an action: before the first build, `observe-arguments` of the support is given
  `work/ocaml/store_stubs.c`, `work/src/platform_stubs.c` and `work/tests/ownership.c`;
  `work/tests/caller.c` is counted already.
- **The support gains one definition**: `(build-by e case engine tag options labels
  timeout)`, which is `build` by the engine at the path `engine`, held and returning as
  `build` does. A build on another store, index or workspace is `build-by` with the case
  given other `:store`, `:index` or `:ws`.
- A build is given 600,000 ms: a cold build of the product took under two minutes in the
  replay, alone. **The deadline of the scenario is its own, 1,200,000 ms**: two such builds,
  three warm ones, seven edits of which one compiles the library of the engine again,
  sixteen comparisons of graphs. Its evaluations have a processor limit of 120,000 ms:
  three summaries of the copy are read by the test.
- **A report**, below, is the standard output of a build; its **actions** are the pairs of
  a label and an action of its `executed` and `hit` lines, sorted; its **executions** those
  of its `executed` lines, sorted.

### The generations

| Step | Does | Shows |
|---|---|---|
| `first` | `build-by` `G1`, of `LABELS`, on `S1` and `I1`, to `g1.out` | status 0; the report has one `executed` line at least and no `hit` line: **a new store is all executions**; `g1.out/content-addressed-store/test/stdout` has one line, and one only, that starts with `test result: ok. `: **a test of the repository was run**, which the count of the compilers does not say |
| `distribution` | `list` of `g1.out/build-cli/hlab-build` | five files and nothing else: `hlab-build`, `hlab-build-real`, `ld-linux-x86-64.so.2`, `libc.so.6`, `libm.so.6` |
| `seed` | `same-tree` of `g1.out/build-cli/hlab-build` and of `built` | `same`: **the engine that an engine built is, byte for byte, the engine that built it**. `built` is what the request built, by the engine that it was given |
| `second` | `build-by` `G2`, of `LABELS`, on `S2` and `I2`, to `g2.out` | `G2` is an executable file; status 0; all executions, as `first`; **the actions of its report are those of `first`** |
| `agree` | `same-tree` of `g1.out` and of `g2.out` | `same`; or one line and no other, `differ: content-addressed-store/test/stdout`, and then **the two files differ by a duration alone**: each has one line, and one only, that starts with `test result: ok. ` and ends with `; finished in `, digits, a dot, digits and `s`, and with what follows `finished in ` taken out of that line the two texts are equal |
| `control` | `same-tree` of `g1.out/build-cli` and of `g1.out/build-engine`; the comparison of `agree`, given the `stdout` of the store's test and a copy of it in which one name of a test is another | it does not print `same`; the comparison names the line of the test: **neither judge takes what differs** |

- The keys of the two reports are not compared: nothing of the replay held them, and an
  output that is not restored is seen through `agree` alone.
- `agree` compares what `same-tree` compares: names, kinds, bytes, the owner-execute bit of
  each file. The replay looked at that bit file by file.

### The warm store

Before `warm`, `S2/objects`, `S2/tmp` and every directory below them lose their write bits,
by `mode`; after `whole-store` the modes are put back. **A build that would publish an
object, one that is there included, fails on such a store**: the replay read the links
into the store in a trace.

| Step | Does | Shows |
|---|---|---|
| `warm` | `build-by` `G2`, of `LABELS`, on `S2` and `I2`, to `warm.out` | status 0; no request; no `executed` line; each `hit` line has the label, the action and the key of an `executed` line of `second`, and they are as many; `same-tree` of `g2.out` and of `warm.out` prints `same`, with no allowance: **what is restored from a store is what was stored** |
| `no-export` | the same without `content-addressed-store:header`, to `no-export.out` | status 0; no request; the actions of its report are those of `warm`: a source that is exported is no action, and asking for it publishes nothing |
| `whole-store` | `build-by` `G2`, of `--product content-addressed-store` alone, to `store.out` | status 0; no request; `same-tree` of `g2.out/content-addressed-store` and of `store.out/content-addressed-store` prints `same`, and so for `content-addressed-store-testkit`: **the ten labels are the whole product** |

- **The store without write bits and the rows say two things.** The store shows that
  nothing is published; "no request" and "no `executed` line" are what the build says of
  itself, in its trace and in its report, and the comparison of `whole-store` is of what
  is restored. A mistake that publishes fails on the store first, so none of the planted
  ones reached those assertions: they stay, and each is shown by its negation.
- That none of the three reports a `failed`, a `skipped` or a `rejected` line is rule 6 of
  what every build is held to. The replay asked it of each.

### The seven edits

Each edit has a workspace of its own, `DIR/EDIT/ws`, a copy of `repo/`, and an index of its
own, `DIR/EDIT/index`, a copy of `I2`; the store is `S2`, which every edit shares. `BASE`
is `DIR/base.summary`, the summary of `repo/` by `G2`, made once, status 0.

**What every edit shows**, in this order, each in the words given here and the name of the
edit:

| Step | Does | Shows |
|---|---|---|
| `changed` | The change of the table below, in the copy | the file is other bytes than its file of `repo/`: the edit took |
| `affected` | `G2 summarize` of the copy, to `DIR/EDIT.summary`; `G2 affected --base ROOT/repo --head DIR/EDIT/ws`; `G2 affected --base-summary BASE --head-summary DIR/EDIT.summary` | status 0, three times; **the two reports are the same text, which is the list of the edit**: the lines of `F/EDIT.affected` |
| `declared`, for the two edits of a convention | `declared` of the support, of the two summaries | the labels of `F/EDIT.declared`, each after `declared ` |
| `built` | `build-by` `G2`, of `LABELS`, in the copy, on `S2` and the index of the edit, to `EDIT.out` | status 0; **its executions are the lines of `F/EDIT.executed`**; its actions are those of `second`: an edit changes which actions run, not which there are; **each `hit` line has the key of the `executed` line of `second` of that label and that action**: nothing is reused but what the second generation made |

| Edit | The change | Shows besides |
|---|---|---|
| `test-source` | in `foundation/content-addressed-store/tests/unit.rs`, `let expected = hash(&data);` becomes `let expected = std::hint::black_box(hash(&data));` | |
| `manifest-comment` | `system/build-rules-c/build.sexp` gains, at its end, an empty line and the line `; Handoff replay: no declaration changes.` | its two lists are empty: **a comment in a build file executes nothing and affects nothing** |
| `interface` | `system/build-engine/src/files_rules.mli` gains, at its end, an empty line and the line `val schemas : Declaration.schema list` | `interface.out/build-engine/library/files_rules.cmi` has other bytes than its file of `g2.out`, by `same-bytes?` |
| `header-comment` | `foundation/content-addressed-store/include/hlab-cas.h` gains, at its end, an empty line and the line `/* Handoff replay: unchanged C semantics. */` | [the three stubs](#the-three-stubs) have the references of `second`; `same-tree` of `g2.out` and of `header-comment.out` prints one line, `differ: content-addressed-store/header/hlab-cas.h`, the source that was edited: **a comment compiles the stubs again and stops there** |
| `header-semantic` | in the same file, the line `#define HLAB_CAS_ABI_VERSION 5u` becomes `#define HLAB_CAS_ABI_VERSION ((const volatile uint32_t){5u})` | the stub of `content-addressed-store:ocaml-binding` has another reference than in `second`; those of `build-engine:boundary` and of `build-engine:library` have theirs |
| `rust-test-convention` | in `system/build-rules-rust/modules/rust.sexp`, `(assoc crate-fields :optimize "0" :flags [])` becomes `(assoc crate-fields :optimize "1" :flags [])`; the copy of that module under `system/build-engine/tests/repository-inputs/`, at the same path, is given the same bytes | |
| `ocaml-library-convention` | in `system/build-rules-ocaml/modules/ocaml.sexp`, on the line after the line `  {:srcs src-modules`, `:flags compile-flags` becomes `:flags ["-g"]`; the copy under `repository-inputs/` likewise | |

- A change that does not find its text fails `changed`: the test requires that the text to
  replace is there, once.
- **Each of the three things that `built` shows fails in its own words**, after `built
  EDIT: `: `its executions are the lines of F/EDIT.executed`; `its actions are those of
  second`; `each hit has the key that second executed for that label and that action`.
  None starts with the words of another.
- **The two copies under `repository-inputs/`** are what a test of the engine compares with
  the modules of the repository: without them that test fails, and the edit would execute
  more than its list.
- `control`, once, after the edits: the comparison of `built`, given the executions of
  `test-source` and the list of `manifest-comment`, says that they differ; and that of
  `affected` likewise.

#### The lists

`F` holds, for each edit, `EDIT.executed` and `EDIT.affected`, and, for the two
conventions, `EDIT.declared`. **They began as the lists of the replay**, from
its three functions at `68d262bb`: `expected_actions` (lines 808 to 989), sorted bytewise;
`expected_historical_affected` (1070 to 1106) and `expected_convention_changes` (999 to
1068), the lines that start with `affected ` in `.affected` and those that start with
`declared ` in `.declared`, each in the order in which the replay has them.

| Edit | `.executed` | `.affected` | `.declared` |
|---|---:|---:|---:|
| `test-source` | 2 | 1 | |
| `manifest-comment` | 0 | 0 | |
| `interface` | 24 | 9 | |
| `header-comment` | 4 | 13 | |
| `header-semantic` | 17 | 13 | |
| `rust-test-convention` | 4 | 3 | 1 |
| `ocaml-library-convention` | 100 | 26 | 6 |

- A line of `.executed` is a label, one space, an action; a line of `.affected` is
  `affected ` and a label; a file ends with a line feed, and an empty list is an empty
  file. The counts of the table are asserted: a list that lost a line in the move fails.
- **The lists are those of the eight projects of the copy**: they began as the replay's, on
  the whole repository, and [lost the lines of the targets that the copy no longer
  holds](#what-it-no-longer-holds), eight in each of three `.affected` and six in one
  `.declared`. No line of an `.executed` left: a build of `LABELS` executed nothing outside
  them.
- **A list is of the build system as it is, and changes with it**: a target that is added to the graph
  under one of these edits changes a file of `F`, as it changed the replay.

#### The three stubs

The objects that the C stubs of three targets compile to are no output that is restored:
their references are in the index. For each of `build-engine:boundary`,
`build-engine:library` and `content-addressed-store:ocaml-binding`: the key of the line of
the report, `executed` or `hit`, whose action is `stub-0`; `inspector index-entry` of the
entry of that key in the index of the build; one output, whose name starts with `c-stub-`
and ends with `.o`, plain; its reference. After `second`, the three are read once, from
`I2`: three references, which the two edits of the header compare with.

### What it no longer holds

**The scenario is of the build system** (the owner, 2026-12-29: « Ça doit se rejouer que quand
le build system change »). Its copy is the eight projects above. What it held of the rest of the repository left with that:

| What left | What it was for | Where it is still shown |
|---|---|---|
| the step `test-product`: the targets of the product `test`, each with its rule, held to a list against the summary of the repository; and the list, `F/test-product.targets` | a unit suite whose target left its build file would no longer run, and nothing would say so | nowhere. It is a check of the test product, and is for its own scenarios, when the test command runs the native tests |
| in `F/header-comment.affected`, `F/header-semantic.affected` and `F/ocaml-library-convention.affected`: eight lines each, one target of `package-cli` and seven of `package-manager`; and, for those three edits, the lines of the test product, which were computed | an edit of the store's header, or of the OCaml convention, is followed by `affected` into every product that consumes it | on fixtures, by [`affected-summary`](#affected-summary): `products`, `transitive-convention`. Here, into the build product, the store and the language |
| in `F/ocaml-library-convention.declared`: six lines, one target of `package-manager` and five of the test product | a convention that changes is seen to change the declaration of every target that uses it | here, for the six that are left |
| the six tests of the package manager that `F/ocaml-library-convention.affected` names, each with its library | every OCaml test of the repository is affected by the convention | here, for the fourteen of the language |
| the summary of the whole repository, `BASE`, and that of each edit | the engine evaluates and summarizes every build file of the repository | by no scenario. Each request has the engine that it is given evaluate the workspace before any test is run: a build file that is refused is known there |
| in `--product build`: the targets of `build-testkit` and of `build-systemtest`, built by two generations and compared | every target of the product is the same from two engines | for the engine, its library, the rules and the command: here. The inspector and the witness are built by the request, once |

- **None of the seven edits left**: each changes a file of the eight projects.
- **What the scenario still shows, as before**: two generations build the same actions and
  the same files, the engine among them; a third build executes nothing; each edit executes
  the actions of its list and affects the targets of its list.

### What of the replay this scenario does not show

- **The builds of the package and of the test products**, their launches and their warm
  builds: they are made outside any scenario, and the lists of the edits
  [no longer name their targets](#what-it-no-longer-holds).
- The first generation of the replay was built by the bootstrap's engine and the second by
  the one that it built. Here the first is built by the engine that the request built,
  and the step `seed` ties it to the engine before it.
- The time of each step, which the replay printed: a scenario measures nothing.
- <a id="the-starts-of-a-build"></a>**The starts of a build, one by one.** The replay
  traced the builds of the edits and the three warm ones with `strace`, and compared
  every start of a launcher and of a test executable, in their order, with what the
  requests say; an archive of a library with C stubs was two starts, the compiler and
  then the archiver. This scenario counts the starts of the compilers, of every build,
  the two cold ones included, which the replay did not trace.
  - **What the count gives, for a build that passes**: each request started its own
    compiler, and once. Nothing else makes the outputs that the engine requires of an
    action, so none started less; the number is that of the requests, so none started
    more. A request with the launcher of another toolchain does not pass.
  - **What it does not see**: a start that is no compiler's, so a test executable that is
    run a second time, or the archiver of a library with C stubs that is run a second
    time; and it compares no order.
  - **Those are shown on fixtures**: a run starts its executable once, in
    [`test-stages`](#test-stages); the archive of a library with a stub has the bytes that
    the compiler and then the archiver give, in [`ocaml-native`](#ocaml-native); a
    compiler runs after its request and before its result, in [`scratch`](#scratch). On
    the repository, `first` shows that a test ran, and the engine that it restores, which
    builds `second`, is linked with the stubs of such a library, the engine's own.
  - **On the repository's own build, the second start of a test executable or of such an
    archiver, and the order of the starts, are dropped by the owner's word.**
- **A request of a kind that the judge does not know**: the replay refused it. Here it is
  counted, by rule 1 of what every build is held to, which has no table of kinds.

## The order of the groups

| Group | Cases of the original script | Needs, beyond the groups before it |
|---|---|---|
| 1 | `neighbours`, `manifest-name`, `manifest-kind`, `nested`, `limits`, `language` | the box; `build.cases` |
| 2 | `links`, `store-create`, `producer`, `failure`, `test-stages`, `crash` | the stand-in; `inspector index-entry` |
| 3 | `write-paths`, `scratch`, `live`, `live-mmap`, `blocked-report`, `index-size`, `directory-listing-errors` | several verbs in one start of the box, and programs beside it; plan lines that wait and that write; the tracer, for the last |
| 4 | `store`, `c-abi`, `exports`, `consumers`, `store-layout`, `read-only-toolchains`, `describe`, `evaluate-effects`, `reader-limits` | the count at `env`; `inspector data` and `definitions`; the tracer; bytes and a limit of data, of the box |
| 5 | `products`, `crate-chain`, `toolchain-scope`, `toolchains`, `catalog-errors`, `common-language`, `summarize`, `affected-summary`, `artifacts`, `data-files` | `inspector report`, `summary` and `bundle`; the arguments that a stand-in was given; a root of the Rust toolchain that a case may change |
| 6 | `ocaml-discovery`, `ocaml-compilation`, `ocaml-native` | the pinned OCaml compiler as an oracle, started in the layout of an action |
| E | `vectors`, and the scenarios `boundary-real` and `hidden-runs` | `inspector action`, `reencode-action` and `vectors`; for `hidden-runs`, a request whose configuration hides the toolchains |

Every group has its section above, and the contracts that it needs are in
[`box.md`](../../test-testkit/docs/box.md) and in [the inspector's
README](../../build-testkit/README.md#the-inspector).

## Where the scenarios of groups 5 and 6 are asked for

**All thirteen are asked with the workspace.** Each takes the place of a case that the script
ran; none needs the network, nor a program beyond those that a build of the repository needs.
A scenario that did would be asked by name.

| Scenario | What it compiles | Deadline |
|---|---|---|
| `products` | seven starts of the compiler behind the stand-in, on sources of a few lines | 240,000 ms |
| `crate-chain` | about twenty such starts, the oracles included | 240,000 ms |
| `toolchain-scope` | one | 240,000 ms |
| `toolchains` | three links of one Rust source and one C test, with the pinned toolchains | 240,000 ms |
| `catalog-errors` | nothing: every build is refused, and the rest is plans | 60,000 ms |
| `common-language` | three starts behind the stand-in, in two of its nine tests | 240,000 ms |
| `summarize` | nothing; it evaluates and summarizes `repo/` once | 60,000 ms |
| `affected-summary` | seven starts behind the stand-in, in one of its seven tests | 240,000 ms |
| `artifacts` | **`build-testkit:witness`**, a target of the repository: one OCaml source, its discovery and its link; and one Rust source that does not compile | 240,000 ms |
| `data-files` | nothing; it reads `repo/` for two targets of files | 60,000 ms |
| `ocaml-discovery` | about twenty starts of the pinned OCaml compiler, on five small sources | 240,000 ms |
| `ocaml-compilation` | about sixty such starts | 240,000 ms |
| `ocaml-native` | **`content-addressed-store:archive`**, a target of the repository, by the pinned Rust compiler; then some thirty OCaml and C starts | 300,000 ms, [its own](#ocaml-native) |

- **Two targets of the repository are built with the pinned toolchains, and no other**: the
  witness, in seconds, and the archive of the store, which [`store`](#store),
  [`store-layout`](#store-layout) and [`c-abi`](#c-abi) build too, each in a store of its
  own. The script built `build-cli:hlab-build` for `artifacts`: [it is not
  carried](#artifacts).
- The two deadlines are [those of every case](#the-deadline-of-a-case): a bound, not a
  measure. A time that a verb of the box is given in these cases, 90,000 ms for a build
  and for a file that a link creates, ends what hangs.
- **Not measured**: what the thirteen add to a run from nothing. `ocaml-native` alone
  compiles a real archive.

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
4. The fixtures stayed under `system/build-cli/tests/acceptance/fixtures/` until the last
   group was gone. They are now in `system/build-systemtest/fixtures/`, each under its
   name, by which [a scenario copies it](#what-a-case-copies), and `build.cases` is the one
   place that names their directory.

### What leaves with the last group

Groups 5 and 6 were the last of the script, and group E was gone. With them, in one removal, all
but `hidden-runs.sh`, which left after them, and the decoder that the handoff replay read, which left
with the replay:

| Leaves, or moves | To |
|---|---|
| `system/build-cli/tests/acceptance/run.sh`, its `README.md` | removed |
| `system/build-cli/tests/acceptance/decode-artifacts.pl` | removed: the decoder is `inspector report`. The package manager's script read one report with it, and it left [with that script](../../package-systemtest/docs/cases.md#what-is-left-of-the-script-check-by-check) |
| `system/build-cli/tests/acceptance/decode-summary.pl` | removed with the handoff replay, whose edits read two summaries with it: [`handoff`](#handoff) compares them by `inspector summary` |
| `bootstrap/tests/handoff-replay.sh` | removed: what it asserted of the engine is [`handoff`](#handoff), and [what of it this scenario does not show](#what-of-the-replay-this-scenario-does-not-show) is with it |
| `system/build-cli/tests/acceptance/fixtures/`, and `mmap-write.rs` beside it | `system/build-systemtest/fixtures/`, the program at its root. `fixtures` of `build.cases` is the one place that names the directory: [`live-mmap`](#live-mmap) takes the program from it, and no case writes the path |
| `system/build-cli/tests/verify.sh` | removed: it built the product `build` and started the script with the engine that it restored. What that suite showed of an engine that was built by the one before it is [the generations](#the-generations) of `handoff` |
| `system/build-cli/tests/hidden-runs.sh` | removed: [`hidden-runs`](#hidden-runs) took its place, with two rows of the first engine that left when no test judged the seed any more; the two planted mistakes, of the rule of a relocatable program and of the bootstrap's recipe, each failed the script and the scenario. Not carried, with their reasons there: the comparison with a run that saw the toolchains, and the plan from a bundle by the first engine |
| `system/build-engine/tests/vectors/`: the workspace, `config.in`, `expected.tsv`, and the three programs in `/bin/sh` | **stays**: fixtures, whose bytes are in the vectors |
| the sentences that name the script: this document, lines of its head and of "What a case is given"; `system/build-cli/README.md`; `system/build-testkit/README.md`, "What is to come"; `system/test-cli/docs/verification.md`, its first section; `bootstrap/README.md`, the command of the build suite | corrected with the removal |

`system/build-cli/tests/` is gone.

### Removed groups

| Group | Verified revision | Both | Shell alone | Scenario alone | Neither | Shell `PASS` lines removed |
|---|---|---:|---:|---|---|---:|
| [1](#group-1-what-the-engine-reads) | `afff491d80abc33afd2f5bd184670c6ac484f3aa`; the two source-size probes were rerun on `2056be2e0df2cf2a38d579d348e7b2677db68e82` with the fixture correction from `2983bb78ef1c70d0f87fa8fd7d9f2e4cbd52204b` | 21 | 0 | 1: `nested-before` | 1: `limits-source-size` | 168 |
| [2](#group-2-what-runs-and-what-is-reused) | `2056be2e0df2cf2a38d579d348e7b2677db68e82` | 26 | 0 | 3: `producer-host-compiler`, `stages-failure-directory`, `crash-exit-code` | 1: `producer-cold` | 145 |
| [3](#group-3-paths-and-what-runs-together) | `0fd4c535c152ab9cd139195fc37f30e4d49b6888` | 75 | 0 | 1: `live-empty-child-on-rejection` | 0 | 959 |
| [4](#group-4-the-repository-itself-and-what-the-engine-reads) | `59e741fe973a62fef377afad8f33369614bafae0` for six cases; `ad60e1de48adf7a67811c9a6edde73feb65598fb` for `store` and `c-abi` | 71 | 0 | 0 | 1: `de-native-order` | 164 |
| [5](#group-5-products-catalogs-and-what-the-engine-writes-for-another-program) | `4682bd4cf380c7fb0b1a993830b433b210e16613`; the five mistakes of the last corrections, and the eleven that `toolchains` alone fails, on `42398884f9dad1482e7cf2c6309fa122e49cfad1` | 220 | 0 | 3: `tc-no-remeasure`, `su-missing-input-skipped`, `ar-consumer-graph-first-swapped` | 1: `cl-private-name-visible` | 918 |
| [6](#group-6-ocaml-with-the-pinned-compiler-as-the-oracle) | `4682bd4cf380c7fb0b1a993830b433b210e16613` | 68 | 0 | 0 | 0 | 185 |
| [The handoff replay](#handoff), as `handoff` was first written: 26 mistakes in what is tested, 30 in the lists of the edits | `15774ae0` | 56 | 0 | 0 | 0 | 35, the whole script |
| The same, on the rules and the rows added since | `b7f4689c` | 7 | 2: `mounted-twice`, `archiver-twice` | 0 | 0 | |

For `limits-source-size`, the bounded read mistakenly accepted an oversized source.
The evaluation budget still refused it with the same diagnostic, so neither test could
tell which limit refused it.

For `producer-cold`, compiling the constant-returning producer without the declared
optimization level still produced the same archive bytes. Both tests caught the separate
`producer-cold-bytes` probe that changed those bytes.

For `de-native-order`, changing the registration order is unobservable because `describe`
sorts the natives by name. `de-def-omitted` replaced `de-def-removed`: it omits the same
definition in the description without making the workspace fail to plan the scenario.

For `cl-private-name-visible`, a private name written with its namespace is a rule of the
language: the native tests `sexp-lang:modules` now find the mistake, and no scenario does.
The three that a scenario alone finds in group 5 are found since `missing-source` and
`graph-first` have their rows, and by the test `driver` of `live-mmap`, of group 3.

For the handoff replay, `handoff` also failed at each of its eleven negated assertions, eight and
then three. `mounted-twice` and `archiver-twice` start a test executable, or the archiver of a
library with C stubs, a second time, to no effect on what is built: [the starts of a
build](#the-starts-of-a-build) says what became of them. The first is found on a fixture, by
[`test-stages`](#test-stages).
