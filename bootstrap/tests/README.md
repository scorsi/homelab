# The scenarios of the bootstrap

`bootstrap/test.sexp`: the tests of the scripts of `bootstrap/tools/` and
`bootstrap/toolchains/`, asked of the test command by the labels `bootstrap:NAME`. They take
the place of the shell scripts of this directory, one scenario for each script or pair.

**They are specified and not written**, and as far as the support and the first scenario,
`pins`. The scripts under test stay in shell; a test of them is not written in shell.

- `bootstrap/` holds no build file: it is no project, and [a test file needs
  none](../../system/test-engine/docs/test-files.md#a-test-file-needs-no-build-file).
- The namespaces are `bootstrap.NAME`, at `tests/modules/NAME.sexp`; the fixtures are under
  `tests/fixtures/`.
- A scenario is in the gate when its label is in `bootstrap/gate.labels`; the others are in
  `bootstrap/on-demand.labels`, and are asked for by hand.

## What a scenario may name

| Named | Is |
|---|---|
| `test-cli:runner`, `test-testkit:box` | **Targets, which are public**: a test file without a build file has no target of its own and sees no export to a product. |
| a package of the workspace | Allowed, as for every scenario. None of these scenarios needs one. |
| the copy of the workspace, `:request :workspace` | Where everything of `bootstrap/` is: the scripts, the pins, the fixtures. |
| the build configuration, `:request :build-config` | For its line `environment PATH`: the programs of the host that the scripts need. |

A scenario never names a path of the workspace: what it reads of `bootstrap/` is in the copy.

## What a scenario is given

One environment, `host`, with a deadline of 60,000 ms for a command:

| At | Content | From |
|---|---|---|
| `box/` | [the box](../../system/test-testkit/docs/box.md) | `test-testkit:box` |
| `repo/` | the workspace of the request | `:request :workspace` |
| `host-config` | the build configuration of the request | `:request :build-config` |

- **The script under test is that of the copy**, started as `/bin/sh
  ROOT/repo/bootstrap/tools/NAME.sh ARGUMENT...`: an argument vector. It finds its checkout
  from its own path, so the pins that it reads and publishes are those of the copy, which a
  test changes freely.
- **Its `PATH` is stated by the test**: `HOST`, the value of the line `environment PATH` of
  `host-config`, alone or after a directory of stand-ins. Nothing else is in its
  environment. A compiler of the host is no part of `HOST` on the gate's host; a scenario
  that must see that none was started puts stand-ins of their names first, which count.
- **The work directory is `ROOT/work`**, or a directory below it: outside the checkout,
  which is `ROOT/repo`, as the scripts require.
- No command is a line of `/bin/sh`: a command is a script under test, a verb of the box,
  or a program that a script left.
- A scenario has a soft deadline of 60,000 ms and a grace of 5,000 ms, the limits `:depth
  512`, `:memory-bytes 67108864` and `:processor-ms 5000`, and 268,435,456 bytes for its
  runner: those of `pins`, which the others take unless their section says otherwise.
- **A fixture is named from `bootstrap/tests/fixtures/`**: `pins/a.tar.xz`.

**A row fails in its own words.** The message of each assertion is the first column of its
row. A file that a row reads and that is not there fails that row, with its message and the
path, and is no error of the reading; the status of a command is asserted, with its row,
before anything that the command left is read. A reader of a failure knows which sentence
of this document is false without reading the test.

## The support namespace

`bootstrap.cases`, in `tests/modules/cases.sexp`. `e` is the environment.

| Definition | Gives, or does |
|---|---|
| `(start-case e)` | Asks the box for its root, once, and reads `host-config`. A map: `:root`; `:repo`, `ROOT/repo`; `:bootstrap`, `ROOT/repo/bootstrap`; `:fixtures`, `ROOT/repo/bootstrap/tests/fixtures`; `:work`, `ROOT/work`; `:host`, the value of `environment PATH`. It fails the test when the configuration has not exactly one such line. |
| `(file-url path)` | `file://` and the path. **It fails the test when the path holds a byte that is not a letter, a digit or one of `._~/-`**: the script's helper encoded such a byte, and no root of an environment holds one. |
| `(script e case path name arguments)` | Starts `/bin/sh` on the script `name` of `tools/` with these arguments, with `PATH` set to `path` and nothing else. A map of its status and of its two streams. |
| `(run-directory result)` | The directory `RUN` of the line `Zig: RUN/zig/run.sh` of the standard output of a fetch that passed. It fails the test when no line has that form. |
| `(only-run e work)` | The one directory `run.*` of a work directory, for a command that failed and printed none. It fails the test when there is none, or two. |
| `(write-pin e directory artifacts)` | Writes into `directory` the files of a pin. `artifacts` is a vector of `[ARTIFACT FILE FIXTURE]`: for each, `ARTIFACT.sha256` is one line, the digest of the fixture, two spaces and `FILE`, the name that the script gives what it fetches; `ARTIFACT.url` is one line, the URL of the fixture. The directory is created when it is not there, and **emptied when it is**: a pin holds what the test wrote and nothing of the repository's. |
| `(stand-in e case name lines)` | Makes `ROOT/path/`, with the launcher of the box as `name`, its four other files and the plan of these lines; called again for another name, it adds it. It gives `ROOT/path`. |

`PIN` is `ROOT/repo/bootstrap/pins/zig-x86_64-linux`: the scripts take the names of the four
pins of the repository and no other, so a test puts its fixture in the place of one of them,
in the copy.

## `pins`

What `pins-check.sh` did: a pin that is exchanged while a fetch reads it, and a pin that
changes between two fetches. The script called the functions of `tools/common.sh`, with a
pin of three artifacts that no command knows. **The scenario goes through `tools/fetch.sh`**,
which calls the same two functions, `snapshot_pin` and `fetch_archive`: once for the pin of
Zig, which has one artifact, and, when it is asked for Rust, for the pin of the C runtime
too, which has three.

**Fixtures**, in `tests/fixtures/pins/`, committed and never made again by a test. Each has
beside it `NAME.digest`: its SHA-256, 64 digits and a line feed.

| File | Is |
|---|---|
| `a.tar.xz`, `b.tar.xz` | Two archives of one directory, `fixture/`, with one file, `generation`, whose content is `A` and a line feed, or `B`. Made once by hand, with `tar -cJf`. `DIGEST-A` and `DIGEST-B` are their digests. |
| `a-libc6`, `a-zlib1g`, `a-libgcc-s1`, and the three of `b-` | Six files of one line, `A:libc6` and so on: they stand for packages, and are never unpacked. |

The pin of Zig of a generation is `[["archive" "archive.tar.xz" "a.tar.xz"]]`, or with `b`.

Three tests. Each starts with `write-pin` of `PIN` with `a`.

**`generations`**: `ROOT/next` is written as a pin with `b`. A stand-in `cp` has the plan
`when-argument archive.sha256`, `exchange ROOT/next PIN`, `mark ROOT/exchanged`, `end`,
`exec-in HOST cp`: **the copy that takes the snapshot, and no other**, exchanges the two
pins, after the script entered the active one. A plan that exchanged at the first copy,
whichever it was, passed with a snapshot that went around the stand-in: a later copy made
the exchange. Then `fetch.sh ROOT/work zig-x86_64-linux`, with the `PATH` of the stand-in,
then `HOST`.

| Shows | By |
|---|---|
| the pin was exchanged by the copy that read it | `ROOT/exchanged` is there; `PIN/archive.sha256` now names `DIGEST-B` |
| **a run has one generation of a pin, the one that was active when it started** | status 0; `RUN/pins/zig-x86_64-linux/archive.sha256` names `DIGEST-A`, and `archive.url` beside it the URL of `a.tar.xz`; `RUN/zig/distribution/generation` is `A` |
| what was fetched is kept under its digest | `ROOT/work/cache/sha256/DIGEST-A` has the bytes of `a.tar.xz` |

**`several-artifacts`**: the exchange falls between two artifacts of one pin. `GLIBC` is
`ROOT/repo/bootstrap/pins/glibc-runtime-x86_64-linux`.

- The pin of Rust is written with `archive`, as `archive.tar.xz`, from `a.tar.xz`, and
  `rust-std`, as `rust-std.tar.xz`, from `b.tar.xz`: it is fetched and never unpacked.
- `GLIBC` is written with `libc6`, `zlib1g` and `libgcc-s1`, as `libc6.deb` and so on, from
  the three files of `a-`; `ROOT/next`, the same from those of `b-`.
- The stand-in `cp` has the plan `when-argument libc6.sha256`, `exchange ROOT/next GLIBC`,
  `mark ROOT/exchanged`, `end`, `exec-in HOST cp`: one copy of the script has that
  argument, the first of the three of that pin.
- Then `fetch.sh ROOT/work rust-x86_64-linux zig-x86_64-linux`, with the `PATH` of the
  stand-in, then `HOST`. `RUN` is `only-run` of `ROOT/work`.

| Shows | By |
|---|---|
| the pin was exchanged after its first artifact was reached | `ROOT/exchanged` is there; `GLIBC/zlib1g.sha256` now names the digest of `b-zlib1g` |
| **every artifact of a pin is of one generation** | in `RUN/pins/glibc-runtime-x86_64-linux/`, the three `.sha256` name the digests of `a-libc6`, `a-zlib1g` and `a-libgcc-s1`, and the three `.url` their URLs; `RUN/libc6.deb`, `RUN/zlib1g.deb` and `RUN/libgcc-s1.deb` have the bytes of those three |
| the script went through its fetches, and stopped where it first asks the compiler | status 1; the last line of standard error is `unreadable Debian package: libc6.deb`: the Zig of the fixture has no program, and `RUN/zig/distribution/generation` is `A` |

**`new-key`**: `fetch.sh ROOT/work zig-x86_64-linux` with `HOST`; then `write-pin` of `PIN`
with `b`; then the same command again.

| Shows | By |
|---|---|
| the two fetches pass, each with its generation | status 0 twice; `generation` is `A` in the first `RUN` and `B` in the second, which are two directories |
| **a changed pin has a new key in the cache** | `ROOT/work/cache/sha256/DIGEST-B` has the bytes of `b.tar.xz` |
| the old entry is left as it was | `ROOT/work/cache/sha256/DIGEST-A` still has the bytes of `a.tar.xz` |

**What the script showed and the scenario does not**: a second snapshot of one pin in one
run, which must not be the first one kept. The script called `snapshot_pin` twice itself.
No command of the bootstrap does: each takes one snapshot of each pin, in a run directory
that is new. A mistake there changes nothing that a command does, so a test of the
commands cannot see it. **It waits for the owner**, and `pins-check.sh` stays until then.

## What is to come

| Script | Scenario | List |
|---|---|---|
| `zig-check.sh`, `zig-interrupt.sh` | `zig-fetch`: the refusals, the fallback of a URL, the reuse of the cache, a tampered archive and signature, the two interruptions | on demand, for `minisign` |
| `zig-replay.sh`, `rust-replay.sh`, `ocaml-replay.sh` | `zig-real`, `rust-real`, `ocaml-real` | on demand: the network |
| `rust-update-replay.sh` | `rust-update` | on demand: `gpgv`, the network |
| `build-replay.sh` | `chain` | on demand |
| `file-url.sh`, `restrict-path.sh` | none: `file-url` and `HOST` of the support | |
