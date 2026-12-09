---
id: SEKKEIZU-ADR-0008
title: Definition of Done for milestones
status: proposed
importance: structural
owner: SEKKEIZU
publication: public
created: 2026-12-09
accepted:
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0001, SEKKEIZU-ADR-0002]
---

# SEKKEIZU-ADR-0008 — Definition of Done for milestones

## Context

The owner prefers one minimal component that is properly finished to a whole infrastructure of
incomplete features. A milestone must produce a concrete, documented and verifiable result. Working the
happy path is not enough to call a component done. Agents take part in the work, and none of them may
declare its own task done without independent evidence.

## Problem

Define what "done" means for a milestone, so that progress claims can be checked.

## Options considered

- **Per-project criteria only.** This is flexible, but quality drifts and claims cannot be compared.
  Rejected as the only rule.
- **A common minimum, plus per-milestone acceptance criteria.** Chosen.

## Decision

A milestone is done when all of the following exist and are linked from its milestone entry:

1. **Specification**: the problem, the interfaces, and explicit acceptance criteria written before the
   implementation is accepted.
2. **Invariants**: written down, each with the test or review that checks it.
3. **Implementation**, consistent with the accepted ADRs that apply to it. Any divergence is reported
   and decided.
4. **Tests**:
   - unit tests;
   - integration tests where components interact;
   - tests of failure scenarios;
   - for components that persist data, recovery tests at every relevant transactional boundary
     (interruption, crash, corruption).
5. **Documentation**: interfaces and persistent formats. A persistent format is versioned and never
   changes without an ADR.
6. **Bootstrap procedure** for the component, consistent with SEKKEIZU-ADR-0006.
7. **Reproducible demonstration**: a command sequence that someone other than the author can replay.
8. **Evidence**: a record of the tests actually run, with command, result, platform and revision.
9. **Reference revision or tag.**
10. **Known limitations**, stated explicitly.

Each milestone adds its own acceptance criteria. Those criteria do not replace this common minimum.

The evidence must be independent of the claim. A tests run counts; an agent's statement alone does not.
When an agent did the work, a separate review (by the owner or another agent) checks the evidence before
the owner closes the milestone.

## Consequences

**Positive**

- Done means the same thing for every milestone, and it can be checked.
- Persistent formats and recovery are dealt with when a component is built, not left for later.

**Negative**

- Each milestone takes longer to close. That is intended.

## Invariants

- No milestone is closed without recorded evidence and a reference revision.
- No persistent format changes without an ADR.

## Open questions

Where milestone entries and evidence records live before the forge exists.

## Validation

The owner reviews the milestone entry against this list when closing it.
