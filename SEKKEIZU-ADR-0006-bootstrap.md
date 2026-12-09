---
id: SEKKEIZU-ADR-0006
title: Bootstrap of the repository and offline recovery
status: proposed
importance: structural
owner: SEKKEIZU
publication: public
created: 2026-12-09
accepted:
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0002, SEKKEIZU-ADR-0005]
---

# SEKKEIZU-ADR-0006 — Bootstrap of the repository and offline recovery

## Context

Sekkeizu will become self-hosted: it will build, store and deploy itself. The owner requires that it
never becomes impossible to rebuild without an already working instance of itself. In particular,
rebuilding it must not need its forge, internal DNS, secrets manager, scheduler or cluster.

In the long term, the owner wants to rebuild offline the system that a new cluster host needs, and to
install that host quickly. A key holding the sources, possibly bootable, is one idea, not an imposed
format.

The first tools have a chicken-and-egg problem. Dandori builds the repository, but the first Dandori
must be built without Dandori. Kuraban guards the local store, but must itself be built without a store.

## Problem

Define what the bootstrap guarantees for the first milestones, and how that relates to offline recovery.

## Options considered

- **Fully offline from the start.** Every bootstrap would run from a prepared kit, with the network cut.
  This is strongest, but it imposes the kit's format and preparation before any component exists.
  Rejected as the routine path, and kept as a recovery exercise.
- **Depend on Nix and nixpkgs to provide toolchains.** This is convenient on `shosai`, but it brings back
  the dependency Sekkeizu wants to leave. Rejected: neither nixpkgs nor flakes are required at any stage.
- **Pinned and verified downloads for the routine bootstrap, and a separate offline recovery exercise.**
  Chosen.

## Decision

### Routine bootstrap

- It starts from a clean, compatible Linux with no Sekkeizu component installed. No distribution is
  imposed.
- It may download inputs that are declared, pinned and verified: toolchain archives (SEKKEIZU-ADR-0005)
  and pinned sources. Any input that fails verification is refused before it is used.
- It uses the native tools directly (`zig`, `nim` with `zig cc`) to build Kura, Kizuna, Kumiki and
  Dandori. Kura is used **embedded** in the bootstrap process: neither a running Kuraban nor a
  preinstalled Dandori is required.
- **Handoff criterion:** for a given revision and platform, the Dandori produced by the bootstrap
  rebuilds every target of that revision from a clean workspace, including itself.
- The bootstrap is code in the repository, versioned with the components it builds. It needs no
  Sekkeizu service.

### Offline recovery exercise

- This is a separate exercise. A prepared kit is verified, and a kit that has been tampered with is
  refused before anything runs. Then, in a Linux VM with the network cut and no pre-filled cache, the kit
  builds the first foundation and runs its tests.
- The exercise does not require recompiling the compilers.
- Its timing, the kit format and where the trust root lives are decided when the exercise is scheduled.

### Long term, out of scope here

- Rebuilding a host image from source proves autonomy. Installing an image that was already verified
  measures time to service. These are two distinct goals.
- Enrolling a new node and restoring the data of a lost node are distinct operations.

### Development host

- Today `shosai` is the only machine. Tools are installed through its Nagaya configuration.
- The bootstrap must not depend on that: it uses only its own pinned archives, never tools found on the
  host's `PATH`.

## Consequences

**Positive**

- The first milestones can start without designing a recovery kit.
- Bootstrapping stays reproducible from pinned inputs.

**Negative**

- The routine bootstrap needs the download sources to be reachable. Being offline-capable remains
  unproven until the recovery exercise is run.

## Invariants

- No bootstrap step uses an unpinned or unverified input.
- No bootstrap step requires a running Sekkeizu service, GitHub, nixpkgs or flakes.
- No bootstrap step uses a tool from the host's `PATH` other than the base system.

## Open questions

- Format of the recovery kit, its independent trust root, how to detect a stale kit, and who holds the
  recovery means.
- Supported CPU architectures and the target time to service for a new host.

## Validation

- An automated bootstrap test on a clean Linux checks the handoff criterion.
- The offline recovery exercise is run and recorded once it is scheduled.
