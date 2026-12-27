# The scenarios of the store

[`test.sexp`](../test.sexp) declares the store's black-box scenarios. They use its test tool
as processes that open a store anew each time. They replace the source replay, the published
table check, the caller replays and all but the ownership check in `tests/process.sh`.
`tests/verify.sh` builds the product and runs that remaining shell check.

**They are written**, one namespace for each under `tests/modules/`, and are of the gate.
A test file is a file of the test system wherever it lies (HOMELAB-ADR-0010): these
scenarios name the runner and the box, which are of `system/`, and that is no dependency of
the store on them
([planning](../../../system/test-engine/docs/planning.md#asking-the-build-engine)).

- The namespaces are `content-addressed-store.NAME`, under `tests/modules/`.
- **A command is an argument vector**, of the test tool, of a test executable or of [the
  box](../../../system/test-testkit/docs/box.md), and never a line of `/bin/sh`.
- A scenario is in the gate when its label is in the gate's list.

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
| `repo/` | the workspace of the request | `:request :workspace` |

`callers` has two more, targets of this project: `caller/`, from `caller`, and `binding/`,
from `ocaml-binding-test`, each with its `test` and the two streams of its run by the engine.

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

Three tests, on a tree of one file.

| Test | Does | Shows |
|---|---|---|
| `flipped-and-repaired` | For the blob, then for the tree: damages it; `read`; `verify`; puts the same content again, `put-blob` or `import` | `read` and `verify` name the object, and leave its bytes as they are; the put gives the same reference; **the damaged bytes are kept in `quarantine/`**; `verify` then passes |
| `dedup-rechecks` | Damages a blob, then `put-blob` of its content at once | the same reference; the damaged bytes in `quarantine/`; `verify` passes: a put does not trust a copy that is there |
| `explicit-quarantine` | Imports the tree and damages its blob; `verify STORE quarantine`; `verify`; `put-blob`; `verify`. Then a file `tmp/leftover`; `verify`; removes it; `verify` | the quarantine names the object, and the object is gone from its place, its bytes in `quarantine/`; `verify` names it, as missing; the put repairs; a leftover of `tmp/` fails `verify` by its name and is left there |

And, in the first: `cas-test-tool hash-blob` of an empty input is
`b3:af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262`.

## `concurrency`

Two tests. **The processes start together**: each is a stand-in `racer`, whose plan is `wait
DIR/start 10000` and `exec` of the test tool; one command starts the eight, writes
`DIR/start`, and waits for each.

| Test | Does | Shows |
|---|---|---|
| `competing-repairs` | A damaged blob; eight `put-blob` of its content at once | each prints the reference; **one of them, and one only, says on standard error that it repaired**, with the name of the object; `quarantine/` holds one file, the damaged bytes; `verify` passes |
| `overlapping-writers` | Two trees, `a` and `b`, with 33 files of the same content and one of their own; eight `import` at once, four of each | `verify` passes; the four of a tree print one reference; each, materialized, has its own file and the common one byte for byte |

## `special-files`

One test. `import` of a tree in which a character device stands for a file: the test tool is
started with `/dev/null` bound on `device-source/nested/device`, by [`bound` of the
box](../../../system/test-testkit/docs/box.md#for-the-stores-cases-a-bound-file-a-pause-and-modes).
It fails; its standard error holds `special files cannot be imported:` and the path.

**Ownership check**: `tests/process.sh` still checks that `import` ignores the owner and group
of a file. It varies the two independently, which a scenario cannot do in its single-user
environment. The script reports a skip if it cannot map and use subordinate IDs. Its migration
waits for the owner's decision.

## `crash`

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

Two tests, on `SRC`, `repo/foundation/content-addressed-store/src`.

| Test | Does | Shows |
|---|---|---|
| `round-trip` | `import` of `SRC`; `materialize` of its reference, `writable` then `readonly`; `import` of the writable copy | each copy is the same tree as `SRC`; **its modes are the store's**: `444` for a file, with `111` more for a directory and for a file whose source is executable by its owner, and `200` more in the writable copy, by `modes` of the box; the copy gives the reference of `SRC`: times are no part of it |
| `corruption-and-repair` | `put-blob` of `SRC/lib.rs`; damages the object; `read`; `verify`; `put-blob` again; `verify`; `read` | the two name the object; the same reference; `verify` passes; the bytes of the file |

## `published-table`

One test. The table of `repo/foundation/content-addressed-store/docs/canonical.md` that
starts with `| Object | Canonical hex | Id |` has one row for each line of
`tests/canonical.tsv`, in its order, with its three fields: a line of the fixture that has
not exactly three fails it. A row whose hex is `-` has no byte: an empty file is written
for it, and its id is checked as the others are. And each row that has bytes is
what it says: the bytes, written with `write-bytes` and put in a store, have the id of the
row. The scenario reads the two files and cuts them with `split-lines` and `split` of the
language; the box and the test tool have what the rest needs, and no verb is added.

## `callers`

Two tests replace the caller replays formerly run by `verify.sh`.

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