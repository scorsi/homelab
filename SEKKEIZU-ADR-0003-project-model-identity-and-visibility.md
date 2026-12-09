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
related: [SEKKEIZU-ADR-0004]
---

# SEKKEIZU-ADR-0003 — Project model, naming, identity and visibility

## Context

Every standalone project carries a Japanese name. In Nagaya, paths were identities: a reorganisation
rewrote the labels of 148 files, and older commits no longer build
(`ab8872b9:docs/adr/0002-product-layout.md:96-114,162-207`). Visibility also defaulted to the whole
product (`ab8872b9:tooling/dandori/dandori-graph/load.go:246-274`).

## Decision

- **Project**: one main implementation language and normally one main artifact. Several binaries are
  acceptable for tightly coupled roles, as in Kekkai. A library can be a project without being a daemon.
- **Product**: a family of sibling projects prefixed with its name (`kajiba-server`, `kajiba-ui`).
  Each member declares its product in its own `BUILD`; there is no central list.
  - `dandori build <product>` builds every member, reusing compatible results.
  - Installation is a separate step that selects artifacts.
- **Install from a revision**: internal components carry no version of their own. A generation records
  the resolved revision and its exact artifacts. Rollback reuses that record.
- **Names**:
  - lower-case Hepburn without diacritics;
  - unique in the monorepo, and never reused for another responsibility;
  - the README gives the kanji, the hiragana reading, the meaning and a one-line description.
- **Identity**: a project is identified by its logical name, not its path.
  - A reference to another project goes through an alias that project exports. Inside a project,
    targets are referenced directly.
  - Names resolve from an index built from the declarations in the snapshot. There is no registry
    service and no committed generated file.
- **Visibility**: every target declares its visibility, or references a named policy. Without one,
  the graph is invalid.
  - Visibility is checked on the dependencies actually resolved, features included.
  - An alias makes a target addressable; it does not authorise consuming it.

## Rejected alternatives

- Path as identity: every move breaks references.
- A live registry: historical checkouts would need a running service.
- Default visibility: it changes a contract silently.
- One project per product: the parts have different languages.

## Consequences

`BUILD` files are more verbose. Dandori builds the name index on every evaluation, including on
historical snapshots.

## Open questions

- Label syntax (`//@:target` is only a suggestion), settled in DANDORI-ADR-0001.
- What happens to an alias when its project is renamed.
- Platforms and variants.

## Verification

Dandori rejects a graph with a missing visibility, a cross-project reference that bypasses an alias, or a
duplicate name. Tests cover dependencies resolved through features.
