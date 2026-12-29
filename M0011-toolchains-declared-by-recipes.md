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
alone**. The pins are files of the repository, much as today, under `packages/`.
`toolchains.sexp` is deleted, and so is everything of `bootstrap/` but the seed: **a short
script, written for that one use, that fetches exactly the archives that seeding needs and
makes a first build engine**. It reads the same pin files as plain data, so that its versions
cannot differ from the packages'. Toolchain identities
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
- **The pins**: files of the repository, each once, under `packages/`, the package system's:
  it alone changes them. `bootstrap/pins/` is removed.
- **The fetch and the installation of a toolchain root**: the package system's command of
  M0010, which gives a root that a build configuration names. It is what fetches a toolchain
  for every use but seeding.
- **The update of a pin**, with the verification of a signature where a toolchain publishes
  one: a command of the package system, given its verification tool explicitly.
  `bootstrap/tools/update.sh`, `bootstrap/toolchains/*/update.sh` and the keys beside them
  pass to it or are removed.
- The engine learns toolchains from the recipes and the configured roots; `toolchains.sexp` and
  its reader are deleted, with the paths `bootstrap/pins/PIN/MANIFEST.sha256` of its format.
- **The seed**: one short script in the place of `bootstrap/tools/` and
  `bootstrap/toolchains/*/fetch.sh`. It names, in its own text, the pins that seeding needs;
  it reads their URLs and checksums in the files of `packages/`, fetches those archives by
  itself, verifies each checksum, and builds the store and the engine as `bootstrap/steps/`
  does. It has no update, no signature, no cache contract and no other pin.
- **The tests**: the scenarios `bootstrap:pins`, `zig-fetch`, `zig-real`, `rust-real`,
  `ocaml-real` and `rust-update`, and `zig-update`, which is specified and was never written,
  are replaced by scenarios of `system/package-systemtest` on the package system's commands.
  `bootstrap/tests/zig-check.sh`, `zig-interrupt.sh`, `restrict-path.sh` and `file-url.sh`
  and the fixtures of the removed scenarios are removed. `bootstrap/test.sexp` keeps
  `chain`, by name only.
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

- **One source for a pin.** The owner, 2026-12-29: the pins are in the repository, and the
  seed is a script written for the retrieval of the packages that seeding needs, and those
  alone. Proposed: the file that the package system updates is the file that the seed reads,
  as plain data, so the format of a pin stays readable without evaluating anything; the seed
  names which pins it needs, never their versions.
- **The seed fetches by itself**, since it is used exactly when no package system runs. Its
  fetch and the package system's are two programs for one format: what keeps them together
  is criterion 9.
- How a recipe states its glue files and its target, and how the configuration still only locates
  roots (register, 2026-12-14).
- The seed never evaluates a recipe.

## Steps

1. Toolchain recipes beside the catalog; compare the identities they yield with the catalog's.
2. The package system fetches and installs each toolchain root; compare it with the root that
   the scripts of `bootstrap/` made from the same pins.
3. Switch the engine to the recipes; delete `toolchains.sexp`.
4. The update of a pin by the package system; the scenarios of fetch and update.
5. Remove the pins, the update, the general fetch and their tests from `bootstrap/`; write the
   seed's own short fetch.
6. Ask for `bootstrap:chain` once: the seed still gives an engine.

## Acceptance criteria

1. Before the switch, the identity of each toolchain computed from its recipe equals the one
   computed from `toolchains.sexp`, and so does every action key of `--product build`.
2. A toolchain root that the package system installs from the pins is, file for file, the root
   that `bootstrap/tools/fetch.sh` made from the same pins, compared before that script is
   removed.
3. After the switch, `toolchains.sexp` and its reader are gone, and `hlab-test run` passes on
   the workspace with roots that the package system installed. A toolchain is then an input
   of a run by the reference of its package: a change of a root runs again what uses it, and
   `build-systemtest:hidden-runs` is a scenario of an environment without toolchains.
4. Each pin exists once in the repository, under `packages/`. `bootstrap/` holds no pin and no
   update: `bootstrap/pins/`, `tools/update.sh`, `tools/fetch.sh`, `tools/common.sh` and
   `toolchains/*/fetch.sh` and `update.sh` do not exist. What is left is the seed.
5. What the scenarios of the bootstrap showed of the fetch and of the update is shown by
   scenarios of `package-systemtest` on the package system's commands: the fallback to a
   second URL, the reuse of the cache, a tampered archive refused before extraction, an
   interrupted publication, a pin that is one generation whole, an update that refuses a
   tampered archive and a genuine one under another release name with the pin unchanged, and
   the verification of a signature. Those that need the network are by name only.
6. `bootstrap/test.sexp` has `chain` alone, by name only; no shell file under
   `bootstrap/tests/` is left.
7. Changing the Rust link driver's bytes invalidates exactly the Rust actions, as the scenario
   `build-systemtest:toolchains` shows today; changing a pin invalidates exactly the actions of
   its toolchain.
8. Building a target with no toolchain needs no toolchain root, and omitting the root of an unused
   toolchain does not prevent a build, as `build-systemtest:toolchain-scope` shows today.
9. The seed fetches the archives of the pins that it names and no other, evaluates no recipe,
   and makes an engine that builds `build-cli:hlab-build`: `bootstrap:chain`, asked by name.
   After the package system updates one of those pins, the seed fetches the new archive with
   no change under `bootstrap/`.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The package system alone manages pins and toolchains | HOMELAB-ADR-0011 | Criteria 4 and 6 |
| The seed needs neither the engine nor the package manager | HOMELAB-ADR-0006 | Criterion 9 |
| Toolchain identity is installer hash plus glue | BUILD-ADR-0002 | Criteria 1 and 7 |
| Building never fetches or updates | HOMELAB-ADR-0009 | Criterion 3: neither a build nor a run of `hlab-test` fetches |
| One source for a pin | HOMELAB-ADR-0011 | Criterion 9 |

## Build and test

The installed build engine builds; `hlab-test` tests. **The seed changes**: it becomes one
short script that fetches what seeding needs from the pins of `packages/`. `bootstrap:chain`
is asked by name at the end.

## Demonstration

Update a pin with the package system's command, install the root, name it in the build
configuration, and run `hlab-test`. Then the seed, alone, on a host without the roots.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- Still one platform, `x86_64-linux`.
- Two programs fetch from one format of pin: the package system, and the seed.

## Unblocks

Toolchains for aarch64, and toolchain upgrades handled like any recipe update.

## Review
