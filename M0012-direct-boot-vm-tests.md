---
id: M0012
title: Scenario tests in direct-boot virtual machines
status: proposed
products: [IMAGE, MACHINE, TEST]
adrs: [HOMELAB-ADR-0002, HOMELAB-ADR-0004, HOMELAB-ADR-0006, HOMELAB-ADR-0007, HOMELAB-ADR-0008, HOMELAB-ADR-0005, HOMELAB-ADR-0010, CONTENT-ADDRESSED-STORE-ADR-0001, SEXP-LANG-ADR-0002, BUILD-ADR-0003, BUILD-ADR-0001]
created: 2026-12-19
opened:
closed:
reference-revision:
---

# M0012 — Scenario tests in direct-boot virtual machines

## Goal

The image builder turns a candidate into a kernel, an initramfs and the files of a root; the machine
runtime boots them with QEMU by direct kernel boot; the scenarios of M0007 and M0009 run unchanged in
this VM environment when its capabilities are present.

Product and project names below are proposals, settled when each project is created.

## Language, product and deferrals

- **The language makes possible**: machine and image declarations written with
  `system/image-lang`; the initramfs archive built by a rule written in the language.
- **The product verifies**: one scenario in three environments, fresh state at every boot, and an
  assertion inside the guest against oracles that do not come from the image builder.
- **Still deferred**: disks with a bootloader, UEFI, networks between machines, snapshots, faults,
  the own VMM.

## Scope

In:

- Image builder (proposed `system/image-builder`): a deterministic root from a candidate, with an
  explicit metadata policy (owner root, modes from the executable bit, declared mutable directories),
  because the store keeps only the executable bit and symbolic links; a `newc` initramfs.
- Stage-one init (proposed `system/machine-init`, Zig, built by the rules of M0008): mounts, loads
  declared modules, starts the guest side of the channel, powers off. It reads a data manifest, so
  no script is generated for the guest.
- Machine runtime (proposed `system/machine-runtime`): an instance is an immutable specification
  (kernel, initramfs, disks, memory, processors, channel) plus mutable state (overlays, sockets,
  console log) in the action directory. QEMU backend with a KVM probe.
- A host-guest channel on a virtio serial port: length-prefixed, size-bounded protobuf with
  interoperability tests in both directions (HOMELAB-ADR-0005).

Out: bootloaders and UEFI; networks between machines; snapshots; the own VMM.

## Prerequisites

- M0009 and M0010 closed.
- The owner's choice of how QEMU is provided: a recipe of the package system, which is what
  provides software from outside (HOMELAB-ADR-0011), or, as a temporary arrangement for the
  register, a host installation through the host's own configuration, with its identity
  measured and recorded in each run.
- IMAGE and MACHINE ADRs at opening: formats, channel and runtime interface.

## Acceptance criteria

1. `installed-evaluates` passes in the process, rootfs and VM environments; the VM report records
   the identities of kernel, init, initramfs and QEMU, and the acceleration used.
2. Booting the same cached image twice in one scenario starts two fresh machines.
3. Without KVM, a scenario that requires acceleration is unavailable, and one that tolerates
   emulation runs.
4. Console log and report are exported; a kernel panic is an infrastructure error with the console's tail.
5. Two image builds into different stores give byte-identical outputs; a reader independent of the
   image builder lists the initramfs and matches the candidate's file list.
6. Inside the guest, the scenario checks the digest of `hlab-build-real` and the bundle it evaluates
   against oracles from the build, not from the image builder.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| The image builder never evaluates recipes again | Backlog decision | Images are built from a candidate reference |
| No secret in images, stores or logs | HOMELAB-ADR-0007 | Scan of outputs and reports |
| Fresh state at each boot | TEST ADR | Criterion 2 |

## Build and test

The installed build engine builds; `hlab-test` tests. The seed is unchanged; all components are targets that the build engine builds.

## Demonstration

Recorded at opening with the commands that exist then.

## Evidence

None yet.

## Divergences

None identified, provided an ADR admits Zig for the init.

## Known limitations

- Direct kernel boot tests neither a bootloader nor firmware.
- Emulation without KVM is slow and unfit for timing assertions.
- Rust artifacts hold the path of the scratch directory in their debug information (M0007):
  the two builds of criterion 5 agree only on the same scratch path, until the owner asks
  for more.

## Unblocks

Offline installation (M0013) and the own VMM's first target (M0016).

## Review
