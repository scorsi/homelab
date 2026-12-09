---
id: SEKKEIZU-ADR-0004
title: Repository layout — category, domain, project
status: proposed
importance: structural
owner: SEKKEIZU
publication: public
created: 2026-12-09
accepted:
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0003]
---

# SEKKEIZU-ADR-0004 — Repository layout: category, domain, project

## Context

The repository will hold up to hundreds of projects at very different levels. The owner reads history
through blame in Neovim, so paths must stay stable. After a pause, they want to find a project by
purpose, without remembering its name. Identity does not depend on paths (SEKKEIZU-ADR-0003).

## Decision

- **Layout**: `<category>/<domain>/<project>`. There is no product level: `development/forge/kajiba-server`
  sits next to the other forge projects.
- **Classification**: by what a project provides, not by its artifact type nor its first consumer. A
  product's SDK lives with that product.
- **Creation**: a directory is created only when the current milestone needs it.

| Category | Responsibility | Status |
|---|---|---|
| `foundation/` | Base libraries everything builds on, design included. Not the minimum a machine needs to boot. | decided |
| `system/` | Building, administering and running the environment: packages, images, generations, local stores, runtime. | decided |
| `infrastructure/` | Technical services above `system/` shared by several tools: DNS, proxy, overlay, certificates, secrets, backup, observability, transfers. | decided |
| `development/` | VCS, build engine, developer CLI, forge, registry, editor tooling. | proposed |
| `applications/` | Products for end users, productivity and media. | proposed |

First placements:

| Project | Path |
|---|---|
| Kura | `foundation/storage/kura` |
| Kizuna | `foundation/graph/kizuna` (a generic graph library that Tsutsumi will also use) |
| Kuraban | `system/storage/kuraban` |
| Kumiki | `development/build/kumiki` (a library specific to building) |
| Dandori | `development/build/dandori` |
| Kairanban | `infrastructure/transfer/kairanban` |

Governance:

- The root `README.md` lists the domains of each category, one sentence each.
- A new category needs an ADR. A new domain needs one sentence in that list.
- A language never justifies a category, and a category never holds a single project.
- Moves are rare, each in its own commit with no other change.

## Rejected alternatives

- Flat `projects/`: nothing can be browsed by purpose.
- By artifact type: a project would move when its form changes.
- By domain only: it mixes levels of abstraction.
- `libraries/`: it names a type of deliverable. `components/`: it applies to everything.

## Consequences

Classification stays subjective; the domain list is the reference. The same domain name can appear
under several categories, for example `storage/`.

## Verification

Dandori checks that every project sits at depth three, under a declared category, in a domain that is
listed.
