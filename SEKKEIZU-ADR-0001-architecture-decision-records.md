---
id: SEKKEIZU-ADR-0001
title: Architecture decision records
status: proposed
importance: structural
owner: SEKKEIZU
created: 2026-12-09
accepted:
supersedes: []
superseded-by:
related: []
---

# SEKKEIZU-ADR-0001 — Architecture decision records

## Context

Decisions must outlive conversations. A new agent must be able to recover them, with their rejected
alternatives, from the documentation alone. The decisions that applied to a revision must stay
identifiable. No agent-written decision is accepted without the owner. A dedicated ADR service is
planned, but decisions must be recorded now.

## Decision

- **Name**: `<OWNER>-ADR-<NNNN>-<slug>.md`.
  - `OWNER` is the upper-case product name (`KURA`, `KAJIBA`). A product owns the ADRs of all its
    member projects. `SEKKEIZU` is reserved for repository-wide rules.
  - `NNNN` is a sequence per owner. A number is never reused.
  - `slug` is short kebab-case English.
- **Single owner**: a decision belongs to the project that must uphold it, usually the contract's
  provider. Other projects link to it in `related` and never copy it.
- **Front matter**: every field of [`TEMPLATE.md`](./TEMPLATE.md) is required.
  - `status`: `draft`, `proposed`, `under-review`, `accepted`, `rejected`, `superseded` or `deprecated`.
  - `importance`: `structural`, `architectural`, `local` or `experiment`. Implementation details get
    no ADR.
- **Authority**: agents write `draft`, `proposed` or `under-review`. Only the owner sets `accepted` or
  `rejected`.
- **Immutability**: once accepted, only `status`, `superseded-by` and an appended, owner-accepted
  `## Amendment (YYYY-MM-DD)` section may change. To change the substance of a decision, write a new ADR
  that `supersedes` it.
- **Self-contained**: an ADR restates the requirements it applies and keeps its rejected alternatives.
  It never references private or temporary material such as notes or conversations.
- **Publishable**: every ADR may be published. None contains secrets or private infrastructure data
  such as addresses, credentials or exploitable security details.
- **Register**: minor decisions go in the table of [`README.md`](./README.md).
- **Storage**: ADRs sit flat on the orphan branch `adr`, never merged into `main`. The branch is
  checked out as the `adr/` worktree at the root of `main`, which ignores that directory.
- **Applicability**: new work follows the ADRs accepted at the head of `adr`. To understand an old
  revision, read the ADRs accepted at its date.

## Rejected alternatives

- A global sequence: ownership is not visible.
- Per-project directories, as in Nagaya: the ADRs move with the code, and a partial checkout hides them.
- A `SEKKEIZU` prefix for anything that crosses projects: it fills up with local contracts.
- ADRs on `main`: code changes could also change decisions.
- Outside any repository: no history, no backup.
- A `publication: public|private` field: no ADR is private. Private data never belongs in an ADR.

## Consequences

- A project's decisions can be extracted by prefix. The branch can later be imported into the ADR
  service as is.
- Applicability is matched by date only. An exact revision-to-decisions link is left to the ADR service.
- Authority is a convention. Commits share the owner's identity and are unsigned, so review of the `adr`
  branch is the only guard.

## Verification

- Every file name matches `^[A-Z]+-ADR-[0-9]{4}-[a-z0-9-]+\.md$`, and its `id` matches the name.
- No owner sequence has a duplicate number.
- The history shows no forbidden change to an accepted ADR.
