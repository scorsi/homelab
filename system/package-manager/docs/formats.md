# Formats

Byte layouts of the package manager. They apply PACKAGE-ADR-0001 and
CONTENT-ADDRESSED-STORE-ADR-0001. A package and a candidate are **nodes** of the
[content-addressed store](../../../foundation/content-addressed-store/docs/canonical.md): an
ordered list of references, which the store traverses, and a payload, which the store never
interprets and whose layout is defined here.

This document is complete without any code: an encoder written from it alone produces the
[known-answer vectors](#known-answer-vectors).

## Conventions

Concatenate fields in the order shown. Integers are unsigned, fixed-width and little-endian.
There is no padding, terminator, optional field or trailing data. A decoder refuses unknown
tags and versions, wrong order, duplicates, truncation and unused bytes: every payload that it
accepts re-encodes to the same bytes.

- `u8` and `u32` are one and four bytes.
- `str` is `length:u32 | bytes`, restricted to valid UTF-8, with no Unicode normalization.
- `list<T>` is `count:u32 | T...`. "Sorted" means strictly increasing by the unsigned bytes of
  the named field, a proper prefix first, which therefore has no duplicates.
- Every payload starts with a header: the four ASCII bytes `HPKG`, `kind:u8`, `version:u8`.
  The (kind, version) pairs are `(1, 1)` package and `(2, 1)` candidate.
- A payload is at most 65,536 bytes, the store's limit for a node.
- **A payload holds no reference, no id, no path of a workspace, of a store or of an installed
  root, no time and nothing of the host that produced it.** Every reference is in the node's
  list of references, where the store's closure follows it. Paths in a payload are
  [tree paths](package-files.md#names), relative to the root of a package tree, with one
  exception: the path of a [capability](#package-node) is absolute, since it names what the
  platform provides outside every tree.
- The names of this document ([name, label, entry name, tree path, platform, command name of a
  built package](package-files.md#names)) are those of the package file reference.

A published format changes only by a new version, decided by an ADR. A decoder of this version
refuses every other one: how a later version is read beside this one is decided with that
version. The layout of the package node changed once under the version `(1, 1)`: the former one
listed the files of the tree. It was never published, so the version names the layout below alone
and nothing reads the former one.

## Package node

A package: its name, where its files come from, its platform, its commands and what its
artifacts need where they run. **The files of a package are in its tree and nowhere else.** The
payload states only what the tree does not say: it lists no file, no directory, no executable
flag and no blob.

**References**, in this order:

| Position | Kind | References |
|---|---|---|
| 0 | tree | The package tree: the files of the package, at their tree paths. |
| 1 to n | node | The package node of each required package, in the order of `requires`. |

**Payload:**

```
header(1, 1) | name:str | origin:u8 | platform:str | requires:list<str>
             | commands:list<str> | artifacts:list<artifact>
artifact    := path:str | requirements:list<requirement>
requirement := 1:u8 | name:str                      (beside)
             | 2:u8 | name:str | path:str           (capability)
```

| Field | Value |
|---|---|
| `name` | The label `PROJECT:PACKAGE` of the package. |
| `origin` | `1`: a built package. `2` is reserved for fetched packages, which this version refuses. No other value is defined. |
| `platform` | The platform that the package is for. |
| `requires` | The labels of the packages that this one requires, sorted. None is `name`. |
| `commands` | The tree paths of the commands of the package, sorted. The name of a command is the leaf of its path. |
| `artifacts` | The files of the package tree whose artifact states at least one requirement, sorted by `path`. A file whose artifact states none is not listed. |
| `artifact.path` | The tree path of the file. |
| `artifact.requirements` | What the artifact needs where it runs, as its rule backend stated it ([runtime requirements](../../build-engine/docs/rules.md#runtime-requirements)), in the canonical order below. At least one. |

- **The tree.** Reference 0 says which files the package has, where, which of them are
  executable and what their bytes are. A package tree of this version holds regular files,
  executable or not, and the directories that hold them:
  - it holds no symbolic link;
  - every directory but the root holds at least one entry, and the root holds none exactly when
    the package has no file;
  - every name is an [entry name](package-files.md#names), and the path of every entry a tree
    path;
  - it has at most 1,048,576 entries, counted as [its bound](#the-entries-of-a-package-tree) says.
- **Commands.** Each is the tree path of an executable file of the tree. No two have the same
  leaf. In a built package, each leaf is a command name of a built package: it starts with
  `hlab-`.
- **Artifacts.** Each `path` is the tree path of a file of the tree. An artifact without a
  requirement is not written: a payload that holds one is not canonical.
- **Beside.** `1 | name` on the artifact at `DIR/LEAF` says that the file needs, in `DIR`, a
  file named `name`: the tree holds a file at `DIR/name` (`name` alone when the artifact is at
  the root). `name` is an entry name and is not `LEAF`.
- **Capability.** `2 | name | path` says that the platform provides, at the absolute path
  `path`, what the capability `name` denotes. `name` is a name. `path` is `/` followed by a
  relative path: valid UTF-8 without NUL, with no empty, `.` or `..` component. A decoder checks
  this syntax. Nothing checks that the path exists or that it provides the capability: the node
  records what the artifact needs.
- **Order of requirements.** Beside requirements first, sorted by `name`; then capabilities,
  sorted by `name`, then by `path`. The list is strictly increasing in that order.
- **An empty package.** `requires`, `commands` and `artifacts` may each be empty.
- **Fetched packages.** The origin is in the node because what a decoder requires of a package
  depends on it: the prefix of commands is required of built packages only. Nothing else about
  a fetched package is defined: a payload whose origin is `2` is refused whatever follows.

### The payload and the tree

A decoder reads a payload and sees no tree. What a payload says of its tree, and what a package
tree must be, is checked by whoever has the tree, each statement against the one object that
makes it:

| Statement | Checked by |
|---|---|
| the tree is a package tree: no symbolic link, no empty directory below the root, names and paths that are entry names and tree paths | [installation](installation.md#trees), which reads the tree in the store before it writes anything. `candidate` writes no other tree ([writing](candidates.md#writing)). |
| the tree has at most 1,048,576 entries | installation, in the same step, as it walks the tree. `candidate`: [check 5](candidates.md#checks). |
| a command is an executable file of the tree | installation, in the same step. `candidate`: [check 4](candidates.md#checks), on the layout that it then writes. |
| the path of an artifact is a file of the tree | installation, in the same step. `candidate` lists only files that it places. |
| a beside requirement names a file of the directory of its artifact | installation, in the same step. `candidate`: [check 3](candidates.md#checks). |
| no path is provided by two packages of one root | installation: [collisions](installation.md#collisions). `candidate`: [check 6](candidates.md#checks). |

Within `commands` and within `artifacts` the decoder compares each path with the one before it,
for the order and for repetition, and the leaves of the commands with one another. It does not
ask whether one tree could hold all the paths that a payload names: a payload with the command
`hlab-a` and the artifact `hlab-a/b` decodes, although no tree holds a file at both. Installation
refuses it against its tree, as it refuses every other disagreement.

### Bounds

- A payload is at most 65,536 bytes. This bounds together the name, the platform, the labels of
  the required packages, the paths of the commands, and the artifacts that state requirements
  with those requirements. It does not bound the files of a package, which it does not list.
- A label takes at least 7 bytes of a payload, so the references of a package node,
  `1 + count(requires)`, stay far below the 65,536 that a node of the store may hold.
- What a tree of the store and a tree path are bounds each directory and each path: a directory
  holds at most 1,048,576 entries, a name has at most 255 bytes and a tree path at most 4,095
  bytes, so a file lies at most 2,048 levels deep.
- A package tree has at most [1,048,576 entries](#the-entries-of-a-package-tree) in all.
- The sizes of the files are bounded by no format.

#### The entries of a package tree

**A package tree has at most 1,048,576 entries (2^20).** The entries are its files and its
directories, each counted at every path where it appears:

- a file counts once for each path that leads to it, and so does a directory, which counts itself
  and then all that it holds;
- a tree object that several entries reference counts, with all that it holds, at each of them: a
  directory of 64 files referenced from 100 places counts 6,500 entries;
- the root directory of the package is no entry: the empty tree has 0 entries, and a tree with
  the one file `bin/hlab-one` has 2.

A tree with exactly 1,048,576 entries is accepted and one more is refused. `candidate` and
`install` count alike, so what one writes the other does not refuse for its count.

**Why it exists.** It guards against a defect, and is no limit for real packages: the package of
`hlab-build` has five files, and one with a hundred thousand would still be ten times below. The
objects of a store share what they hold, so that a few of them can describe more paths than any
machine can list: 30 trees, each with two entries that reference the next, describe over a
billion. The payload cannot reveal it, since it lists no file. A node like this comes from a
defect in what wrote it, and without a bound whoever walks its tree would exhaust the memory
before it could refuse anything.

- **The number** is that of the store for the entries of one directory
  ([canonical format](../../../foundation/content-addressed-store/docs/canonical.md)), on
  purpose: the project has one figure for "too many entries". It is part of the format, as the
  bound of the payload is: it is not configured, and changing it changes what a valid package
  is.
- **It is per package, not per candidate.** The multiplication happens inside one tree, where a
  path costs no object. A candidate cannot repeat a package: each label has one node, and each
  package its own node. The labels that a candidate names, and those that a package requires,
  are bounded by their payloads. A candidate that composes a whole system may legitimately have
  more entries in total than one package may.

### Decoding a package payload

The decoder reads the bytes in order and stops at the first fault. Its message is one of these;
`FIELD` is `name`, `origin`, `platform`, `requires`, `commands` or `artifacts`, the field of the
layout above that the decoder is reading, whatever the depth.

| Order | Fault | Message |
|---|---|---|
| 1 | more than 65,536 bytes | `payload exceeds 65536 bytes` |
| 2 | fewer than 6 bytes, or bytes 0 to 3 that are not `HPKG` | `not a package manager payload` |
| 3 | kind that is not `1` | `kind K is not a package` |
| 4 | version that is not `1` | `unknown package format version V` |
| 5 | the bytes end inside a field, or a [length or a count](#lengths-and-counts) exceeds the bytes that remain | `truncated FIELD` |
| 5 | a `str` that is not valid UTF-8 | `invalid UTF-8 in FIELD` |
| 6 | `name` that is not a label | `invalid package name` |
| 7 | `origin` `2` | `origin fetch is not implemented` |
| 7 | `origin` neither `1` nor `2` | `unknown origin N` |
| 8 | `platform` that is not a platform | `invalid platform` |
| 9 | an item of `requires` that is not a label | `invalid required package` |
| 9 | an item of `requires` that does not follow the one before it in sorted order | `required packages are not in canonical order` |
| 9 | an item of `requires` equal to `name` | `a package requires itself` |
| 10 | an item of `commands` that is not a tree path | `invalid command path` |
| 10 | a command that does not follow the one before it in sorted order | `commands are not in canonical order` |
| 10 | in a built package, a command whose leaf does not start with `hlab-` | `command LEAF of a built package does not start with hlab-` |
| 10 | in a built package, a command whose leaf starts with `hlab-` and is no command name of a built package | `invalid command name LEAF` |
| 10 | a command whose leaf is the leaf of an earlier command | `command LEAF is named twice` |
| 11 | `artifact.path` that is not a tree path | `invalid artifact path` |
| 11 | an artifact whose path does not follow the one before it in sorted order | `artifacts are not in canonical order` |
| 11 | an artifact whose count of requirements is `0` | `PATH states no requirement` |
| 11 | a requirement tag neither `1` nor `2` | `unknown requirement tag N` |
| 11 | a beside `name` that is not an entry name | `invalid beside name` |
| 11 | a beside `name` equal to the leaf of the artifact | `PATH requires itself beside it` |
| 11 | a capability `name` that is not a name | `invalid capability name` |
| 11 | a capability `path` that is not valid | `invalid capability path` |
| 11 | a requirement that does not follow the one before it in the canonical order | `requirements of PATH are not in canonical order` |
| 12 | bytes after `artifacts` | `trailing bytes` |

- Within one element, the faults are found in this order. For a command: truncation, UTF-8,
  validity, order, then prefix, name, twice.
- For an artifact, the exact sequence is:
  1. `artifact.path`: truncation, UTF-8, validity, order;
  2. the count of its requirements: truncation, then zero;
  3. each requirement in turn, read whole before its texts are checked:
     1. its tag: truncation, then an unknown tag;
     2. its `name`: truncation, then UTF-8;
     3. for a capability, its `path`: truncation, then UTF-8;
     4. the validity of `name`;
     5. for a capability, the validity of `path`; for a beside requirement, whether it names the
        artifact itself;
     6. its order.
- A capability whose `name` is not a name and whose `path` is not valid is therefore
  `invalid capability name`, and one whose `name` is not a name and whose `path` is not UTF-8 is
  `invalid UTF-8 in artifacts`.
- `PATH` and `LEAF` are written as they are; `N`, `K` and `V` in decimal.
- The decoder says nothing of the tree: that a command or an artifact is a file, that a command
  is executable and that a sibling exists are faults that
  [installation](installation.md#trees) finds and words.

### Lengths and counts

Both are checked as soon as their four bytes are read, before anything that follows, against the
number of bytes that remain in the payload after those four bytes:

- the length of a `str` that is greater than that number is `truncated FIELD`;
- the count of a `list` that is greater than that number is `truncated FIELD`, whatever the
  items are: every item has at least one byte. The real size of an item takes no part: a count
  that passes and that the bytes do not hold is found later, as the fault of the item where
  they end or stop being valid.

### References of a package node

A package node is valid when its payload decodes and its references match it. The faults are
looked for in the order of the table, and the references in ascending order of `I`: the first is
reported, alone. A wrong count is therefore reported whatever the kinds are.

| Fault | Message |
|---|---|
| the count of references is not `1 + count(requires)` | `N references, expected M` |
| reference 0 is not a tree reference | `reference 0 is not a tree` |
| reference `I`, from 1, is not a node reference | `reference I is not a node` |

That reference `I` is the package node of the `I`th label of `requires` is checked by whoever
reads the nodes: [installation](installation.md#nodes) reads each referenced node and compares
its `name`. That reference 0 is a package tree, and the one that the payload speaks of, is
checked by whoever reads the tree ([the payload and the tree](#the-payload-and-the-tree)).

## Candidate node

A candidate: the packages that were asked for, the platform they are for and the source
revision they were prepared at. It creates no generation.

**References**: the package node of each named package, in the order of `packages`. The packages
that these require are not references of the candidate: each package node references its own.

**Payload:**

```
header(2, 1) | platform:str | revision:str | packages:list<str>
```

| Field | Value |
|---|---|
| `platform` | The platform that the candidate was asked for. Every package of the candidate has it. |
| `revision` | The [source revision](candidates.md#the-source-revision) given when the candidate was asked: 1 to 255 bytes, each from `0x21` to `0x7e`. |
| `packages` | The labels of the named packages, sorted. At least one. |

### Decoding a candidate payload

| Order | Fault | Message |
|---|---|---|
| 1 | more than 65,536 bytes | `payload exceeds 65536 bytes` |
| 2 | fewer than 6 bytes, or bytes 0 to 3 that are not `HPKG` | `not a package manager payload` |
| 3 | kind that is not `2` | `kind K is not a candidate` |
| 4 | version that is not `1` | `unknown candidate format version V` |
| 5 | the bytes end inside a field, or a [length or a count](#lengths-and-counts) exceeds the bytes that remain | `truncated FIELD` |
| 5 | a `str` that is not valid UTF-8 | `invalid UTF-8 in FIELD` |
| 6 | `platform` that is not a platform | `invalid platform` |
| 7 | `revision` that is not a revision | `invalid revision` |
| 8 | no item in `packages` | `a candidate names at least one package` |
| 8 | an item of `packages` that is not a label | `invalid package name` |
| 8 | an item of `packages` that does not follow the one before it in sorted order | `packages are not in canonical order` |
| 9 | bytes after `packages` | `trailing bytes` |

`FIELD` is `platform`, `revision` or `packages`. An empty `packages` is found when its count is
read.

### References of a candidate node

The first fault is reported, in the order of the table, then in ascending order of `I`.

| Fault | Message |
|---|---|
| the count of references is not `count(packages)` | `N references, expected M` |
| reference `I`, from 0, is not a node reference | `reference I is not a node` |

## Encoding

The encoders write the layouts above and refuse a value that a decoder would refuse, with the
decoder's message: the bytes of a value are written only if they decode to that value. An
encoder does not sort: a value whose lists are not in canonical order is refused, as its bytes
would be.

## Known-answer vectors

`tests/vectors/` holds the committed vectors. The
[test tool's encoder](../../package-testkit/README.md#vectors-the-known-answer-vectors-made-again)
packs the fields directly from the tables below and shares no code with the package manager.

### Files

| File | Holds |
|---|---|
| `tests/vectors/accepted.tsv` | One line for each vector that the decoders accept. |
| `tests/vectors/refused.tsv` | One line for each vector that a decoder refuses. |

Both files are UTF-8 text, one vector on each line, fields separated by one tab, lines ended by
LF, no header line, no empty line, sorted by vector name.

`accepted.tsv`:

```
NAME TAB KIND TAB REFERENCES TAB PAYLOAD TAB NODE
```

- `NAME` is the name of the vector, from the lists below.
- `KIND` is `package` or `candidate`.
- `REFERENCES` is the references of the node, in order, each in its text form
  `KIND,SIZE,b3:HEX`, separated by one space; `-` for none.
- `PAYLOAD` is the payload in lowercase hexadecimal.
- `NODE` is the text form `node,SIZE,b3:HEX` of the reference of the store node that has these
  references and this payload: `SIZE` is the length of the node's canonical bytes
  (`HCAS | 3 | 1 | ref_count:u32 | refs | payload_length:u32 | payload`,
  [canonical format](../../../foundation/content-addressed-store/docs/canonical.md)) and `HEX`
  their BLAKE3-256 digest.

`refused.tsv`:

```
NAME TAB KIND TAB PAYLOAD TAB MESSAGE
```

- `KIND` is the decoder that the payload is given to, `package` or `candidate`.
- `PAYLOAD` is the bytes in lowercase hexadecimal; `-` for none.
- `MESSAGE` is the decoder's message, exactly.

The independent encoder computes BLAKE3 with the store's test tool. The
[`package-systemtest:vectors` scenario](../../package-systemtest/docs/cases.md#vectors) compares
both generated files with the committed files byte for byte.

The tests check that the encoders give `PAYLOAD` for each accepted vector, that the decoders
give back the value, that a node published with `REFERENCES` and `PAYLOAD` in a store has the
reference `NODE`, and that the decoders give `MESSAGE` for each refused vector.

### Fixed references

The vectors use these references. Each is the reference of an object whose canonical bytes are
given, so that an encoder computes it; none needs a store.

| Name | Object |
|---|---|
| `EMPTY-TREE` | The tree with no entry: the bytes `HCAS`, `02`, `01`, `00000000`. |
| `BLOB-A` | The blob of the one byte `61` (`a`). |
| `BLOB-B` | The blob of the one byte `62` (`b`). |
| `TREE-ONE` | The tree with one executable file `hlab-one` that references `BLOB-A`. |
| `TREE-TWO` | The tree with two executable files, `hlab-one` and `hlab-two`, that each reference `BLOB-A`. |
| `TREE-BIN` | The tree with one directory `bin` that references `TREE-ONE`. |
| `TREE-CASED-COMMANDS` | The tree with two directories: `A`, which references the tree with one executable file `hlab-z` that references `BLOB-A`; and `a`, which references the tree with one executable file `hlab-a` that references `BLOB-B`. |
| `TREE-CASED-ARTIFACTS` | The tree with two files that are not executable: `A`, which references `BLOB-A`, and `a`, which references `BLOB-B`. |
| `TREE-DATA` | The tree with one directory `données` (the name as UTF-8, `é` being `c3 a9`) that references `TREE-ONE`. |
| `TREE-FIVE` | The tree with the five files of the [table below](#accepted-package-vectors), each referencing `BLOB-A` when it is executable and `BLOB-B` otherwise. |

- **What depends on the trees**: a decoder sees no tree, so that a payload is accepted or refused
  does not depend on `REFERENCES`. The reference `NODE` does: it is the digest of a node that
  holds those references.
- The trees are those that the payloads describe: [installation](installation.md#trees) accepts
  each accepted package vector against its own tree.
- That a payload decodes says nothing of an installation. `candidate-two` decodes and its node is
  valid, but it cannot be installed: `kit:one` and `kit:top` have the same tree, and so both
  provide `hlab-one` ([collisions](installation.md#collisions)).

### Accepted package vectors

`P` below is the platform `x86_64-unknown-linux-gnu`. Every package is built (`origin` `1`).

| Vector | References | Payload |
|---|---|---|
| `package-empty` | `EMPTY-TREE` | name `kit:empty`, platform `P`, no required package, no command, no artifact. |
| `package-one` | `TREE-ONE` | name `kit:one`, platform `P`, no required package; one command `hlab-one`; no artifact. |
| `package-directory` | `TREE-BIN` | name `kit:nested`, platform `P`, no required package; one command `bin/hlab-one`; no artifact. |
| `package-commands` | `TREE-TWO` | name `kit:pair`, platform `P`, no required package; the commands `hlab-one` then `hlab-two`; no artifact. |
| `package-distribution` | `TREE-FIVE` | name `build-cli:hlab-build`, platform `P`, no required package; one command `hlab-build`; one artifact `hlab-build` with the five requirements below. |
| `package-artifacts` | `TREE-FIVE` | name `kit:several`, platform `P`, no required package; one command `hlab-build`; the artifact `hlab-build` with the requirement beside `libc.so.6`, then the artifact `hlab-build-real` with the requirements beside `libm.so.6` and capability `tls-roots` at `/etc/ssl/certs`, in that order. |
| `package-command-case-order` | `TREE-CASED-COMMANDS` | name `kit:cased-commands`, platform `P`, no required package; the commands `A/hlab-z` then `a/hlab-a`; no artifact. **The order is that of the bytes**: `A` is `41` and comes before `a`, `61`, although `hlab-z` comes after `hlab-a`. |
| `package-artifact-case-order` | `TREE-CASED-ARTIFACTS` | name `kit:cased-artifacts`, platform `P`, no required package; no command; the artifact `A` with the requirement beside `a`, then the artifact `a` with the requirement capability `posix-shell` at `/bin/sh`. |
| `package-requires` | `TREE-ONE`, then the node of `package-empty`, then the node of `package-directory` | name `kit:top`, platform `P`; requires `kit:empty` then `kit:nested`; no command; no artifact. |
| `package-platform` | `TREE-ONE` | as `package-one`, with the platform `aarch64-unknown-linux-gnu`. |
| `package-capabilities` | `TREE-ONE` | name `kit:caps`, platform `P`, no required package; one command `hlab-one`; one artifact `hlab-one` with the requirements capability `posix-shell` at `/bin/sh`, capability `posix-shell` at `/usr/bin/sh` and capability `tls-roots` at `/etc/ssl/certs`, in that order. |
| `package-utf8` | `TREE-DATA` | name `kit:data`, platform `P`, no required package; one command `données/hlab-one` (the path as UTF-8); one artifact `données/hlab-one` with the requirement capability `posix-shell` at `/bin/sh`. |

The files of `TREE-FIVE` are those of the relocatable distribution of `hlab-build`
([rule backends](../../build-engine/docs/rules.md#ocaml-archives-links-and-tests)). The payload
of `package-distribution` names one of them, its launcher, as its command and as its only
artifact; the four others state no requirement and appear in the tree alone:

| Entry of `TREE-FIVE` | Executable | In the payload of `package-distribution` |
|---|---|---|
| `hlab-build` | yes | the command; the artifact, with the requirements beside `hlab-build-real`, beside `ld-linux-x86-64.so.2`, beside `libc.so.6`, beside `libm.so.6` and capability `posix-shell` at `/bin/sh`, in that order |
| `hlab-build-real` | no | nothing |
| `ld-linux-x86-64.so.2` | yes | nothing |
| `libc.so.6` | no | nothing |
| `libm.so.6` | no | nothing |

### Accepted candidate vectors

| Vector | References | Payload |
|---|---|---|
| `candidate-one` | the node of `package-distribution` | platform `P`, revision `0123456789abcdef0123456789abcdef01234567`, packages `build-cli:hlab-build`. |
| `candidate-two` | the node of `package-one`, then the node of `package-requires` | platform `P`, revision `r1`, packages `kit:one` then `kit:top`. |
| `candidate-revision` | the node of `package-distribution` | as `candidate-one`, with the revision `!~`: the two bounds of the bytes of a revision. |

### Refused vectors

Each is made from an accepted vector by the one change stated, the rest of the bytes being
those of that vector, with every length and count that the change concerns adjusted unless the
change is the length or the count itself. The expected message is that of the fault in the
tables of the decoders.

Package payloads, from `package-distribution` unless another vector is named:

| Vector | Change | Message |
|---|---|---|
| `refused-empty` | no byte | `not a package manager payload` |
| `refused-magic` | the first byte is `58` | `not a package manager payload` |
| `refused-kind` | the kind is `2` | `kind 2 is not a package` |
| `refused-version` | the version is `2` | `unknown package format version 2` |
| `refused-version-zero` | the version is `0` | `unknown package format version 0` |
| `refused-header-only` | the first 6 bytes alone | `truncated name` |
| `refused-truncated-commands` | the last byte of the count of `commands` and everything after it removed: the payload ends after three bytes of that count | `truncated commands` |
| `refused-truncated-artifacts` | the last byte of the payload, which is the last byte of the capability path, removed | `truncated artifacts` |
| `refused-count` | the count of `artifacts` is `ffffffff` | `truncated artifacts` |
| `refused-requirement-count` | the count of requirements of the artifact is `ffffffff` | `truncated artifacts` |
| `refused-utf8` | the last byte of `name` is `ff` | `invalid UTF-8 in name` |
| `refused-name` | the name is `hlab-build` | `invalid package name` |
| `refused-fetch` | the origin is `2` | `origin fetch is not implemented` |
| `refused-origin` | the origin is `0` | `unknown origin 0` |
| `refused-platform` | the platform is `x86 64` | `invalid platform` |
| `refused-requires-order` | from `package-requires`, the two labels of `requires` exchanged | `required packages are not in canonical order` |
| `refused-requires-twice` | from `package-requires`, `requires` is `kit:empty` twice | `required packages are not in canonical order` |
| `refused-requires-self` | from `package-requires`, `requires` is `kit:top` alone | `a package requires itself` |
| `refused-command-path` | the command is `./hlab-build` | `invalid command path` |
| `refused-command-absolute` | the command is `/hlab-build` | `invalid command path` |
| `refused-command-utf8` | the last byte of the command is `ff` | `invalid UTF-8 in commands` |
| `refused-command-prefix` | the command is `ld-linux-x86-64.so.2` | `command ld-linux-x86-64.so.2 of a built package does not start with hlab-` |
| `refused-command-name` | from `package-one`, the command is `hlab-` | `invalid command name hlab-` |
| `refused-command-order` | from `package-commands`, the two commands exchanged | `commands are not in canonical order` |
| `refused-command-case-order` | from `package-command-case-order`, the two commands exchanged: `a/hlab-a` then `A/hlab-z` | `commands are not in canonical order` |
| `refused-command-same` | from `package-commands`, the commands are `hlab-one` twice | `commands are not in canonical order` |
| `refused-command-twice` | from `package-directory`, the commands are `bin/hlab-one` then `hlab-one` | `command hlab-one is named twice` |
| `refused-artifact-path` | the path of the artifact is `lib/../hlab-build` | `invalid artifact path` |
| `refused-artifact-absolute` | the path of the artifact is `/hlab-build` | `invalid artifact path` |
| `refused-artifact-order` | from `package-artifacts`, the two artifacts exchanged | `artifacts are not in canonical order` |
| `refused-artifact-case-order` | from `package-artifact-case-order`, the two artifacts exchanged, each with its requirement: `a` then `A` | `artifacts are not in canonical order` |
| `refused-artifact-twice` | from `package-artifacts`, the artifact `hlab-build` written twice in a row, before `hlab-build-real` | `artifacts are not in canonical order` |
| `refused-artifact-empty` | the five requirements of the artifact removed: its count of requirements is `0` | `hlab-build states no requirement` |
| `refused-requirement-tag` | the tag of the first requirement of the artifact is `3` | `unknown requirement tag 3` |
| `refused-beside-name` | the first requirement of the artifact is beside `a/b` | `invalid beside name` |
| `refused-beside-self` | the first requirement of the artifact is beside `hlab-build` | `hlab-build requires itself beside it` |
| `refused-capability-name` | the capability name is `Posix` | `invalid capability name` |
| `refused-capability-path` | the capability path is `bin/sh` | `invalid capability path` |
| `refused-requirement-order` | the capability of the artifact written first, before its four beside requirements | `requirements of hlab-build are not in canonical order` |
| `refused-requirement-twice` | the first requirement of the artifact written twice in a row | `requirements of hlab-build are not in canonical order` |
| `refused-file-list` | after `requires`, the bytes of the layout that listed files, for the same package: a list of the five files of `TREE-FIVE` in the order of the table above, each `path:str`, `executable:u8` (`01` when it is executable, `00` otherwise) and its list of requirements (the five of the launcher for `hlab-build`, none for the others), then the list of commands with `hlab-build` | `truncated commands` |
| `refused-trailing` | one byte `00` appended | `trailing bytes` |

`refused-file-list` is a payload of the layout that this one replaces, which listed the files of
the tree and was never part of a released revision. Read as this layout, its count of files is
a count of commands and its first command is `hlab-build`; the four bytes that follow, the flag
`01` and the first three bytes of the count `05000000`, are the length of a second command,
1,281, which the 208 bytes that remain do not hold. The vector fixes the message that this
payload gets; it does not say that every payload of that layout gets the same one.

Candidate payloads, from `candidate-two`:

| Vector | Change | Message |
|---|---|---|
| `refused-candidate-kind` | the kind is `1` | `kind 1 is not a candidate` |
| `refused-candidate-version` | the version is `0` | `unknown candidate format version 0` |
| `refused-candidate-platform` | the platform is empty | `invalid platform` |
| `refused-candidate-revision` | the revision is `r 1` | `invalid revision` |
| `refused-candidate-revision-empty` | the revision is empty | `invalid revision` |
| `refused-candidate-none` | no package | `a candidate names at least one package` |
| `refused-candidate-name` | the first package is `kit` | `invalid package name` |
| `refused-candidate-order` | the two packages exchanged | `packages are not in canonical order` |
| `refused-candidate-truncated` | the last byte removed | `truncated packages` |
| `refused-candidate-trailing` | one byte `00` appended | `trailing bytes` |
| `refused-candidate-as-package` | the payload of `candidate-two` given to the package decoder | `kind 2 is not a package` |

One vector, `package-distribution`, field by field, for whoever writes an encoder. The bytes of
each field are what the conventions give; the values are not repeated here as bytes, which
`accepted.tsv` holds:

| Field | Value |
|---|---|
| header | `48504b47` `01` `01` |
| `name` | `str` of `build-cli:hlab-build`, 20 bytes |
| `origin` | `01` |
| `platform` | `str` of `x86_64-unknown-linux-gnu`, 24 bytes |
| `requires` | `00000000` |
| `commands` | count `01000000`, `str` of `hlab-build` |
| `artifacts` | count `01000000`, then the one artifact |
| the artifact | `str` of `hlab-build`, count `05000000`, then `01` and `str` of each of the four names, then `02`, `str` of `posix-shell`, `str` of `/bin/sh` |

The payload has 203 bytes.
