---
id: M0011
title: Toolchains as packages; pins, fetch and update pass to the package system
status: proposed
products: [BUILD, PACKAGE]
adrs: [HOMELAB-ADR-0002, HOMELAB-ADR-0004, HOMELAB-ADR-0005, HOMELAB-ADR-0006, HOMELAB-ADR-0008, HOMELAB-ADR-0009, HOMELAB-ADR-0010, HOMELAB-ADR-0011, BUILD-ADR-0002, BUILD-ADR-0003, PACKAGE-ADR-0001, TEST-ADR-0002]
created: 2026-12-21
opened:
closed:
reference-revision:
---

# M0011 — Toolchains as packages; pins, fetch and update pass to the package system

## Goal

The Rust, OCaml and Zig toolchains and the C runtime are packages: declared by recipes under
`packages/`, and **pinned, fetched, verified, updated and installed by the package system
alone**. `toolchains.sexp` is deleted, and so are the pins, the fetch, the update and their
tests under `bootstrap/`. The bootstrap is then the seed and nothing else: a short script
that makes a first build engine from toolchain roots that it is given. Toolchain identities
keep their contract: the hash the installer vouches for plus the measured bytes of the glue.

## Language, product and deferrals

- **The language makes possible**: toolchain recipes written with `package-lang`; no new form.
- **The product verifies**: one source per pin; a toolchain is required only by the targets that
  use it; a pin or glue change invalidates exactly the actions of that toolchain.
- **Still deferred**: toolchains for other platforms (aarch64) and compilers built from source.

## Scope

In:

- **Recipes** for `zig`, `rust`, `ocaml` and the glibc runtime: their pins, their glue files,
  their declared target and, for OCaml, the inventory of standard library modules now declared
  in `toolchains.sexp`. The glue is today `bootstrap/toolchains/*/run.sh`, `driver.sh`,
  `zig/c-run.sh` and `glibc-runtime/env.sh`: it moves with its recipe.
- **The pins**: each exists once, under `packages/`, the package system's. `bootstrap/pins/`
  is removed.
- **The fetch and the installation of a toolchain root**: the package system's command of
  M0010, which gives a root that a build configuration names. `bootstrap/tools/fetch.sh`,
  what `tools/common.sh` holds for it, and `bootstrap/toolchains/*/fetch.sh` are removed.
- **The update of a pin**, with the verification of a signature where a toolchain publishes
  one: a command of the package system, given its verification tool explicitly.
  `bootstrap/tools/update.sh`, `bootstrap/toolchains/*/update.sh` and the keys beside them
  pass to it or are removed.
- The engine learns toolchains from the recipes and the configured roots; `toolchains.sexp` and
  its reader are deleted, with the paths `bootstrap/pins/PIN/MANIFEST.sha256` of its format.
- **The seed**: `bootstrap/tools/build.sh` and `bootstrap/steps/` take the toolchain roots as
  arguments, fetch nothing and read no pin.
- **The tests**: the scenarios `bootstrap:pins`, `zig-fetch`, `zig-real`, `rust-real`,
  `ocaml-real` and `rust-update`, and `zig-update`, which is specified and was never written,
  are replaced by scenarios of `system/package-systemtest` on the package system's commands.
  `bootstrap/tests/zig-check.sh`, `zig-interrupt.sh`, `restrict-path.sh` and `file-url.sh`
  and the fixtures of the removed scenarios are removed. `bootstrap/test.sexp` keeps
  `chain`, on demand.
- The fixtures of `build-systemtest` and of `package-systemtest` that copy
  `repo/bootstrap/pins` and `repo/toolchains.sexp` follow.
- The documentation of the bootstrap and of the formats follows.

Out: new platforms, new toolchain versions, building compilers.

## Prerequisites

- M0010 closed (recipes, the pins of the package system, its fetch and external roots exist).
  This entry can run in parallel with M0012 to M0016.
- HOMELAB-ADR-0011 accepted.
- `minisign` on the workstation: the owner deferred it on 2026-12-27, and the signature of a
  Zig pin cannot be verified without it.
- A PACKAGE ADR amendment: toolchain recipes, the update of a pin, and how the engine reads a
  toolchain from a recipe. The open question of TEST-ADR-0002, how a scenario states the
  toolchains that it needs, is settled with it or deferred by it.

## Contracts to settle

Proposals for that amendment, which decides them.

- **How the seed has its compilers.** It runs where no package system exists. Proposed: it is
  given toolchain roots that are there, and fetches nothing; on a host that has nothing, the
  archives that the pins name are fetched by hand or come from a recovery kit
  (HOMELAB-ADR-0006). The other way, a seed that reads the pins as plain files and fetches
  its own archives, keeps a second fetch in the repository.
- How a host gets its first toolchain roots from the package system, which a build engine
  builds: from the engine and the package manager of the landing before, as every landing.
- How a recipe states its glue files and its target, and how the configuration still only locates
  roots (register, 2026-12-14).
- The seed never evaluates a recipe.

## Steps

1. Toolchain recipes beside the catalog; compare the identities they yield with the catalog's.
2. The package system fetches and installs each toolchain root; compare it with the root that
   the bootstrap's fetch made from the same pins.
3. Switch the engine to the recipes; delete `toolchains.sexp`.
4. The update of a pin by the package system; the scenarios of fetch and update.
5. Remove the pins, the fetch, the update and their tests from `bootstrap/`; the seed takes
   its roots as arguments.
6. Ask for `bootstrap:chain` once: the seed still gives an engine.

## Acceptance criteria

1. Before the switch, the identity of each toolchain computed from its recipe equals the one
   computed from `toolchains.sexp`, and so does every action key of `--product build`.
2. A toolchain root that the package system installs from the pins is, file for file, the root
   that `bootstrap/tools/fetch.sh` made from the same pins, compared before that script is
   removed.
3. After the switch, `toolchains.sexp` and its reader are gone, and a landing passes on roots
   that the package system installed.
4. Each pin exists once in the repository, under `packages/`. `bootstrap/` holds no pin, no
   fetch and no update: `bootstrap/pins/`, `tools/fetch.sh`, `tools/update.sh` and
   `toolchains/*/fetch.sh` and `update.sh` do not exist.
5. What the scenarios of the bootstrap showed of the fetch and of the update is shown by
   scenarios of `package-systemtest` on the package system's commands: the fallback to a
   second URL, the reuse of the cache, a tampered archive refused before extraction, an
   interrupted publication, a pin that is one generation whole, an update that refuses a
   tampered archive and a genuine one under another release name with the pin unchanged, and
   the verification of a signature. Those that need the network are on demand, with that
   reason.
6. `bootstrap/test.sexp` has `chain` alone; no shell file under `bootstrap/tests/` is left.
7. Changing the Rust link driver's bytes invalidates exactly the Rust actions, as the scenario
   `build-systemtest:toolchains` shows today; changing a pin invalidates exactly the actions of
   its toolchain.
8. Building a target with no toolchain needs no toolchain root, and omitting the root of an unused
   toolchain does not prevent a build, as `build-systemtest:toolchain-scope` shows today.
9. The seed, given the toolchain roots, fetches nothing, evaluates no recipe, and makes an
   engine that builds `build-cli:hlab-build`: `bootstrap:chain`, asked once, on demand.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The package system alone manages pins and toolchains | HOMELAB-ADR-0011 | Criteria 4 and 6 |
| The seed needs neither the engine nor the package manager | HOMELAB-ADR-0006 | Criterion 9 |
| Toolchain identity is installer hash plus glue | BUILD-ADR-0002 | Criteria 1 and 7 |
| Building never fetches or updates | HOMELAB-ADR-0009 | Criterion 3: a landing starts no fetch |

## Bootstrap

**The seed changes**: it loses its pins, its fetch and its update, and takes the toolchain
roots as arguments. `bootstrap:chain` is asked once at the end, on demand. No landing goes
through the seed.

## Demonstration

Update a pin with the package system's command, install the root, name it in the build
configuration, and land. Then the seed, given that root.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- Still one platform, `x86_64-linux`.
- A host that has nothing gets its first toolchain roots by hand or from a recovery kit.

## Unblocks

Toolchains for aarch64, and toolchain upgrades handled like any recipe update.

## Review
