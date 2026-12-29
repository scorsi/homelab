# Reuse

How the test product knows that a test run need not be made again (TEST-ADR-0001, "Reuse"): the
key of a run, a hash of everything that the run takes in, and the index of passes, which maps a
key to the files of a run that passed. **Only a pass is recorded.**

The record is the test product's own. It derives nothing from the build engine but the
references that `hlab-build` [reports](planning.md#asking-the-build-engine): the test command
neither reads nor writes the engine's action index.

The modules are [`Test_key`](../src/test_key.mli) and [`Test_passes`](../src/test_passes.mli).

## Conventions

The byte layouts are those of the [formats of the build
engine](../../build-engine/docs/formats.md): fields concatenated in the order shown, integers
unsigned, fixed-width and little-endian, no padding, terminator, optional field or trailing
data; a decoder rejects unknown tags and versions, wrong order, duplicates, truncation and
unused bytes.

- `bstr` is `length:u32 | bytes`. A `str` is a `bstr` restricted to UTF-8.
- `ref` is the 42-byte store reference, `kind:u8 | size:u64 | algorithm:u8 | digest:32 bytes`;
  its text form is `blob|tree|node,SIZE,b3:HEX`.
- `list<T>` is `count:u32 | T...`. "Sorted" means strictly increasing by the unsigned bytes of
  the named field, which therefore has no duplicates.
- Every structure starts with a header: the four ASCII bytes `HTST`, `kind:u8`, `version:u8`.
  The (kind, version) pairs are `(1, 2)` run and `(2, 1)` pass entry.
- **A number is at most [the largest of the product](formats.md#conventions)**,
  4,611,686,018,427,387,903, whatever the width of its field: a `u64` above it is refused.
- **A decoder reads field by field**: a field that lacks bytes is `truncated`, whatever the
  bytes that are there, and a field is judged once it is read whole. The fields of a header are
  its four bytes, its kind and its version: `XXXX` is not the structure, `HTS` is truncated. A
  count that is larger than the bytes that remain is `truncated` before any item is read: each
  item has a byte at least.

## The key of a run

```
run      := header(1, 2) | program:bstr | arguments:list<bstr> | environment:list<variable>
          | deadline_ms:u64 | memory_bytes:u64 | states_class:u8
          | result_files:list<str>                       sorted
          | inputs:list<input>                           sorted by path
variable := name:bstr | value:bstr                       in the order of the run
input    := 1:u8 | path:bstr | executable:u8 | ref       (a file)
          | 2:u8 | path:bstr | packages:list<ref>        (a root)
          | 3:u8 | path:bstr | ref                       (a file that the request gives)

key      := BLAKE3-256(prefix | run)
```

`prefix` is the ASCII string `homelab-test-run-key` followed by one `0x00` byte. The key is
written as 64 lowercase hexadecimal digits. It is not a store reference.

- The fields are those of a [test run](runs.md#the-test-run): the program by its path among the
  inputs, the arguments and the environment in their order, the deadline, the memory bound,
  whether the program states its class (`0` or `1`), the names of its result files.
- **A file** is an input by its path under the inputs of the run, its executable flag (`0` or
  `1`) and the blob reference of its bytes: the reference that `hlab-build` reported for an
  artifact, or the reference of the bytes that the command read (`Store.hash_bytes`).
- **A root** is the directory that a candidate is installed as, by its path under the inputs
  and the references of the candidate's package nodes, of the kind node, in the order in which
  `hlab-package` gives them. It stands for every file under that path: **no input lies under
  the path of a root**, neither a file nor another root.
- **A file that the request gives** is an input by its path under the inputs and the blob
  reference of its bytes, as the command read them (`Store.hash_bytes`): the [build
  configuration](planning.md#what-the-request-gives) of the request. It has no executable
  flag: it is never executable. **A run that is given the configuration is made again when
  one byte of it changes**: a limit of the engine, an `environment` line, the path of a
  toolchain root. Such a pass is of the hosts that have that configuration (TEST-ADR-0001,
  "Reuse"). It is never the program, and none lies under a root.
- **Version 2 is the only version.** Version 1 had the third tag without its reference; a
  decoder refuses it, `unknown run version 1`. No entry holds the encoding of a run: it holds
  the key that it was kept under, and a lookup uses the key that was computed for its request.
  The version is among the bytes that are hashed, so every key differs from the key that
  version 1 gave the same run: **each pass that was kept under version 1 is a miss, once**,
  and its entry is left for whoever [evicts](#eviction).
- **A run of a scenario `:by-name` has no key**: none is computed, looked up or written
  ([a run](../../test-cli/docs/cli.md#a-run-by-name)).
- The program is the path of a file input whose flag is `1`.
- **The encoding judges neither the paths nor the packages**: a path is a `bstr` of any bytes,
  and a root may have no package. That a path is an [input path](runs.md#the-test-run) is
  checked by `Test_run.make`, and that a candidate has packages by
  [planning](planning.md#asking-the-package-manager), for the runs that they make.
- `deadline_ms` and `memory_bytes` are numbers of the product: at most the largest.
- **The key holds no path of the request, no time and no revision.** The `host-paths` input
  of a scenario run is left out of `inputs`, and no statement of a host capability is in it:
  where a run can happen is no part of what it is. Neither are the labels: a target that is
  rebuilt to the same bytes keeps its references, and the key with them. **What a key holds
  of the host is the bytes of a build configuration that the run is given**, and nothing
  else.

For the run of a test of a scenario, what TEST-ADR-0002 says the key covers is in these fields:

| Covered | By |
|---|---|
| the runner's reference | the file inputs `runner/NAME`, the program among them |
| the closure's bytes | the file inputs `modules/…` |
| the normalized declaration: the test, the backend, the environments, the deadlines, the limits | the file input `declaration.sexp`, `deadline_ms`, `memory_bytes`, `result_files` |
| the contents | the file inputs `environments/…` |
| a candidate | the root input, with the references of its package nodes |
| a copy of the workspace of the request | one file input `environments/…` for each file of what the content names, and none for any other file of the workspace |
| the build configuration of the request | an input of the third tag: its path and the reference of its bytes |
| the toolchains of the host | **nothing** by themselves: the catalog and the pins, when a content gives them to the run |

### What a key holds and what it does not

**A kept pass is a claim that the run would pass again.** It is true only if the key holds
every input that the verdict depends on (HOMELAB-ADR-0011): each input is in the key, or the
pass is not kept.

| Input of a verdict | Where it is |
|---|---|
| what the run is given: the runner, the closure, the declaration, the contents | the key, by references |
| the files of the workspace that a scenario reads | the key, by the copy, which holds what its content names and no other file: a scenario [fails on a file that it reads without copying it](planning.md#what-the-request-gives) |
| the build configuration that a run is given | the key, by the reference of its bytes |
| what the test configuration hides | **no key**: a scenario whose verdict depends on it is `:by-name` |
| the host: the network, what the directories of the `PATH` of an action hold beyond the base system, a setting of the kernel | **no key**: a scenario whose verdict depends on one is `:by-name`. The base shell and utilities are trusted, as they are for a build (BUILD-ADR-0003) |
| what a toolchain root holds beyond its pins | **no key**, until toolchains are packages: its installer keeps it, as for a build action (TEST-ADR-0002, "Toolchains"). A change of a root is followed by [a run from nothing](../../test-cli/docs/cli.md#a-run-from-nothing) |
| the installed `hlab-test`, `hlab-build` and `hlab-package` | **no key, by decision**: a key is the encoding of what a run takes in, as an action key is. A tool that was wrong leaves passes that are wrong, and a run from nothing is what a doubt asks for (TEST-ADR-0001, "Consequences") |

**A key is as wide as its copy.** A scenario whose content names a layer is run again for any
change of any file of that layer, a document as a source: nothing is wrong, and "only what
changed" is then true of what was named. A scenario names what it reads, and no more.

### Reading a run

`Test_key.decode` gives the message of the first check that fails, in this order:

| # | Check | Message |
|---|---|---|
| 1 | Each field, as it is read, has its bytes. | `truncated` |
| 2 | The header is that of a run. | `not a run`, for the four bytes or the kind; `unknown run version V` |
| 3 | Each number is at most the largest. | `number too large` |
| 4 | Each flag is `0` or `1`. | `invalid flag` |
| 5 | Each name of a result file is UTF-8, then follows its predecessor. | `invalid UTF-8`, `result files are not in order` |
| 6 | Each input has a known tag, 1, 2 or 3; its path follows that of its predecessor; its references are of its kind, a blob for a file and for a file that the request gives, nodes for a root. | `unknown input tag N`, `inputs are not in order`, `invalid reference` |
| 7 | The program is an executable file input. | `program is not an executable input` |
| 8 | No input lies under a root. | `an input lies under a root` |
| 9 | No byte is left. | `trailing bytes` |

Checks 1 to 6 are made as the bytes are read, each field in its turn. **A reference is one
field**, read whole, then judged by the checks in their order: its size, by check 3, before
its kind and its algorithm, by check 6, although the kind is its first byte. **Checks 7 and 8
are made once every input is read**: an input under a root that precedes a truncation is
reported as the truncation. `Test_key.encode` refuses, with `Invalid_argument`, the runs that
`decode` would refuse, a name of a result file that is not UTF-8 among them.

## The index of passes

A directory that the request names. It maps a key to the files of a pass, which are blobs of
the store instance of the request. Several commands may use one index at once: nothing in it
is locked, and every change is one `rename`.

### Pass entry

```
entry := header(2, 1) | key:32 bytes | files:list<file> | checksum:32 bytes
file  := name:str | ref                                  sorted by name; ref kind is blob
```

- **The files are the caller's**: `Test_passes` records the names that it is given. A
  [request](../../test-cli/docs/cli.md#a-run) gives `stdout` and `stderr`, the two streams of
  the program; `statement`, when the program states its class; and each result file of the run
  under its name. Two files of one name cannot be recorded, `Invalid_argument`, raised before
  anything is stored: a run whose result files include `stdout` or `stderr` has no record.
- `checksum` is BLAKE3-256 of all preceding bytes of the entry.
- **An entry has the length that its names give it**: 74 bytes, and 46 more than its length for
  each name.

`Test_passes.decode` gives the message of the first check that fails, in this order:

| # | Check | Message |
|---|---|---|
| 1 | Each field, as it is read, has its bytes. | `truncated` |
| 2 | The header is that of a pass entry. | `not a pass entry`, for the four bytes or the kind; `unknown pass entry version V` |
| 3 | The checksum is that of the bytes before it. | `checksum mismatch` |
| 4 | No byte is left. | `trailing bytes` |
| 5 | Each name is UTF-8, the names are sorted, and each reference is that of a blob whose size is at most the largest. | `not a pass entry` |

Check 5 comes last and has one message: whatever was altered since an entry was written fails
check 3, and only an entry that was written wrong, with its checksum, reaches it. **A size
above the largest has no message of its own here**: a lookup that finds one gives
`pass-index-corrupt`, `ENTRY: not a pass entry`. `Test_passes.encode` refuses, with
`Invalid_argument`, what check 5 refuses, such a size included.

### Directory

```
PASSES/format                 the 25 bytes "test-engine-pass-index 1\n"
PASSES/entries/HH/KEY         one entry; HH is the first two hex digits of KEY
PASSES/tmp/KEY.N              a publication in progress; N is a decimal number
PARENT/NAME.init.N            beside PASSES, which is PARENT/NAME: its creation in progress
```

It is the layout of the engine's [index
directory](../../build-engine/docs/formats.md#index-directory), with another `format`: an
index of one product is refused by the other.

- `PASSES` is followed through its symbolic links, as every directory that a request names.
  **Under it no link is followed, by a lookup or by a publication**: `format`, `tmp`, `entries`,
  `entries/HH` and an entry are each reached by their names from the descriptor of `PASSES`.
  A link at one of these names is never written through: nothing of a publication lands
  outside the index.
- **Every `openat2` of this document asks the same of the kernel**: `RESOLVE_BENEATH`,
  `RESOLVE_NO_SYMLINKS` and `RESOLVE_NO_XDEV`, the three of [a
  run](runs.md#links-and-replaced-entries), and the mode 0, since it creates nothing. **A
  directory is opened as one**, with `O_DIRECTORY`: `tmp`, `entries` and `entries/HH`, in a
  publication. **A file is opened to read and without blocking**, with `O_NONBLOCK`: `format`
  at O3 as an entry at L1, so that a pipe at its name is opened and found to be no regular
  file, and never waited for. **Every descriptor that `Test_passes` opens is closed on
  execution**, `O_CLOEXEC`, as [those of a run](runs.md#in-the-command) are: `hlab-build` and
  `hlab-package`, which the command starts, are given none. No other bit is promised: a
  check requires these and refuses no other.
- **Every call that fails is a failure here, a `close` included**, whatever its descriptor was
  used for: the rule of [runs](runs.md#failed-calls) for the `close` of what was only read is
  that document's alone. `EINTR` is the one exception: the call is made again, but a `close`,
  whose descriptor is gone.
- **The index is one file system**: a publication renames from `tmp/` to `entries/HH/`. A mount
  inside the index is the failure of the call that meets it, `pass-index`.
- **The directories have the mode `0700` and the files `0600`, exactly, whatever the file mode
  mask of the command.** `Test_passes` sets the mask to `077` before the calls that create and
  gives the command its mask back after them, also when one of them fails: in `open_` after O1
  and after O4, in a publication before W3 and after W5 (`umask`, which does not fail). No
  file and no directory of the index has another mode for an instant.
  - The mask is the process's: the command is one thread, as [a run asks](runs.md#the-processes),
    and nothing else of it runs between the two calls.
  - **The command does not set its mask for good**: `hlab-build` and `hlab-package` inherit
    it, and what they make in the store, in the index and in the scratch directory has the
    modes that the mask of their user gives.
  - The [run directories](runs.md#the-run-directory) keep their rule, a mask that may clear
    bits: one lasts a run, whose failure it then is, where an index that was made with a wrong
    mode stays wrong.

### Opening and creating

`Test_passes.open_`, with the calls that a tracer sees, in order:

| # | Step | Calls |
|---|---|---|
| O1 | Look at `PASSES`, without following a link. Something is there: O3. | `newfstatat`; `umask` |
| O2 | [Create](#creating) the index. | see below |
| O3 | Read `format`: 26 bytes at most. | `openat`, of `PASSES`; `openat2`, `fstat`, `read`, `close`; `close` |
| O4 | Make `entries` and `tmp` when they are not there: either may have been removed, with what it held. | `mkdir`, twice; `umask` |
| O5 | When O4 made one: sync `PASSES`. | `openat`, `fsync`, `close` |

| At O3 | Result |
|---|---|
| `format` is a regular file of exactly the 25 bytes | the index is open |
| `PASSES` is not a directory, or leads nowhere; `format` is absent, is not a regular file, or holds other bytes | `pass-index`, `PASSES: not an index of passes` |
| another failure of a call, a mount at `format` among them, whatever is mounted | `pass-index`, `PATH: ` and the system's message: `PASSES/format: Invalid cross-device link` for the mount |

An empty directory is therefore no index, and neither is the index of the build engine. At O4,
"File exists" is not a failure: what has the name is found by the call that needs it. Another
failure of O4, and one of O5, is `pass-index`, `PATH: ` and the system's message, `PATH` being
the directory that was to be made, or `PASSES` for its sync.

#### Creating

**The index is made whole beside its place, then renamed**: a creation that is interrupted
leaves nothing at `PASSES`, which would otherwise be refused ever after as no index.

| # | Step | Calls |
|---|---|---|
| N1 | Make `PARENT/NAME.init.N`, with the first `N` from 0 that is free. | `mkdir`, until one succeeds |
| N2 | Write `format` in it, and sync it. | `openat`, `write`, `fsync`, `close` |
| N3 | Make `entries` and `tmp` in it. | `mkdir`, twice |
| N4 | Sync it. | `openat`, `fsync`, `close` |
| N5 | Rename it to `PASSES`. | `rename` |
| N6 | Sync `PARENT`. | `openat`, `fsync`, `close` |

- At N5, "Directory not empty" and "File exists" are not failures: another command made the
  index in the meantime. What N1 to N3 made is removed (`unlink`, `rmdir`, three times), and
  the index that is there is read at O3 like any other.
- At N2 and N3, "File exists" is a failure like another: nothing else writes in the directory
  that N1 made.
- **A failure of N1 to N6** is `pass-index`, `PASSES: ` and the system's message: it names the
  index, not the directory beside it. What N1 to N3 made is removed first, when N5 was not
  made; a failure of that removal is not reported.
- **A command that is killed between N1 and N5 leaves `PARENT/NAME.init.N`.** It holds at most
  `format`, empty or whole, and `entries` and `tmp`, empty. Nothing reads it, and nothing of the
  product removes
  it: a later creation takes the next free `N`. Whoever keeps `PARENT` may remove it at any
  time when no command is opening the index.

### Publication

`Test_passes.publish`, for a run that passed. **That only a pass is published is the
[request's](../../test-cli/docs/cli.md#a-run)**: `publish` is not told the class of a run. The
files are taken in bytewise order of their names.

| # | Step | Calls |
|---|---|---|
| W1 | Put each file in the store, from its path (`Store.put_file`), and take its reference. | the store's |
| W2 | Open `PASSES`; then `tmp` and `entries` from it, following no link. | `openat`; `openat2`, twice |
| W3 | Create `KEY.N` in `tmp`, new, with the first `N` from 0 that is free. | `umask`; `openat`, until one succeeds |
| W4 | Write the entry, sync the file, close it. | `write`; `fsync`; `close` |
| W5 | Make `HH` in `entries`, then open it, following no link. | `mkdirat`; `openat2`; `umask` |
| W6 | Rename the file to `KEY` in `entries/HH`: **the commit point**. | `renameat2` |
| W7 | Sync `entries/HH`. | `fsync` |
| W8 | When W5 made the directory: sync `entries`. | `fsync` |
| W9 | Close the four directories. | `close`, four times |

- **The calls of W1 are the store's own**, with its own guarantees
  (CONTENT-ADDRESSED-STORE-ADR-0004): they are no part of this sequence, and a matrix that
  fails each call of a publication counts those of W2 to W9. A failure of W1 is `store` or
  `store-corrupt`; nothing of the index was touched.
- **Every name is reached from an open directory** (`Test_linux.open_directory_at`,
  `create_at`, `make_directory_at`, `rename_at`): a symbolic link at `tmp`, at `entries` or at
  `entries/HH` is the failure of the call that opens it, "Too many levels of symbolic links",
  and one at `KEY.N` or at `KEY` is not followed.
- **The second `umask` of a sequence is made in every case**: when a call of O2 to O4, or of
  W3 to W5, fails, it is the first call after the one that failed. `umask` is no call of the
  matrix: nothing fails it.
- At W3 and W5, "File exists" is not a failure: the next `N` is tried, and the directory is
  there. `mkdirat` is always called. `write` is called until the entry is written whole: once,
  unless the system takes a part.
- **A failure of W2 to W6** leaves no new entry: the provisional file is closed and removed
  (`unlinkat`, whose failure is not reported), the directories are closed, and the error is
  `pass-index`. The blobs that W1 put stay.
- **A failure of W7 to W9 is an error although the entry is there**: `pass-index`. The pass is
  recorded and may not survive a loss of power; the request fails, and the next one hits.
- An entry for the same key is replaced by W6, whole.
- **A command that is killed between W3 and W6 leaves `tmp/KEY.N`.** Files of `tmp/` are never
  read as entries, and nothing of the product removes one that a killed command left: a later
  publication of that key takes the next free `N`. `tmp/` may be emptied, or removed, whenever
  no command publishes: `open_` makes it again.

**What a publication guarantees.** After a publication that failed at any call, or whose
command died at any instant, a [lookup](#lookup) of its key by another process gives a hit,
with a complete entry whose blobs are in the store, or a miss: never `pass-index-corrupt`, and
no other error than that of a call of the lookup itself. The hit is the new pass, or the one
that was there before. This is what [`checks passes`](../../test-testkit/docs/checks.md#passes)
checks at each call of W2 to W9, for a failure and for a kill. **W1 is outside that matrix**: it touches nothing of the index, so a lookup after
it is the lookup before it, and what the store leaves behind a failed or killed `put_file` is
shown by the store's own suite (CONTENT-ADDRESSED-STORE-ADR-0004).

### Lookup

`Test_passes.lookup`, for a key and the names that a pass of the run has. It writes nothing.

| # | Step | Result otherwise |
|---|---|---|
| L1 | Open `PASSES` (`openat`), then `entries/HH/KEY` from it, to read and without blocking, following no link (`openat2`). | see the table below |
| L2 | Look at its type (`fstat`); read one byte more, at most, than the length that the names give an entry (`read`); close the two (`close`, twice). | `pass-index`, for a call that fails, a `close` included |
| L3 | [Decode](#pass-entry) what was read. | `pass-index-corrupt`, `ENTRY: MESSAGE` |
| L4 | Its key is its file name. | `pass-index-corrupt`, `ENTRY: key differs from the file name` |
| L5 | Its names are exactly those of the run. | `pass-index-corrupt`, `ENTRY: files differ from those of the run` |
| L6 | Ask the store for each blob, in the order of the names (`Store.contains`). | `store`, `store-corrupt`; a **miss** when one is absent |
| L7 | A **hit**: the references of the files. | |

What L1 finds, by the first case that applies from `PASSES` down:

| State of the directory | Result |
|---|---|
| `PASSES`, `entries`, `entries/HH` or the entry is not there | a **miss** |
| a mount at `entries`, at `entries/HH` or at the entry: "Invalid cross-device link" from the `openat2` | `pass-index`, `ENTRY: Invalid cross-device link` |
| `entries` or `entries/HH` is not a directory, a symbolic link included | `pass-index-corrupt`, `PATH: not a directory`, `PATH` being the first of the two that is not |
| the entry is not a regular file: a directory, a link, a pipe, a socket | `pass-index-corrupt`, `ENTRY: not a regular file` |
| `PASSES` is not a directory | `pass-index`, `PASSES: Not a directory` |
| anything else: a permission | `pass-index`, `PATH: ` and the system's message, `PATH` being `PASSES` or the entry, whichever the call that failed was opening |

- **Corruption is an error, never a miss**: what is at the place of an entry and is not one
  ends the request. Absence is a miss: nothing of the index is needed for a correct result.
- **A mount comes before a type**: what is mounted is not looked at, a directory at the name
  of the entry no more than a file. A mount is the host's doing and no corruption of the index.
- **The store is asked for every blob, also after one is absent**: an error of the store on any
  of them comes before the miss. A blob that the store finds corrupt, here or when it is
  restored, is `store-corrupt`.
- After a miss the run is made again, and its new entry replaces this one.
- **What L2 read is decoded as it is**, and it is bounded by the run, not by what the file
  holds. A file that is longer than its run gives it is `trailing bytes` when its first bytes
  are a whole entry, and otherwise the first message of the table that its first bytes get,
  `truncated` for an entry of other names that the bound cut.

### Restoring

`Test_passes.restore` writes each file of a pass from the store, verified as it is written, in
bytewise order of the names, under its name in a directory that exists and holds none of them.
It stops at its first failure, `store` or `store-corrupt`, and leaves the files that it wrote:
the directory is the caller's. [A request](../../test-cli/docs/cli.md#a-run) ends there and
leaves them.

### Eviction

Nothing in the index is needed for a correct result: a lost entry, a lost blob or a lost index
is a miss, and costs a run. An entry may be removed at any time by removing its file; `entries`
and `tmp` may be removed whole, and so may the directory. Nothing removes an entry by itself,
and nothing collects the blobs of a pass that is no longer indexed.

What differs from the engine's index:

| | The engine's action index | The index of passes |
|---|---|---|
| An entry holds | each output with its executable flag | each file by its name alone |
| Before the rename | the attempt is validated: the workspace inputs are measured again | nothing: a run read only what its key covers ([inputs](planning.md#materialization)) |
| Recorded | every action that succeeded | a run whose class is pass, and no other |

## Errors

Every error of `Test_passes` is a code and a text.

| Code | When | Text |
|---|---|---|
| `pass-index` | The index cannot be created, opened or written, or a call of a lookup fails. | `PASSES: not an index of passes`, or `PATH: ` and the system's message |
| `pass-index-corrupt` | What a lookup finds at the place of an entry is not one. | `PATH: not a directory`, or `ENTRY: ` and one of `not a regular file`, `truncated`, `not a pass entry`, `unknown pass entry version V`, `checksum mismatch`, `trailing bytes`, `key differs from the file name`, `files differ from those of the run` |
| `store`, `store-corrupt` | A call of the store fails; the store detected corruption. | the store's message |

- In a `pass-index` text, `PATH` is the file or the directory of the call that failed, absolute;
  for `renameat2`, the destination. For every call of a creation it is `PASSES`.
- `ENTRY` is the absolute path `PASSES/entries/HH/KEY`.
- `pass-index-corrupt` is of a lookup only: `open_` and `publish` never give it.

## Known-answer vectors

`tests/vectors/` holds the vectors. Their encoder, in
[`test-testkit/src/vectors/`](../../test-testkit/src/vectors/), shares no
code with `src/` and writes the bytes from this document. It computes BLAKE3 with the store's
test tool, as the engine's vectors do. The files have the form of the [vectors of the
statement](formats.md#known-answer-vectors): one vector on each line, fields separated by one
tab, sorted by name, bytes in lowercase hexadecimal.

| File | Line | Checked |
|---|---|---|
| `key.tsv` | `NAME TAB RUN TAB KEY` | `Test_key.encode` of the run that `RUN` decodes to gives `RUN`, and `Test_key.key` gives `KEY`. |
| `key-refused.tsv` | `NAME TAB BYTES TAB MESSAGE` | `Test_key.decode` gives the message. |
| `pass-entry.tsv` | `NAME TAB ENTRY TAB KEY TAB COUNT` | `Test_passes.decode` gives that key and that many files, and `Test_passes.encode` gives `ENTRY` back. |
| `pass-entry-refused.tsv` | `NAME TAB BYTES TAB MESSAGE` | `Test_passes.decode` gives the message. |

The targets that check them are `test-engine:run-key` and `test-engine:passes`: a target cannot
be named `key`, a name that every build file refers from the language's core.

The vectors cover at least: a run with no argument, no variable, no result file and one input;
a scenario run with a root; arguments and values that are empty and that hold bytes above
`0x7f`; two runs that differ by one field, for each field, with different keys; two variables in
both orders, with different keys; each message of [the two](#reading-a-run)
[tables](#pass-entry), among them a header of four wrong bytes and one of three right ones, a
number at the largest and at one more, a count larger than the bytes that remain, an input
under a root before a truncation, a root under a root, a run with a file that the request
gives, the same with another reference there, the same without it and the same with it at
another path, with four keys, such a file under a root, such a file whose reference is a tree
and one that is cut in its reference, a run whose header has the version 1, a reference whose
kind and whose size are both wrong, and each of the four faults of check 5 of an entry; an
entry with and without a statement.

**What the author of the vectors is given, and no more**: [the conventions](#conventions),
[the layout of a run](#the-key-of-a-run), [the checks of a decoder](#reading-a-run) with
their order and their messages, [the layout of an entry](#pass-entry), the form of the four
files above and this list. The vectors are written without `src/`, and none comes from the
product.

## Checks

What the tests of this part show. Each line names what it serves: a criterion of the milestone
M0007 (`M0007 n`) or a line of the Verification of TEST-ADR-0001 (`ADR-1`).

- the vectors (`ADR-1` "Keys … match known-answer vectors");
- the key of a run changes with each field and each input, and does not change with the
  workspace's place, the store's, the work directory's, the host paths, a capability statement,
  the order in which labels are asked or the time (`ADR-1` "No key changes", `M0007 6`);
- the key of a run that is given the build configuration changes with one byte of it, and that
  of a run that is not given it does not (`M0017 6`, `ADR-1` "Change a line of a build
  configuration");
- a run of version 1 is refused by the decoder, and an entry that was kept under its key is
  never found;
- an artifact rebuilt to identical bytes gives the same key; one byte changed in an input, the
  key of the runs that have that input and of no other (`ADR-1` "Rebuild an artifact to
  identical bytes", `M0007 4`);
- a pass is published and found; a second publication replaces the entry (`ADR-1` "Pass it,
  then ask again: a hit");
- **[what a publication guarantees](#publication)**, with each call of W2 to W9 failed in
  turn, and the command killed at each: a lookup by another process then gives
  a hit with a complete entry, the new or the previous one, or a miss, and never an error; a
  failure of W7 to W9 is an error after which the lookup hits; a symbolic link at `tmp`, at
  `entries` and at `entries/HH` fails the publication, and nothing is written where it leads;
  a failed `close` of a lookup is `pass-index`;
- an index that is absent is created, by two commands at once too; a creation killed at each
  call leaves nothing at `PASSES`, and the next `open_` creates the index; each row of the
  table of O3; `entries` and `tmp` removed are made again;
- a blob of a pass removed from the store is a miss, and an error of the store on a later blob
  comes before it; an entry cut short, altered in one byte, of another version, under another
  key's name, longer than its run gives it, that is a directory, a symbolic link or a pipe, or
  whose names are not the run's, is `pass-index-corrupt`; so is `entries` or `entries/HH` that
  is no directory, with its own text; a blob that is corrupt is `store-corrupt`, at the lookup
  or at the restoration, whichever the store finds it at (`ADR-1` "Remove a blob of the pass: a
  miss. Corrupt the entry: an error");
- a run of another class publishes nothing: the index and the store hold what they held
  (`ADR-1` "Fail a run, then ask again", `M0007 6`, `M0007 7`);
- an index removed whole costs runs and nothing else.
