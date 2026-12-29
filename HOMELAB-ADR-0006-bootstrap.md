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
related: [HOMELAB-ADR-0005, HOMELAB-ADR-0011]
---

# HOMELAB-ADR-0006 — Bootstrap of the repository and offline recovery

## Context

The homelab must never need a working instance of itself to be rebuilt: no forge, internal DNS,
vault, scheduler or cluster. In the long term, a new cluster host must be rebuildable offline and
installable quickly. The first build engine must be built without a build engine, and the store
daemon without a store.

## Decision

- **The seed**: a short script that makes a first build engine, for the moment when no build
  engine can be used. It builds nothing else and runs no test.
  - It starts from a clean Linux. No distribution is imposed, and no homelab component is installed.
  - It fetches by itself the pinned archives that seeding needs, and those alone. An archive that
    fails the checksum of its pin is refused before use. The pins are files of the repository
    that the package system owns (HOMELAB-ADR-0011): the seed reads them and changes none.
  - It builds the content-addressed store with `rustc`, then the build engine with `ocamlopt`,
    linking both with `zig cc`. The store is used embedded, so no store daemon is needed.
  - It uses its pinned archives only, never tools from the host's `PATH` beyond the base system.
    Each toolchain it fetches runs on a clean Linux without a distribution-specific loader or
    library: the seed provides a pinned C runtime to the programs it links.
  - No external package manager and no homelab service is needed.
- **Handoff**: for a revision and a platform, the engine that the seed gives builds the build
  engine of that revision. That engine builds every other target, and the test system tests them
  (HOMELAB-ADR-0011).
- **Offline recovery**: a separate exercise. A prepared kit is verified, and a tampered kit is refused
  before it runs. Then, in a VM with no network and no cache, the seed gives an engine, the build
  system builds the foundations and the test system tests them. The compilers are not rebuilt.
- **Development host**: whatever tools a developer's machine provides, the seed does not rely on
  them.

## Rejected alternatives

- Fully offline from the start: it forces a kit format before any component exists.
- Toolchains provided by an external package manager: the homelab would depend on that manager to
  rebuild itself.
- A chain of engines that starts from a prebuilt binary: no pinned source would explain it. An
  installed engine that builds the next revision is not that: a seed can start the chain again.

## Consequences

The seed needs its download sources to be reachable. It is run rarely: it may be found broken when
it is needed, and is repaired then. Offline capability stays unproven until the recovery exercise
is run.

## Open questions

- OCaml publishes no official binary archive: whether to keep pinned distribution packages or build
  it from its pinned source with `zig cc`.
- Format and trust root of the recovery kit, and how often the exercise runs.
- Rebuilding versus installing a host image.
- Enrolling a new node versus restoring a lost one.
- Supported architectures.

## Verification

A scenario of the test system, asked by name when the seed changes or is to be used, checks the
handoff. No revision is judged by seeding. The offline exercise is recorded once it is run.

