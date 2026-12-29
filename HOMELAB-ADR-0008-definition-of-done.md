---
id: HOMELAB-ADR-0008
title: Definition of Done for milestones
status: accepted
importance: structural
owner: HOMELAB
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0002, HOMELAB-ADR-0011]
---

# HOMELAB-ADR-0008 — Definition of Done for milestones

## Context

The owner prefers one small component that is properly finished to a large one that is incomplete.
The happy path alone is never "done". No agent may declare its own work done without independent
evidence.

## Decision

A milestone is done when its entry links to:

1. a **specification** with explicit acceptance criteria;
2. **invariants**, each with the test or review that checks it;
3. an **implementation** consistent with the applicable ADRs, with any divergence reported and decided;
4. **tests**: unit tests, integration tests where components interact, failure scenarios, and recovery
   tests at each transactional boundary of a persistent component (interruption, crash, corruption);
5. **documentation of interfaces and persistent formats**: a format is versioned, and changes only
   through an ADR;
6. **what builds it and what tests it**: the build system and the test system, each with its
   configuration (HOMELAB-ADR-0011); a change of the seed only where the milestone makes one;
7. a **reproducible demonstration** that someone other than the author can replay;
8. **evidence**: tests actually run by the test system, with command, result, platform and revision;
9. a **reference revision or tag**;
10. its **known limitations**.

Each milestone adds its own acceptance criteria on top of this list.

**Two things say that it is done, and nothing else**: the test command, run on the reference
revision, passes (HOMELAB-ADR-0011); and a review separate from the work finds the entry complete
against this list, before the owner closes the milestone.

## Rejected alternatives

- Criteria per project only: quality drifts, and progress claims cannot be checked.

## Consequences

Milestones take longer to close. That is intended.

## Open questions

Where milestone entries and evidence records live before the forge exists.

## Verification

The owner checks the milestone entry against this list when closing the milestone.

