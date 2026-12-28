# The gate

What the gate of `main` is once `bootstrap/tests/handoff-replay.sh` is gone: one command
that builds the repository from its pins, runs every native test, and asks the test command
for the scenarios. **This document is the design; the command is not written.** Until it
is, the gate is [the replay](verification.md#the-handoff-replay).

```sh
bootstrap/gate.sh WORK
```

`WORK` is an absolute, private directory outside the checkout. **The gate is green when the
command exits with status 0.**

## What the command is, and is not

- **It is a launcher, in shell, of the bootstrap**: nothing of the repository exists before
  its first step, so nothing of the repository can start it. It is with the scripts that
  stay in shell, beside `bootstrap/tools/build.sh`.
- **It asserts nothing.** It starts programs in an order, each with its arguments, keeps
  what each wrote in a file of `WORK`, and stops at the first status that is not 0. It
  compares no file, reads no output, counts no line. **Whatever the replay asserted is a
  scenario, a native test or a suite of `checks`, or is [written below as
  lost](#what-the-replay-showed-that-the-gate-does-not).**
- **The status of each program is its verdict**: a build whose test fails exits with 1; a
  suite of `checks` exits with 0 when every case passed; the test command exits with 0
  when [every run asked is a pass](cli.md#errors-and-exit-status). The gate gives the test
  command a new directory of passes, so no run is a hit.
- **It refuses to start** on what it cannot judge: a checkout with changes that are not
  committed, since it builds what `HEAD` holds; a `WORK` inside the checkout; a program of
  [the host](#what-the-host-must-have) that is missing. A refusal is status 2 and one line.

## What it does, in order

`E0` is the engine that the bootstrap builds; `E1` the engine that `E0` builds, restored by
step 5. One store, one index and one scratch directory serve every step: a later step hits
what an earlier one built.

| # | Step | Starts | Why there |
|---|---|---|---|
| 1 | a clean workspace | `git archive HEAD`, unpacked under `WORK` | the gate judges the revision, not the checkout |
| 2 | the toolchains and `E0` | `bootstrap/tools/build.sh WORK/bootstrap` and the three pins, with a `PATH` that holds the prerequisites alone and tripwires for the compilers of the host, and an empty `HOME` and `TMPDIR` | everything after is built by `E0` or by what it built |
| 3 | **the language** | `E0 store-create`; `E0 build --product sexp-lang` | the store is new, so every native test of the language runs. The engine, the package manager and the runner are written with the language: [no scenario judges it](verification.md#what-comes-before-the-scenarios), and nothing is asked of a scenario before these have passed |
| 4 | the store | `E0 build --product content-addressed-store`; then **the restored ownership program, outside any action**, in an empty directory, with the `PATH` of the host | the store's native tests; and [the one check of the store](../../../foundation/content-addressed-store/docs/scenarios.md#the-one-native-case-ownership) that needs programs which no action and no environment has |
| 5 | the build product | `E0 build --product build` | its native tests; it restores `E1`, the test tools of the product and the inspector |
| 6 | the package and the test products | `E1 build --product package`; `E1 build --product test` | their native tests, by the engine that the repository builds; they restore `hlab-package`, the test command, its runner, `checks`, the tracer and the box |
| 7 | **the suites of the test product** | the restored `test-testkit:checks`, once for each of its suites, with [the arguments of its table](verification.md#the-handoff-replay): `acceptance`, `supervision`, `passes`, `small`, `runner`, `isolation`, `vectors`, `formats`, `tracer`, `labels` | the test product judged from outside, before it judges the others: a scenario is asked of a test command that these have passed |
| 8 | **the scenarios** | the restored test command, once, for the labels of `bootstrap/gate.labels`, with `E1` as `--hlab-build`, the restored `hlab-package`, the clean workspace, and a test configuration that hides nothing of the toolchains | every scenario of the gate's list |
| 9 | [the hidden request](#the-hidden-request) | the test command again, for the labels of `bootstrap/hidden.labels` | what must run without the toolchains |

- **The build configuration is one file, written by step 2's side**: the three limits, the
  language library, a `toolchain-root` for each of `rust`, `ocaml` and `c`, the `PATH` of
  the prerequisites and `LC_ALL=C`. The builds of the gate and the two requests are given
  the same.
- **`labels` is the suite that keeps step 8 whole**: every scenario of every test file is in
  `gate.labels` or in `on-demand.labels`.
- A step that fails ends the gate: the scenarios are not asked of a language, of a store or
  of a test product that is known to be wrong.

### The hidden request

Step 9 is a second request, to the same test command, on the same store, with a work
directory and a directory of passes of its own. **Its test configuration is that of step 8
with one line more, `hidden-path RUN`**, `RUN` being the root of the toolchains: an
environment then has an empty directory there.

- It asks for the labels of `bootstrap/hidden.labels`:
  [`build-systemtest:hidden-runs`](../../build-systemtest/docs/cases.md#hidden-runs) today.
- **A scenario of that list fails where the toolchains are seen**, by a row of its own: it
  cannot be in `gate.labels`. It is in `on-demand.labels`, whose scenarios are those that
  step 8 does not ask for: by hand, or by this step.
- The targets that such a scenario names are built by the test command, outside any
  environment, with the toolchains: what is hidden is hidden from the commands of the
  scenario.

## What of the replay is a scenario: `handoff`

The replay built the build product and the store twice, by two generations of the engine,
compared them, built again on a warm store, and made seven edits. That is one scenario,
**`handoff`**, of one test: its three parts need the stores of the part before, and a test
starts from nothing.

**Where it lives is [the owner's to say](#for-the-owner)**; this section writes it as
`build-systemtest:handoff`, with the environment `case` and [`pinned-toolchains`
](../../build-systemtest/docs/cases.md#what-the-group-adds-1) for `rust`, `c` and `ocaml`.
The workspace is `repo/`; `G1` is `built/hlab-build`, the engine that the request built;
the labels of a build are `--product build` and the nine targets of the store that the
replay names.

| Part | Step | Does | Shows |
|---|---|---|---|
| generations | `first` | `G1` builds, on a new store, to `g1.out` | status 0; every action executed, none hit; the launches are the requests |
| | `seed` | | `g1.out/build-cli/hlab-build` and `built` are the same tree, five files: **the engine that an engine built is the engine that built it**. `built` is what step 5 of the gate built, by `E0`: the request hits it |
| | `second` | `G2`, the engine of `g1.out`, builds the same, on a second new store, to `g2.out` | status 0; all executed; the labels, the actions and the keys of its report are those of `first` |
| | `agree` | `same-tree` of the two outputs | the same tree, **but** the `stdout` of a Rust test, whose line `test result:` may differ by its duration and by nothing else: each difference is looked at |
| warm | `warm` | The second store is kept, and loses its write bits [as in `exports`](../../build-systemtest/docs/cases.md#exports); `G2` builds again | status 0; no request; every action hit under its key of `second`; the output is the same tree as `g2.out`, with no allowance; the store is the same tree: **nothing is published again** |
| | `no-export` | the same without the label of the header | status 0; no request |
| | `whole-store` | `G2` builds `--product content-addressed-store` | no request: the nine labels are the whole product |
| edits | each of the seven, on a copy of `repo/` and a copy of the second index | `summarize`; `affected` on the two workspaces and on the two summaries; a build by `G2` | the two reports of `affected` are the same text, which is that of the edit; the `executed` lines are, sorted, those of the edit; every hit has a key of `second`; the labels and the actions are those of `second`; the launches are the requests |

The seven edits are the replay's: `test-source`, `manifest-comment`, `interface`,
`header-comment`, `header-semantic`, `rust-test-convention`, `ocaml-library-convention`.

- **The lists of each edit are the replay's own**, moved as they are: the fixed ones as
  files of `fixtures/handoff/`, one of `executed` lines and one of `affected` lines for
  each edit; those that the replay computed from the build files, "every target of the
  test product but those of `test-testkit`", are computed from the projects that
  [`inspector summary`](../../build-testkit/README.md#a-summary-a-bundle-and-a-report)
  prints.
- For the two edits of a convention the test compares, with the report, the labels whose
  declaration changed, by `declared` of the support: what the replay read with
  `decode-summary.pl`.
- What three edits show besides: `interface`, that `build-engine/library/files_rules.cmi`
  is other bytes; `header-comment`, that the three stub objects have their references,
  read in the entries of the index, and that the output is the same tree as `g2.out`;
  `header-semantic`, that the store's stub has another reference and the two others
  theirs.
- **The store is shared by the edits, the index is not**: an entry that one edit made is
  not a hit of the next. The workspace of an edit is a copy, since `affected` needs the
  two; a key holds no path of a workspace.
- **Its deadline is its own, 1,200,000 ms**: two generations of some two minutes each in
  the replay, three warm builds, seven edits of which one compiles the library of the
  engine again, sixteen comparisons of graphs. It is in `gate.labels`.

**What replaces the replay's own tracer**: the launches of a build were counted with
`strace`; they are counted by [the stand-in at
`env`](../../build-systemtest/docs/cases.md#the-count-at-env), as for every case on the
pinned toolchains. The publication links of a warm build were read in a trace; a store
without its write bits refuses them.

## What the replay showed that the gate does not

| The replay | Becomes | Why |
|---|---|---|
| the count of launches of the builds of the package and of the test products | **lost** | those builds are the gate's own steps 6, outside any scenario; the count is a property of the engine, shown in `handoff` on the build product and the store |
| a warm build of the package and of the test products: all hits, the same files | **lost** for those two products | the same property, shown in `handoff` |
| the two products built in two requests, since two of their tests trace themselves | gone with its cause | nothing traces the gate's builds |
| the bootstrap left nothing in `HOME` nor in `TMPDIR`; a compiler of the host was never started | the scenario `bootstrap:chain`, [on demand](#the-scenarios-on-real-archives) | the gate starts the bootstrap so, and looks at nothing |
| `git status` of the checkout is the same after | the refusal to start on a checkout with changes; the gate writes under `WORK` alone | a comparison is no launch |
| the evidence directory, with the time of each step | the files of `WORK`, one for each step, and the lines of the test command | kept as files; no line `PASS` is made up by the gate |
| the suite of the build product and the acceptance of the package manager, in shell | the scenarios of `build-systemtest` and of `package-systemtest` | their scripts are removed before the replay is |

## The scenarios on real archives

Five scripts of `bootstrap/tests/` fetch and unpack the pinned archives themselves, or
build the whole chain: `zig-replay.sh`, `rust-replay.sh`, `ocaml-replay.sh`,
`rust-update-replay.sh`, `build-replay.sh`. Their scenarios are [specified with the
bootstrap's](../../../bootstrap/tests/README.md#the-scenarios-on-real-archives):
`zig-real`, `rust-real`, `ocaml-real`, `rust-update`, `chain`.

- **They are on demand, never of the gate**: each needs the network, and `chain` more than
  an hour. They are in `on-demand.labels`, and are asked for by hand when a pin changes.
- The gate does not go without what they show: its step 2 fetches, verifies and unpacks
  the same pins, and fails where a pin is wrong. What it does not look at is what those
  scenarios assert of the run.
- **Not verified**: that a command of an environment reaches the network. The first of
  the five that is written says.

## What the host must have

What step 2 needs, [as the bootstrap says](../../../bootstrap/README.md); Git; unprivileged
user, PID, IPC and mount namespaces, and the right of a process to trace its children, for
the process backend, for `checks` and for the scenarios that place the tracer; `unshare`,
`newuidmap` and `newgidmap` with subordinate ids, for the ownership program; `flock`, for a
test executable of the test product; Linux 6.9 or later, for `checks supervision`.

**`strace` and Perl are no longer asked for**: the last programs that started them were the
replay and the two shell suites.

## For the owner

| # | Point | Answer |
|---|---|---|
| 1 | **Where `handoff` lives.** It tests that the engine builds the repository and itself the same, twice: the build product's system tests, where `built/`, the inspector and the support of the cases are. In `bootstrap/test.sexp` it would have the installed engine alone, no inspector, and a support written a second time: a test file without a build file names public targets. | **`build-systemtest`**, or `bootstrap` |
