# Hand-written package tool fixtures

The `.obj` files are complete object files for a layout-1, `none`-encoded store.
Their first five bytes are `HOBJ 00`; the canonical bytes start immediately
after that. `references.txt` records the size and BLAKE3 id of those canonical
bytes (`tail -c +6 FILE | cas-test-tool hash-blob`). The `.bin` files are the
raw envelope bytes, without `HOBJ 00`. The test publishes those with
`cas-test-tool put-blob`, so the store verifies the bytes as a blob and the
tool under test reads the malformed envelope.

The byte layouts come from the [store's canonical format](../../../../foundation/content-addressed-store/docs/canonical.md)
and the [package formats](../../../package-manager/docs/formats.md). Fixed-width
integers are little-endian. In the descriptions below, `str` is a four-byte
length followed by exactly that many ASCII bytes, and every count is four bytes.

## Accepted fixtures

The reference fields are deliberately synthetic: a read of one node does not
traverse its references. Each has algorithm `01` between its size and digest.
Their distinct sizes and digest bytes make a change of rank visible.

| Reference | Kind byte | Size (u64) | Digest bytes (hex) |
|---|---|---:|---|
| Tree | `02` | 10 | `00` through `1f` |
| Left | `03` | 64 | `20` through `3f` |
| Right | `03` | 65 | `40` through `5f` |

| Field | `candidate.obj` | `rich-package.obj` |
|---|---|---|
| Canonical header | `HCAS 03 01` | `HCAS 03 01` |
| Reference count and list | 2: Left, Right | 3: Tree, Left, Right |
| Payload length | `45 00 00 00` (69) | `c1 00 00 00` (193) |
| Payload header | `HPKG 02 01` | `HPKG 01 01` |
| Name and origin (package only) | absent | `str kit:rich` (8), origin `01` |
| Platform | `str x86_64-unknown-linux-gnu` (24) | same |
| Revision (candidate only) | `str r1` (2) | absent |
| Named/required packages | 2: `str kit:left` (8), `str kit:right` (9) | same |
| Commands (package only) | absent | 2: `str bin/hlab-a` (10), `str bin/hlab-b` (10) |
| Artifacts (package only) | absent | 2: `str bin/asset` (9), requirements below; `str bin/hlab-b` (10), requirements below |

For `bin/asset`, the requirement count is 1, followed by tag `01` and
`str runtime` (7). For `bin/hlab-b`, the count is 2, followed by the same
beside requirement, then tag `02`, `str kernel` (6), and `str /kernel` (7).

## Refused fixtures

Fields are unchanged from the stated base except for the following edits.
In the small package base, keep Tree alone (reference count 1), keep the package
name, origin and platform, and use zero counts for requires, commands and
artifacts. Its payload length is 59 (`3b 00 00 00`).

| File | Base | Fields changed |
|---|---|---|
| `node-magic.bin` | candidate | `XCAS` in place of `HCAS`, no storage header. |
| `node-short.bin` | candidate | Keep only `HCAS 03` from the canonical bytes. |
| `payload-magic.obj` | candidate | `XPKG` in place of `HPKG`. |
| `payload-short.obj` | candidate | Reference count 0; payload length 5 and payload `HPKG 02` alone. |
| `kind.obj` | candidate | Payload kind `07`. |
| `kind-before-version.obj` | candidate | Payload kind `07` and version `02`; the kind is checked first. |
| `version.obj` | candidate | Payload version `02`. |
| `origin.obj` | small package | Origin `02`. |
| `truncated.obj` | candidate | Hand-remove the final `t` of `kit:right`, keep that string's length 9, and reduce the envelope payload length to 68. |
| `count.obj` | candidate | Named package count `ff ff ff ff`, still followed by the same two strings. |
| `payload-trailing.obj` | candidate | Append `00` and increase the payload length to 70. |
| `node-trailing.bin` | candidate | Append `00` outside the payload, leaving its length at 69; no storage header. |
| `requirement-tag.obj` | small package | Artifact count 1; `str bin/asset` (9); requirement count 1; tag `03`; `str runtime` (7). Payload length 88. |
| `empty-requirements.obj` | small package | Artifact count 1; `str bin/asset` (9); requirement count 0. Payload length 76. |
| `reference-kind.obj` | candidate | Tree in place of Left. Both are well-formed store references; the candidate position requires a node. |
| `reference-algorithm.bin` | candidate | Left's algorithm byte is `02`; no storage header. |
| `reference-count.obj` | candidate | Reference count 1, Right removed, both labels still present in the payload. |

## Stand-in engine reports

`engine-reports.hex` has one hand-written byte string per `report` case, from
the [artifact report format](../../../build-engine/docs/formats.md#artifact-report).
The first word is the plan case; the spaces between byte fields are not
part of the file the engine must write.

Each row begins with `HBLD 07 01`, followed by the consumer string (four-byte
little-endian length and ASCII `build-cli`, 9 bytes, or `other`, 5 bytes) and
a four-byte target count. Each target has its label string (`build-cli:alpha`,
15 bytes; `build-cli:unexpected`, 20; `build-cli:zulu`, 14), producer tag `01`,
toolchain string `ocaml` (5), platform string `x86_64-unknown-linux-gnu` (24),
and artifact count `00000000`. There are no artifact bytes or trailer.

| Case | Consumer | Target count and sorted target suffixes |
|---|---|---|
| `empty-outputs` | `build-cli` | 2: `alpha`, `zulu` |
| `consumer` | `other` | 2: `alpha`, `zulu` |
| `different-labels` | `build-cli` | 2: `alpha`, `unexpected` |
| `more-labels` | `build-cli` | 3: `alpha`, `unexpected`, `zulu` |
| `no-target` | `build-cli` | 0 |
