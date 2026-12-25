# test-testkit

The compiled tooling of the test product that exists for tests: a tracer of system calls, and
the checks that judge the test product from outside it.

**Everything is written**: the tracer, the four matrices, the small traced checks, the suites
of the readers and of the vectors, and the nineteen cases of the acceptance harness. This
document and those of `docs/` say what the project holds. The shell and Perl suites of the
test product that it replaces are [removed](docs/checks.md#removals), each with the table of
its verifier.

The project is the testkit of the product `test` (TEST-ADR-0001, "Projects of tests"), in
`system/` with the rest of the product, in OCaml with C stubs for the Linux calls that OCaml's
library lacks. It is never installed.

## Why it exists

The test product cannot be tested by itself: a runner that passes everything would pass a
scenario about itself. HOMELAB-ADR-0008 asks that a framework be checked from outside, and the
milestone M0007 that the known-bad corpus be checked by a harness independent of the runner.
That outside was shell and Perl. By the owner's decision of 2026-12-25 no test code stays in
shell or Perl: the outside is this project.

## The targets

| Target | Rule | Is | Export |
|---|---|---|---|
| `test-testkit:tracer` | `ocaml-binary`, output `tracer`, `:distribution :relocatable` | The [tracer](docs/tracer.md): runs a command, records the system calls of its processes and makes one fail, wait or die where it is told. The main artifact of the testkit. | `:public`: a scenario of any product may place it in an environment |
| `test-testkit:box` | `ocaml-binary`, output `box`, `:distribution :relocatable`, with the `unix` library of the toolchain, and `trace-library` for two of its C stubs: the reading of a directory, and the removal that crosses no mount | The [box](docs/box.md): what a scenario does in an environment that `/bin/sh` would otherwise be asked for, and a stand-in for another program. | `:public`, as the tracer |
| `test-testkit:box-units` | `ocaml-test` | The box, verb by verb, by a test program that is the box when it starts itself again: `tests/box_test.ml`. | none |
| `test-testkit:checks` | `ocaml-binary`, output `checks`, `:distribution :relocatable` | The [checks](docs/checks.md): the acceptance harness of the test command, the four fault matrices, the small traced checks and the encoders of vectors, one subcommand each. | none: it is started by its path |
| `test-testkit:trace-library` | `ocaml-library`, with every C stub of the project | What the two executables share: the tracer's engine and the reader of its output. | none |
| `test-testkit:units` | `ocaml-test` | The rule of linking, read in `build.sexp`: `tests/linking_test.ml`. | none |
| `test-testkit:host-units` | `ocaml-test` | What the harness observes of the host, on fixtures that the test program is when it starts itself again: `tests/host_test.ml`. | none |
| `test-testkit:sites-units`, `test-testkit:reader-units` | `ocaml-test` | The tables of sites, and the reader of traces: `tests/sites_test.ml`, `tests/reader_test.ml`. | none |
| `test-testkit:tracer-units` | `ocaml-test` | The tracer's engine, by its interface, on fixtures written in C that are linked into the test program: each record and each action of [its reference](docs/tracer.md#checks). | none |

- **A target is declared when its first source exists**, and names each of its test files by
  its path: the engine checks every target of a project, so one whose file is missing breaks
  the others, and a glob would pass over a test file that is not there. Until then the
  target is absent. `tracer` comes with `src/tracer.ml`, `tracer-units` with
  `tests/tracer_test.ml`, and each of the others with its one test file.
- **One test program, one target.** A test file has a `main` of its own, which prints its
  count and exits, and some start themselves again as their own fixtures: two cannot share an
  executable. The target of `tests/NAME_test.ml` is `NAME-units`; `units` alone keeps the
  name that it had, for the test of linking. Each has, with its test file, the sources that
  it tests.
- **Every C stub of the project is compiled into `trace-library`**, wherever its file lies: an
  executable of OCaml takes none. A stub file is named `NAME_stubs.c`, a name that no other
  has in the project: `src/suite_stubs.c`, `src/trace/trace_stubs.c`, `src/host/host_stubs.c`.
  The C fixtures of `tracer-units`, under `tests/tracer/`, are that target's own.
- **A test of this project reads the files of this project only**: that is the engine's rule
  for a test, and no rule links a data export. So nothing here that is built reads the
  vectors of the product: a suite of `checks` does, [at the gate](docs/checks.md#formats),
  where it is given the sources.

TEST-ADR-0001 gives a testkit one language and one main artifact. The language is OCaml. The
main artifact is the tracer, the tool that others may require; `checks` is what the product
needs for itself, and is one executable so that one rule of linking covers all of it.

## What it may link, and what it may not

**The rule is what makes the checks an outside.** It binds every source of this project.

| | |
|---|---|
| **May link** | The OCaml standard library and `unix`; the C stubs of this project. Nothing else of the workspace: `:links` names `trace-library` and no other label. |
| **May not link** | `test-engine:library`, `test-runner:library`, `test-backend-process:library`, any source of `test-cli`; `sexp-lang:library`; the store's binding. |
| **May not share** | A source file, a module or a generated table with a project of the product `test`. A reader of a format of the product is written here, from the format document. |
| **May run, as processes** | What it is given by path: the test command, `hlab-build`, `hlab-package`, the store's test tool, the tracer, and the test executables of the product that a matrix drives. `/bin/sh`, for a fixture. **Nothing found on a `PATH`**, with one exception that it does not start itself: [the tools of the host that a build needs](docs/checks.md#acceptance), which the acceptance harness links for the engine. |
| **May read** | The documents, the committed vectors and the fixtures of the product, as data. |
| **Decides by** | What it observes: a trace, a listing of `/proc`, a file, a clock of its own, a status. A class that the product printed is a thing to check, never the verdict. |
| **Is never** | A scenario, a test that a run of the test product starts, or a program that a runner executes. |

- **The build file shows the rule**: `checks` and `tracer` have `:links` of this project
  alone, and `:srcs` under this project alone. A reviewer reads it there; `units` has a case
  that reads `build.sexp` and fails on any label of another project of the product.
- **After the frame, the build file and `src/checks.ml` have one hand**: whoever joins the
  parts. A part that needs a target, a source added to one, a subcommand or an argument says
  so when it is delivered, and does not edit either file.
- The tracer is under the same rule though it judges nothing: it is what the matrices see
  with.
- What the checks do not need a library for: the report, the statement and the records of the
  product are lines of text; a run key and a pass entry are a few fixed fields; a digest is
  asked of the store's test tool, by a process.

## Sources

One directory for each part, so that each has one owner while it is written: the layout is
the contract between them.

| Path | Holds |
|---|---|
| `src/trace/` | The tracer's engine and its C stubs; the reader of its output |
| `src/tracer.ml` | The executable `tracer`: its command line |
| `src/box/` | The [box](docs/box.md): its verbs and the stand-in, in a module that `src/box.ml`, the executable, and the test both call. It shares nothing with the other directories but those two stubs, which are the frame's |
| `src/sites/` | The reader of the [tables of sites](docs/checks.md#the-tables-of-sites) and of what a matrix makes of them |
| `src/formats/` | The readers of the product's formats: report, statement, supervision and outcome records, pass entry, run key, host paths, the lines of the command |
| `src/host/` | What the harness observes of the host by itself: the reaper, the listings of processes, namespaces, mounts and files, the clock, the copy of a workspace; and the one way that a suite signals a process, by a descriptor of it once its number and its start time are checked |
| `src/supervision/`, `src/passes/`, `src/isolation/`, `src/runner/`, `src/small/` | One matrix each; `small` has the four small traced checks |
| `src/acceptance/` | The acceptance harness: one file for the frame, one for each group of cases |
| `src/vectors/` | The encoders of the binary vectors |
| `src/readers/` | The suite [`formats`](docs/checks.md#formats): the readers of `src/formats/` over the vectors of the product |
| `src/tracing/` | The suite [`tracer`](docs/checks.md#tracer): the executable `tracer` by its command line |
| `src/suite.ml`, `src/suite_stubs.c` | The [frame of a suite](docs/checks.md#the-frame-of-a-suite): its cases, its directory, its lines and its status |
| `src/checks.ml` | The executable `checks`: its subcommands, each a suite of one of the directories above |
| `tables/` | The tables of sites, one file for each documented sequence |
| `tests/` | The sources of `units` and `tracer-units`; `tests/tracer/` has the C fixtures of the second |

## How it is built and run

- **Built by the engine**, as every target: `hlab-build build … test-testkit:tracer
  test-testkit:checks` restores the two executables, each with its four siblings.
- **Started by whoever holds the gate of `main`**: today the handoff replay, in the step that
  runs the external suites of the test product; later `bootstrap/gate.sh`. Each subcommand is
  started once, with its arguments, and its exit status is its whole answer.
- **Never by a run**: no `test.sexp` names these targets as what a scenario runs. **The
  tracer and the box are the two that a scenario places in an environment**, as tools, by a
  content: those of other products, since the test product is [not tested by
  itself](#why-it-exists).
- **A test target leaves its directory as its owner can empty it**: a test that the engine
  runs, and that makes a directory without the right to write or to search, gives the right
  back before it ends, also when it fails. The engine clears its scratch before the next
  action and does not change a mode: one such directory left there fails every action after
  it, `unlink …: Permission denied`.
- **What the host must provide**: x86-64 Linux; unprivileged user, process, IPC and mount
  namespaces; permission for a process to trace its own children (`ptrace`), which is the
  default: where the kernel has Yama, `/proc/sys/kernel/yama/ptrace_scope` is 0 or 1;
  unprivileged `seccomp` filters, for one case of the supervision matrix; Linux 6.9
  or later, for the same matrix. No `strace` and no Perl.
- **What the product's own test executables need, which the suites start**: `/bin/sh`, for
  the fixture programs that stand for a runner; `flock` on the `PATH`, for the prepare mode
  of the request's test. And the builds of the acceptance harness need what the toolchain
  scripts start.

## Documents

| Document | Says |
|---|---|
| [`docs/tracer.md`](docs/tracer.md) | The tracer: its command line, its rules, its output, its limits |
| [`docs/box.md`](docs/box.md) | The box: its verbs, the stand-in and its plan, and what is to come |
| [`docs/checks.md`](docs/checks.md) | The frame of a suite; the tables of sites; each subcommand with its arguments and its cases; the readers of formats; the vectors; when a shell suite is removed |
