---
id: SEKKEIZU-ADR-0003
title: Project model, naming, identity and visibility
status: proposed
importance: structural
owner: SEKKEIZU
publication: public
created: 2026-12-09
accepted:
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0004, SEKKEIZU-ADR-0005]
---

# SEKKEIZU-ADR-0003 — Project model, naming, identity and visibility

## Context

The owner wants every standalone project of the ecosystem to carry a Japanese name, foundations
included, rather than a mix of Japanese and generic technical names. Folders, modules, functions and
types may keep English technical names.

In Nagaya, physical moves changed target labels, visibility and derivation names: the reorganisation
rewrote the labels of 148 files, and older rewritten commits no longer build
(`ab8872b9:docs/adr/0002-product-layout.md:96-114,162-207`). Visibility defaulted to the whole product
when a target declared none (`ab8872b9:tooling/dandori/dandori-graph/load.go:246-274`).

Kajiba illustrates a product made of several parts. In Nagaya it has a Rust server, a TypeScript UI
bundle (the server can run without it), a runner and shared crates
(`ab8872b9:domains/forge/kajiba/docs/adr/0146-ui-served-by-the-module.md`).

## Problem

Define what a project and a product are, how they are named and identified independently of their
paths, and how dependencies between them are allowed.

## Options considered

- **The path is the identity** (Nagaya). This is simple, but every move breaks references and history.
  Rejected.
- **A live registry service maps names to paths.** It needs a running service, and that service would
  have to resolve historical checkouts. Rejected.
- **A unique logical name, resolved through an index derived from the declarations of the snapshot
  itself.** Chosen. It needs neither a service nor a committed generated file.
- **Default visibility** (private, or the whole product). Rejected: it silently widens or narrows a
  contract. Under the repository's no-default principle, the omission is an error.
- **One project per product, with internal parts.** Rejected for products whose parts have different
  main languages: the owner prefers several sibling projects, one main language each.

## Decision

### Projects and products

- A **project** has one main implementation language and normally produces one main artifact, an
  executable or a library. Several binaries are acceptable when they are tightly coupled roles of the
  same protocol, as in Kekkai. Nix, Starlark and Lua used for declarations and tests do not count as
  extra implementation languages.
- A library may be a project of its own without becoming a daemon. A name never imposes a process
  boundary.
- A **product** is a named family of projects. Sibling projects carry the product name and a technical
  role: `kajiba-server`, `kajiba-ui`, `kajiba-runner`. A project that belongs to no product is its own
  product.
- Each member declares its product membership in its own `BUILD`. There is no central membership list.
- `dandori build <product>` builds **all** members declared at that revision. It still reuses
  compatible results instead of re-executing their actions. Installation is a separate operation that
  selects the artifacts a destination needs.
- Internal components are installed from a revision of the monorepo, not from a per-component version.
  The tracked head is resolved once, when a generation is prepared, and that generation records the
  exact revision and artifacts. A resume or a rollback reuses the recorded generation; no host looks up
  a "latest" binary on its own.

### Names

- Identifiers are lower-case Hepburn romanisation without diacritics (`kura`, `kuraban`, `kajiba-server`).
- Each project README gives its Japanese writing, hiragana reading, meaning and a short functional
  description.
- A name is unique in the monorepo. It is never reused for another responsibility without checking
  collisions with existing and past names.

### Identity and references

- A project's identity is its logical name, not its path.
- A dependency on **another** project must go through an alias that project exports. Inside a project,
  a target may be addressed directly or relative to the project.
- An alias allows addressing a target. It does not allow consuming it if the visibility policy refuses.
- Names resolve through an index derived from the declarations of the snapshot being evaluated. There
  is no live registry and no committed generated file, so a historical checkout resolves without any
  service.

### Visibility

- Every target declares its visibility, or explicitly references a named policy. If it is missing, the
  graph is invalid before any build, even when the target has no consumer.
- Visibility is checked on the dependencies the compiler actually resolves, features included, not only
  on declared edges.

## Consequences

**Positive**

- Moving a project does not change its references.
- Every contract between projects is explicit.

**Negative**

- `BUILD` files are more verbose: every target states its visibility.
- Dandori must build the name index for every evaluation, including on historical snapshots.

## Invariants

- No target without a declared visibility or policy reference is accepted into the graph.
- No reference to another project bypasses its exported aliases.
- Two projects never share a name in the same snapshot.

## Open questions

- Label syntax, including the shorthand for "this project". `//@:target` was suggested, but nothing is
  decided. To be settled in DANDORI-ADR-0001.
- What happens to aliases when a project is renamed.
- How targets declare platforms and variants.

## Validation

- Dandori rejects graphs with a missing visibility, a cross-project reference without an alias, or a
  duplicate name.
- Tests cover the dependencies actually resolved, including features.
