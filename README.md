# Homelab milestones

This orphan branch, `milestones`, holds the homelab's milestone entries until the forge exists. An entry
specifies a milestone, its acceptance criteria and invariants, and records the evidence required by the
Definition of Done (HOMELAB-ADR-0008). Entries apply decisions; they never make them. Decisions live on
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
| [M0002](./M0002-content-addressed-store.md) | Content-addressed store | CONTENT-ADDRESSED-STORE | closed |
| [M0003](./M0003-build-engine-builds-and-tests-the-store.md) | The build engine builds and tests the content-addressed store | BUILD-ENGINE, CONTENT-ADDRESSED-STORE | closed |
