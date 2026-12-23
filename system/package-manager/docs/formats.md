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

A format changes only by a new version, decided by an ADR. A decoder of this version refuses
every other one: how a later version is read beside this one is decided with that version.

## Package node

A package: its name, where its files come from, its platform, the layout of its tree, its
commands and what each artifact needs where it runs.

**References**, in this order:

| Position | Kind | References |
|---|---|---|
| 0 | tree | The package tree: the files of the package, at their tree paths. |
| 1 to n | node | The package node of each required package, in the order of `requires`. |

**Payload:**

```
header(1, 1) | name:str | origin:u8 | platform:str | requires:list<str>
             | files:list<file> | commands:list<str>
file        := path:str | executable:u8 | requirements:list<requirement>
requirement := 1:u8 | name:str                      (beside)
             | 2:u8 | name:str | path:str           (capability)
```

| Field | Value |
|---|---|
| `name` | The label `PROJECT:PACKAGE` of the package. |
| `origin` | `1`: a built package. `2` is reserved for fetched packages, which this version refuses. No other value is defined. |
| `platform` | The platform that the package is for. |
| `requires` | The labels of the packages that this one requires, sorted. None is `name`. |
| `files` | Every regular file of the package tree, sorted by `path`. No file's path is a directory of another file's path. |
| `file.path` | The tree path of the file. |
| `file.executable` | `1` when the entry of the tree is an executable file, `0` otherwise. |
| `file.requirements` | What the artifact needs where it runs, as its rule backend stated it ([runtime requirements](../../build-engine/docs/rules.md#runtime-requirements)), in the canonical order below. |
| `commands` | The tree paths of the commands of the package, sorted. The name of a command is the leaf of its path. |

- **The tree and the files.** `files` describes the tree at reference 0 completely: the tree
  holds exactly these regular files, each at its path with its executable flag, in directories
  that exist only to hold them. A version 1 package tree holds no symbolic link and no empty
  directory. A payload cannot be checked against its tree by a decoder, which sees no tree:
  [installation](installation.md#the-staging-directory) checks it on the staged files, before
  the root exists.
- **Beside.** `1 | name` on the file at `DIR/LEAF` says that the file needs, in `DIR`, an entry
  named `name`. `name` is an entry name, is not `LEAF`, and `DIR/name` is the path of a file of
  `files` (`name` alone when the file is at the root).
- **Capability.** `2 | name | path` says that the platform provides, at the absolute path
  `path`, what the capability `name` denotes. `name` is a name. `path` is `/` followed by a
  relative path: valid UTF-8 without NUL, with no empty, `.` or `..` component. A decoder checks
  this syntax. Nothing checks that the path exists or that it provides the capability: the node
  records what the artifact needs.
- **Order of requirements.** Beside requirements first, sorted by `name`; then capabilities,
  sorted by `name`, then by `path`. The list is strictly increasing in that order.
- **Commands.** Each is the path of a file of `files` whose `executable` is `1`. No two have
  the same leaf. In a built package, each leaf is a command name of a built package: it starts
  with `hlab-`.
- **An empty package.** `files`, `commands` and `requires` may each be empty. Reference 0 is the
  empty tree exactly when `files` is empty, whatever the two other lists hold.
- **Fetched packages.** The origin is in the node because what a decoder requires of a package
  depends on it: the prefix of commands is required of built packages only. Nothing else about
  a fetched package is defined: a payload whose origin is `2` is refused whatever follows.

### Decoding a package payload

The decoder reads the bytes in order and stops at the first fault. Its message is one of these;
`FIELD` is `name`, `origin`, `platform`, `requires`, `files` or `commands`, the field of the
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
| 10 | `file.path` that is not a tree path | `invalid file path` |
| 10 | a file whose path does not follow the one before it in sorted order | `files are not in canonical order` |
| 10 | a file one of whose directories is the path of an earlier file | `PATH is both a file and a directory`, the earlier path |
| 10 | `file.executable` neither `0` nor `1` | `invalid executable flag` |
| 10 | a requirement tag neither `1` nor `2` | `unknown requirement tag N` |
| 10 | a beside `name` that is not an entry name | `invalid beside name` |
| 10 | a beside `name` equal to the leaf of the file | `PATH requires itself beside it` |
| 10 | a capability `name` that is not a name | `invalid capability name` |
| 10 | a capability `path` that is not valid | `invalid capability path` |
| 10 | a requirement that does not follow the one before it in the canonical order | `requirements of PATH are not in canonical order` |
| 11 | once `files` is read: a beside requirement whose sibling is not a file, the first in the order of the files, then of their requirements | `PATH requires beside "NAME", and SIBLING is not a file of the package` |
| 12 | an item of `commands` that is not a tree path | `invalid command path` |
| 12 | a command that does not follow the one before it in sorted order | `commands are not in canonical order` |
| 12 | a command that is not the path of a file | `command PATH is not a file of the package` |
| 12 | a command whose file has `executable` `0` | `command PATH is not executable` |
| 12 | in a built package, a command whose leaf does not start with `hlab-` | `command LEAF of a built package does not start with hlab-` |
| 12 | in a built package, a command whose leaf starts with `hlab-` and is no command name of a built package | `invalid command name LEAF` |
| 12 | a command whose leaf is the leaf of an earlier command | `command LEAF is named twice` |
| 13 | bytes after `commands` | `trailing bytes` |

- Within one element, the faults are found in this order. For a file: its path (truncation,
  UTF-8, validity, order, file and directory), then its flag, then each requirement. For a
  command: truncation, UTF-8, validity, order, then file, executable, prefix, name, twice.
- A requirement is read whole before its texts are checked: its tag; its `name`, then for a
  capability its `path`, each for truncation then UTF-8; then the validity of `name`; then that
  of `path`; then, for a beside requirement, whether it names the file itself; then its order. A
  capability whose `name` is not a name and whose `path` is not valid is therefore
  `invalid capability name`, and one whose `name` is not a name and whose `path` is not UTF-8 is
  `invalid UTF-8 in files`.
- `PATH`, `SIBLING`, `NAME` and `LEAF` are written as they are, `NAME` between double quotes;
  `N`, `K` and `V` in decimal.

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
its `name`.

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

`tests/vectors/` holds the vectors and the encoder that made them, which is independent of the
package manager: it packs the fields directly from the tables below and shares no code with
`src/`.

### Files

| File | Holds |
|---|---|
| `tests/vectors/accepted.tsv` | One line for each vector that the decoders accept. |
| `tests/vectors/refused.tsv` | One line for each vector that a decoder refuses. |
| `tests/vectors/encode.pl` | The independent encoder, which writes both files. |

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

The independent encoder computes BLAKE3 with the store's test tool, as the engine's vectors do:

```sh
perl system/package-manager/tests/vectors/encode.pl /absolute/path/to/cas-test-tool
```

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
| `TREE-BIN` | The tree with one directory `bin` that references `TREE-ONE`. |
| `TREE-FIVE` | The tree with the five entries of the vector `package-distribution`, each referencing `BLOB-A` when it is executable and `BLOB-B` otherwise. |

### Accepted package vectors

`P` below is the platform `x86_64-unknown-linux-gnu`. Every package is built (`origin` `1`).

| Vector | References | Payload |
|---|---|---|
| `package-empty` | `EMPTY-TREE` | name `kit:empty`, platform `P`, no required package, no file, no command. |
| `package-one` | `TREE-ONE` | name `kit:one`, platform `P`, no required package; one file `hlab-one`, executable, no requirement; one command `hlab-one`. |
| `package-directory` | `TREE-BIN` | name `kit:nested`, platform `P`, no required package; one file `bin/hlab-one`, executable, no requirement; one command `bin/hlab-one`. |
| `package-distribution` | `TREE-FIVE` | name `build-cli:hlab-build`, platform `P`, no required package; the five files below; one command `hlab-build`. |
| `package-requires` | `TREE-ONE`, then the node of `package-empty`, then the node of `package-directory` | name `kit:top`, platform `P`; requires `kit:empty` then `kit:nested`; one file `hlab-one`, executable, no requirement; no command. |
| `package-platform` | `TREE-ONE` | as `package-one`, with the platform `aarch64-unknown-linux-gnu`. |
| `package-capabilities` | `TREE-ONE` | name `kit:caps`, platform `P`, no required package; one file `hlab-one`, executable, with the requirements capability `posix-shell` at `/bin/sh`, capability `posix-shell` at `/usr/bin/sh` and capability `tls-roots` at `/etc/ssl/certs`, in that order; one command `hlab-one`. |
| `package-utf8` | the tree with one file `données.txt`, not executable, that references `BLOB-B` | name `kit:data`, platform `P`, no required package; one file `données.txt` (the path as UTF-8, `é` being `c3 a9`), not executable, no requirement; no command. |

The files of `package-distribution`, which are those of the relocatable distribution of
`hlab-build` ([rule backends](../../build-engine/docs/rules.md#ocaml-archives-links-and-tests)):

| Path | Executable | Requirements, in order |
|---|---|---|
| `hlab-build` | yes | beside `hlab-build-real`; beside `ld-linux-x86-64.so.2`; beside `libc.so.6`; beside `libm.so.6`; capability `posix-shell` at `/bin/sh` |
| `hlab-build-real` | no | none |
| `ld-linux-x86-64.so.2` | yes | none |
| `libc.so.6` | no | none |
| `libm.so.6` | no | none |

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
| `refused-header-only` | the first 6 bytes alone | `truncated name` |
| `refused-truncated-files` | the last byte of the encoding of the file `libm.so.6`, which is the last byte of its count of requirements, and everything after it removed: the payload ends after three bytes of that count | `truncated files` |
| `refused-count` | the count of `files` is `ffffffff` | `truncated files` |
| `refused-utf8` | the last byte of `name` is `ff` | `invalid UTF-8 in name` |
| `refused-name` | the name is `hlab-build` | `invalid package name` |
| `refused-fetch` | the origin is `2` | `origin fetch is not implemented` |
| `refused-origin` | the origin is `0` | `unknown origin 0` |
| `refused-platform` | the platform is `x86 64` | `invalid platform` |
| `refused-requires-order` | from `package-requires`, the two labels of `requires` exchanged | `required packages are not in canonical order` |
| `refused-requires-twice` | from `package-requires`, `requires` is `kit:empty` twice | `required packages are not in canonical order` |
| `refused-requires-self` | from `package-requires`, `requires` is `kit:top` alone | `a package requires itself` |
| `refused-file-path` | the path `libm.so.6` is `lib/../libm.so.6` | `invalid file path` |
| `refused-file-absolute` | the path `hlab-build` is `/hlab-build` | `invalid file path` |
| `refused-file-order` | the files `libc.so.6` and `libm.so.6` exchanged | `files are not in canonical order` |
| `refused-file-twice` | the file `libc.so.6` written twice in a row | `files are not in canonical order` |
| `refused-file-directory` | the file `libc.so.6` removed, and a file `hlab-build/x`, not executable, without requirement, written third, after `hlab-build-real` | `hlab-build is both a file and a directory` |
| `refused-flag` | the flag of `libc.so.6` is `2` | `invalid executable flag` |
| `refused-requirement-tag` | the tag of the first requirement of `hlab-build` is `3` | `unknown requirement tag 3` |
| `refused-beside-name` | the first requirement of `hlab-build` is beside `a/b` | `invalid beside name` |
| `refused-beside-self` | the first requirement of `hlab-build` is beside `hlab-build` | `hlab-build requires itself beside it` |
| `refused-beside-missing` | the file `libm.so.6` removed | `hlab-build requires beside "libm.so.6", and libm.so.6 is not a file of the package` |
| `refused-beside-elsewhere` | every path prefixed with `lib/` but `hlab-build`, whose requirements are unchanged | `hlab-build requires beside "hlab-build-real", and hlab-build-real is not a file of the package` |
| `refused-capability-name` | the capability name is `Posix` | `invalid capability name` |
| `refused-capability-path` | the capability path is `bin/sh` | `invalid capability path` |
| `refused-requirement-order` | the capability of `hlab-build` written first, before its four beside requirements | `requirements of hlab-build are not in canonical order` |
| `refused-requirement-twice` | the first requirement of `hlab-build` written twice in a row | `requirements of hlab-build are not in canonical order` |
| `refused-command-path` | the command is `./hlab-build` | `invalid command path` |
| `refused-command-missing` | the command is `hlab-other` | `command hlab-other is not a file of the package` |
| `refused-command-flag` | the command is `hlab-build-real` | `command hlab-build-real is not executable` |
| `refused-command-prefix` | the command is `ld-linux-x86-64.so.2` | `command ld-linux-x86-64.so.2 of a built package does not start with hlab-` |
| `refused-command-name` | from `package-one`, the file and the command are `hlab-` | `invalid command name hlab-` |
| `refused-command-order` | from `package-one`, a second file `hlab-two`, executable, without requirement, after `hlab-one`, and the commands `hlab-two` then `hlab-one` | `commands are not in canonical order` |
| `refused-command-twice` | from `package-directory`, a second file `hlab-one`, executable, after `bin/hlab-one`, and the commands `bin/hlab-one` then `hlab-one` | `command hlab-one is named twice` |
| `refused-trailing` | one byte `00` appended | `trailing bytes` |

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
| `files` | count `05000000`, then the five files in the order of the table above |
| first file | `str` of `hlab-build`, `01`, count `05000000`, then `01` and `str` of each of the four names, then `02`, `str` of `posix-shell`, `str` of `/bin/sh` |
| each other file | its path, its flag, `00000000` |
| `commands` | count `01000000`, `str` of `hlab-build` |
