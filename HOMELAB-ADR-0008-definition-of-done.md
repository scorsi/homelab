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
related: [HOMELAB-ADR-0002]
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
6. a **bootstrap procedure** consistent with HOMELAB-ADR-0006;
7. a **reproducible demonstration** that someone other than the author can replay;
8. **evidence**: tests actually run, with command, result, platform and revision;
9. a **reference revision or tag**;
10. its **known limitations**.

Each milestone adds its own acceptance criteria on top of this list. When an agent did the work, a
separate review checks the evidence before the owner closes the milestone.

## Rejected alternatives

- Criteria per project only: quality drifts, and progress claims cannot be checked.

## Consequences

Milestones take longer to close. That is intended.

## Open questions

Where milestone entries and evidence records live before the forge exists.

## Verification

The owner checks the milestone entry against this list when closing the milestone.

## Amendment (2026-12-29)

**Proposed with HOMELAB-ADR-0011, not accepted: the owner accepts or removes this section.**

- **Item 6**, in the place of the one above: a statement of **what builds and what tests** the
  milestone's artifacts: the build system and the test system, on an engine and toolchain roots
  named explicitly (HOMELAB-ADR-0011). A bootstrap procedure is owed only by a milestone that
  changes the seed.
- **Item 8**: the tests that are evidence are requests to the test command, and the two native
  exceptions of HOMELAB-ADR-0011.
