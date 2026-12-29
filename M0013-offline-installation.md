---
id: M0013
title: Offline installation from removable media
status: proposed
products: [IMAGE, MACHINE, PACKAGE, GENERATION]
adrs: [HOMELAB-ADR-0002, HOMELAB-ADR-0003, HOMELAB-ADR-0006, HOMELAB-ADR-0007, HOMELAB-ADR-0008, HOMELAB-ADR-0005, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0002]
created: 2026-12-19
opened:
closed:
reference-revision:
---

# M0013 — Offline installation from removable media

## Goal

On a connected machine, the owner builds an installation medium for a chosen profile. A virtual
machine with no network interface, no host share and no external store installs that configuration
on a blank disk from the medium; once the medium is removed, it boots from its disk and runs the
expected software.

## Language, product and deferrals

- **The language makes possible**: disk layouts and installation profiles in `image-lang`.
- **The product verifies**: the installed system is exactly the candidate, observed without
  modifying the delivered medium.
- **Still deferred**: a second generation and rollback (M0014), disk encryption, Secure Boot,
  physical hardware.

## Scope

In:

- A medium holding the stage-one init, the candidate's closure as an embedded store and an
  installation manifest (layout, profile, non-secret identity such as the hostname).
- A declared GPT layout: EFI system partition, system partition, separate data partition.
- Installation imports the closure into the target's store, creates generation 1 by activation and
  writes data entries for a reused bootloader.
- Identity specific to the machine (machine id, SSH host keys) generated on the target at first boot,
  never on the medium, in a shared store or in a log.
- Observation from outside: the serial console, then an inspection machine that attaches the
  installed disk read-only and reports its generation and files.

Out: physical machines, encryption, Secure Boot, network installation.

## Prerequisites

- M0012 closed; firmware and bootloader recipes from `packages/`.
- A GENERATION ADR for generation records and activation, and an IMAGE ADR amendment for media.

## Acceptance criteria

1. With `-nic none`, no shared directory and no external store, the machine installs from the
   medium; after its removal it boots from the disk alone and runs the expected program, as its
   console shows.
2. The inspection machine reports that generation 1 references exactly the candidate.
3. A medium whose embedded closure was tampered with is refused before the disk is written.
4. Installing again onto the same disk gives the same generation 1.
5. A scan finds no secret on the medium, in the stores or in the logs.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| Only activation creates a generation | Backlog decision | Criterion 2 |
| Secrets never in images or logs | HOMELAB-ADR-0007 | Criterion 5 |
| Persistent data is separate from generations | GENERATION ADR | Layout check |

## Build and test

The installed build engine builds; `hlab-test` tests. The seed is unchanged. The medium is built on a connected machine; the target needs no network.

## Demonstration

Recorded at opening.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- A first installation has no previous state to protect; a failure is retried from scratch.

## Unblocks

Updates and rollback (M0014), and a first deployed service (M0015).

## Review
