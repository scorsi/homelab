---
id: SEKKEIZU-ADR-0006
title: Bootstrap of the repository and offline recovery
status: proposed
importance: structural
owner: SEKKEIZU
created: 2026-12-09
accepted:
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0005]
---

# SEKKEIZU-ADR-0006 — Bootstrap of the repository and offline recovery

## Context

Sekkeizu must never need a working instance of itself to be rebuilt: no forge, internal DNS, vault,
scheduler or cluster. In the long term, a new cluster host must be rebuildable offline and installable
quickly. The first Dandori must be built without Dandori, and Kuraban without a store.

## Decision

- **Routine bootstrap**:
  - It starts from a clean Linux. No distribution is imposed, and no Sekkeizu component is installed.
  - It may download inputs that are declared, pinned and verified. An input that fails verification is
    refused before use.
  - It builds Kura, Kumiki and Dandori with the native tools: `zig`, and `racket`.
    Kura is used embedded, so no Kuraban is needed.
  - It uses its pinned archives only, never tools from the host's `PATH` beyond the base system.
    Each toolchain it fetches runs on a clean Linux without a distribution-specific loader or
    library.
  - No external package manager (Nix included) and no Sekkeizu service is needed.
- **Handoff criterion**: for a revision and a platform, the Dandori that the bootstrap produces
  rebuilds every target of that revision from a clean workspace, itself included.
- **Offline recovery**: a separate exercise. A prepared kit is verified, and a tampered kit is refused
  before it runs. Then a VM with no network and no cache builds and tests the foundations. The
  compilers are not rebuilt.
- **Development host**: whatever tools a developer's machine provides, the bootstrap does not rely on
  them.

## Rejected alternatives

- Fully offline from the start: it forces a kit format before any component exists.
- Toolchains provided by an external package manager: Sekkeizu would depend on that manager to
  rebuild itself.

## Consequences

The routine bootstrap needs download sources to be reachable. Offline capability stays unproven until
the recovery exercise is run.

## Open questions

- How Racket is provided: built from its pinned source with `zig cc`, or a pinned binary archive.
  The official Linux binaries load the system's glibc and zlib dynamically, which a clean Linux may
  not provide at the expected paths.
- Format and trust root of the recovery kit, and how often the exercise runs.
- Rebuilding versus installing a host image.
- Enrolling a new node versus restoring a lost one.
- Supported architectures.

## Verification

An automated bootstrap on a clean Linux checks the handoff criterion. The offline exercise is recorded
once it is run.
