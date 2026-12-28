# The scenarios of the bootstrap

`bootstrap/test.sexp`: the tests of the scripts of `bootstrap/tools/` and
`bootstrap/toolchains/`, asked of the test command by the labels `bootstrap:NAME`. They take
the place of the shell scripts of this directory, one scenario for each script or pair.

**`pins`, `zig-fetch`, `gate-order` and the five scenarios on real archives are written;
`zig-update` waits for `minisign`.** The scripts under test stay
in shell; a test of them is not written in shell.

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

**The three rules of every case hold here**, as [the engine's cases have
them](../../system/build-systemtest/docs/cases.md#three-rules):
no assertion counts or looks for a marker in a text that holds a path, a key or a digest,
and a new scenario is run once under a directory whose name holds its markers; every judge
has a control; a row fails in its own words.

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

**A root with a space would make two rows pass without looking**: "no `zig`" and "nothing
`started`", of `zig-fetch`, cut each line of a list at its first space. `file-url` refuses
such a root first, in every test that fetches: those two rows rest on it, and a test that
lists without fetching asks `file-url` for its root all the same.

## `pins`

What the shell test did: a pin that is exchanged while a fetch reads it, and a pin that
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
commands cannot see it. **It is dropped**, by the owner's decision of 2026-12-27, for that
reason: what no command can show is no part of what the commands are held to.
`pins-check.sh` is removed.

## What the support gains for the other scenarios

More definitions of `bootstrap.cases`, by its owner, before the scenarios below:

| Definition | Gives, or does |
|---|---|
| `(script-with e c environment file arguments)` | As `script`, for a script named by its path under `ROOT/repo`, as `bootstrap/tools/update.sh`, and with this environment, a map that holds `PATH`. `script` is it for a file of `tools/` and a `PATH` alone. |
| `(restricted-path e c names)` | Makes `ROOT/tools/`, a directory of stand-ins: one for each name of `names`, whose plan is `exec-in HOST NAME`; and one for each of `zig`, `rustc`, `ocamlopt`, `cc` and `gcc`, **the tripwires**, whose plan is `count ROOT/host-ran` and `exit 99`. It gives `ROOT/tools`: a `PATH` that has the named programs of the host and nothing else. It is what `restrict-path.sh` made. |
| `prerequisites` | The names that the scripts ask for: `sh`, `dirname`, `realpath`, `mkdir`, `mktemp`, `curl`, `sha256sum`, `mv`, `rm`, `cp`, `cat`, `chmod`, `tar`, `xz`, `env`, `uname`. |
| `(no-host-compiler e c row)` | Asserts, with the message of the row, that `ROOT/host-ran` is not there: no tripwire was started. |
| `(host-program e c name)` | The absolute path of the first executable file `name` in the directories of `HOST`. It fails the test, saying that the build configuration of the request has no such program, when there is none. |
| `(keep-tree e path)`, `(kept? e path)` | As [those of the engine's cases](../../system/build-systemtest/docs/cases.md#what-the-group-adds): a copy, and the lines of `modes`, compared after. |
| `(kept-as-recorded? e path)` | As `kept?`, without the lines of `modes`: whether `same-tree` finds the kept copy and the tree the same. It is what Git records of a tree: names, kinds, bytes, the targets of links, the owner-execute bit of each file. |
| `(kept-outside? e path below)` | As `kept?`, the lines of `modes` of `below` and of what is under it left out of the comparison: `below` is a path that the test wrote, and a line is of it when it starts with that path and a space or a `/`. |
| `(file-of e c path row)`, `(bytes-of e c path row)` | The text, or the bytes in hexadecimal, of a file that a row reads: [one that is not there fails the row](#what-a-scenario-is-given), with its message and the path. |

- **A fetch that is killed** has `:signal` 9 in its result, and no `:exit`.
- **"After" a test, in what follows, is: the test first does what that one does.** The
  tests of a scenario share nothing: each has its environment, new.
- A stand-in of `restricted-path` is started through its launcher, a script of `/bin/sh` by
  its absolute path: a `PATH` of stand-ins alone starts them.

## `zig-fetch`

What `zig-check.sh` and `zig-interrupt.sh` did that needs no signature: every check of
`tools/fetch.sh` on a fixture, and the arguments of `tools/update.sh`. In the gate.

**Nothing runs these checks today.** `zig-check.sh` stops after its second `PASS` line
since `cc0c2c7e`: the copy of the tree that it makes for itself leaves out
`toolchains/zig/c-run.sh`, which the fetch of Zig copies. And it is given a `minisign`,
which the host has not. The mistakes that these scenarios are held to were run against a
copy of the script with that file added, and with a verifier that stands in, without
cryptography.

**Fixtures**, in `tests/fixtures/zig/`, each with its `.digest`:

| File | Is |
|---|---|
| `zig-x86_64-linux-0.17.1.tar.xz` | An archive of one directory, `tool/`, with one file, `zig`, executable: a program of `/bin/sh` that **creates an empty file `started` beside itself**, writes `fetch unexpectedly ran the fixture compiler` on standard error and exits with 99. It is data: no test starts it. `DIGEST` is its digest, and `RELEASE` its path. |

`PIN` is that of Zig. `ABSENT` is the URL of `ROOT/absent/zig-x86_64-linux-0.17.1.tar.xz`,
where nothing is. `TOOLS` is `restricted-path` of `prerequisites`. A fetch is `fetch.sh WORK
zig-x86_64-linux` with the `PATH` `TOOLS`; each test has work directories of its own under
`ROOT/work`. Seven tests.

**`inputs`**: nothing is fetched. **`PIN` is written with the fixture first**, as in
`fallback-and-isolation`: a script that went on where it must refuse would fetch the
fixture, and not what the pin of the repository names, on the network.

| Shows | By |
|---|---|
| a fetch without its two arguments is refused | `fetch.sh` alone, then with one argument: status 2 each; standard error holds `usage: fetch.sh` |
| a pin that is none of the four is refused | `fetch.sh ROOT/work/unknown ../zig`: status 1; standard error holds `unsupported pin` |
| a program that the fetch needs and that is missing is named | with `restricted-path` of `prerequisites` without `xz`: status 1; standard error holds `missing prerequisite: xz` |
| nothing was started for any of them | `ROOT/work` holds no `zig` at any depth; no host compiler |

**`update-inputs`**: `update.sh`, whose refusals come before it starts its verifier. `SIG`
is any `file://` URL.

| Shows | By |
|---|---|
| a pin that is none of the four is refused | `update.sh ROOT/work/u ../zig`: status 1; `unsupported pin` |
| an update without its verifier, or without an archive, is refused | `update.sh ROOT/work/u zig-x86_64-linux SIG ABSENT`, then `… /nowhere/minisign SIG`: status 1 each; `usage: update.sh` |
| the verifier is an absolute path | `… minisign SIG ABSENT`: status 1; `absolute path` |
| the pin is as it was | `PIN`, kept before the four, is the same after them |

**`fallback-and-isolation`**: `PIN` is written with `archive.url` of two lines, `ABSENT`
then the URL of `RELEASE`, and the checksum line of `DIGEST`. One fetch.

| Shows | By |
|---|---|
| the second URL is taken when the first fails | status 0 |
| the launcher and the distribution are there, executable | `RUN/zig/run.sh` and `RUN/zig/distribution/zig` are files that their owner may execute |
| **nothing of the toolchain was started, and no compiler of the host** | no file `started` is under `ROOT/work`, at any depth: a start whose output was thrown away leaves it too; standard error has no line of the fixture's `zig`; no host compiler |

**`cache-reuse`**: a fetch, with the pin of `fallback-and-isolation`; then `archive.url`
is one line, `ABSENT`; then the fetch again, in the same work directory.

| Shows | By |
|---|---|
| an archive that was fetched is not fetched again | status 0 the second time, with no URL that answers |
| it is verified again, and unpacked anew | the second `RUN` is another directory, with its own `zig/distribution/zig` |

**`all-urls-fail`**: `archive.url` is `ABSENT` alone; a fetch in a new work directory.

| Shows | By |
|---|---|
| the fetch fails and says why | status 1; standard error holds `all archive URLs failed` |
| nothing was unpacked | the work directory holds no `zig` at any depth |

**`rejected-before-extraction`**: three states, each with a work directory of its own.
`TAMPERED` is a copy of `RELEASE` with one byte more, `!`, made by the test.

| State | The pin, and the cache |
|---|---|
| a tampered archive | `archive.url` is the URL of `TAMPERED`; the checksum line is that of `DIGEST` |
| a tampered entry of the cache | the pin of `RELEASE`; `WORK/cache/sha256/DIGEST` is a copy of `TAMPERED`, there before the fetch |
| a wrong checksum | `archive.url` is the URL of `RELEASE`; the checksum line is 64 zeros, two spaces and `archive.tar.xz` |

| Shows, for each | By |
|---|---|
| the fetch is refused for the checksum | status 1; standard error holds `archive checksum mismatch` |
| **nothing was unpacked** | the work directory holds no `zig` at any depth |
| a bad entry of the cache is left for whoever looks | for the second state: the entry still has the bytes of `TAMPERED` |

**`interrupted-cache`**: a fetch that is killed when it moves the archive into the cache,
before the move and after it. A stand-in `mv`, first on the `PATH`, then `TOOLS`: its plan
is `signal-parent SIGKILL`, `exit 0` for **before**; `run-in HOST mv`, `signal-parent
SIGKILL`, `exit 0` for **after**. The fetch moves one thing, the entry of the cache.

| Shows | By |
|---|---|
| the fetch was killed at that move | `:signal` 9 |
| **the cache has the whole archive or nothing** | before: `WORK/cache/sha256/DIGEST` is not there; after: it has the bytes of `RELEASE` |
| the fetch again, without the stand-in, passes on what was left | status 0, in the same work directory; the entry has the bytes of `RELEASE` |

## `zig-update`

What the two scripts did with a signature. **It is not written**: by the owner's decision
of 2026-12-27, `minisign` comes to the workstation later, and the scenario with it. What
follows is its specification, for then: on demand, since `update.sh` starts `minisign`, by
`host-program`.

**A known limit: nothing checks the signature of a pin today.**

- `zig-check.sh` and `zig-interrupt.sh` stay in this directory, as they are, for the part
  that signs. Neither runs to its end: both are given a `minisign`, which the host has
  not, and `zig-check.sh` [stops after its second `PASS` line](#zig-fetch) besides. Nothing
  starts them.
- What they checked without a signature is [`zig-fetch`](#zig-fetch), in the gate.
- An update of a pin is verified by hand, by whoever makes it, with the tool that the
  update procedure is given: the test of that procedure is what waits.

**Fixtures**, in `tests/fixtures/zig/`. They were signed once, by hand, with a key made for
them: **its secret part was never kept**, here or anywhere. A test signs nothing.

| File | Is |
|---|---|
| `fixture.pub` | The public key of that key. A test puts it in the place of `toolchains/zig/zig.pub`, in the copy. |
| `release.minisig` | The signature of `RELEASE`, whose trusted comment is `timestamp:1`, a tab, `file:zig-x86_64-linux-0.17.1.tar.xz`, a tab, `hashed`. |
| `wrong-version.minisig`, `wrong-platform.minisig`, `missing-file.minisig` | Signatures of `RELEASE` whose comment names `zig-x86_64-linux-0.17.0.tar.xz`, `zig-aarch64-linux-0.17.1.tar.xz`, or nothing after `file:`. |
| `other.pub` | The public key of another key, which signed nothing. |

An update is `update.sh ROOT/work/update zig-x86_64-linux MINISIGN SIGNATURE-URL
ARCHIVE-URL...`, with the `PATH` `TOOLS` of `prerequisites` and `cmp`. `NEXT` is what the
update of `RELEASE` publishes: `archive.url`, the URLs given, one a line, and
`archive.sha256`, the line of `sha256sum` for `archive.tar.xz`. Four tests; each starts
with `fixture.pub` in its place.

**`publishes`**: the update with `ABSENT`, then the URL of `RELEASE`.

| Shows | By |
|---|---|
| the update passes on the second URL | status 0 |
| **the pin is what was verified** | `PIN/archive.sha256` names `DIGEST` and `archive.tar.xz`; `PIN/archive.url` has the two URLs, in the order given |
| a fetch of that pin passes | the fetch of `fallback-and-isolation`: status 0 |

**`release-identity`**: after `publishes`, the update with each of the three signatures
whose comment is wrong, **and with the URL of `RELEASE` alone**: a pin that such an update
published would have one URL, and the pin that is there has two.

| Shows, for each | By |
|---|---|
| a signature that is good and names another release is refused | status 1; standard error holds `invalid Zig trusted comment` |
| the pin is as it was | `PIN`, kept before, is the same |

**`signature-failure`**: after `publishes`. The update with the URL of `TAMPERED`, renamed
so that it has the name of the release; then, `other.pub` in the place of the key, the
update with the URL of `RELEASE` alone, for the same reason.

| Shows, for each | By |
|---|---|
| an archive that the key did not sign, and a key that did not sign the archive, are refused | status 1; standard error holds `signature verification failed` |
| the pin is as it was | `PIN`, kept before, is the same |

**`interrupted-pin`**: the update that is killed when it publishes the pin, for a pin that
is not there and for one that is, before the move and after it: four states. The stand-in
`mv` is that of `interrupted-cache`; an update moves one thing, the pin. The pin that is
there is `PREVIOUS`: `archive.url` is `file:///previous`, and the checksum line is that of
another content, so that no file of it is one of `NEXT`.

| Shows | By |
|---|---|
| the update was killed at that move | `:signal` 9 |
| **the pin is one generation, whole** | before, a pin that was there: the same tree as `PREVIOUS`; before, none: `PIN` is not there; after: the same tree as `NEXT` |
| the update again passes, with what the killed one left | status 0, the staging directories of the first left where they are; `PIN` is the same tree as `NEXT` |

## The scenarios on real archives

**On demand**: they fetch what the pins of the repository name, from the network. Each has
its own deadline. `HOME` and `TMP` are two empty directories of the case, given to every
command as `HOME` and `TMPDIR`, with `LC_ALL=C` and the `PATH` `TOOLS` of `prerequisites`.
`ROOT/repo` is kept before the first command of each.

A command of an environment reaches the network: the process backend shares that of the
host, and the scripts fetch with the `curl` of the configured `PATH`.

Three rows are those of each, and are not repeated below:

| Shows | By |
|---|---|
| no compiler of the host was started | no host compiler |
| nothing was written in the home or in the temporary directory of the caller | `HOME` and `TMP` are empty |
| **the checkout is as it was** | `ROOT/repo` is the same after the last command |

**One row more is that of the four that fetch or build**, `zig-real`, `rust-real`,
`ocaml-real` and `chain`, right after their first command, which passes:

| Shows | By |
|---|---|
| **the command leaves one run directory, the one that it names** | `only-run` of `ROOT/work` gives a directory, and it is `RUN`, the one whose path the command printed or whose launcher the test starts: `ROOT/work` holds no second `run.*`, an empty one included |

- **Every `run.*` is counted**, not those alone that hold a launcher: two of the scripts
  counted so because they looked for the launcher by a pattern, and a second directory
  that is empty passed them. `only-run` fails the row for none and for two, in the words
  of the row.
- It is asked after the first command alone: a command that is started again makes a
  directory of its own, which the rows of `zig-real` already tell from the first.
- `rust-update` has no such row: the script that it replaces counted none.

<a id="zig-real"></a>**`zig-real`**, one test, 600,000 ms: `fetch.sh ROOT/work zig-x86_64-linux`.

| Shows | By |
|---|---|
| the fetch of the pinned release passes | status 0; `RUN/zig/run.sh` and `RUN/zig/distribution/zig` are executable |
| a damaged entry of the cache is refused, and nothing is unpacked | the first byte of `ROOT/work/cache/sha256/D` becomes `00`, by `patch`, `D` being the digest of the pin; the fetch again: status 1; `archive checksum mismatch`; `ROOT/work` has one `run.*` that holds a `zig`, the first |

<a id="rust-real"></a>**`rust-real`**, one test, 1,800,000 ms: `fetch.sh ROOT/work rust-x86_64-linux
zig-x86_64-linux`; then `RUN/rust/run.sh --edition=2024 --target=x86_64-unknown-linux-gnu`,
with `--crate-type=bin` and with `--test`, on `tests/fixtures/real/hello.rs`, copied into
the case, each with `-o`.

| Shows | By |
|---|---|
| the fetch passes and leaves the launcher | status 0; `RUN/rust/run.sh` is executable |
| the compiler makes a program that runs with nothing | the program, started with an empty environment, prints `Hello, Rust!` |
| and a test that passes | the test, likewise, prints a line that starts with `test result: ok. 1 passed` |

<a id="ocaml-real"></a>**`ocaml-real`**, one test, 1,800,000 ms: `fetch.sh ROOT/work ocaml-x86_64-linux
zig-x86_64-linux`; then `RUN/ocaml/run.sh -o hello hello.ml`, on
`tests/fixtures/real/hello.ml`.

| Shows | By |
|---|---|
| the fetch passes and leaves the launcher | status 0; `RUN/ocaml/run.sh` is executable |
| the compiler makes a program that runs with nothing | the program, started with an empty environment, prints `Hello, OCaml!` |

<a id="rust-update"></a>**`rust-update`**, one test, 1,800,000 ms; it starts `gpgv`, by `host-program`. `PINS` is
`ROOT/repo/bootstrap/pins/rust-x86_64-linux`, kept before. An update is `update.sh WORK
rust-x86_64-linux GPGV ARCHIVE-URL STD-URL`.

| Shows | By |
|---|---|
| **the update of the pinned release gives the pin of the repository** | with the two URLs of `PINS`: status 0; **`PINS` is the same as Git records a tree**, by `kept-as-recorded?`: the names, the kinds, the bytes, and the owner-execute bit of each file |
| an archive that was changed is refused | a mirror in the case: the two archives and their `.asc`, fetched by `curl` of `HOST`, the one program of the host that a test of this file starts itself. One byte of a copy of the first becomes `01`, at 4096; the update with it and its `.asc`: status 1; `signature verification failed`; `PINS`, kept anew before the command, is the same, **every mode included** |
| an archive of another release is refused | the first archive and its `.asc` under the name of version `0.0.1`: status 1; `archive is not`; `PINS`, kept anew before the command, is the same, every mode included |

- **An update that passes gives the pin other modes, and the first row does not ask for
  them.** `update.sh` works under a file mode mask of `077`, set by `setup_run` of
  `tools/common.sh`; `publish_pin` makes a new directory beside the pin with `mktemp -d`,
  copies the files of the pin into it, and exchanges it with the pin. The pin of the
  repository, `0755` with files of `0644` in a checkout, is `0700` with files of `0600`
  after it, with the same bytes. Git records the owner-execute bit of a file and no other
  bit: `git status` is empty after such an update, which is what the script that this
  scenario replaces looked at. Nothing forbids those modes; they are **a behaviour of the
  script that is observed, and reported to the owner**, not a row.
- **A refused update is held to every bit**: it must not reach `publish_pin`, and a pin
  whose modes it changed was touched. The pin is kept again before each of the two, since
  the first row left it with other modes.
- **The row of the checkout**, [common to the five](#the-scenarios-on-real-archives), is
  for this scenario: `ROOT/repo` is the same as Git records a tree, and the modes of its
  entries are the same but those of `PINS` and of what is below it, by `kept-outside?`.

<a id="chain"></a>**`chain`**, one test, 5,400,000 ms: `build.sh ROOT/work zig-x86_64-linux rust-x86_64-linux
ocaml-x86_64-linux`. `WS` is a copy of `ROOT/repo` made before it.

| Shows | By |
|---|---|
| the chain passes | status 0 |
| it says where the library and the engine are, and they are there | the lines `Content-addressed store library: RUN/libcontent_addressed_store.a` and `Build engine: RUN/build-engine/hlab-build`; the first is a file that is not empty, the second is executable |
| the launchers and the policy of the C runtime are there | `RUN/zig/run.sh`, `RUN/zig/c-run.sh`, `RUN/rust/run.sh`, `RUN/ocaml/run.sh` are executable; the line `glibc runtime policy: RUN/glibc-runtime/env.sh`, a file that is not empty |
| **the run directory holds no cache and no tool of a later stage** | none of `RUN/cas-test-tool`, `RUN/zig/global-cache`, `RUN/zig/local-cache`, `RUN/zig/.zig-cache`, `RUN/.zig-cache`, `RUN/.rust-work` is there, nor `home` or `tmp` under `RUN/zig`, `RUN/rust`, `RUN/ocaml` |
| the engine runs with nothing of the bootstrap | with an empty environment, `RUN/build-engine/hlab-build evaluate --config CONFIG --workspace WS --emit ROOT/bundle`: status 0, and the bundle is not empty. `CONFIG` is the five lines of the script: the version 3, the three limits, and `language-library foundation/sexp-lang` |

## `third-party/fetch.sh`: no scenario

By the owner's decision of 2026-12-27, `third-party/` is left as it is: it is temporary
code, which the package manager will manage, and it goes with that. **No scenario is
written for `third-party/fetch.sh`**, and its test script,
`third-party/tests/fetch-check.sh`, stays in shell, untouched, outside the migration of the
tests. Nothing in this directory is for it: no fixture, no stand-in, no label.

## `gate-order`

What nothing else shows of [`bootstrap/gate.sh`](../../system/test-cli/docs/gate.md): that
it starts its nine steps in their order, each with its arguments, and stops at the first
that fails. **It runs the gate on stand-ins**: `build.sh`, the two engines, the ownership
program, `checks` and the test command are stand-ins of the box, each of which records how
it was started; nothing is built. It is written.

**On demand, with a build configuration of its own.** The gate reads the checkout with
`git` and makes its `PATH` with `ln`; the `PATH` of the gate's build configuration has the
bootstrap's prerequisites alone. The scenario is asked with a configuration whose
`environment PATH` names a directory that has `git` and `ln` besides, [and with a
directory of passes that is
new](../../system/test-cli/docs/gate.md#a-new-directory-of-passes): a pass that was
stored with the two programs there is a hit where they are not.

| Test | Shows |
|---|---|
| `prerequisites` | `git` and `ln` are on the `PATH` of the build configuration: under the gate's own configuration it fails, with the name of the one that is not, and says to ask with such a configuration |
| `order-and-arguments` | the gate exits with status 0; the starts are those of [the table](../../system/test-cli/docs/gate.md#what-it-does-in-order), each once and in that order; the bootstrap has a `PATH` of the prerequisites and of the five tripwires, an empty `HOME` and `TMPDIR`; the build configuration has its ten lines; every build and the two requests have one store, one index, one scratch and that configuration; the ownership program is started in an empty directory, with the `PATH` of the host; the ten suites have their arguments, each a work directory of its own; the two requests have the labels of their lists, the second engine, a work directory and a directory of passes of their own, which is not there before; **the test configuration of the second is that of the first and its `hidden-path` lines**; what each program wrote is in a file of `WORK`; no tripwire was started |
| `failure-before-the-suites`, `failure-from-the-suites` | a stand-in that exits with 1, at each step in turn: the gate exits with status 1, and nothing after that step is started |
| `refusals` | a checkout with a file that is not tracked, then with one that is staged, then with a tracked file that is modified; a `WORK` that is the checkout, and one inside it; each program of the host taken away in turn: status 2, one line, nothing started. And the control: the same checkout, `PATH` and `WORK`, with nothing wrong, start, and every step follows |

- **The `hidden-path` lines** are one for each entry of the run directory of the bootstrap
  but `build-engine`, as [the hidden
  request](../../system/test-cli/docs/gate.md#the-hidden-request) has them: the stand-in of
  `build.sh` makes a run directory with three entries, and the test requires a line for
  two of them.
- **The checkout after the gate**, in `order-and-arguments`: `git status --porcelain
  --untracked-files=all` of the checkout prints nothing, and `git rev-parse HEAD` prints the
  revision of before the gate. The gate writes under `WORK` alone. It is what the replay
  asked of its own run at its end, and what no landing shows: the gate looks at the
  checkout before its first step and not after its last.
- **Not checked**: the values of the three limits, and the names of the files of `WORK`.
- **What is lost by asking on demand**: the gate does not check its own order at each run.

## What becomes of each script

| Script | Scenario | List |
|---|---|---|
| `pins-check.sh` | `pins`; its second snapshot of one pin is [dropped](#pins) | gate |
| `zig-check.sh`, `zig-interrupt.sh` | `zig-fetch`, for what needs no signature. **They stay** for what signs: [`zig-update` is not written](#zig-update) | gate; none |
| `zig-replay.sh` (removed) | [`zig-real`](#zig-real) | on demand: network |
| `rust-replay.sh` (removed) | [`rust-real`](#rust-real) | on demand: network |
| `ocaml-replay.sh` (removed) | [`ocaml-real`](#ocaml-real) | on demand: network |
| `rust-update-replay.sh` (removed) | [`rust-update`](#rust-update) | on demand: `gpgv` and network |
| `build-replay.sh` (removed) | [`chain`](#chain) | on demand: network, and more than an hour |
| `third-party/tests/fetch-check.sh` | none: [it stays as it is](#third-partyfetchsh-no-scenario), outside the migration | |
| `file-url.sh`, `restrict-path.sh` | none: `file-url` and `restricted-path` of the support | |

The five real-archive replays were removed after this comparison:

| Probes | Verified revision | Both | Script alone | Scenario alone | Neither |
|---|---|---:|---:|---:|---:|
| 22 planted mistakes | `e18d51f0` | 20 | 0 | 2 | 0 |
| An extra empty run directory under each of `zig-real`, `rust-real`, `ocaml-real` and `chain` | `06ec3ddb` | 2 (`rust-real`, `chain`) | 0 | 2 (`zig-real`, `ocaml-real`) | 0 |

**What the scripts showed and these scenarios do not**: that `git status` of the checkout
is empty before and after. A scenario has a copy, with no repository: it compares the copy
with itself, every entry and every mode.
