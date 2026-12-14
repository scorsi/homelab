# Decisions awaiting an ADR

The owner has already made these decisions. Each one becomes an ADR, under its future owner's prefix,
at the milestone that needs it. This backlog is not authoritative: when an ADR is written, the item
moves there and is removed from this list. Items marked *proposal* are recommendations the owner has
not yet decided. Future projects are named by role; each gets its name when it is created
(HOMELAB-ADR-0003).

## First path (milestone order)

Bootstrap → content-addressed store → the build engine builds and tests the store → the package
manager installs the build engine (first package) → a VM image built by the image builder → the
generation manager switches the VM between generations and back → delivery to an already installed VM.

## Content-addressed store and store daemon

- Collection: the mechanism (a sweep that is safe against concurrent writes) belongs to the store
  library. The policy (what to keep, when to run) belongs to each consumer and to the store daemon.
  - Roots are named, durable files that hold an id. Pins are anonymous and last as long as an operation.
  - Operations take a shared `flock` and the sweep takes an exclusive one. The two never coexist.
- The store daemon garbage-collects on a timer and under disk pressure, even when no client is
  running. It may evict cache that is declared recoverable and unreachable objects. It respects the
  generation manager's roots and operations in progress. When space is still short, it reports the
  shortage rather than sacrificing a rollback point.
- Revoking a compromised artifact is distinct from GC: it means refusing reuse and identifying the
  generations that are affected. Deferred.

## Build engine

- First success criterion, in a clean workspace:
  - build the content-addressed store and run its tests;
  - run again with identical inputs and observe reuse;
  - change only a test, and observe that nothing independent of it is recompiled.
- *Owner's orientation, to confirm when the first language with third-party dependencies enters the
  build:* the build files are authoritative, and native manifests are generated outside the VCS.

## Package manager, base system and image builder

- The package manager defines what recipes mean and prepares packages for a platform. It has the build
  engine build any output that is missing.
- A runtime dependency that the build already determines has a single source of truth. Each exported
  output carries references to the outputs it needs at run time, and the package manager computes the
  closure. Compilers and test tools are never runtime dependencies.
- The base system is the declaration of the base Linux system, not an executable. A host profile may
  add packages without changing the base.
- Preparing a composition produces a *candidate*: a manifest pinned to exact artifacts. It creates no
  OS generation. A *realisation plan* (inputs pinned, outputs not yet known) is distinct from an
  *activatable manifest* (exact artifacts).
- The image builder turns a resolved candidate into a bootable image and never re-evaluates recipes.
  Initial installation on a disk may become one of its commands.

## Generation manager

- Only activation creates a generation. The generation manager is authoritative for the local mapping
  from generation number to manifest. It checks that the closure is available locally and protects
  its root through the store daemon.
- First criterion: boot G1, activate a candidate that adds `fish` (G2), reboot, write a file in
  persistent storage, return to G1. SSH still works, `fish` is gone, and the file is still there.
- Rolling back to the last validated base works locally, without CI or a remote order. This matters
  when an activation breaks the administration network.
- Later: hot activation when the change allows it, distinguishing what is applied from what waits for
  the next boot.

## Delivery

- Delivery is controlled: a client for the developer and CI, and a restricted receiver on the host
  that accepts predefined operations on a manifest and never shell commands. It imports through the
  store daemon. Activation is authorised separately, and goes through the generation manager.
  *Proposal:* SSH with a forced command as the transport.
- A delivery identity can neither open a shell, nor tunnel to the store daemon, nor activate.
- Scope: one source to one target. The target may build missing packages for itself if its policy
  allows it. Delivery reports each item as present, to transfer, to build or blocked. There is no third
  build host and no scheduler.

## Deployment model

- Two units of deployment.
  - The OS generation pins the system and infrastructure installed on a host, including the
    orchestrator's agent.
  - Applications have their own deployment history.

  Rolling back the OS does not rewind applications. Neither rollback restores data.
- The overlay network's version belongs to the OS generation. Its startup and recovery never depend on
  an instruction that would travel through the overlay.
- One deployment per service at first. No dev or staging copies until a concrete need arises.

## Forge and CI

- CI builds and tests through the build engine, exactly like the developer. There is no pipeline file
  per product.
- In a pull request: validation, plus a plan per host and per generation in the style of a Terraform
  plan, with nothing activated.
- After merge: the affected deployments are applied for the merged revision.
- Server and runners are deployed independently. CI defines and checks their compatibility, and the
  orchestrator switches runner generations.

## Vault

- Recovery order: the local state, then the backup on the private network, then the encrypted off-site
  backup. The last resort works without the old vault, the private network or the control plane.
- Each change triggers an encrypted off-site backup almost immediately, through the local backup client.
  If that backup fails, the change still applies locally, and the backup layer alerts the owner and
  retries until it succeeds. When the private network returns, the vault restores a newer copy if it
  finds one. *Open:* merging with revocations made in between.
- A pull request that creates a secret shows "to generate" or "awaiting manual value", never
  "available". *Proposal:* provision the secret first, then validate its consumer.

## ADR service

- A service separate from the VCS is authoritative for decisions. Its CLI works without a checkout:
  current rules, what changed and why, what applied at a given revision.
- Decisions and their links to revisions can be recovered without the home servers.
