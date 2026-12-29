---
id: M0014
title: Generations survive an interrupted update and roll back offline
status: proposed
products: [GENERATION, CONTENT-ADDRESSED-STORE, IMAGE, MACHINE]
adrs: [HOMELAB-ADR-0003, HOMELAB-ADR-0007, HOMELAB-ADR-0008, HOMELAB-ADR-0005, CONTENT-ADDRESSED-STORE-ADR-0002]
created: 2026-12-19
opened:
closed:
reference-revision:
---

# M0014 — Generations survive an interrupted update and roll back offline

## Goal

An installed machine activates a second generation. Interrupting the update at any step leaves a
verified way back, and returning to a kept generation works with no network. Persistent data is
untouched, and the limits of a rollback after a data migration are stated and tested.

## Language, product and deferrals

- **The language makes possible**: nothing new.
- **The product verifies**: each update step is crash-safe; retained generations keep their
  closures; collection removes only unrooted objects.
- **Still deferred**: activation without reboot, delivery from another host, the store daemon.

## Scope

In: the generation manager (proposed `system/generation-manager`: prepare, publish with a boot
counter, activate at next boot, confirm after a successful boot); store roots for retained
generations and a collection safe against concurrent writes (backlog decisions on the store);
transfer of a candidate's closure from a file or medium, verified on import.

Out: hot activation, remote delivery, the store daemon's policies.

## Prerequisites

- M0013 closed; the backlog's collection decisions formalized in a store ADR.

## Acceptance criteria

1. Killing the machine at each step of an update leaves it booting a verified generation, which it
   reports on its console.
2. With `-nic none`, returning to the previous generation works, and a file written in persistent
   storage is still there.
3. Collection keeps every object of a retained generation and removes the others.
4. A data format migrated by the new generation is not rewound by a rollback; the test shows it.

## Invariants

| Invariant | Source | Check |
|---|---|---|
| A crash may lose work, never boot a partial generation | GENERATION ADR | Criterion 1 |
| Neither rollback restores data | Backlog decision | Criteria 2 and 4 |

## Build and test

The installed build engine builds; `hlab-test` tests. The seed is unchanged.

## Demonstration

Recorded at opening.

## Evidence

None yet.

## Divergences

None identified.

## Known limitations

- A rollback restores the system, not the data its services migrated.

## Unblocks

A first service deployed and rolled back without an orchestrator (M0015).

## Review
