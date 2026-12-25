# Inspector fixtures

Offsets are zero-based. Numeric ELF fields are little-endian; lengths and offsets below are
decimal. These are metadata specimens, not runnable executables.

## ELF files

`stripped.elf` is the 216-byte reference. Its first 16 bytes are `7f 45 4c 46 02 01 01`
followed by nine zero bytes. The rest of the 64-byte ELF header has these fields in order, with
their widths in bytes:

| Fields | Widths | Values |
|---|---|---|
| `e_type`, `e_machine`, `e_version` | 2, 2, 4 | 3 (`ET_DYN`), 62 (x86-64), 1 |
| `e_entry`, `e_phoff`, `e_shoff`, `e_flags` | 8, 8, 8, 4 | 0, 64, 152, 0 |
| `e_ehsize`, `e_phentsize`, `e_phnum`, `e_shentsize`, `e_shnum`, `e_shstrndx` | 2 each | 64, 56, 1, 64, 1, 0 |

Its single program header begins at 64. `p_type` and `p_flags` are four bytes each, with
values 2 (`PT_DYNAMIC`) and 4 (readable). The remaining fields are eight bytes each:
`p_offset = 120`, `p_vaddr = p_paddr = 0`, `p_filesz = p_memsz = 32`, `p_align = 8`.
The dynamic segment holds `(DT_NEEDED = 1, 0)` and `(DT_NULL = 0, 0)`, each pair two
eight-byte integers. The single 64-byte section header at 152 is all zeroes (`SHT_NULL`).

| File | Size (bytes) | Exact changes from `stripped.elf` |
|---|---:|---|
| `stripped.elf` | 216 | None: no `PT_INTERP`, search-path tag or `SHT_SYMTAB`. |
| `interpreter.elf` | 288 | Set `e_phnum = 2`, `e_shoff = 224` and the dynamic header's `p_offset = 176`. Add a program header at 120 with `p_type = 3` (`PT_INTERP`), `p_flags = 4`, `p_offset = 208`, zero addresses, `p_filesz = p_memsz = 16`, and `p_align = 1`. Put ASCII `/example/loader` and one NUL byte at 208, immediately after the dynamic segment. |
| `rpath.elf` | 232 | Insert `(15, 0)` (`DT_RPATH`) before `DT_NULL`, set dynamic `p_filesz = p_memsz = 48` and `e_shoff = 168`. |
| `runpath.elf` | 232 | Insert `(29, 0)` (`DT_RUNPATH`) before `DT_NULL`, set dynamic `p_filesz = p_memsz = 48` and `e_shoff = 168`. |
| `symbols.elf` | 216 | Set the four-byte `sh_type` at offset 156 to 2 (`SHT_SYMTAB`). |
| `no-needed.elf` | 200 | Omit `DT_NEEDED`, leaving only `DT_NULL`, set dynamic `p_filesz = p_memsz = 16` and `e_shoff = 136`. |
| `invalid.elf` | 64 | Replace the entire file with 64 zero bytes, so `e_ident` lacks the ELF magic. |
| `truncated.elf` | 215 | Omit the final zero byte; `e_shoff = 152` and `e_shentsize = 64` now describe a section header one byte longer than the file allows. |

The following copies change only the indicated bytes. Byte values are hexadecimal.

| File | From | Offset and old → new byte | Meaning |
|---|---|---|---|
| `load.elf` | `stripped.elf` | 64: `02` → `01` | Valid control with `PT_LOAD` instead of `PT_DYNAMIC`. |
| `symbols-with-data.elf` | `symbols.elf` | 176: `00` → `78`; 184 and 208: `00` → `18` | Valid control with a symbol-table payload at offset 120, size and entry size 24. |
| `dynamic-padding.elf` | `rpath.elf` | 136: `0f` → `00` | Valid control with `DT_NEEDED`, `DT_NULL`, then padding. |
| `zero-version.elf` | `stripped.elf` | 20: `01` → `00` | `e_version` is zero; the identification version is still 1. |
| `zero-section-offset.elf` | `stripped.elf` | 40: `98` → `00` | `e_shoff` is zero despite a nonzero section count. |
| `load-out-of-range.elf` | `load.elf` | 72: `78` → `d9` | `PT_LOAD.p_offset` is 217 in a 216-byte file. |
| `symbols-out-of-range.elf` | `symbols-with-data.elf` | 176: `78` → `d9` | `SHT_SYMTAB.sh_offset` is 217 in a 216-byte file. |
| `wrong-byte-order.elf` | `stripped.elf` | 5: `01` → `02` | The identification says big-endian. |
| `wrong-machine.elf` | `stripped.elf` | 18: `3e` → `03` | The machine says x86 rather than x86-64. |
| `partial-dynamic-record.elf` | `stripped.elf` | 96: `20` → `1f` | `PT_DYNAMIC.p_filesz` is 31, not a multiple of the 16-byte record size. |
| `needed-after-null.elf` | `dynamic-padding.elf` | 152: `00` → `01` | The padding looks like `DT_NEEDED`, but `DT_NULL` ended the dynamic list at offset 136. Only the record at 120 counts. |

## Byte files

| File | Contents |
|---|---|
| `original.bin` | `61 62 63 00 64` in hex (`abc`, NUL, `d`). |
| `copy.bin` | `61 62 63 00 64` in hex, identical to `original.bin`. |
| `different.bin` | `61 62 63 01 64` in hex; byte 3 differs from `original.bin`. |
| `shorter.bin` | `61 62 63` in hex; ends at offset 3. |
| `find.bin` | ASCII `START`, 4,089 ASCII `x` bytes, then ASCII `CROSSEND`; 4,102 bytes total, with `CROSS` at offset 4,094 and `END` at 4,099. |
