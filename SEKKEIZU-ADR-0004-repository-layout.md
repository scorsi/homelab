---
id: SEKKEIZU-ADR-0004
title: Repository layout — layer, domain, project
status: accepted
importance: structural
owner: SEKKEIZU
created: 2026-12-09
accepted: 2026-12-10
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0003, SEKKEIZU-ADR-0006]
---

# SEKKEIZU-ADR-0004 — Repository layout: layer, domain, project

## Context

The repository will hold up to hundreds of projects at very different levels. The owner reads history
through blame in Neovim, so paths must stay stable. After a pause, they want to find a project by
purpose, without remembering its name. Identity does not depend on paths (SEKKEIZU-ADR-0003). Lower
levels must never depend on higher ones: the system must boot, recover and be rebuilt without the
services and applications above it.

## Decision

- **Layout**: `<layer>/<domain>/<project>`, flat. There is no product directory:
  `applications/forge/kajiba-server` sits next to `applications/forge/kajiba-ui`.
- **One place per product**: all projects of a product share one layer and one domain.
- **Classification**: by what a project provides, not by its artifact type nor its first consumer.
- **Creation**: a directory is created only when the current milestone needs it.

Layers, from lowest to highest:

| Layer | Responsibility |
|---|---|
| `foundation/` | Base libraries everything builds on, design included. |
| `system/` | What turns sources into a running host and rebuilds it, whoever invokes it: build language and engine, packages, images, generations, local stores, local workload runtime, sandboxing. |
| `infrastructure/` | The operational layer above the OS: network, certificates, secrets, backup, observability, orchestration, transfers. |
| `applications/` | What people use directly: development tools (VCS, forge, editor) and personal applications (productivity, media). |

- **Dependency rule**: a project depends only on projects of its own layer or of lower layers, both for
  code and at run time. A few exceptions are expected. Each one is named and justified in the ADR of
  the project that needs it.
- **Rebuild rule**: being built by a tool is not a dependency on it, but everything needed to rebuild
  `foundation/` and `system/` sits in those two layers. No exception applies to this rule.
- **Third-party packages**: `packages/<name>/` holds the recipes of software from outside the monorepo:
  a shell, Git, a terminal, a desktop environment or a toolchain. System compositions select them for
  an image or a generation. They are not projects: no Japanese name, no layer or domain. Tsutsumi
  defines their format.

First placements:

| Project | Path |
|---|---|
| Kura | `foundation/storage/kura` |
| Nuri | `foundation/design/nuri` |
| Kuraban | `system/storage/kuraban` |
| Kumiki | `system/build/kumiki` (the build engine, driven by Dandori and Tsutsumi) |
| Dandori | `system/build/dandori` (the build language, the target graph and the build command) |
| Tsutsumi | `system/build/tsutsumi` (package recipes and their preparation) |
| Kairanban | `infrastructure/transfer/kairanban` |

Governance:

- The root `README.md` lists the domains of each layer, one sentence each. The same domain may appear in
  several layers.
- A new layer needs an ADR. A new domain needs one sentence in that list.
- Moves are rare, each in its own commit with no other change.

## Rejected alternatives

- Flat `projects/`: nothing can be browsed by purpose.
- By artifact type: a project would move when its form changes.
- By domain only: it mixes levels of abstraction.
- Unordered "categories": they say nothing about dependencies, and so cannot catch architectural drift.
- A directory per product: depth varies, and a project's name no longer matches its directory.
- Dandori in `applications/` because people run it: that classifies by first consumer, and
  rebuilding `system/` would depend on `applications/`.
- A separate layer for build tools: a layer for a handful of projects, when `system/` already holds
  the build engine.

## Consequences

Classification stays subjective; the domain list is the reference. A higher layer can never be a
prerequisite of a lower one, which constrains where future products go: an orchestrator that needs the
overlay and the vault belongs in `infrastructure/`. The build chain works on a workspace of files: it
never depends on the VCS, which sits in `applications/`.

## Verification

Dandori checks that:

- every project sits at depth three, in a listed domain;
- all members of a product share a layer and a domain;
- no dependency points to a higher layer, except a declared exception;
- `packages/` holds only package recipes.

Run-time dependencies are reviewed until they are declared. The bootstrap and the offline recovery
exercise (SEKKEIZU-ADR-0006) need no project of `infrastructure/` or `applications/` to rebuild
`foundation/` and `system/`.
