# Formats

Byte layouts of the build engine. They apply BUILD-ADR-0001 and
BUILD-ADR-0002. Concatenate fields in the order shown. Integers are unsigned, fixed-width and
little-endian. There is no padding, terminator, optional field or trailing data. A decoder
rejects unknown tags and versions, wrong order, duplicates, truncation and unused bytes.

- `str` is `length:u32 | bytes`. Strings are UTF-8, with no Unicode normalization.
- `ref` is the 42-byte store reference: `kind:u8 | size:u64 | algorithm:u8 | digest:32 bytes`
  (see the store's [`docs/canonical.md`](../../../foundation/content-addressed-store/docs/canonical.md)). Its text form is `blob|tree|node,SIZE,b3:HEX`.
- `list<T>` is `count:u32 | T...`. "Sorted" means strictly increasing by the unsigned bytes of
  the named field, which therefore has no duplicates.
- Every structure starts with a header: the four ASCII bytes `HBLD`, `kind:u8`, `version:u8`.
  The current (kind, version) pairs are `(1, 2)` declaration set, `(2, 2)` declaration bundle,
  `(3, 1)` action and `(4, 1)` index entry. Version 1 declaration sets and bundles are not accepted.

## Declaration set

The canonical encoding of the declarations from one `build.sexp` file.

```
header(1, 2) | project:str | targets:list<target>     targets sorted by name
target   := rule:str | name:str | fields:list<field>  fields sorted by name
field    := name:str | value
value    := scalar  OR  (4:u8 | items:list<scalar>)
scalar   := tag:u8 | text:str
```

| Scalar tag | Text represents |
|---|---|
| `1` | A string, including a literal source path or a dependency label. |
| `2` | A symbol, including a visibility or a symbolic toolchain name. |
| `3` | A glob pattern; valid only as an item of a sources list. |

The registered rule schema determines the required fields, their types and allowed values, and
whether each list is a set or a sequence. The same schema validates build-file declarations and
decoded fields. Set items must be strictly sorted by tag, then text. Sequences preserve declared
order, and their schema specifies whether repetitions are allowed. Lists are not nested.
For Rust, flags are a sequence without repetitions; features, cfgs, and source paths and globs form
sets, and links are a set of labels as written (`:gen` and `p:gen` are distinct strings; the core
resolves both).

## Declaration bundle

The evaluated declarations of a whole workspace, used to run the build engine without evaluating build
files.

```
header(2, 2) | packages:list<package>                sorted by path
package  := path:str | set_length:u32 | v2 declaration set bytes
```

`path` is workspace-relative and must not have a `.git` component. The workspace root package
has the empty path.

## Action

The canonical description of one resolved operation. The build engine computes its key from these bytes
and [executes](execution.md) exactly what they describe. The Rust backend owns this transitional
v1 encoding; the planner and action index treat the canonical bytes as opaque.

```
header(3, 1) | command:u8 | toolchain:str | toolchain_identity:str | runner:ref | platform:str
          | edition:str | optimize:str | crate:str | flags:list<str>
          | features:list<str> | cfgs:list<str> | root:str
          | inputs:list<file> | consumed:list<file> | environment:list<variable>
          | outputs:list<str> | policy:str
file     := path:str | executable:u8 | ref            sorted by path; ref kind is blob
variable := name:str | value:str                      sorted by name
```

The Rust backend lowers a resolved target as follows:

| Field | Value |
|---|---|
| `command` | `1` rlib (rust-library), `2` staticlib (rust-staticlib), `3` bin (rust-binary), `4` test (rust-test) |
| `toolchain` | The target's toolchain name. |
| `toolchain_identity` | The identity given for that toolchain by the configuration. |
| `runner` | Blob reference of the bytes of the toolchain's launcher file. |
| `platform`, `edition`, `optimize`, `crate`, `flags`, `root` | From the declaration. |
| `features`, `cfgs` | From the declaration, each list sorted bytewise and encoded even when empty. |
| `inputs` | Every resolved input: package-relative path, `1` if the file's owner-execute bit is set, else `0`, and the blob reference of its bytes. |
| `consumed` | For each direct linked output `O` of `P:T`: path `_outputs/P/T/O`. For an inherited-only output: `_outputs/_transitive/P/T/O`. Both use the executable flag and reference from the original producer's result. |
| `environment` | The configuration's `environment` entries. |
| `outputs` | `lib<crate>.rlib` for `rlib`, `lib<crate>.a` for `staticlib`, the declared output for `bin`, `["stderr", "stdout"]` for `test`. |
| `policy` | `local`: the only execution policy of M0003. |

The action contains no package path, no label, no producer key and no build file text.

### Action key

`key = BLAKE3-256(prefix | action bytes)`, where `prefix` is the 31 ASCII bytes
`homelab-build-engine-action-key` followed by one `0x00` byte, 32 bytes in total. The key is
written as 64 lowercase hex digits. It is not a store id: a blob with the same bytes as an action
has a different id. A store hashing error prevents the engine from producing a key.

## Index entry

The action index maps an action key to a validated result (BUILD-ADR-0002).

```
header(4, 1) | key:32 bytes | outputs:list<result> | checksum:32 bytes
result   := name:str | executable:u8 | ref            sorted by name
```

`checksum` is BLAKE3-256 of all preceding bytes of the entry. A failure to compute it is a
store error: publication leaves no new entry, and lookup does not report a miss.

### Index directory

```
INDEX/format                  the 28 bytes "build-engine-action-index 1\n"
INDEX/entries/HH/KEY          one entry; HH is the first two hex digits of KEY
INDEX/tmp/                    in-progress publications
```

- A missing `INDEX` directory is created with its `format` file. An existing one whose `format`
  differs is refused.
- **Publication** of a validated result: write a new uniquely named file in `tmp/` (step
  `written`), fsync it (step `synced`), rename it to `entries/HH/KEY` (step `renamed`), then
  fsync `entries/HH` and, if it was created, `entries/`. Replacing an existing entry for the
  same key is allowed.
- **Lookup**: no entry is a miss. An entry that fails to decode, whose checksum differs or whose
  key differs from its file name is an `index-corrupt` error naming the file, never a miss. The
  output names must match the backend's promised exports, or lookup reports the same error.
  Otherwise each output must be present in the store instance: a missing object is a miss
  (the action runs again and its new entry replaces this one); a corrupt object is a
  `store-corrupt` error. A hit binds the recorded files to their [artifact specifications](rules.md).
- Files in `tmp/` are never read as entries.

## Known-answer vectors

[`tests/vectors/`](../tests/vectors/) holds a workspace, a configuration template, a launcher
file and `expected.tsv`: for each target, its label, the action bytes in hex and the key.
They were computed with an encoder independent of the build engine, and BLAKE3 from the store's test tool.
Replay with `hlab-build plan`, supplying the outputs of `vectors:lib` (the blob `abcd`) and
`vectors:stat` (the blob `efgh`); see [the test runner](../tests/vectors/check.sh).

`vectors:lib`, key `ea7c73d9c988d02bc81b025f4160ce554ff5a51246314d14dd451b61903309b7`:

| Field | Bytes |
|---|---|
| `header` | `48424c440301` |
| `command` | `01` |
| `toolchain` | `0400000072757374` |
| `toolchain_identity` | `0c00000072757374632d312e39352e30` |
| `runner` | `013700000000000000018075d20e654a3f9543a460900288be87592a0aebae296e1580689f062db17ece` |
| `platform` | `180000007838365f36342d756e6b6e6f776e2d6c696e75782d676e75` |
| `edition` | `0400000032303234` |
| `optimize` | `0100000032` |
| `crate` | `070000007665635f6c6962` |
| `flags` | `010000000d0000002d436465627567696e666f3d30` |
| `features` | `00000000` |
| `cfgs` | `00000000` |
| `root` | `060000006c69622e7273` |
| `inputs` | `01000000060000006c69622e72730001210000000000000001bd96667b3d816c356859e8c7a5684c1af1a0309302540a4e5d43eee8a243ac62` |
| `consumed` | `00000000` |
| `environment` | `02000000060000004c435f414c4c01000000430400000050415448100000002f6e6f6e6578697374656e742f62696e` |
| `outputs` | `010000000f0000006c69627665635f6c69622e726c6962` |
| `policy` | `050000006c6f63616c` |
