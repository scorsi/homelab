---
id: M0010
title: Third-party recipes under packages/
status: proposed
products: [BUILD, PACKAGE]
adrs: [HOMELAB-ADR-0002, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0008, HOMELAB-ADR-0009, HOMELAB-ADR-0005, HOMELAB-ADR-0010, BUILD-ADR-0002, BUILD-ADR-0001]
created: 2026-12-19
opened:
closed:
reference-revision:
---

# M0010 — Third-party recipes under packages/

## Goal

Software from outside the repository enters the build graph through recipes in `packages/<name>/`,
written with `package-lang`. Their pinned archives are fetched by an explicit step and measured as
external roots, and adding a recipe can never break the engine's own rebuild. The interim
`third-party/` pins move there, and a first binary recipe provides the kernel that M0012 boots.

## Language, product and deferrals

- **The language makes possible**: recipe conventions for pinned archives as library code.
- **The product verifies**: a recipe is required only by targets that use it; a tampered archive is
  refused before extraction; a pin change affects only its consumers.
- **Still deferred**: toolchains declared by recipes (M0011), kernels built from source, adoption
  of the upstream BLAKE3 crate by the store (the owner's decision).

## Scope

In:

- The recipe format, defined by the package manager (HOMELAB-ADR-0004): a recipe file has a recipe
  header instead of a project header, no layer and no `hlab-` prefix, and depends only on recipes.
- Layout validation of `packages/<name>/build.sexp` beside `<layer>/<project>/build.sexp`.
- External roots: a fetched, verified archive is a root whose files the engine hashes when a covered
  target uses them, and is required only then.
- An explicit fetch command reusing the pin format; only it uses the network (HOMELAB-ADR-0009).
- Migration of `third-party/rust/*` (`arrayvec`, `blake3`, `cfg-if`, `constant_time_eq`,
  `cpufeatures`) with their configuration and evidence; `blake3` built as a `rust-library`.
- A binary recipe for a pinned Linux kernel image and its modules.

Out: toolchains, which move in M0011; building a kernel.

## Prerequisites

- M0006 closed; this entry can run in parallel with M0007 to M0009.
- The recipe format and external roots recorded in the PACKAGE and BUILD ADRs at opening.

## Acceptance criteria

1. With recipes present, sources not fetched and networking disabled (`unshare -n`), the handoff
   replay rebuilds the engine.
2. A recipe depending on a project, a project header under `packages/`, a recipe header under a
   layer and a prefixed recipe name are refused before any action.
3. `blake3` built from its recipe passes the official vectors already used by the store's tests.
4. A corrupted cached archive is refused before extraction. With verified archives present and
   networking disabled, a rebuild yields the same graph and pins, whatever native manifests the
   archives contain.
5. Changing one pin affects exactly its recipe's targets and their consumers.
6. The kernel recipe exports the image and modules; its pin records how the archive was verified
   and the kernel options M0012 relies on.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| Building never fetches or updates | HOMELAB-ADR-0009 | Criteria 1 and 4 |
| Nothing above `system/` is needed to rebuild it | HOMELAB-ADR-0004 | Criterion 1 |
| Recipes are not projects | HOMELAB-ADR-0004 | Criterion 2 |

## Bootstrap

The seed still builds the store and engine without the package manager or any recipe. If the owner
adopts the upstream BLAKE3 crate, the seed step builds those crates from the same pins.

## Demonstration

Proposed: the fetch command and recipe declarations. Existing: `third-party/fetch.sh` and the
handoff replay.

## Evidence

None yet.

## Divergences

Since the twelfth landing of [M0007](./M0007-scenario-tests-in-the-common-language.md),
the handoff replay named in the demonstration has been replaced as the landing
judge by `sh bootstrap/gate.sh WORK` (`29e5155f:system/test-cli/docs/gate.md:3-13`).

None identified.

## Known limitations

- An unreachable origin blocks fetching; a recovery kit must carry the archives.

## Unblocks

Toolchains declared by recipes (M0011); kernel and firmware for M0012 and M0013; upstream crates
for the store and the own VMM.

## Review
