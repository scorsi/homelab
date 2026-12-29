---
id: M0009
title: Shell-free relocatable distributions and isolated rootfs tests
status: proposed
products: [BUILD, PACKAGE, TEST]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0008, HOMELAB-ADR-0005, BUILD-ADR-0002, BUILD-ADR-0003, BUILD-ADR-0001]
created: 2026-12-19
opened:
closed:
reference-revision:
---

# M0009 — Shell-free relocatable distributions and isolated rootfs tests

## Goal

Relocatable OCaml distributions start through the static launcher of M0008, so an installed package
runs in a root that holds nothing but its closure. The scenarios of M0007 run unchanged in the
process environment and in a new rootfs environment that shows nothing of the host but `/proc` and
`/dev`.

## Language, product and deferrals

- **The language makes possible**: nothing new.
- **The product verifies**: a requirement removed from an artifact disappears from candidates
  without editing any declaration; a rootfs run proves the closure complete.
- **Still deferred**: kernels, VMs and aarch64 packages.

## Scope

In:

- The OCaml backend consumes the launcher and reads the loader's file name from the toolchain
  catalog instead of `bc096e5:system/build-rules-ocaml/src/ocaml_rules.ml:111`; the POSIX shell
  requirement disappears from the artifact.
- A rootfs environment in the scenario runner: user and mount namespaces, `pivot_root` into the
  installed root, a fresh `/proc` and a minimal `/dev`.
- Proposed here, since the owner said "later" on 2026-12-27 without naming a milestone: the
  rootfs environment gives a command a second owner where the host has subordinate ids, and
  the store's ownership check becomes a test of `content-addressed-store:special-files`.
  The native program `content-addressed-store-testkit:ownership` and its step of the landing
  command then leave.

Out: init, kernel and virtual machines.

## Prerequisites

- M0017 and M0008 closed.

## Acceptance criteria

1. The `distribution` scenario passes with the static launcher, including through a symbolic link.
2. The profile refused in M0006 for lack of a POSIX shell yields a candidate without any declaration
   edit; the candidate differs only by the launcher and the removed requirement.
3. `installed-evaluates` passes in both environments; in the rootfs, a probe shows that no path
   exists outside the installed root, `/proc` and `/dev`.
4. A candidate for aarch64 is refused because no OCaml toolchain declares that target.
5. In `build-systemtest:handoff`, the engine that the first build restores starts through the
   static launcher; `build-systemtest:distribution` shows that its ELF still has no `PT_INTERP`.
6. If the owner keeps it here: the ownership check of the store passes as a scenario in the
   rootfs environment, on the rows of the native program, which is removed.
7. Each check above is a scenario in the gate's list, and a landing of the reference revision
   passes.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| One source per runtime requirement | PACKAGE ADR | Criterion 2 |
| A rootfs run sees only the closure | TEST ADR | Criterion 3 |

## Bootstrap

The seed is unchanged: it keeps writing a shell launcher for the engine that it gives. Every
engine that an engine builds uses the static one, and no landing sees the seed's.

## Demonstration

Install the candidate without a shell into an empty root and run `hlab-build` through a symbolic link.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- The rootfs environment shares the host kernel.

## Unblocks

Images that contain only their closure (M0012).

## Review
