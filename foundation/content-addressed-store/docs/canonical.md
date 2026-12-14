# Canonical object format, version 1

This is the byte layout specified by CONTENT-ADDRESSED-STORE-ADR-0001. Concatenate fields in the
order shown. `u8`, `u16`, `u32`, and `u64` are unsigned fixed-width integers,
least significant byte first. There is no padding, alignment, terminator,
optional field, or trailing data. Lengths count bytes, not characters.

An id is an algorithm plus a digest. The v1 algorithm tag is `1` for BLAKE3
with its standard unkeyed 32-byte output. Hash exactly the canonical bytes;
neither kind nor size is a separate hash input. The canonical text id is
`b3:` followed by 64 lowercase hex digits in digest order. A **reference** is
42 bytes: `kind:u8 | canonical_size:u64 | algorithm:u8 | digest:32 bytes`.
The kind tags are `1` blob, `2` tree, and `3` node. No other tags are defined.
Size and digest describe the referenced object, not the reference itself.

* **Blob:** its raw bytes, including the empty sequence. The expected kind is
  supplied externally. A blob may have exactly the canonical bytes (and thus
  the id and size) of a tree or node.
* **Tree:** `header | entry_count:u32 | entries`. A structured header is the
  four ASCII bytes `HCAS`, then `kind:u8 | version:u8` (version `1`).
  There are at most 1,048,576 entries, in strictly increasing unsigned bytewise
  order by name; a proper prefix sorts first. Each starts with
  `name_length:u8 | name | entry_type:u8`. A name has 1–255 opaque bytes,
  contains neither NUL nor `/`, and is neither `.` nor `..`.
* **Node:** `header | ref_count:u32 | refs | payload_length:u32 | payload`.
  The 0–65,536 references retain their order and may repeat. The payload is
  0–65,536 opaque bytes.

| Tree entry type | Following bytes |
|---|---|
| `0` regular file | One blob reference |
| `1` executable file | One blob reference |
| `2` directory | One tree reference |
| `3` symlink | `target_length:u16` then 1–4095 target bytes without NUL |

During directory import, a regular file is encoded as type `1` if its owner-execute bit (`0o100`)
is set and type `0` otherwise. Group and other execute bits are ignored. Reimporting a tree
that previously contained a file marked executable solely because of group or other execute
bits now yields a different tree id. Existing instances and stored trees remain valid as written;
no migration is provided.

Symlink targets are never resolved or normalised. Unknown tags and versions,
wrong kinds, invalid lengths or order, truncation and unused bytes are errors.
Decoding establishes syntax only: a reference does not prove that its
destination exists or matches its declared size and digest.

## Known-answer vectors

Each row gives the entire canonical byte sequence in hexadecimal, then its id.
The first two digest values are from the official BLAKE3 test vectors (input
lengths 0 and 1, first 32 output bytes). `-` denotes zero bytes.
The [test fixture](../tests/canonical.tsv) is the source for this table.

| Object | Canonical hex | Id |
|---|---|---|
| Empty blob | `-` | `b3:af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262` |
| One zero byte | `00` | `b3:2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213` |
| Tree: name `ff78`, symlink to `../` | `4843415302010100000002ff780303002e2e2f` | `b3:190099952ece0b6bad1253b39d413ec950901b2386ce9bf7ee04b74e62736862` |
| Node: one reference to the one-zero-byte blob, payload `ff00` | `48434153030101000000010100000000000000012d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e21302000000ff00` | `b3:c8f30573b34c4852fc7c7aa1f137eadf0c2863f2670036ced51098d85ef6ec8d` |

### Official BLAKE3 vectors

[`blake3-official.tsv`](../tests/blake3-official.tsv) is extracted from the
[BLAKE3 team's `test_vectors.json` at tag `1.8.9`](https://raw.githubusercontent.com/BLAKE3-team/BLAKE3/1.8.9/test_vectors/test_vectors.json),
whose SHA-256 is `dcb91ea8accc77e6d6e632af7cdc1a99a9f3ae78cf648da595c7d064db32f624`.
Each row contains the `input_len` in decimal, a tab, and the first 32 bytes
(64 hex digits) of the unkeyed `hash` field. All 35 lengths are included,
with input byte `i` set to `i mod 251`.

The vectors are available under `CC0-1.0 OR Apache-2.0 OR Apache-2.0 WITH LLVM-exception`
([upstream licences](https://github.com/BLAKE3-team/BLAKE3/blob/1.8.9/README.md#licenses)).
The store tests compare one-shot and incremental digests and the file and
stream blob references against this fixture.
