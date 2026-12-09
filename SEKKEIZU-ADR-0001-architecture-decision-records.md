---
id: SEKKEIZU-ADR-0001
title: Architecture decision records — naming, ownership, lifecycle and interim storage
status: accepted
importance: structural
owner: SEKKEIZU
publication: public
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: []
---

# SEKKEIZU-ADR-0001 — Architecture decision records

## Context

Sekkeizu's design decisions must outlive any single conversation. The owner requires that:

- a new agent can recover the vision, the accepted decisions, the rejected alternatives and the open
  questions from the documentation alone;
- the decisions that applied to a given code revision stay identifiable;
- no decision written by an agent counts as accepted until the owner accepts it;
- only material explicitly marked for publication reaches the public mirror.

The long-term plan is a dedicated ADR service, separate from the VCS and authoritative for decisions.
A CLI would let you read them without a checkout. That service does not exist yet, and decisions must
be recorded now.

In Nagaya, ADRs lived inside each product directory with per-product numbering. Moving products then
meant moving their ADRs. Reading a consumer's decisions required checking out the provider's
directory.

## Problem

Choose, before the first component exists:

1. how ADRs are named, so that each one can be found and later moved with its project;
2. which project owns a decision that involves several projects;
3. the lifecycle and who may change a status;
4. where ADRs are stored until the ADR service exists.

## Options considered

**Naming**

- *Global sequence* (`0001-slug.md`): simple, but ownership is invisible and extracting a project's
  decisions means reading them all.
- *Per-project directories*, as in Nagaya: ownership is visible, but decisions move with the code and
  a partial checkout hides a provider's ADRs.
- *Owner prefix in the file name* (chosen): ownership is visible, the directory stays flat, and
  extracting a project is a prefix match.

**Decisions involving several projects**

- *Use the `SEKKEIZU` prefix for anything touching two projects*: easy to apply, but the repository-wide
  prefix fills up with local contracts, and a project cannot be extracted with its decisions.
- *Single owner* (chosen): the project that must uphold the decision owns it; the others reference it.

**Interim storage**

- *ADRs on `main`*: they are versioned with the code, but any change to code can also change a decision,
  and an old checkout would show old rules as if they were current.
- *Outside any repository*: there is no history and nothing to back up.
- *An orphan `adr` branch of the Sekkeizu repository, in its own worktree* (chosen): it has its own history,
  stays separate from code changes, is backed up with the repository, and can later be imported whole into
  the ADR service.

## Decision

### Naming and ownership

- File name: `<OWNER>-ADR-<NNNN>-<slug>.md`.
  - `OWNER` is the upper-case identifier of the owning product, or of the project when it has no
    product, romanised in Hepburn without diacritics (`KURA`, `KAJIBA`, `GENKAN`).
    `SEKKEIZU` is reserved for rules that apply to the whole repository.
  - `NNNN` is a four-digit sequence per owner, starting at `0001`. A number is never reused, even when
    the ADR is rejected.
  - `slug` is short, lower-case, kebab-case English.
- A product owns the ADRs of all its member projects (`KAJIBA` covers `kajiba-server`, `kajiba-ui`, …).
- **Single owner.** A decision belongs to the project that must uphold it, typically the provider of a
  contract. For example, the C ABI between Kumiki and Dandori is a `KUMIKI` ADR. Consumers link to it
  in `related` and never copy it.
- Renaming an owner renames its files in a single commit that changes nothing else. The `id` field
  keeps the original identifier.

### Metadata

Every ADR starts with the front matter of [`TEMPLATE.md`](./TEMPLATE.md). Every field is required; an
empty value must be written explicitly (`[]` or nothing after the colon):

- `status`: `draft`, `proposed`, `under-review`, `accepted`, `rejected`, `superseded` or `deprecated`.
- `importance`: one of
  - `structural`: hard to reverse, shapes the whole repository;
  - `architectural`: reversible, but crosses project boundaries;
  - `local`: confined to one project;
  - `experiment`: time-boxed, expected to be revisited.

  Implementation details get no ADR.
- `publication`: `public` or `private`. The value is required. Only `public` ADRs that are accepted may
  ever be projected outside the repository.

### Lifecycle and authority

- Agents may create and edit ADRs in `draft`, `proposed` or `under-review`.
- **Only the owner** moves an ADR to `accepted` or `rejected` and fills `accepted`.
- The body of an accepted ADR is immutable:
  - after acceptance, only `status`, `superseded-by` and appended `## Amendment (YYYY-MM-DD)`
    sections may change;
  - an amendment clarifies a decision without changing it, and the owner must accept it too;
  - changing the substance of a decision takes a new ADR that `supersedes` the old one.
- An ADR is self-contained. It restates in its context the owner's requirements it applies, and
  never relies on private or temporary documents such as design notes or conversation transcripts.
  It keeps the alternatives it rejected and the reasons for rejecting them.
- Minor decisions that do not deserve an ADR go in the register table of [`README.md`](./README.md),
  with their date, owner and source.

### Interim storage

- ADRs live flat at the root of the orphan branch `adr` of the Sekkeizu repository, checked out as the
  worktree `adr/` at the root of the `main` worktree. `main` ignores that directory, so code and
  decisions are visible from a single editor session. The branch is never merged into `main`.
- **Applicability.**
  - A new change follows the ADRs accepted at the head of `adr`.
  - To explain or reproduce an old revision, read the ADRs accepted on `adr` at that revision's date.
  - A fix made today on old code still follows today's decisions within its scope, unless the owner
    explicitly grants an exception.

## Consequences

**Positive**

- A project's decisions can be found and moved by prefix.
- A partial checkout of `main` hides no decision.
- Decision history is separate from code history.
- The branch can be imported into the future ADR service without being reformatted.

**Negative**

- Applicability is matched by date, not by an exact link between a code revision and a state of the
  decisions. That precision is left to the ADR service.
- Authority rests on convention. All commits share the owner's Git identity and signing is disabled,
  so nothing technically stops an agent from writing `accepted`. Review of the `adr` branch is the
  only guard until the service exists.
- An owner prefix must be chosen even when a project's product is not yet known. A later change goes
  through the rename rule.

## Invariants

- No file on `adr` claims `accepted` without an owner commit that set it.
- `id` matches the file name at creation and never changes.
- No ADR contains a secret or private infrastructure data. `private` ADRs are never projected outside
  the repository.

## Open questions

- Reliably linking a code revision to the state of the decisions, which the ADR service will provide.
- Importing the `adr` branch into the ADR service, and retiring the branch afterwards. That will be a new
  ADR.

## Validation

- Every file matches `^[A-Z]+-ADR-[0-9]{4}-[a-z0-9-]+\.md$` and its `id` matches the file name.
- Each owner's sequence has no duplicate numbers.
- `git log -p` on `adr` shows no change to the body of an accepted ADR other than those allowed above.
