# The gate

> **What replaces this is proposed in [`landing.md`](landing.md)**, under the owner's rule of
> 2026-12-29 (HOMELAB-ADR-0011, proposed): no gate, the test command run on the workspace,
> which runs again only what changed. What follows is what `main` runs until then, and is
> not the direction.

The gate of `main`: one command that builds the repository from its pins, runs every native
test, and asks the test command for the scenarios. **A landing is judged by it, and by it
alone.** It took the place of `bootstrap/tests/handoff-replay.sh`, which is removed: "the
replay" below is that script.

```sh
sh bootstrap/gate.sh WORK
```

`WORK` is an absolute, private directory outside the checkout. **The gate is green when the
command exits with status 0**, after its nine lines `STEP passed`.

## What the command is, and is not

- **It is a launcher, in shell, of the bootstrap**: nothing of the repository exists before
  its first step, so nothing of the repository can start it. It is with the scripts that
  stay in shell, beside `bootstrap/tools/build.sh`.
- **It asserts nothing.** It starts programs in an order, each with its arguments, keeps
  what each wrote in a file of `WORK`, and stops at the first status that is not 0. It
  compares no file, reads no output, counts no line. **Whatever the replay asserted is a
  scenario, a native test or a suite of `checks`, or is [written below, as changed or as
  lost](#what-the-replay-showed-that-the-gate-does-not).**
- **The status of each program is its verdict**: a build whose test fails exits with 1; a
  suite of `checks` exits with 0 when it has [the cases of its
  table](../../test-testkit/docs/checks.md#the-table-of-counts) and every one passed; the test command exits with 0
  when [every run asked is a pass](cli.md#errors-and-exit-status). The gate gives the test
  command a new directory of passes, so no run is a hit.
- **It refuses to start** on what it cannot judge: a checkout with changes that are not
  committed, since it builds what `HEAD` holds; a `WORK` inside the checkout; a program of
  [the host](#what-the-host-must-have) that is missing. A refusal is status 2 and one line.
- **`WORK` is new for each run.** The gate makes its directories there and fails at its
  first step where one exists. The one thing that a new `WORK` may hold is
  `bootstrap/cache`, the archives that an earlier run fetched, which the bootstrap
  verifies again: no `bootstrap/run.*`, since the gate takes the one run directory that
  is there for the toolchains and the first engine, and reads no log to find it.
- **It prints one line for each step**, `STEP passed`, or `STEP failed: see WORK/STEP.log`
  on standard error, and then exits with status 1. The line is the status of the step,
  said again; what the step wrote is in `WORK/STEP.log`. The steps are named `workspace`,
  `bootstrap`, `language`, `store`, `build`, `package-and-test`, `checks`, `scenarios`,
  `hidden`.
- **It looks for the programs of the host before it starts, and for nothing else**: what
  the kernel must allow is found by the program that needs it.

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
| 7 | **the suites of the test product** | the restored `test-testkit:checks`, once for each of its suites, with [the arguments of its table](verification.md#the-suites-of-the-test-product): `acceptance`, `supervision`, `passes`, `small`, `runner`, `isolation`, `vectors`, `formats`, `tracer`, `labels` | the test product judged from outside, before it judges the others: a scenario is asked of a test command that these have passed |
| 8 | **the scenarios** | the restored test command, once, for the labels of `bootstrap/gate.labels`, with `E1` as `--hlab-build`, the restored `hlab-package`, the clean workspace, and a test configuration that hides nothing of the toolchains | every scenario of the gate's list |
| 9 | [the hidden request](#the-hidden-request) | the test command again, for the labels of `bootstrap/hidden.labels` | what must run without the toolchains |

- **The build configuration is one file, written by step 2's side**: the three limits,
  60,000 ms, 1,073,741,824 bytes and a depth of 10,000, which were the replay's, the
  language library, a `toolchain-root` for each of `rust`, `ocaml` and `c`, the `PATH` of
  the prerequisites and `LC_ALL=C`. The builds of the gate and the two requests are given
  the same.
- `HEAD` is resolved once: the archive of step 1 and the `--revision` of the two requests
  are of that one revision.
- **`labels` is the suite that keeps step 8 whole**: every scenario of every test file is in
  `gate.labels` or in `on-demand.labels`.
- A step that fails ends the gate: the scenarios are not asked of a language, of a store or
  of a test product that is known to be wrong.

### The hidden request

Step 9 is a second request, to the same test command, on the same store, with a work
directory and a directory of passes of its own. **Its test configuration is that of step 8
with one line `hidden-path` more for each entry of `RUN` but `build-engine`**, `RUN` being
the run directory of the bootstrap, the root of the toolchains: an environment then has an
empty directory, or an empty file, where each was, and the first engine alone is left,
`RUN/build-engine/hlab-build` with its C runtime beside it.

- **Every entry counts, and the lines have an order**: an entry whose name starts with a
  dot is hidden as the others are, and the lines are in the bytewise order of the names of
  the entries. The gate and `gate-order` hold both.
- **Why not `RUN` whole**: the script that this request replaced showed that the engine
  which the bootstrap builds runs with the rest of its run directory away. A scenario has
  that engine at no other place than in `RUN`. The gate lists the entries of the
  directory to write the lines; it reads nothing else of it.
- It asks for the labels of `bootstrap/hidden.labels`:
  [`build-systemtest:hidden-runs`](../../build-systemtest/docs/cases.md#hidden-runs), and no other.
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
starts from nothing. Three scenarios would build the product four times in all.

**Its rows are [with the engine's
cases](../../build-systemtest/docs/cases.md#handoff)**, where [the owner left
it](#where-handoff-lives). It is of `gate.labels`.

| Part | What the replay did | In the scenario |
|---|---|---|
| generations | two cold builds, by the first engine and by the one that it built; the same actions; the same files | two cold builds inside the environment, by the engine that the request built and by the one that this build restores; and the first is compared with what the request itself built |
| warm | a third build, all hits, nothing published, by a trace of the links into the store | the same, on a store that lost its write bits |
| edits | seven edits, each with the actions that it must execute and the targets that it must affect | the same seven, with the replay's lists as fixtures |

**What replaced the replay's own tracer**: the launches of a build were counted with
`strace`; they are counted by [the stand-in at
`env`](../../build-systemtest/docs/cases.md#the-count-at-env), as for every case on the
pinned toolchains. **The count is of the starts of the compilers**: [what it gives and
what it does not see](../../build-systemtest/docs/cases.md#the-starts-of-a-build) is with
the rows, and in the table below.

## What the replay showed that the gate does not

| The replay | Becomes | Why |
|---|---|---|
| the count of launches of the builds of the package and of the test products | **lost** | those builds are the gate's own step 6, outside any scenario; the count is a property of the engine, shown in `handoff` on the build product and the store |
| a warm build of the package and of the test products: all hits, the same files | **lost** for those two products | the same property, shown in `handoff` |
| the two products built in two requests, since two of their tests trace themselves | gone with its cause | nothing traces the gate's builds |
| the bootstrap left nothing in `HOME` nor in `TMPDIR`; a compiler of the host was never started | the scenario `bootstrap:chain`, which is written and [on demand](#the-scenarios-on-demand): **no landing runs it** | the gate gives the bootstrap an empty `HOME`, an empty `TMPDIR` and the tripwires, and looks at none of them after |
| a clean checkout before; the same `git status` and the same `HEAD` after | before, the refusal to start on a checkout with changes. After, **nothing at a landing**; a row of [`gate-order`](../../../bootstrap/tests/README.md#gate-order), on demand | **gone with its cause, but for one thing.** The replay ran in the checkout, and judged the files there: a change during its run changed what it judged. The gate reads the checkout with `git` alone, before step 1, and every step runs in the archive of that one revision, under `WORK`. What is left is that the gate itself writes nothing in the checkout, which `gate-order` shows on its stand-ins |
| each `request` of a trace followed by its `result`; the requests in the order of the report; no `skipped` line in a build that passes | rules 2, 5 and 6 of [what every build is held to](../../build-systemtest/docs/cases.md#what-every-build-is-held-to) | asked of every build of every case of the engine, where the replay asked it of its own |
| a request of a kind that the replay did not know is refused | rule 1 of the same, which counts it | the support has no table of kinds to protect |
| every start of a launcher and of a test executable, in order, in the builds of the edits and in the warm ones | the count of the starts of the compilers, in every build of `handoff`; and on fixtures, `test-stages`, `ocaml-native` and `scratch` | the count does not see a second start of a test executable, or of the archiver of a library with C stubs, nor the order of the starts. [What became of them on the repository's own build](../../build-systemtest/docs/cases.md#the-starts-of-a-build), and the reasons, are with the rows |
| the last line of each suite of `checks`, `N passed, 0 failed`, with `N` from a table of the replay | [the frame of `checks`](../../test-testkit/docs/checks.md#the-table-of-counts) holds each suite to the number of its table, and fails it whole otherwise | the gate reads no output: the status says it. A case leaves a suite with a line of that table, which a reviewer reads; the replay's table was such a line too |
| the 36 targets of the test product, by name; what each restores; that the unit suite of each test ran | the step [`test-product`](../../build-systemtest/docs/cases.md#the-targets-of-the-test-product) of `handoff`: the 36, each with its rule, against the summary of the repository | a target that leaves a build file fails the eighth step, not the sixth. That a product is built whole and its tests run is the engine's, in `products`. **Not looked at on the test product**: the archives of its six libraries and the streams of its tests, whose rules are shown in `distribution` and `ocaml-native`; what the gate starts is missed when it is not restored |
| the tests of the language, run by the engine that the first engine built, on a store of their own; the store's tests and the ownership program, built by it too | **changed**: step 3 and step 4 are `E0`'s, the first engine, on the gate's one store, which is new | the tests are the same programs and judge the same; what differs is who compiled them. `E0` is held to the engine that the repository builds by the two rows of [`hidden-runs`](../../build-systemtest/docs/cases.md#hidden-runs), and the store's tests are built and run by that engine and by the one after it in `handoff`. The language's tests are built by `E0` alone |
| the one line of the ownership program, compared | **changed**: its status | the program [prints that line and exits with 0 on one path, and does not skip](../../../foundation/content-addressed-store/docs/scenarios.md#the-one-native-case-ownership) |
| the host looked at before anything was built: x86-64, Linux 6.9, the namespaces, a bind mount in one, subordinate ids, `seccomp` filters, Yama | **changed**: [each is found by the step that needs it](#what-the-host-must-have) | what is lost is the early word: a host that lacks one fails at that step, after those before it, with the words of the program that failed and not with `missing prerequisite` |
| the evidence directory, with the time of each step | `WORK/STEP.log`, one for each step, and the lines of the test command in two of them | kept as files; the gate's own lines say a status and no more |
| the suite of the build product and the acceptance of the package manager, in shell | the scenarios of `build-systemtest` and of `package-systemtest` | the two scripts were removed before the replay was |

**And one thing that the gate does not show of itself: its own order.** That the nine steps
are started in this order, with these arguments, and that a step that fails ends it, is
the scenario [`bootstrap:gate-order`](../../../bootstrap/tests/README.md#gate-order), which
runs the gate on stand-ins. It is [on demand](#the-scenarios-on-demand): the gate does not
ask for it, so a change of `bootstrap/gate.sh` that breaks the order is seen when someone
asks. **Whoever changes `bootstrap/gate.sh` asks for it**, and a green gate says nothing
of it.

## The scenarios on demand

`bootstrap/on-demand.labels` holds the scenarios that step 8 does not ask for. Three kinds:

| Scenario | Why not of step 8 | Asked for |
|---|---|---|
| [`build-systemtest:hidden-runs`](../../build-systemtest/docs/cases.md#hidden-runs) | it fails where the toolchains are seen | by step 9, at each run |
| [`bootstrap:gate-order`](../../../bootstrap/tests/README.md#gate-order) | it needs `git` and `ln` on the `PATH` of the build configuration, and the gate's has the bootstrap's prerequisites alone | by hand, by whoever changes the gate |
| `bootstrap:zig-real`, `rust-real`, `ocaml-real`, `rust-update`, `chain`, [written](../../../bootstrap/tests/README.md#the-scenarios-on-real-archives) | each needs the network, and `chain` more than an hour | by hand, when a pin changes |

- **`gate-order` is asked with a build configuration of its own**: that of the gate, whose
  `environment PATH` names a directory that has `git` and `ln` besides the prerequisites.
  `test-command run … --build-config CONFIG … bootstrap:gate-order`, the other options
  being those of step 8. Under the gate's own configuration its first test fails, with
  the names of the two programs. The gate, its configuration and its prerequisites do not
  change for it.
- <a id="a-new-directory-of-passes"></a>**A scenario on demand is asked with a directory of
  passes that is new.** A key holds nothing of the host: not the bytes of the build
  configuration, and not what the directories of its `PATH` hold. A pass that was stored
  with `git` there is a hit where `git` is not, and the missing program is never looked
  for. The same holds of the network, and of a verifier of signatures. Step 8 and step 9
  have a new directory at each run for that reason.
- The [five bootstrap scenarios on real archives](../../../bootstrap/tests/README.md#the-scenarios-on-real-archives)
  replaced the shell replays and are asked on demand, with network access. Step 2 of the gate
  still fetches, verifies and unpacks the same pins, and fails where a pin is wrong. The
  scenarios make further assertions about the run.

## What the host must have

**The programs that the gate looks for before it starts**, and refuses without: those of
the bootstrap, `sh`, `dirname`, `realpath`, `mkdir`, `mktemp`, `curl`, `sha256sum`, `mv`,
`rm`, `cp`, `cat`, `chmod`, `tar`, `xz`, `env`, `uname`; `git`, for the checkout and the
archive; `ln`, with which the second step makes the `PATH` of the prerequisites; `unshare`,
`newuidmap` and `newgidmap`, for the ownership program; `flock`, for a test executable of
the test product.

**What it does not look for, and a step fails without**: an x86-64 host, which the
bootstrap asks for when it fetches, in step 2; unprivileged user, PID, IPC and
mount namespaces, a bind mount in such a mount namespace, subordinate ids for the user, and the right of a process to trace its
children, for the process backend, for `checks` and for the scenarios that place the
tracer; Linux 6.9 or later and unprivileged `seccomp` filters, for `checks supervision`.
Where the kernel has Yama, `/proc/sys/kernel/yama/ptrace_scope` is 0 or 1.

**Neither `strace` nor Perl is asked for**: the replay and the shell suites that started them
are removed.

**Nothing may change a directory that leads to the toolchains while the gate runs.** The
engine stops, `error inputs-changed DIRECTORY`, when such a directory changes in its mode,
its owner, its times or its place, and the daily cleaning of `/tmp` by the system does that
to `/tmp` itself. It is a failure of the host and not of the revision: the line names a
directory above the work directory, and the gate is run again. A work directory that no
service of the host cleans does not meet it.

## Where `handoff` lives

**In `build-systemtest`, by the owner's decision of 2026-12-28, with a reservation**: he
leaves it there and is not sure that it is the right place. The other place was
`bootstrap/test.sexp`.

- It tests that the engine builds the repository and itself the same, twice: the build
  product's system tests are where the built engine, the inspector and the support of the
  cases are.
- In the bootstrap's test file, which names public targets alone, it would have the
  installed engine in the place of the built one, no inspector, and a support written a
  second time.
- **The place may be looked at again**: the section of its rows is written to move as it
  is.
