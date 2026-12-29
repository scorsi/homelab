---
id: HOMELAB-ADR-0006
title: Bootstrap of the repository and offline recovery
status: accepted
importance: structural
owner: HOMELAB
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0005]
---

# HOMELAB-ADR-0006 — Bootstrap of the repository and offline recovery

## Context

The homelab must never need a working instance of itself to be rebuilt: no forge, internal DNS,
vault, scheduler or cluster. In the long term, a new cluster host must be rebuildable offline and
installable quickly. The first build engine must be built without a build engine, and the store
daemon without a store.

## Decision

- **Routine bootstrap**:
  - It starts from a clean Linux. No distribution is imposed, and no homelab component is installed.
  - It may download inputs that are declared, pinned and verified. An input that fails verification
    is refused before use.
  - It builds the content-addressed store with `rustc`, then the build engine with `ocamlopt`,
    linking both with `zig cc`. The store is used embedded, so no store daemon is needed.
  - It uses its pinned archives only, never tools from the host's `PATH` beyond the base system.
    Each toolchain it fetches runs on a clean Linux without a distribution-specific loader or
    library: the bootstrap provides a pinned C runtime to the programs it links.
  - No external package manager and no homelab service is needed.
- **Handoff criterion**: for a revision and a platform, the build engine that the bootstrap produces
  rebuilds every target of that revision from a clean workspace, itself included.
- **Offline recovery**: a separate exercise. A prepared kit is verified, and a tampered kit is refused
  before it runs. Then a VM with no network and no cache builds and tests the foundations. The
  compilers are not rebuilt.
- **Development host**: whatever tools a developer's machine provides, the bootstrap does not rely on
  them.

## Rejected alternatives

- Fully offline from the start: it forces a kit format before any component exists.
- Toolchains provided by an external package manager: the homelab would depend on that manager to
  rebuild itself.
- Bootstrapping the build engine with itself from a prebuilt binary: the chain would start from an
  artifact that no pinned source explains.

## Consequences

The routine bootstrap needs download sources to be reachable. Offline capability stays unproven until
the recovery exercise is run. Until the build engine has build rules for OCaml, the handoff criterion
cannot be met.

## Open questions

- OCaml publishes no official binary archive: whether to keep pinned distribution packages or build
  it from its pinned source with `zig cc`.
- Format and trust root of the recovery kit, and how often the exercise runs.
- Rebuilding versus installing a host image.
- Enrolling a new node versus restoring a lost one.
- Supported architectures.

## Verification

An automated bootstrap on a clean Linux checks the handoff criterion. The offline exercise is recorded
once it is run.

## Amendment (2026-12-29)

**Proposed with HOMELAB-ADR-0011, not accepted: the owner accepts or removes this section.**

- **The bootstrap is a seed, not a routine.** It makes a first build engine, for the moment when no
  build engine can be used, and nothing else. "Routine bootstrap" above reads "seed".
- **Handoff criterion**, in the place of the one above: for a revision and a platform, the build
  engine that the seed produces builds the build engine of that revision. That engine, not the
  seed's, builds every other target; no test is run while seeding.
- **Verification**, in the place of the first sentence above: a scenario asked on demand, when the
  seed changes or is to be used, checks the handoff criterion. No revision is judged by seeding.
- **Inputs**: the seed's pinned inputs are the package system's once toolchains are packages; the
  seed reads them and owns no pin, no update procedure and no fetch beyond its own inputs.
- Offline recovery, the rejected alternatives and the open questions stand.
