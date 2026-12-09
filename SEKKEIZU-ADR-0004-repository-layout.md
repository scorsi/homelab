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

The monorepo is expected to hold dozens, and eventually hundreds, of projects at very different levels
of abstraction. The owner reads history through blame in Neovim, so they want paths that stay stable
for years. After a long pause, they also want to find a project from its purpose, without remembering
its name: opening `network/` should show the network projects.

Identity does not depend on paths (SEKKEIZU-ADR-0003), so a move does not break references. Moves
still disturb history, and they must stay rare.

## Problem

Choose a physical layout that is readable, predictable and stable, and that does not have to classify
every dimension of a project.

## Options considered

- **Flat `projects/<name>`.** This maximises path stability, but you cannot browse it by purpose
  without remembering names. Rejected.
- **By artifact type** (`libraries/`, `services/`, `frontends/`). A project would have to move when its
  form changes, for example when a library becomes a service. Rejected.
- **By functional domain only** (`storage/`, `network/`). This mixes levels of abstraction: a CAS
  primitive, a backup service and a Drive application would all land in `storage/`. Rejected as the
  top level.
- **`<category>/<domain>/<project>`, with no product level in between.** Chosen. The category gives the
  architectural level and the domain gives the purpose.

## Decision

- Projects live at `<category>/<domain>/<project>`. A product is not a directory level:
  `development/forge/kajiba-server` sits next to the other forge projects.
- A project is classified by **what it provides**, not by its artifact type and not by its first
  consumer. A tool that only serves one application lives with that application's domain. A generic
  capability is classified by its own responsibility.
- An SDK that follows a product's protocol lives with that product, even when other products consume it.
- Directories are created only when the current milestone needs them.

### Categories

| Category | Responsibility | Status |
|---|---|---|
| `foundation/` | Base libraries of the monorepo that projects build on, design included (`foundation/storage/kura`, `foundation/design/nuri`). It does not mean "what a machine needs to boot". | decided |
| `system/` | Builds, administers and runs the computing environment itself: packages, images, generations, local stores, workload runtime (`system/storage/kuraban`). | decided |
| `infrastructure/` | Technical services, just above `system/`, that provide capabilities shared by several tools: DNS, proxy, overlay, certificates, secrets, backups, observability, transfers (`infrastructure/network/annai`, `infrastructure/transfer/kairanban`). | decided |
| `development/` | Designing, building, versioning and publishing software: VCS, build engine, developer interface, forge, registry, editor tooling. | proposed by this ADR |
| `applications/` | Products for end users: productivity and media. | proposed by this ADR |

`foundation/` absorbs what was once considered for a separate `libraries/` category. The two were too
hard to tell apart after a pause. `components/` was rejected because almost anything is a reusable
component. `libraries/` was rejected because it describes a form of deliverable, and invites placing
there SDKs that belong to their products.

### First placements (for the first milestones)

| Project | Path |
|---|---|
| Kura (content-addressed storage library) | `foundation/storage/kura` |
| Kizuna (graph library) | `foundation/graph/kizuna` |
| Kuraban (local store service) | `system/storage/kuraban` |
| Kumiki (build engine library) | `development/build/kumiki` |
| Dandori (developer CLI) | `development/build/dandori` |

Kumiki is a library, but its responsibility is building software, not a generic primitive: it goes in
`development/`, not `foundation/`. Kizuna is generic: Tsutsumi will also use it.

Other placements wait until a real project needs them.

### Governance

- The root `README.md` lists the domains of each category, with one sentence each.
- A new category requires an ADR. A new domain requires a one-sentence justification in that list.
- A category never exists only to hold one project, and a language or technology never justifies a
  category.
- Moves are exceptional. Each move goes in its own commit, with no other change.

## Consequences

**Positive**

- You can browse by purpose (category, then domain) and find a project after a long pause.
- Paths stay stable as long as a project's responsibility does not fundamentally change.

**Negative**

- Classification is subjective. Two people may place a borderline project differently. The domain list
  and its sentences are the reference.
- The same domain name appears under several categories (`storage/` under `foundation/`, `system/` and
  `infrastructure/`). That is intended: the category tells them apart.

## Invariants

- Every project directory is exactly three levels below the root.
- No path encodes a product or an artifact type.

## Open questions

- Placement of the other existing and future projects, to be settled when they are needed.
- Where the configuration of concrete machines and environments lives.

## Validation

A static check in Dandori: every project lies at depth three, under a declared category, in a listed
domain.
