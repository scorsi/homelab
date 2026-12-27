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
| the build configuration, `:request :build-configuration` | For its line `environment PATH`: the programs of the host that the scripts need. |

A scenario never names a path of the workspace: what it reads of `bootstrap/` is in the copy.

## What a scenario is given

One environment, `host`, with a deadline of 60,000 ms for a command:

| At | Content | From |
|---|---|---|
| `box/` | [the box](../../system/test-testkit/docs/box.md) | `test-testkit:box` |
| `repo/` | the workspace of the request | `:request :workspace` |
| `host-config` | the build configuration of the request | `:request :build-configuration` |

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

## The support namespace

`bootstrap.cases`, in `tests/modules/cases.sexp`. `e` is the environment.

| Definition | Gives, or does |
|---|---|
| `(start-case e)` | Asks the box for its root, once, and reads `host-config`. A map: `:root`; `:repo`, `ROOT/repo`; `:bootstrap`, `ROOT/repo/bootstrap`; `:fixtures`, `ROOT/repo/bootstrap/tests/fixtures`; `:work`, `ROOT/work`; `:host`, the value of `environment PATH`. It fails the test when the configuration has not exactly one such line. |
| `(file-url path)` | `file://` and the path. **It fails the test when the path holds a byte that is not a letter, a digit or one of `._~/-`**: the script's helper encoded such a byte, and no root of an environment holds one. |
| `(script e case path name arguments)` | Starts `/bin/sh` on the script `name` of `tools/` with these arguments, with `PATH` set to `path` and nothing else. A map of its status and of its two streams. |
| `(run-directory result)` | The directory `RUN` of the line `Zig: RUN/zig/run.sh` of the standard output of a fetch. It fails the test when no line has that form. |
| `(write-pin e directory fixture)` | Writes into `directory` the two files of a pin of one artifact: `archive.sha256`, the bytes of `FIXTURES/pins/FIXTURE.sha256`, and `archive.url`, one line, the URL of `FIXTURES/pins/FIXTURE.tar.xz`. The directory is created when it is not there; files that are there are replaced. |
| `(stand-in e case name lines)` | Makes `ROOT/path/`, with the launcher of the box as `name`, its four other files and the plan of these lines; called again for another name, it adds it. It gives `ROOT/path`. |

`PIN` is `ROOT/repo/bootstrap/pins/zig-x86_64-linux`: the scripts take the names of the four
pins of the repository and no other, so a test puts its fixture in the place of one of them,
in the copy.

## `pins`

What `pins-check.sh` did: a pin that is exchanged while a fetch reads it, and a pin that
changes between two fetches. The script called the functions of `tools/common.sh`; the
scenario goes through `tools/fetch.sh`, which calls the same two, `snapshot_pin` and
`fetch_archive`, for the pin of Zig, and unpacks what it fetched.

**Fixtures**, in `tests/fixtures/pins/`, committed and never made again by a test:

| File | Is |
|---|---|
| `a.tar.xz`, `b.tar.xz` | Two archives of one directory, `fixture/`, with one file, `generation`, whose content is `A` and a line feed, or `B`. Made once by hand, with `tar -cJf`. |
| `a.sha256`, `b.sha256` | One line each: the SHA-256 of the archive, two spaces, `archive.tar.xz`. `DIGEST-A` and `DIGEST-B` below are those digests. |

Two tests. Each starts with `write-pin` of `PIN` with `a`.

**`generations`**: `ROOT/next` is written as a pin with `b`. A stand-in `cp` has the plan
`once ROOT/exchanged`, `exchange ROOT/next PIN`, `end`, `exec-in HOST cp`: the first copy
that the script makes exchanges the two pins, after the script entered the active one. Then
`fetch.sh ROOT/work zig-x86_64-linux`, with the `PATH` of the stand-in, then `HOST`.

| Shows | By |
|---|---|
| the pin was exchanged while it was read | `ROOT/exchanged` is there; `PIN/archive.sha256` now has the bytes of `b.sha256` |
| **a run has one generation of a pin, the one that was active when it started** | status 0; `RUN/pins/zig-x86_64-linux/archive.sha256` has the bytes of `a.sha256`, and `archive.url` beside it the URL of `a.tar.xz`; `RUN/zig/distribution/generation` is `A` |
| what was fetched is kept under its digest | `ROOT/work/cache/sha256/DIGEST-A` has the bytes of `a.tar.xz` |

**`new-key`**: `fetch.sh ROOT/work zig-x86_64-linux` with `HOST`; then `write-pin` of `PIN`
with `b`; then the same command again.

| Shows | By |
|---|---|
| the two fetches pass, each with its generation | status 0 twice; `generation` is `A` in the first `RUN` and `B` in the second, which are two directories |
| **a changed pin has a new key in the cache** | `ROOT/work/cache/sha256/DIGEST-B` has the bytes of `b.tar.xz` |
| the old entry is left as it was | `ROOT/work/cache/sha256/DIGEST-A` still has the bytes of `a.tar.xz` |

**What the script showed and the scenario does not**: a pin of three artifacts. The pin of
Zig has one, with two files, and the exchange falls before the copy of both. A mixed
generation of several artifacts is shown by nothing here.

## What is to come

| Script | Scenario | List |
|---|---|---|
| `zig-check.sh`, `zig-interrupt.sh` | `zig-fetch`: the refusals, the fallback of a URL, the reuse of the cache, a tampered archive and signature, the two interruptions | on demand, for `minisign` |
| `zig-replay.sh`, `rust-replay.sh`, `ocaml-replay.sh` | `zig-real`, `rust-real`, `ocaml-real` | on demand: the network |
| `rust-update-replay.sh` | `rust-update` | on demand: `gpgv`, the network |
| `build-replay.sh` | `chain` | on demand |
| `file-url.sh`, `restrict-path.sh` | none: `file-url` and `HOST` of the support | |
