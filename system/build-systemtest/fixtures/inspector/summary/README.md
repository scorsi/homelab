# Graph summary fixtures

The `.summary` files are bytes laid out by hand from
[Graph summary](../../../../build-engine/docs/formats.md#graph-summary), field by field: a
throwaway script that only packs integers and prefixes lengths wrote the fields listed here; it
was not committed. No engine or inspector wrote any of them. Integers are little-endian. A
string is its `u32` length and its bytes. A reference is kind `01`, a `u64` size, algorithm `01`
and a digest of 32 bytes counting up from the byte given (`20`: `20 21 … 3f`). The digests and
sizes name no object.

## `valid.summary`, 425 bytes

Offsets are decimal, from 0, counted by hand; the test's `places` lines are these.

| Offset | Field |
|---:|---|
| 0 | header `48 42 4c 44 06 01` |
| 6 | project count 3 |
| 10 | `a`, `p1`, names `y`, `z` (25 bytes) |
| 35 | `a-b`, `p2`, name `x` (22 bytes) |
| 57 | `empty`, `p3`, no name (19 bytes) |
| 76 | target count 3 |
| 80 | entry `a-b:x`: label (9 bytes); identity length at 89, text `rust 10` at **93** |
| 100 | rule `rust-library`; field count 4 at 116 |
| 120 | `crate`, string `x"y\z` (19 bytes) |
| 139 | `features`, empty list (17) |
| 156 | `kind`, atom `rlib` (17) |
| 173 | `srcs`, list of 3 (13 before the items): glob `a/*.rs` at 186, atom `data` at 197, at 206 a string of `t`, TAB, `here`, space, `c3 a9`, `7f` |
| 221 | dependencies `a:z`, `a:y`: not sorted, declared order |
| 239 | input count 2; `zz.ml` at 243, plain, size 258, digest from `20` |
| 295 | `c3 a9 2e 6d 6c`, executable, size 72623859790382856, digest from `40` (after `zz.ml` by unsigned bytes) |
| 347 | entry `a:y`, 39 bytes; identity `files 2` at **358** |
| 386 | entry `a:z`, 39 bytes; identity at **397** |

Lengths of the three entries: 267, 39, 39. The labels `a-b:x` precede `a:y` bytewise (`-` is
below `:`), although project `a` precedes `a-b`.

`empty.summary` is the header and two zero counts.

## The base and the refusals

`base.summary` (116 bytes) has project `a`, product `p`, names `x`, `y`, and the entries `a:x`
(offset 38) and `a:y` (offset 77), each `files 2`, rule `files`, no field, dependency or input.
The other files are this file with one change, in `a:x` where an entry changes.

| File (without `.summary`) | Change |
|---|---|
| `short-header` | first 5 bytes only |
| `wrong-magic`, `wrong-kind`, `other-version` | `HBLX`; kind 7; version 2 |
| `truncated` | last byte removed |
| `huge-count` | header and project count `ff ff ff ff`, nothing more |
| `huge-length` | one project, name length `ff ff ff ff`, then `a` |
| `trailing` | `00` appended |
| `invalid-utf8` | rule `fil` `ff` `s` |
| `overlong-utf8` | field `n`, string `c0 af` |
| `bad-executable` | input `f` with flag 2 |
| `tree-reference`, `bad-algorithm` | input reference of kind 2; of algorithm 2 |
| `projects-order`, `projects-duplicate` | projects `b`, `a`; `a`, `a`; no name, no entry |
| `names-order`, `names-duplicate` | names `y`, `x`; `x`, `x`; no entry |
| `targets-order`, `targets-duplicate` | entries `a:y`, `a:x`; `a:y`, `a:y` |
| `labels-other`, `labels-missing`, `labels-extra` | entries `a:x`, `a:z`; `a:x` alone; `a:x`, `a:y`, `a:z` |
| `fields-order`, `fields-duplicate` | fields `b`, `a`; `a`, `a` |
| `inputs-order`, `inputs-duplicate` | inputs `g`, `f`; `f`, `f` |
| `unknown-dependency`, `duplicate-dependency` | dependency `a:z`; `a:y` twice |
| `scalar-tag-zero`, `scalar-tag-five`, `list-tag-in-list` | field `n` with tag 0; 5; a list holding tag 4 |
| `glob-outside` | field `n`, glob `*`, not in a list |
| `identity-*` | identity `files2`, ` 2`, `files `, `files x`, `files 0`, `files 02`, `files  2`, `files 2 ` (`no-space`, `no-name`, `no-number`, `not-number`, `zero`, `leading-zero`, `two-spaces`, `trailing-space`) |
| `first-reason` | dependency `a:z`, then an input with flag 2 and a trailing `00`: the first in the bytes is the dependency |
