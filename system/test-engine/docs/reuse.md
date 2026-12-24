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
  The (kind, version) pairs are `(1, 1)` run and `(2, 1)` pass entry.

## The key of a run

```
run      := header(1, 1) | program:bstr | arguments:list<bstr> | environment:list<variable>
          | deadline_ms:u64 | memory_bytes:u64 | states_class:u8
          | result_files:list<str>                       sorted
          | inputs:list<input>                           sorted by path
variable := name:bstr | value:bstr                       in the order of the run
input    := 1:u8 | path:bstr | executable:u8 | ref       (a file)
          | 2:u8 | path:bstr | packages:list<ref>        (a root)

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
  `hlab-package` gives them. It stands for every file under that path: no file input lies under
  the path of a root.
- A path is the bytes of an [input path](runs.md#the-test-run). The program is the path of a
  file input whose flag is `1`.
- **The key holds no path of the host, no time and nothing of the host.** The `host-paths` input
  of a scenario run is left out of `inputs`, and no statement of a host capability is in it:
  where a run can happen is no part of what it is. Neither are the labels: a target that is
  rebuilt to the same bytes keeps its references, and the key with them.

For the run of a test of a scenario, what TEST-ADR-0002 says the key covers is in these fields:

| Covered | By |
|---|---|
| the runner's reference | the file inputs `runner/NAME`, the program among them |
| the closure's bytes | the file inputs `modules/…` |
| the normalized declaration: the test, the backend, the environments, the deadlines, the limits | the file input `declaration.sexp`, `deadline_ms`, `memory_bytes`, `result_files` |
| the contents | the file inputs `environments/…` |
| a candidate | the root input, with the references of its package nodes |

## The index of passes

A directory that the request names. It maps a key to the files of a pass, which are blobs of
the store instance of the request.

### Pass entry

```
entry := header(2, 1) | key:32 bytes | files:list<file> | checksum:32 bytes
file  := name:str | ref                                  sorted by name; ref kind is blob
```

- `files` holds `stdout` and `stderr`, the two streams of the program; `statement`, when the
  program states its class; and each result file of the run under its name. A run whose result
  files include `stdout` or `stderr` cannot be recorded: `Test_passes` refuses it.
- `checksum` is BLAKE3-256 of all preceding bytes of the entry.

### Directory

```
PASSES/format                 the 25 bytes "test-engine-pass-index 1\n"
PASSES/entries/HH/KEY         one entry; HH is the first two hex digits of KEY
PASSES/tmp/                   in-progress publications
```

It is the layout of the engine's [index
directory](../../build-engine/docs/formats.md#index-directory), with another `format`: an
index of one product is refused by the other.

- A missing `PASSES` directory is created with its `format` file. An existing one whose `format`
  differs is refused: `PASSES: not an index of passes`.
- **Publication**, for a run that passed:
  1. put each file of the pass in the store, from its path in the run directory
     (`Store.put_file`), and take its reference;
  2. write the entry in a new, uniquely named file of `tmp/`, and `fsync` it;
  3. create `entries/HH` when it is absent, then rename the file to `entries/HH/KEY`: **the
     rename is the commit point**;
  4. `fsync` `entries/HH` and, if it was created, `entries/`.

  An entry for the same key is replaced. A failure before the rename leaves no new entry, and
  the provisional file is removed when it can be. The blobs that step 1 put stay.
- **Lookup**, for a key and the names that a pass of the run has:
  1. no file at `entries/HH/KEY` is a **miss**;
  2. the entry must be a regular file, not a symbolic link, that decodes, whose checksum holds,
     whose key is its file name and whose names are exactly those of the run: anything else is
     the error `pass-index-corrupt`, naming the file, **never a miss**;
  3. each blob must be in the store (`Store.contains`): one that is not is a **miss**, and the
     run is made again, its new entry replacing this one;
  4. otherwise a **hit**: the references of the files.
- A hit restores the files from the store, each verified as it is written: a blob that the
  store finds corrupt is the error `store-corrupt`, never a miss.
- Files of `tmp/` are never read as entries.

What differs from the engine's index:

| | The engine's action index | The index of passes |
|---|---|---|
| An entry holds | each output with its executable flag | each file by its name alone |
| Before the rename | the attempt is validated: the workspace inputs are measured again | nothing: a run read only what its key covers ([inputs](planning.md#materialization)) |
| Recorded | every action that succeeded | a run whose class is pass, and no other |

### Eviction

Nothing in the index is needed for a correct result: a lost entry, a lost blob or a lost index
is a miss, and costs a run. An entry may be removed at any time by removing its file; the
directory may be removed whole. Nothing removes an entry by itself, and nothing collects the
blobs of a pass that is no longer indexed.

## Errors

| Code | When |
|---|---|
| `pass-index` | The index cannot be created, read or written: `PATH: ` and the system's message, or `PASSES: not an index of passes`. |
| `pass-index-corrupt` | An entry is not what an entry is: `PATH: ` and one of `not a regular file`, `truncated`, `not a pass entry`, `unknown pass entry version V`, `checksum mismatch`, `key differs from the file name`, `files differ from those of the run`, `trailing bytes`. |

## Known-answer vectors

`tests/vectors/` holds the vectors and the encoder that made them, `encode.pl`, which shares no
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

The messages of `Test_key.decode`, by the first that applies in the order of the bytes:
`truncated`, `not a run`, `unknown run version V`, `invalid flag`, `unknown input tag N`,
`invalid reference`, `invalid UTF-8`, `result files are not in order`, `inputs are not in
order`, `program is not an executable input`, `an input lies under a root`, `trailing bytes`.
Those of `Test_passes.decode` are the texts of `pass-index-corrupt` that need no file name.

The vectors cover at least: a run with no argument, no variable, no result file and one input;
a scenario run with a root; arguments and values that are empty and that hold bytes above
`0x7f`; two runs that differ by one field, for each field, with different keys; two variables in
both orders, with different keys; each message; an entry with and without a statement.

## Checks

What the tests of this part show. Each line names what it serves: a criterion of the milestone
M0007 (`M0007 n`) or a line of the Verification of TEST-ADR-0001 (`ADR-1`).

- the vectors (`ADR-1` "Keys … match known-answer vectors");
- the key of a run changes with each field and each input, and does not change with the
  workspace's place, the store's, the work directory's, the host paths, a capability statement,
  the order in which labels are asked or the time (`ADR-1` "No key changes", `M0007 6`);
- an artifact rebuilt to identical bytes gives the same key; one byte changed in an input, the
  key of the runs that have that input and of no other (`ADR-1` "Rebuild an artifact to
  identical bytes", `M0007 4`);
- a pass is published and found; a second publication replaces the entry; a publication
  interrupted before its rename, at each step, leaves no entry and a later lookup misses
  (`ADR-1` "Pass it, then ask again: a hit");
- a blob of a pass removed from the store is a miss; an entry cut short, altered in one byte, of
  another version, under another key's name, that is a directory or a symbolic link, or whose
  names are not the run's, is `pass-index-corrupt` (`ADR-1` "Remove a blob of the pass: a miss.
  Corrupt the entry: an error");
- a run of another class publishes nothing: the index and the store hold what they held
  (`ADR-1` "Fail a run, then ask again", `M0007 6`, `M0007 7`);
- an index removed whole costs runs and nothing else.
