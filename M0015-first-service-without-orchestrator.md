---
id: M0015
title: A first service packaged, tested and deployed without the orchestrator
status: proposed
products: [PACKAGE, TEST, GENERATION]
adrs: [HOMELAB-ADR-0002, HOMELAB-ADR-0003, HOMELAB-ADR-0007, HOMELAB-ADR-0008, HOMELAB-ADR-0005]
created: 2026-12-19
opened:
closed:
reference-revision:
---

# M0015 — A first service packaged, tested and deployed without the orchestrator

## Goal

A real service, chosen by the owner, is packaged, tested by a scenario that drives two virtual
machines, deployed in a host generation and rolled back. The service's product joins this entry's
products when it is chosen.

## Language, product and deferrals

- **The language makes possible**: service vocabulary (units and configuration as data written by
  typed writers, never generated scripts) as library code, with macros where a family of services
  shares a definition form.
- **The product verifies**: the deployed generation runs the tested service, and a rollback leaves
  its persistent data as the generation manager documents.
- **Still deferred**: the orchestrator, CI, remote delivery, secrets from the vault.

## Scope

In: service declarations; a network between two VMs; deployment through M0013 media or a verified
closure transfer (M0014). Out: orchestration, CI pipelines, vault integration.

## Prerequisites

- M0014 closed; the owner's choice of service; a MACHINE ADR amendment for networks between VMs.

## Acceptance criteria

1. A scenario with a client and a server machine passes and is reused when nothing changes.
2. The same candidate deployed on an installed machine runs the service after reboot.
3. A rollback returns to the previous generation without the service; its data stays.
4. The service references its secrets and contains no value (HOMELAB-ADR-0007).

## Invariants

| Invariant | Source | Check |
|---|---|---|
| Declarations reference secrets, never contain them | HOMELAB-ADR-0007 | Criterion 4 |

## Build and test

The installed build engine builds; `hlab-test` tests. The seed is unchanged.

## Demonstration

Recorded at opening.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- One host, one deployment, no remote delivery.

## Unblocks

Delivery to installed hosts, and the orchestrator's first node tests.

## Review
