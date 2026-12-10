# Decisions awaiting an ADR

The owner has already made these decisions. Each one becomes an ADR, under its future owner's prefix,
at the milestone that needs it. This backlog is not authoritative: when an ADR is written, the item
moves there and is removed from this list. Items marked *proposal* are recommendations the owner has
not yet decided.

## First path (milestone order)

Bootstrap → Kura → Kumiki builds and tests Kura → Tsutsumi installs Dandori (first package) → a VM image
built by Kumitate → Ibuki switches the VM between generations and back → Hakobi delivers to an already
installed VM.

## KURA / KURABAN

- Collection: the mechanism (a sweep that is safe against concurrent writes) belongs to the Kura library.
  The policy (what to keep, when to run) belongs to each consumer and to Kuraban.
  - Roots are named, durable files that hold an id. Pins are anonymous and last as long as an operation.
  - Operations take a shared `flock` and the sweep takes an exclusive one. The two never coexist.
- Kuraban garbage-collects on a timer and under disk pressure, even when no client is running. It may
  evict cache that is declared recoverable and unreachable objects. It respects Ibuki's roots and
  operations in progress. When space is still short, it reports the shortage rather than sacrificing a
  rollback point.
- Revoking a compromised artifact is distinct from GC: it means refusing reuse and identifying the
  generations that are affected. Deferred.

## KUMIKI / DANDORI

- First success criterion, in a clean workspace:
  - build Kura and run its tests;
  - run again with identical inputs and observe reuse;
  - change only a test, and observe that nothing independent of it is recompiled.
- An action key ("can this result be reused?") is distinct from a content identifier ("do I have these
  bytes?").
- Dandori resolves declarations and globs, compares the base and head graphs for `affected`, and
  plans the action dependencies. Kumiki executes the requested actions, respecting those dependencies,
  and returns output references or errors. It does not interpret repository changes.
- Dandori owns the evictable action-key-to-result index. A successful execution is provisional until
  Dandori validates the attempt. Kumiki does not need the action key to return the outputs.
- A consumer's action key includes the references of the outputs it consumes, not the action keys
  that produced them. If a rebuilt producer yields the same consumed output, Dandori records the
  new producer key and reuses the consumer result when its other inputs match and the result is available.
- When building from a live workspace, Dandori watches inputs and glob membership from before
  discovery and hashing until it receives the result. A relevant change or loss of watch coverage
  prevents it from reporting success or publishing the cache entry for that attempt.
- Kura may already hold those output bytes. Rejecting an attempt does not delete its objects:
  Dandori withholds the association, not the content. No Kura staging transaction is needed for this.
- *Owner's orientation, to confirm when the first language with third-party dependencies enters the
  build:* the build files are authoritative, and native manifests are generated outside the VCS.

## TSUTSUMI / DAICHI / KUMITATE

- Tsutsumi defines what recipes mean and prepares packages for a platform. It has Kumiki build any output
  that is missing.
- A runtime dependency that the build already determines has a single source of truth. Each exported
  output carries references to the outputs it needs at run time, and Tsutsumi computes the closure.
  Compilers and test tools are never runtime dependencies.
- Daichi is the declaration of the base Linux system, not an executable. A host profile may add
  packages without changing the base.
- Preparing a composition produces a *candidate*: a manifest pinned to exact artifacts. It creates no
  OS generation. A *realisation plan* (inputs pinned, outputs not yet known) is distinct from an
  *activatable manifest* (exact artifacts).
- Kumitate turns a resolved candidate into a bootable image and never re-evaluates recipes. Initial
  installation on a disk may become a command of Kumitate (the role once called Shitaji).

## IBUKI

- Only activation creates a generation. Ibuki is authoritative for the local mapping from generation
  number to manifest. It checks that the closure is available locally and protects its root through
  Kuraban.
- First criterion: boot G1, activate a candidate that adds `fish` (G2), reboot, write a file in
  persistent storage, return to G1. SSH still works, `fish` is gone, and the file is still there.
- Rolling back to the last validated base works locally, without CI or a remote order. This matters
  when an activation breaks the administration network.
- Later: hot activation when the change allows it, distinguishing what is applied from what waits for
  the next boot.

## HAKOBI

- Hakobi provides controlled delivery: a client for the developer and CI, and a restricted receiver
  on the host that accepts predefined operations on a manifest and never shell commands. It imports
  through Kuraban. Activation is authorised separately, and goes through Ibuki. *Proposal:* SSH with a
  forced command as the transport, Go as the language.
- A delivery identity can neither open a shell, nor tunnel to Kuraban, nor activate.
- Scope: one source to one target. The target may build missing packages for itself if its policy allows
  it. Hakobi reports each item as present, to transfer, to build or blocked. There is no third build host
  and no scheduler.

## Deployment model

- Two units of deployment.
  - The OS generation pins the system and infrastructure installed on a host, including the
    orchestrator's agent.
  - Applications have their own deployment history.

  Rolling back the OS does not rewind applications. Neither rollback restores data.
- The overlay's version belongs to the OS generation. Its startup and recovery never depend on an
  instruction that would travel through the overlay.
- One deployment per service at first. No dev or staging copies until a concrete need arises.

## KAJIBA (CI)

- Kajiba builds and tests through Dandori, exactly like the developer. There is no pipeline file per
  product.
- In a pull request: validation, plus a plan per host and per generation in the style of a Terraform
  plan, with nothing activated.
- After merge: the affected deployments are applied for the merged revision.
- Server and runners are deployed independently. Kajiba defines and checks their compatibility, and the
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
- Decisions and their links to revisions can be recovered without the homelab.
