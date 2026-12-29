---
id: M0010
title: Third-party recipes under packages/
status: proposed
products: [BUILD, PACKAGE]
adrs: [HOMELAB-ADR-0002, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0008, HOMELAB-ADR-0009, HOMELAB-ADR-0005, HOMELAB-ADR-0010, BUILD-ADR-0002, BUILD-ADR-0001, HOMELAB-ADR-0011, PACKAGE-ADR-0001]
created: 2026-12-19
opened:
closed:
reference-revision:
---

# M0010 — Third-party recipes under packages/

## Goal

Software from outside the repository enters through the package system. Recipes in
`packages/<name>/`, written with `package-lang`, declare it; **the package system owns their
pins and fetches their archives**, by an explicit command that alone uses the network; the
build engine measures a fetched archive as an external root and fetches nothing. Adding a
recipe can never break the engine's own build. The interim `third-party/` leaves: its pins
move to `packages/`, and its fetch script and its shell test are replaced. A first binary
recipe provides the kernel that M0012 boots.

## Language, product and deferrals

- **The language makes possible**: recipe conventions for pinned archives as library code.
- **The product verifies**: a recipe is required only by targets that use it; a tampered archive is
  refused before extraction; a pin change affects only its consumers.
- **Still deferred**: toolchains as packages, with the pins, the fetch and the update that
  `bootstrap/` still holds for them (M0011); kernels built from source; adoption of the
  upstream BLAKE3 crate by the store (the owner's decision).

## Scope

In:

- The recipe format, defined by the package manager (HOMELAB-ADR-0004): a recipe file has a recipe
  header instead of a project header, no layer and no `hlab-` prefix, and depends only on recipes.
- Layout validation of `packages/<name>/build.sexp` beside `<layer>/<project>/build.sexp`.
- **The pins of a recipe, and their format**: the package system's. It starts from the format
  that `third-party/` and `bootstrap/pins/` share today, an ordered list of URLs and a SHA-256
  manifest, and the ADRs at opening say what it becomes.
- **The fetch, a command of the package system**: it fetches declared, pinned archives into a
  cache that is named explicitly, verifies them on fetch and before use, and is the only thing
  that uses the network (HOMELAB-ADR-0009). It takes the place of `third-party/fetch.sh`.
- External roots: a fetched, verified archive is a root whose files the engine hashes when a covered
  target uses them, and is required only then.
- Migration of `third-party/rust/*` (`arrayvec`, `blake3`, `cfg-if`, `constant_time_eq`,
  `cpufeatures`) with their configuration and evidence; `blake3` built as a `rust-library`.
- **`third-party/` is removed**: its pins, `fetch.sh`, and `tests/fetch-check.sh`. What that
  shell test checked (cache reuse, a corrupt archive, an archive member that escapes, a
  restricted `PATH`) becomes scenarios of `system/package-systemtest`, on the package system's
  command. `bootstrap/tests/restrict-path.sh` and `file-url.sh` lose this user; they leave
  with their last one, in M0011.
- A binary recipe for a pinned Linux kernel image and its modules.

Out: toolchains, and everything of `bootstrap/` (its pins, `tools/fetch.sh`, `tools/update.sh`,
its scenarios), which pass in M0011; the update of a pin with the verification of a
signature, which M0011 writes for the toolchains and which serves recipes too; building a
kernel.

## Prerequisites

- M0018 closed. This entry depends neither on M0008 nor on M0009.
- HOMELAB-ADR-0011 accepted.
- At opening: the recipe format, the pins, the fetch and external roots recorded in the PACKAGE
  and BUILD ADRs, and HOMELAB-ADR-0009 amended to name the package system as what fetches.

## Acceptance criteria

1. With recipes present and none of their archives fetched, a build of `build-cli:hlab-build`
   passes and so does `build-systemtest:handoff`: a recipe is required only by the targets
   that use it.
2. A recipe depending on a project, a project header under `packages/`, a recipe header under a
   layer and a prefixed recipe name are refused before any action.
3. `blake3` built from its recipe passes the official vectors already used by the store's tests.
4. A corrupted cached archive is refused before extraction. With verified archives present and
   without the network, a rebuild yields the same graph and pins, whatever native manifests
   the archives contain. How a scenario is without the network is said at opening: the
   process backend shares the host's.
5. Changing one pin affects exactly its recipe's targets and their consumers.
6. The kernel recipe exports the image and modules; its pin records how the archive was verified
   and the kernel options M0012 relies on.
7. `third-party/` does not exist. No shell file fetches or tests a fetch of third-party
   sources; what `third-party/tests/fetch-check.sh` checked is shown by scenarios.
8. Each check above is a scenario in the common language, of a run on the workspace, or by
   name only when it needs the network. `hlab-test run` passes on the reference revision.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| Building never fetches or updates | HOMELAB-ADR-0009 | Criteria 1 and 4 |
| The package system alone fetches and holds pins | HOMELAB-ADR-0011 | Criterion 7; the pins of the toolchains wait for M0011 |
| Nothing above `system/` is needed to build it | HOMELAB-ADR-0004 | Criterion 1 |
| Recipes are not projects | HOMELAB-ADR-0004 | Criterion 2 |

## Build and test

The installed build engine builds; `hlab-test` tests. The seed is unchanged: it builds the
store and the engine without the package system and without evaluating a recipe. If the owner
adopts the upstream BLAKE3 crate, the seed needs those sources too: it fetches them by
itself, reading their pins as plain data, as M0011 has it do for the toolchains.

## Demonstration

The fetch command of the package system on the recipes, a build that uses them, and `hlab-test run`.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- An unreachable origin blocks fetching; a recovery kit must carry the archives.
- The toolchains are still fetched by the scripts of `bootstrap/` until M0011.

## Unblocks

Toolchains as packages (M0011); kernel and firmware for M0012 and M0013; upstream crates
for the store and the own VMM.

## Review
