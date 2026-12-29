# The scenarios of the store

[`test.sexp`](../test.sexp) declares the store's black-box scenarios. They use its test tool
as processes that open a store anew each time. They replace the source replay, the published
table check, the caller replays and all but the ownership check of the store's shell suite,
which is removed. That check is [one native case](#the-one-native-case-ownership).

**They are written**, one namespace for each under `tests/modules/`, and are asked with the workspace.
A test file is a file of the test system wherever it lies (HOMELAB-ADR-0010): these
scenarios name the runner and the box, which are of `system/`, and that is no dependency of
the store on them
([planning](../../../system/test-engine/docs/planning.md#asking-the-build-engine)).

- The namespaces are `content-addressed-store.NAME`, under `tests/modules/`.
- **A command is an argument vector**, of the test tool, of a test executable or of [the
  box](../../../system/test-testkit/docs/box.md), and never a line of `/bin/sh`.
- Each scenario states how it is asked: all are `:asked :with-workspace`.

**The three rules of every case hold here**, as [the engine's cases have
them](../../../system/build-systemtest/docs/cases.md#three-rules):
no assertion counts or looks for a marker in a text that holds a path, a key or a digest,
and a new scenario is run once under a directory whose name holds its markers; every judge
has a control; a row fails in its own words.

## What a scenario is given

One environment, `store`:

| At | Content | From |
|---|---|---|
| `store-tool/cas-test-tool` | the store's test tool | `content-addressed-store-testkit:tool` |
| `box/` | the box | `test-testkit:box` |

`callers` has two more, targets of this project: `caller/`, from `caller`, and `binding/`,
from `ocaml-binding-test`, each with its `test` and the two streams of its run by the engine.
`published-table` gets `canonical.tsv` and `canonical.md` under `canonical/`, from
`content-addressed-store:canonical-table`. Only `source-replay` gets a workspace copy, at `repo/`.
No scenario receives the toolchain declaration and pins.

**The support namespace** is `content-addressed-store.cases`, in `tests/modules/cases.sexp`:
a case with its directory and its store; the test tool, alone or as the program of a
`start` of the box; the reference and the path of an object; `damage`; what `quarantine/`
holds. Its definitions are its author's: the file is their reference.

**To damage an object** is to change its last byte, with `patch`, at the path that its
reference gives: `STORE/objects/KIND/HH/b3:HEX`. "It names the object" is: the command fails
and its standard error holds the `b3:HEX` of the object. `verify` is `cas-test-tool verify
STORE check`. The last byte becomes `00`, or `01` when it was `00`, and **every other byte
of the object is as it was**: the test reads the file after the change.

**A reference does not depend on the store.** The script put one content in four stores
and compared the references; each test here has its own stores and compares within them.
No row is missing for it: `published-table` holds the id of each published content against
a constant, in a store of its own, and the first test of `corruption` does so for the
empty one.

## `corruption`

**Copies**: none; each test makes its input files.

Three tests, on a tree of one file.

| Test | Does | Shows |
|---|---|---|
| `flipped-and-repaired` | For the blob, then for the tree: damages it; `read`; `verify`; puts the same content again, `put-blob` or `import` | `read` and `verify` name the object, and leave its bytes as they are; the put gives the same reference; **the damaged bytes are kept in `quarantine/`**; `verify` then passes |
| `dedup-rechecks` | Damages a blob, then `put-blob` of its content at once | the same reference; the damaged bytes in `quarantine/`; `verify` passes: a put does not trust a copy that is there |
| `explicit-quarantine` | Imports the tree and damages its blob; `verify STORE quarantine`; `verify`; `put-blob`; `verify`. Then a file `tmp/leftover`; `verify`; removes it; `verify` | the quarantine names the object, and the object is gone from its place, its bytes in `quarantine/`; `verify` names it, as missing; the put repairs; a leftover of `tmp/` fails `verify` by its name and is left there |

And, in the first: `cas-test-tool hash-blob` of an empty input is
`b3:af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262`.

## `concurrency`

**Copies**: none; the racers work on files and trees made by the tests.

Two tests. **The processes start together**: each is a stand-in `racer`, whose plan is `wait
DIR/start 10000` and `exec` of the test tool; one command starts the eight, writes
`DIR/start`, and waits for each.

| Test | Does | Shows |
|---|---|---|
| `competing-repairs` | A damaged blob; eight `put-blob` of its content at once | each prints the reference; **one of them, and one only, says on standard error that it repaired**, with the name of the object; `quarantine/` holds one file, the damaged bytes; `verify` passes |
| `overlapping-writers` | Two trees, `a` and `b`, with 33 files of the same content and one of their own; eight `import` at once, four of each | `verify` passes; the four of a tree print one reference; each, materialized, has its own file and the common one byte for byte |

## `special-files`

**Copies**: none; the test makes the tree and binds `/dev/null` into it.

One test. `import` of a tree in which a character device stands for a file: the test tool is
started with `/dev/null` bound on `device-source/nested/device`, by [`bound` of the
box](../../../system/test-testkit/docs/box.md#for-the-stores-cases-a-bound-file-a-pause-and-modes).
It fails; its standard error holds `special files cannot be imported:` and the path.

**Ownership**: that `import` ignores the owner and the group of a file is [the one check of
the store that is no scenario](#the-one-native-case-ownership).

## `crash`

**Copies**: none; the test makes the forest and the acknowledged blob.

One test: a kill during a publication, 32 times. The tree is 192 directories of one file.
The reference of the first, `d0`, is learned by importing it alone into a store of its own;
`T` is the path of that object in the store of a round. The delays are those of the script:
`seed` from 1709, `(seed * 25173 + 13849) mod 65536` at each round, and `seed mod 8000`
microseconds.

A round, on a new store that holds one blob, `ACK`, in one command: `start DIR/imp --` the
import of the tree; `await-file T 5000`; `pause` of the delay; `signal DIR/imp SIGKILL`;
`wait DIR/imp 5000`.

| Shows | By |
|---|---|
| the import was killed while it published | `imp.status` is `signaled SIGKILL`; `imp.out` is empty: no reference was printed |
| **what was there is still there** | `read` of `ACK` gives its bytes |
| a leftover is reported, and is nothing worse | when `tmp/` holds something: `verify` fails, and names each entry; they are removed |
| the store is whole | `verify` passes |

## `source-replay`

**Copies**: projects `["content-addressed-store"]` for its `src/` tree and `src/lib.rs`; entries `[]`; fixtures `[]`.

Two tests, on `SRC`, `repo/foundation/content-addressed-store/src`.

| Test | Does | Shows |
|---|---|---|
| `round-trip` | `import` of `SRC`; `materialize` of its reference, `writable` then `readonly`; `import` of the writable copy | each copy is the same tree as `SRC`; **its modes are the store's**: `444` for a file, with `111` more for a directory and for a file whose source is executable by its owner, and `200` more in the writable copy, by `modes` of the box; the copy gives the reference of `SRC`: times are no part of it |
| `corruption-and-repair` | `put-blob` of `SRC/lib.rs`; damages the object; `read`; `verify`; `put-blob` again; `verify`; `read` | the two name the object; the same reference; `verify` passes; the bytes of the file |

## `published-table`

**Copies**: none; the two canonical files are artifacts of `content-addressed-store:canonical-table`.

One test. The table of `docs/canonical.md` that
starts with `| Object | Canonical hex | Id |` has one row for each line of
`tests/canonical.tsv`, in its order, with its three fields: a line of the fixture that has
not exactly three fails it. A row whose hex is `-` has no byte: an empty file is written
for it, and its id is checked as the others are. And each row that has bytes is
what it says: the bytes, written with `write-bytes` and put in a store, have the id of the
row. The scenario reads the two files and cuts them with `split-lines` and `split` of the
language; the box and the test tool have what the rest needs, and no verb is added.

## `callers`

**Copies**: none; the executables and their recorded streams are artifacts.

Two tests replace the caller replays formerly run by the store's shell verifier.

| Test | Does | Shows |
|---|---|---|
| `c-caller` | Runs `caller/test` in a new directory, with an empty environment; then `verify` of `DIRECTORY/c-store` | its two streams are those that the engine recorded for the same executable; **the store that a C caller made through the ABI is one that the store's own tool accepts** |
| `ocaml-binding` | Runs `binding/test` likewise | its two streams are those that the engine recorded |

The two test executables are bound to the toolchains of the host, which an environment
shows: the request does not hide them.

**A bound of time ends what hangs, and measures nothing.** A run of `caller/test` takes ten
seconds alone, and took more than 45,000 ms when three requests ran at once: 60,000 would
still measure the machine. `callers` alone has the deadline of [a case that
compiles](../../../system/build-systemtest/docs/cases.md#the-deadline-of-a-case), 240,000
ms, and each of its two runs a bound of 180,000 ms.
## The one native case: `ownership`

**`import` ignores the owner and the group of a file**: the reference of a tree is the same
whoever owns its files. The check needs a file whose owner, then whose group, is not that of
the process that imports it, each alone: two user ids and two group ids. A command of an
environment has one of each, so no scenario makes it. By the owner's decision of 2026-12-27
it is **one native program, the only form of this check**, in the place of the store's
shell suite, which is removed.

| | |
|---|---|
| Label | `content-addressed-store-testkit:ownership` |
| Rule | `rust-binary`, of `src/ownership.rs` in the testkit; output `ownership` |
| Links | `content-addressed-store:lib`: it calls the library, and starts no tool |
| Built | by the engine, with the product: every build of `--product content-addressed-store` |
| **Run** | **by hand, by whoever changes what it checks**: nothing starts it, and `hlab-test` does not. In an empty directory, with the `PATH` of the host and `LC_ALL=C` alone: [the command](../README.md#build-and-check). It prints one line, `PASS import ignores owner and group`, and its status 0 is its verdict |

- **Why a program, and not a test of the build**: the rule of a Rust test runs what it
  compiles, in an action, and the `PATH` of an action has neither `unshare`
  nor `newuidmap` nor `newgidmap`. A binary is built and restored, and a person runs it
  where those programs are, as it ran the shell check.
- **A build of the product does not run it**: whoever builds the store alone starts it by
  hand, as [the README](../README.md#build-and-check) says.

**A second owner** is a user namespace in which the ids 0 and 1 are both mapped: the host's
`unshare --user --map-auto --map-root-user`, started by its name with an argument vector and
no shell, which asks the host's `newuidmap` and `newgidmap` for the subordinate ids of the
user. Under it the program starts **itself** again, with one variable in its environment,
`HLAB_CAS_OWNERSHIP_WORK`, that names the work to do; started so, it does that work and
nothing else.

| Step | Does | Shows |
|---|---|---|
| `prepared` | In its working directory: a new store, `ownership`, by the library; a directory `owner-source` with one file, `file`, `unchanged` and a line feed, with the mode `644`. `import` of the directory | a reference, `R` |
| `probe` | Under `unshare`: a file is created, then given the owner and group `1:0`, `0:1`, `0:0` | it exits with status 0: **the host gives a process two ids**. Otherwise the program **fails**, with the words `probe: this host cannot give a process a second owner: ` and what `unshare` wrote |
| `inside`, under `unshare` | Reads the owner, the group and the mode of `file`; then, for `1:0` and for `0:1`: gives `file` that owner and that group, reads them back, and imports `owner-source` into the same store; then gives `0:0` back | before any change `file` is `0:0` with the mode `644`; **after each change it is what was asked, with the mode `644`**: the control, since a change that did not take would pass the next row; **each import gives `R`** |
| `outside` | | the program under `unshare` exited with status 0; a failure inside is given with what it wrote. Then the one line of standard output, and the status 0 |

- **It does not skip.** The script printed `SKIP` and went on where the host could not map
  subordinate ids; a check that passes without looking is one that nothing makes. A host
  without `unshare`, without the two helpers, or without subordinate ids for its user
  fails, with those words. The workstation has the three.
- **A row fails in its own words**: a failure starts with the name of its step, and has the
  owner and the group that were asked.
- The owner and the group are changed by the standard library, and read by it: no program
  of the host but `unshare` is started, and nothing is a line of `/bin/sh`.
- **What was shown of it**: the planted mistake of the store's list, a file marked
  executable when its owner is not the process's, fails the program at `inside`, and
  passes a variant of the program that does not change the owner: the control is what
  finds it. That mistake stops at `1:0`. **A second one, of the group alone**, a file
  marked executable when its group is not the process's, is what shows that the step
  `0:1` sees something: until it is run, nothing shows it.
- <a id="to-be-carried"></a>**To be carried: this check is automated by nothing, and that is
  a debt.** By the owner's word of 2026-12-29 it is delayed: started by hand until an
  environment of the test system can give a command a second owner, and carried then.
  - **What blocks it**: a run of the test product, and a command of an environment, is in a
    user namespace that maps one user and one group; the host's `newuidmap` and `newgidmap`
    have no effect there. A second id can only come from outside the run, by the supervision
    of the test product, with a host that has subordinate ids: a change of its contract
    (TEST-ADR-0001, "Supervision", "Host capabilities") and of its most closely held code.
  - **Where it is planned**: the rootfs environment of the milestone M0009, which proposes
    that such an environment give a command a second owner where the host has subordinate
    ids; this check then becomes a test of [`special-files`](#special-files) on the rows
    above, and the program leaves.
  - **Until then, whoever changes `import`, or what the store reads of a file's owner, group
    or mode, starts the program and says so in the report of the change.** A change of the
    store that nobody ran it for is not shown to keep this property.
- **What a scenario could show today, and does not**: `bound` of [the
  box](../../../system/test-testkit/docs/box.md#for-the-stores-cases-a-bound-file-a-pause-and-modes)
  puts a file of `/proc`, which the process does not own, on a file of the tree: an owner
  and a group that are both foreign, at once. It is not written: the check has one form,
  and the program varies each alone, as the script did.
