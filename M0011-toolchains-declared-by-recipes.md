---
id: M0011
title: Toolchains declared by recipes
status: proposed
products: [BUILD, PACKAGE]
adrs: [HOMELAB-ADR-0002, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0006, HOMELAB-ADR-0008, HOMELAB-ADR-0009, HOMELAB-ADR-0010, BUILD-ADR-0002, BUILD-ADR-0003]
created: 2026-12-21
opened:
closed:
reference-revision:
---

# M0011 — Toolchains declared by recipes

## Goal

The Rust, OCaml and Zig toolchains and the C runtime are declared by recipes under `packages/`,
and `toolchains.sexp` is deleted. Each pin has a single source, read both by the bootstrap and
by the recipes. Toolchain identities keep their contract: the hash the installer vouches for plus
the measured bytes of the glue. The bootstrap still builds the seed without the package manager.

## Language, product and deferrals

- **The language makes possible**: toolchain recipes written with `package-lang`; no new form.
- **The product verifies**: one source per pin; a toolchain is required only by the targets that
  use it; a pin or glue change invalidates exactly the actions of that toolchain.
- **Still deferred**: toolchains for other platforms (aarch64) and compilers built from source.

## Scope

In:

- Recipes for `zig`, `rust`, `ocaml` and the glibc runtime: their pins, glue files (launchers, link
  drivers, environment scripts), declared target and, for OCaml, the inventory of standard library
  modules now declared in `toolchains.sexp`.
- One place for pins, read by `bootstrap/` and by the recipes, without a copy; the update
  procedure (`bootstrap/tools/update.sh`) writes only there.
- The engine learns toolchains from the recipes and the configured roots; `toolchains.sexp` and
  its reader are deleted.
- The documentation of the bootstrap and of the formats follows.

Out: new platforms, new toolchain versions, building compilers.

## Prerequisites

- M0010 closed (recipes and external roots exist). This entry can run in parallel with M0012 to M0016.
- A PACKAGE ADR amendment: toolchain recipes, the single source of pins, and how the engine reads
  a toolchain from a recipe.

## Contracts to settle

Proposals for that amendment, which decides them.

- Where the single source of a pin lives: under `packages/<name>/`, read by the bootstrap, or under
  `bootstrap/pins/`, referenced by the recipe.
- How a recipe states its glue files and its target, and how the configuration still only locates
  roots (register, 2026-12-14).
- The bootstrap never evaluates recipes: it reads pins as plain files, as it does today.

## Steps

1. Toolchain recipes beside the catalog; compare the identities they yield with the catalog's.
2. Move pins to their single place; adapt the bootstrap and the update procedure.
3. Switch the engine to the recipes; delete `toolchains.sexp`.
4. Replay the bootstrap and the handoff.

## Acceptance criteria

1. Before the switch, the identity of each toolchain computed from its recipe equals the one
   computed from `toolchains.sexp`, and so does every action key of `--product build`.
2. After the switch, `toolchains.sexp` and its reader are gone; `bootstrap/tests/handoff-replay.sh`
   passes from a clean checkout, and the seed is built without evaluating any recipe.
3. Each pin exists once in the repository; `bootstrap/tests/pins-check.sh` and the update
   procedure work on that single copy.
4. Changing the Rust link driver's bytes invalidates exactly the Rust actions, as the acceptance
   case `toolchains` checks today; changing a pin invalidates exactly the actions of its toolchain.
5. Building a target with no toolchain needs no toolchain root, and omitting the root of an unused
   toolchain does not prevent a build, as the acceptance case `toolchain-scope` checks today.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The seed needs neither the engine nor the package manager | HOMELAB-ADR-0006 | Criterion 2 |
| Toolchain identity is installer hash plus glue | BUILD-ADR-0002 | Criteria 1 and 4 |
| Building never fetches or updates | HOMELAB-ADR-0009 | Handoff replay with networking disabled |

## Bootstrap

The bootstrap fetches and verifies the same archives from the same pins; only where the pins live
may change. The seed is built as today.

## Demonstration

Existing: the bootstrap, the handoff replay, the acceptance cases `toolchains` and `toolchain-scope`.

## Evidence

None yet.

## Divergences

Since the twelfth landing of [M0007](./M0007-scenario-tests-in-the-common-language.md),
the handoff replay named in the specification has been replaced as the landing
judge by `sh bootstrap/gate.sh WORK` (`29e5155f:system/test-cli/docs/gate.md:3-13`).

None identified.

## Known limitations

- Still one platform, `x86_64-linux`.

## Unblocks

Toolchains for aarch64, and toolchain upgrades handled like any recipe update.

## Review
