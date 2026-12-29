---
id: M0016
title: The own virtual machine monitor boots the test image
status: proposed
products: [MACHINE, TEST]
adrs: [HOMELAB-ADR-0002, HOMELAB-ADR-0008, HOMELAB-ADR-0009, HOMELAB-ADR-0005]
created: 2026-12-19
opened:
closed:
reference-revision:
---

# M0016 — The own virtual machine monitor boots the test image

## Goal

A virtual machine monitor written in Rust on KVM boots the direct-boot test image of M0012, and
scenarios marked compatible run under it and under QEMU. Each backend's limits are explicit, and
QEMU stays the independent reference for a full boot.

## Language, product and deferrals

- **The language makes possible**: nothing new; scenarios state the capabilities they need.
- **The product verifies**: the same scenario under both backends, with a capability table that
  refuses what the own monitor does not support.
- **Still deferred**: UEFI, snapshots, live migration, untrusted workloads, the orchestrator.

## Scope

In: a monitor (proposed `system/machine-vmm`) with direct Linux boot, one processor at first, a
serial console, virtio block devices on read-only bases with overlays, and the M0012 channel on a
virtio serial port. Rust, because device emulation parses data controlled by the guest
(HOMELAB-ADR-0005).

Out: UEFI, PCI hot-plug, snapshots, several processors until measured, untrusted guests.

## Prerequisites

- M0012 closed; the owner's priority. It can proceed in parallel with M0013 to M0015.

## Acceptance criteria

1. The test image reaches its init's ready report on the console; boot time is measured against QEMU
   on the same host.
2. Three compatible scenarios (a command through the channel, a block device read, the
   `installed-evaluates` check) pass under both backends with identical reports apart from backend
   identity and timings.
3. A scenario that requires a capability the monitor lacks is unavailable on it.
4. The documented limits state that the monitor has no seccomp filter or jail yet and must not run
   untrusted workloads.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| One scenario, several backends, explicit limits | TEST ADR | Criteria 2 and 3 |

## Build and test

The installed build engine builds; `hlab-test` tests. The seed is unchanged; third-party crates, if any, come through the recipes of M0010.

## Demonstration

Recorded at opening.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- No isolation hardening; QEMU remains required for full boot chains.

## Unblocks

Machine tests without QEMU, and nodes for the orchestrator's tests.

## Review
