# Declaration bundle fixtures

The `.bundle` files are bytes laid out by hand from [Declaration
bundle](../../../../build-engine/docs/formats.md#declaration-bundle) and [Declaration
set](../../../../build-engine/docs/formats.md#declaration-set), field by field: a throwaway
script that only packs integers and prefixes lengths wrote the fields listed here; it was not
committed. No engine or inspector wrote any of them. A target is its rule, then its name, then
its fields; a package is its path, the `u32` length of its set and the set.

- `valid.bundle`: header `48 42 4c 44 02 04`, two packages. `system/a` (project `a`, product
  `p1`) has `x`, rule `rust-library`, with the four fields of `a-b:x` of
  [`../summary/valid.summary`](../summary/README.md), and `y`, rule `files`, no field (names in
  order, rules not); exports `gone` public (no such target) and `x` product. `system/b` (`b`,
  `p2`) is empty.
- `empty.bundle`: header and a zero count.
- `base.bundle` (69 bytes): package `s/a`, set of project `a`, product `p`, target `x` of rule
  `files` without field, export `x` product.

The refusals are `base.bundle` with one change.

| File (without `.bundle`) | Change |
|---|---|
| `short-header` | first 5 bytes only |
| `other-version`, `wrong-kind` | bundle version 3; bundle header `(1, 4)` |
| `set-version`, `set-kind` | set header `(1, 3)`; `(2, 4)` |
| `set-trailing` | `00` appended to the set, counted in its length |
| `set-short-length`, `set-beyond-file` | set length one less; one more than the file holds |
| `truncated`, `trailing` | last byte removed; `00` appended |
| `invalid-utf8` | name of the target `ff`, no export |
| `packages-order`, `packages-duplicate` | empty sets at `s/b`, `s/a`; at `s/a`, `s/a` |
| `targets-order`, `targets-duplicate` | targets named `y`, `x` (rules `a`, `b`); `x`, `x` |
| `fields-order`, `fields-duplicate` | fields `b`, `a`; `a`, `a` |
| `exports-order`, `exports-duplicate` | exports `y`, `x`; `x`, `x` |
| `scalar-tag`, `glob-outside` | field `n` with tag 5; glob `*` not in a list |
| `visibility-zero`, `visibility-three` | visibility of `x` 0; 3 |
