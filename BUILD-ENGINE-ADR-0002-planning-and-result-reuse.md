---
id: BUILD-ENGINE-ADR-0002
title: Plan actions and validate result reuse
status: accepted
importance: architectural
owner: BUILD-ENGINE
created: 2026-12-11
accepted: 2026-12-11
supersedes: []
superseded-by:
related: [BUILD-ENGINE-ADR-0001, BUILD-ENGINE-ADR-0003, HOMELAB-ADR-0003, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0002]
---

# BUILD-ENGINE-ADR-0002 — Plan actions and validate result reuse

## Context

- “What changed between these workspaces?” and “Can I return this build result?” are different
  questions. An unchanged target can have no cached output; an affected target can reuse one.
- A tool can finish successfully after its caller's inputs have changed. The output bytes still
  have a valid content identity, but the caller has not established which action produced them.
- Most targets of a routine build are hits. Publishing an object that already exists still costs
  disk synchronisations (CONTENT-ADDRESSED-STORE-ADR-0002).

## Decision

- Resolve the declarations in each workspace. For `affected`, compare the base and head target
  graphs, including resolved inputs and dependency edges. Consider consumers in both graphs:
  a removed input or edge is not necessarily visible in the head alone.
- For requested targets, plan the dependency order. A consumer's action key can be determined once
  the references of the outputs it consumes are known.
- An action key identifies the resolved operation: input paths and content references, consumed
  outputs, runner and toolchain identities, target platform, options, declared environment and
  execution policy. It includes neither the producer's action key nor incidental build-file text.
- Compute the key with BLAKE3-256 over an action-specific prefix and the versioned canonical
  encoding of that operation. An action key is not a store reference. The format specification
  defines the prefix and exact byte layout and gives known-answer vectors.
- Hash inputs without storing them. Only on a miss are the inputs published in the store, before
  execution; a published reference that differs from the one in the key invalidates the attempt.
- The build engine owns the evictable index from action keys to validated results. Reuse requires
  both an entry and materializable outputs. A missing entry or missing output requires execution;
  detected corruption is reported under CONTENT-ADDRESSED-STORE-ADR-0002, never disguised as a miss.
- In a live workspace, establish watch coverage before discovery and hashing. Cover the build
  declarations, selected inputs and directories that determine glob membership until the result is
  received and validated. A relevant change or loss of coverage invalidates the attempt.
- Only a validated attempt may be reported as a successful build or published in the index.
  Rejecting an attempt leaves its stored objects alone; the store needs no mutable names or staging
  transaction for this association.
- After a crash, lookup may return a complete, validated entry whose outputs are available, or
  a miss. Even a previously published entry may be lost; a partial or provisional entry is never a hit.

## Rejected alternatives

- Use `affected` as a cache oracle: an empty cache still has to build an unchanged target.
- Key a consumer on producer action keys: a producer change would propagate even with identical output.
- Store every input on every build: hits pay the store's synchronisations for nothing.
- Put the action index in the store: it does not own the validation of live workspace inputs.

## Consequences

- Two action keys can map to the same output.
- Losing the index costs work, not correctness; its entries do not need the store's object durability.
- An input is read twice on a miss: once to hash it, once to publish it.

## Verification

- Add a nested package without editing its sources: `affected` selects the former owner of those
  inputs and its consumer, not an unrelated target.
- Rebuild a producer under a new key with identical output; an available consumer result is reused.
  Change a runner used by every action: none of its old entries qualifies.
- A hit stores no input; a miss stores every input before execution.
- Change a watched input during execution or lose watch coverage: no successful build or cache entry.
- Check canonical bytes and action keys against the format vectors, not just against another implementation.
- Remove a cached output: lookup misses. Interrupt publication and reopen the index: any reported
  hit must have the complete validated result for the requested key.
