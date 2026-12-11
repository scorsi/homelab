# Sekkeizu milestones

This orphan branch, `milestones`, holds Sekkeizu's milestone entries until the forge exists. An entry
specifies a milestone, its acceptance criteria and invariants, and records the evidence required by the
Definition of Done (SEKKEIZU-ADR-0008). Entries apply decisions; they never make them. Decisions live on
the `adr` branch.

- **Name**: `M<NNNN>-<slug>.md`. Numbers follow the order of the path, across all products. A number
  is never reused.
- **Products**: the `products` field lists every product the milestone delivers or changes.
- **Status**: `proposed` → `opened` → `closed`, or `abandoned`. Agents write `proposed` entries. Only the
  owner sets `opened`, `closed` or `abandoned`, and fills the matching date.
- New entries start from [`TEMPLATE.md`](./TEMPLATE.md).

## Index

| ID | Title | Products | Status |
|---|---|---|---|
| [M0001](./M0001-toolchain-bootstrap.md) | Toolchain bootstrap | — | closed |
| [M0002](./M0002-kura-store.md) | Kura store | KURA | closed |
| [M0003](./M0003-build-and-test-kura.md) | Dandori and Kumiki build and test Kura | DANDORI, KUMIKI, KURA | proposed |
