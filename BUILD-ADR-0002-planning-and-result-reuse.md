---
id: BUILD-ADR-0002
title: Plan actions and validate result reuse
status: accepted
importance: architectural
owner: BUILD
created: 2026-12-11
accepted: 2026-12-11
supersedes: []
superseded-by:
related: [BUILD-ADR-0001, BUILD-ADR-0003, HOMELAB-ADR-0003, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0002]
---

# BUILD-ADR-0002 — Plan actions and validate result reuse

## Context

- “What changed between these workspaces?” and “Can I return this build result?” are different
  questions. An unchanged target can have no cached output; an affected target can reuse one.
- An action may succeed after its inputs change; content identity alone does not establish
  which action produced the bytes.
- Republishing an existing object still costs disk synchronisations (CONTENT-ADDRESSED-STORE-ADR-0002).

## Decision

- Resolve the declarations in each workspace. For `affected`, compare the base and head target
  graphs, including resolved inputs and dependency edges. Consider consumers in both graphs:
  a removed input or edge is not necessarily visible in the head alone.
- Rules are backends (Rust, OCaml and C): they translate declarations into typed artifacts and
  closed actions. A backend may add actions for a target after reading and validating a discovery
  report. The cache and executor never interpret backend semantics.
- For requested targets, plan the dependency order. A consumer's action key can be determined once
  the references of the outputs it consumes are known. Key on those references, not producer keys.
- The key identifies input paths and references, consumed outputs, runner and toolchain identities,
  target platform, options, declared environment and execution policy, not incidental build-file text.
  Compute BLAKE3-256 over `homelab-build-action-key`, one NUL byte and the versioned canonical
  encoding of the resolved operation. Order sets canonically; preserve meaningful sequences such
  as arguments and link order. The format specification defines the bytes and known-answer vectors.
- Toolchain identity includes the installer-vouched hash from the pins and the measured bytes of
  declared glue (launchers, link drivers and environment scripts). The installer is responsible for
  installed payload integrity; the engine does not reread installed trees. The
  [repository-root catalog](./README.md#register-of-minor-decisions) declares toolchains until the
  package manager provides declared roots and installer hashes.
- The engine owns the evictable index from action keys to validated results. Reuse requires an
  entry and materializable outputs. A missing entry or missing output is a miss; corruption or an
  invalid store instance is an error, never a miss (CONTENT-ADDRESSED-STORE-ADR-0002).
- Hash inputs without storing them; a hit stores none. On a miss, publish the inputs before
  execution. A published reference that differs from the one in the key invalidates the attempt.
- In a live workspace, establish watch coverage before discovery and hashing. Cover the build
  declarations, selected inputs and directories that determine glob membership until the result is
  received and validated. A relevant change or loss of coverage invalidates the attempt.
- For each executed action that returns a provisional result, stage the index entry and validate the
  result before the rename that commits it. Validation remeasures that action's workspace inputs and
  toolchain glue against the key. Only a validated attempt can be reported as successful or indexed.
  Rejecting it leaves its stored objects alone.
- After a crash, lookup may return a complete, validated entry whose outputs are available, or
  a miss. Even a previously published entry may be lost; a partial or provisional entry is never a hit.

## Rejected alternatives

- Use `affected` as a cache oracle: an empty cache still has to build an unchanged target.
- Key a consumer on producer action keys: a producer change would propagate even with identical output.
- Store every input on every build: hits pay the store's synchronisations for nothing.
- Put the action index in the store: it does not own the validation of live workspace inputs.

## Consequences

- An action key is not a store reference; two keys can map to the same output.
- Losing the index costs work, not correctness; its entries do not need the store's object durability.

## Verification

- Add a nested package without editing its sources: `affected` selects the former owner of those
  inputs and its consumer, not an unrelated target.
- Rebuild a producer under a new key with identical output; an available consumer result is reused.
- A hit stores no input; a miss stores every input before execution.
- Change an installer hash or glue file: old entries for that toolchain do not qualify. Change glue
  or a workspace input during execution, or lose watch coverage: no successful action or new entry.
- Check the format vectors: permuting a set preserves the key; changing link order does not.
- Expand a validated discovery report on both hit and miss; reject an invalid report without expansion.
- Remove a cached output: lookup misses. Corrupt an entry or object, or open an invalid store: fail.
- Interrupt index publication: any hit after reopening must be the complete validated result.
