# The test command, run on the workspace: the design to reach

**Proposed, and not implemented.** [`gate.md`](gate.md) describes the script that `main` runs today. This
document is the owner's model of 2026-12-29 (HOMELAB-ADR-0011), and the distance
from today to it.

> One runs `hlab-test` at the root of the repository, and it runs again what changed and only
> that, as the build system does.

Nothing stands beside that command: no launcher, no list kept by hand, no run from nothing as
the routine. **A revision is good when `hlab-test`, run on it, ends with status 0**; a
milestone is complete when a review of its entry says so (HOMELAB-ADR-0008). That is the
whole of it. The script that judges a landing today is a temporary arrangement, in the
register of the decisions.

## What exists today, and what the model needs

| | Today | The model |
|---|---|---|
| The command | `test-command run`, which nothing installs, with fourteen required options and at least one label | `hlab-test run --config FILE`, installed, started in the workspace |
| What is asked | the labels of the command line, taken from `bootstrap/gate.labels` by a script | every scenario of the workspace that says it is of a run on the workspace; or the labels given |
| What is run again | nothing that the index of passes holds: a second request is a `hit` for each run. **The script gives each run a new index**, so nothing is ever reused | what changed, since the index is kept |
| What a kept pass is trusted on | [its key](../../test-engine/docs/reuse.md#the-key-of-a-run), which lacks [four inputs](#what-a-key-must-hold) | a key that holds every input of the verdict, or a pass that is never kept |
| What is built for the tests | by `hlab-build`, which the command starts for each project, and which reuses what did not change | the same |
| What is started beside it | a bootstrap, five builds, an ownership program, ten suites, a second request | nothing, once [the native tests are test runs and the cases of the suites are scenarios](#what-the-script-starts-besides) |

The reuse is built already: the key, the index, the hit. What is missing is that nothing
keeps the index, that a key does not hold all it must, and that a person cannot ask for
"everything" without a list.

## The command

```
hlab-test run --config FILE [LABEL...]
```

- **It is started in the workspace**: its working directory is the root of the workspace,
  and a directory that is no workspace is refused. One configuration then serves every
  worktree of the repository on a host.
- **Without a label, it asks for every scenario of the workspace that its declaration puts
  in such a run.** With labels, for those.
- **Exit status 0**: every run asked is a hit or a pass, as today.

### The configuration: explicit, and written once

The repository's rule is that nothing has a default. It holds: **the one argument names a
file, and that file states every choice**, each on a line that is required. What changes is
that a choice is written once for a host instead of typed at each request.

| Today's option | Becomes |
|---|---|
| `--config` | the file itself: the lines that it has today (limits, `language-library`, `capability`, `hidden-path`) |
| `--hlab-build`, `--build-config` | lines `hlab-build PATH` and `build-config PATH`: **the installed engine**, named, and its configuration, which names each toolchain root |
| `--hlab-package`, `--package-config` | lines `hlab-package PATH` and `package-config PATH` |
| `--store`, `--index`, `--passes`, `--scratch` | lines of the same names: **directories that are kept between runs** |
| `--work` | a line `work PATH`: the command's own directory, as today |
| `--out`, `--trace` | made under `work`, and replaced at each request |
| `--workspace` | the working directory |
| `--revision` | nothing: a request states no source revision (TEST-ADR-0001), and the candidate of a test records the word `workspace`, stated by the test command (TEST-ADR-0002) |
| `LABEL...` | optional |

- A line that is missing is a `config` error, as an option that is missing is a `usage`
  error today. No line is looked for elsewhere, and no file is looked for at a fixed place.
- The file holds paths of the host: it is the host's, outside the repository.

### Finding the scenarios

The command already builds the index of projects and evaluates each test file that a label
names. Without a label it evaluates every `test.sexp` of the workspace.

**A scenario states how it is asked**, in its `defscenario`, as a required field, `:asked`,
with two values (TEST-ADR-0002):

- **`:with-workspace`**, of a run on the workspace: asked when no label is given, and may
  also be named; its passes are kept;
- **`:by-name`**, by name only: asked when its label is given, and then always run, never a
  hit. It is what a scenario says when its verdict depends on something that no key can hold:
  the network, a program of the host, a configuration that hides paths.

This takes the place of `gate.labels`, `on-demand.labels` and `hidden.labels`, and of the
suite `checks labels`, which existed because a scenario could be in no list.

### Where the passes live

In the directory that the line `passes` names, beside the store and the action index, all
three kept. Losing any of them costs runs and builds, never a wrong result. Nothing collects
the files of a pass that is no longer indexed: the store grows until something does.

## What a key must hold

A kept pass is a claim that the run would pass again. It is true only if the key holds
every input that the verdict depends on. Read in `reuse.md` and `planning.md`: four do not.

| # | Input | Today | What it takes | Cost |
|---|---|---|---|---|
| 1 | **The build configuration that a run is given**: the limits of the engine, the `environment` lines, the paths of the toolchain roots | its path alone is in the key, "and nothing of its bytes" | the input of the third kind carries the reference of its bytes | 40 lines and the vectors of the key; a new version of the key, so every kept pass is lost once; a key then depends on paths of the host, and a pass is of the hosts that have that configuration |
| 2 | **What the toolchain roots hold** | nothing. A run with a copy of the workspace has the catalog and the pins, and the engine checks each root against them. A run that reaches a compiler without that copy, as the cases behind the stand-in toolchain do, has nothing | until toolchains are packages: nothing more in a key (TEST-ADR-0002), and a change of what a root holds is followed by [a run from nothing](#a-run-from-nothing). After (M0011): a toolchain is a root that the package system installs, an input of the second kind that the key has already | none in the key; after M0011, each scenario states the toolchains that it needs (the open question of TEST-ADR-0002) |
| 3 | **What the test configuration hides** | `hidden-path` lines are in no key. `hidden-runs` passes only where the toolchains are hidden, every case that builds only where they are seen: one index cannot hold both | no key change: `hidden-runs` is **by name only**, asked with a configuration of its own. After M0011 it is a scenario whose environment has no toolchain, and of a run on the workspace again | one field of one scenario |
| 4 | **The host itself**: what the directories of the `PATH` hold (`git`, `gpgv`, `curl`), the network, the kernel | in no key, and no key can hold them | a scenario that depends on one is **by name only**. The base shell and utilities are trusted, as they are for a build (BUILD-ADR-0003) | the field, on the scenarios of `bootstrap/test.sexp` |

**Not in a key, by decision, and to state**: the installed `hlab-test`, `hlab-build` and
`hlab-package`. A key is the encoding of what a run takes in, as an action key is: a tool
that was wrong leaves passes that are wrong. That is what a run from nothing is for.

**In the key, and wider than "what changed"**: the copy of the workspace. 45 of the 51
scenarios of the build product have it, each file an input, so any change of any file of the
repository runs them all again: the README as the engine. Nothing is wrong, and "only what
changed" is then true of a change of a scenario or of a fixture, not of a source. Narrowing it
means that a content names the projects and the entries of the root that it copies
(TEST-ADR-0002): every one of those cases is read again. It is part of the first step.

## What the script starts besides

| Today, by `bootstrap/gate.sh` | In the model |
|---|---|
| the bootstrap | **nothing**: the engine is installed, the toolchain roots are named by its configuration |
| five builds of a product, which run the native tests as actions | **first, as today**: `hlab-build build --product P`, by whoever wants them, which reuses what did not change. **Then**: the build engine compiles them and `hlab-test` runs them, as runs of a program that states no class; they are found as the scenarios are, and the builds leave |
| the ten suites of `checks` | **scenarios** of the system tests of the test product: see below |
| the ownership program of the store | by hand, by whoever changes what it checks, until an environment has a second owner; then a scenario |
| the hidden request | `hidden-runs`, by name, with its configuration |
| `git archive`, the refusal of a checkout with changes | nothing: the command tests the workspace in which it is started |

### The test product judging itself

The cases of the suites of `checks` become scenarios of the system tests of the test product,
and the harness leaves (HOMELAB-ADR-0011). That needs no launcher, because **the command
that runs is not the command that is judged**:

- `hlab-test` is installed. It was judged when its own revision landed.
- What a run tests is the test command **that the workspace builds**, an artifact, as the
  cases of the engine test `built/hlab-build` and not the installed engine.
- The exception: a workspace that changes the interface between the command and the runner is
  tested by the `hlab-test` that it builds, installed first (TEST-ADR-0002).

**Not chosen**:

- a native harness that judges the test product from outside: "a second thing that tests"
  (HOMELAB-ADR-0011);
- a target whose test action runs the suites. It is where the native tests are today and
  leave from; and an action has neither the namespaces nor the tracing that the suites need
  stated as a capability of the host.

**Until those scenarios exist**, the ten suites are ten commands, run by whoever
changes the test product. That interval is the one place where a script would be written
again: it is the reason to do the two steps close together.

### Which engine builds

The installed `hlab-build` that the configuration names. `hlab-test` asks it for what the
scenarios name, and it builds what is missing. What the scenarios of the engine test is the
engine that it builds from the workspace.

- **When the row `seed` of `handoff` fails after a change of the engine's rules**, the
  installed engine is one revision late: the engine that it built and the engine that this
  one builds of itself differ. Install the workspace's engine and run again.
- **When the installed engine cannot read the workspace**, install a newer one; when none
  can, the seed gives one. Those are the only uses of the seed.

## A run from nothing

An act, not the routine: `hlab-test run` with a configuration whose `passes`, `store` and
`index` are directories that do not exist yet. Nothing else is special about it. It is for:

- a doubt about a key: a pass that should not be one;
- a change of the host that no key holds: a kernel, a base utility, and a toolchain root
  until toolchains are packages;
- a new `hlab-test`, `hlab-build` or `hlab-package` whose correction changes verdicts;
- the evidence of a milestone, when the owner wants it so.

## The name, and who installs it

`hlab-test`. A project of the homelab installs it on a host, so its name starts with `hlab-`.
It is a built package of `system/test-cli`, installed by the package system, as `hlab-build`
is. The runner is not installed: a scenario names it by label, and the build engine builds
it from the workspace.

## What is not needed any more

| Built or planned | Why it goes |
|---|---|
| the launcher in OCaml of the earlier draft of this document, and its eleven arguments | the test command knows what to run |
| `bootstrap/gate.sh` (197 lines) | the same; and nothing starts the bootstrap |
| `bootstrap:gate-order` (573 lines and its stand-ins) | there is no order to check |
| `gate.labels`, `on-demand.labels`, `hidden.labels`, and the suite `checks labels` | a scenario says how it is asked, and the command finds it |
| the rows `seed-evaluated` and `seed-planned` of `hidden-runs`, and the request that hides the entries of a run directory one by one | no test judges the engine of the seed |
| a new directory of passes for each request, and the rule that a scenario on demand is asked with a new one | the index is kept; a scenario by name is never a hit |
| the two generations of a landing, `E0` and `E1` | the engine is installed |

## The steps

1. **The test command run on the workspace**: the configuration file, the scenarios found,
   the field of a scenario, the index kept, inputs 1, 3 and 4, the copy of the workspace
   narrowed. `hlab-test` installed.
2. **The native tests as test runs, and the cases of the suites as scenarios**: the build
   engine runs no test.
3. With toolchains as packages (M0011): input 2, and `hidden-runs` as an ordinary scenario.

After step 1 a person runs one command for the scenarios, and builds the products for their
native tests. After step 2 a person runs one command.
