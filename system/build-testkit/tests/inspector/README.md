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

## Byte files

| File | Contents |
|---|---|
| `original.bin` | `61 62 63 00 64` in hex (`abc`, NUL, `d`). |
| `copy.bin` | `61 62 63 00 64` in hex, identical to `original.bin`. |
| `different.bin` | `61 62 63 01 64` in hex; byte 3 differs from `original.bin`. |
| `shorter.bin` | `61 62 63` in hex; ends at offset 3. |
| `find.bin` | ASCII `START`, 4,089 ASCII `x` bytes, then ASCII `CROSSEND`; 4,102 bytes total, with `CROSS` at offset 4,094 and `END` at 4,099. |
