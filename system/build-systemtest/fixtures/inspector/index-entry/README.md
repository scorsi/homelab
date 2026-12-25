# Inspector index-entry fixtures

These are hand-written byte strings for [Index entry](../../../../build-engine/docs/formats.md#index-entry).
Offsets are zero-based and decimal; byte values are hexadecimal. Every complete checksum is
BLAKE3-256 of the bytes before it, using `cas-test-tool hash-blob` on standard input and
appending the 32 digest bytes in their printed order. Neither the action key nor the
referenced object digests name real objects; this verb decodes the entry without a store.

## Accepted entry

`valid.entry` is 174 bytes. Ranges in the byte column are inclusive:

| Offset | Field | Bytes |
|---:|---|---|
| 0 | Header (`HBLD`, kind 4, version 1) | `48 42 4c 44 04 01` |
| 6 | Action key | `00` through `1f` |
| 38 | Output count | `02 00 00 00` |
| 42 | First name length | `03 00 00 00` |
| 46 | First name, `app` | `61 70 70` |
| 49 | Executable | `01` |
| 50 | Blob kind | `01` |
| 51 | Blob size, 258 | `02 01 00 00 00 00 00 00` |
| 59 | BLAKE3 algorithm | `01` |
| 60 | Blob digest | `20` through `3f` |
| 92 | Second name length | `03 00 00 00` |
| 96 | Second name, `bin` | `62 69 6e` |
| 99 | Plain | `00` |
| 100 | Tree kind | `02` |
| 101 | Tree size, 72623859790382856 | `08 07 06 05 04 03 02 01` |
| 109 | BLAKE3 algorithm | `01` |
| 110 | Tree digest | `40` through `5f` |
| 142 | Checksum of bytes 0–141 | `a85eb46a1c782ed42983b571362cb2c34d074eecb851b92baaa1036ff086aefb` |

## Refused entries

Each entry starts from `valid.entry`, keeping every field except the stated change. Edits
to the 142-byte body have a newly computed checksum.

| File | Exact change | Checksum bytes |
|---|---|---|
| `short-header.entry` | Keep only bytes 0–4; the version byte and the rest of the entry are absent. | Absent. |
| `wrong-header.entry` | Offset 5: `01` → `02`; wrong version. | `104347dbb590da03628d70cd0f6faa6a11f5525bea310bccc2f76fe654be76cc` |
| `invalid-utf8.entry` | Offset 96: `62` → `ff`; invalid UTF-8 start byte in `bin`. The names remain in unsigned byte order. | `c493cc7ea75e15529512e99df8efe6c7c373ec51ecca4644dda596bebaeead0c` |
| `name-space.entry` | Offset 47: `70` → `20`; space in `app`. | `6db48c934677106fb9b70448dd1cabfda5d2101bb02f4d4227125bfcc56c8d80` |
| `name-line-feed.entry` | Offset 47: `70` → `0a`; line feed in `app`. | `8e3e89b079edddd2e26d124220ad7bae51d430c681f368fbb480a89b11c2998a` |
| `bad-executable.entry` | Offset 49: `01` → `02`; unknown executable flag. | `cef391e5bdca946147235bb2b459ea5554f6e498b8c25ab409c95128500eab88` |
| `truncated-checksum.entry` | Omit byte 173, `fb`; the final field runs off the file. | First 31 bytes of the valid checksum. |
| `unused-bytes.entry` | Append `00` at offset 174, after the complete checksum. | Unchanged. |
| `out-of-order.entry` | Offset 96: `62` → `61`; `ain` sorts before `app`. | `dcc976b9de762423a8c919a3e4ab68fa7b10761df6f2287b468e52f0cb39287f` |
| `duplicate-name.entry` | Offsets 96–98: `62 69 6e` → `61 70 70`; the names are equal. | `2826d3eb1478ce2e863c67333cd3fda8fe798417649f0be7c255c884021a810a` |
| `bad-kind.entry` | Offset 50: `01` → `00`; unknown reference kind. | `018cfb00aef3a97983d6b5fa453ef335f6f61212db6ff365c12d1769533ac57a` |
| `bad-algorithm.entry` | Offset 59: `01` → `02`; unknown reference algorithm. | `b1266b3d4df14217fec1c8aa4d28aaf889efdebca9fa3c8905f2f543a89a8268` |
