# Artifact report fixtures

The `.report` files are bytes laid out by hand from [Artifact
report](../../../../build-engine/docs/formats.md#artifact-report), field by field: a throwaway
script that only packs integers and prefixes lengths wrote the fields listed here; it was not
committed. No engine or inspector wrote any of them. A reference is kind `01`, a `u64` size,
algorithm `01` and 32 bytes counting up (modulo 256) from a first byte. An artifact is its
name, kind, role, ABI, executable flag, reference and requirements.

`valid.report`: header `48 42 4c 44 07 01`, consumer `c"1`, four targets.

| Target | Producer | Artifacts |
|---|---|---|
| `a:files` | 0 | `data.txt`: opaque `files`/`data`, role `fixture`, ABI absent, size 5, from `20` |
| `a:lib` | 1, `rust`, `x86_64-unknown-linux-gnu` | `lib.a`: kind 2, role `r`, ABI `c`, size 72623859790382856, from `40`; `out.log`: kind 3, role `stdout`, size 0, from `60` |
| `a:none` | 0 | none |
| `b:tool` | 1, `ocaml`, `x86_64-linux` | `tool`: kind 1, role `tool`, ABI `x`, flag 1, size 258, from `80`, five requirements; `tool-real`: size 1, from `00`; `zz`: role `lib`, size 2, from `01` |

The requirements of `tool`: beside `tool-real`, beside `zz`, capability `gpu` `/dev/dri`,
`posix-shell` `/bin/dash`, `posix-shell` `/bin/sh`. The beside ones name later artifacts, and
come first whatever the names of the capabilities.

`base.report` (86 bytes): consumer `c`, target `a:x` without toolchain, one artifact `f`:
kind 1, role `r`, ABI absent, flag 0, size 1, from `00`, no requirement. The refusals start from
it.

| File (without `.report`) | Change |
|---|---|
| `short-header` | first 5 bytes only |
| `other-version`, `wrong-kind` | version 2; kind 6 |
| `truncated`, `trailing` | last byte removed; `00` appended |
| `invalid-utf8` | consumer `ff`, `a:x` without artifact |
| `bad-executable` | flag 2 |
| `tree-reference`, `bad-algorithm` | reference of kind 2; of algorithm 0 |
| `no-target` | zero targets |
| `targets-order`, `targets-duplicate` | `a:y`, `a:x`; `a:x`, `a:x`, without artifact |
| `artifacts-order`, `artifacts-duplicate` | `g`, `f`; `f`, `f` |
| `producer-tag` | producer 2 |
| `kind-tag-zero`, `kind-tag-five`, `abi-tag` | kind 0; 5; ABI tag 2 |
| `requirement-tag-zero`, `requirement-tag-three` | requirement tag 0; 3, with the name `g` |
| `req-*` | `f` with two requirements, beside artifacts `g` and `h`: capability before beside; beside `h`, `g`; beside `g` twice; capabilities `b` `/a`, `a` `/b`; `a` `/b`, `a` `/a`; `a` `/a` twice |
| `name-*`, `beside-name-*` | artifact name, or beside name, empty, `.`, `..`, `a/b`, `a` NUL `b` |
| `beside-itself`, `beside-missing` | `f` beside `f`; beside `g` |
| `beside-missing-late` | `f` beside `z`, then artifact `g` with flag 2: the flag is met first |
| `beside-missing-first` | target `a:x` with `f` beside `g`, then target `a:y` with a flag 2: the first target ends first |
| `path-*` | capability `s` at `bin/sh`, empty, `/bin//sh`, `/bin/`, `/bin/./sh`, `/bin/../sh` |
