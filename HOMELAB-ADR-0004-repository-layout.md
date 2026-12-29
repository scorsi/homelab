---
id: HOMELAB-ADR-0004
title: Repository layout — layer, project
status: accepted
importance: structural
owner: HOMELAB
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0006]
---

# HOMELAB-ADR-0004 — Repository layout: layer, project

## Context

The repository will hold up to hundreds of projects at very different levels. The owner reads history
through blame in Neovim, so paths must stay stable. After a pause, they want to find a project by
purpose. Project names already say what each project provides (HOMELAB-ADR-0003), and identity does
not depend on paths. Lower levels must never depend on higher ones: the system must boot, recover and
be rebuilt without the services and applications above it.

## Decision

- **Layout**: `<layer>/<project>`. There is no domain or product directory:
  `applications/forge-server` sits next to `applications/forge-ui`.
- **One place per product**: all projects of a product share one layer.
- **Classification**: by what a project provides, not by its artifact type nor its first consumer.
- **Creation**: a directory is created only when the current milestone needs it.

Layers, from lowest to highest:

| Layer | Responsibility |
|---|---|
| `foundation/` | Base libraries everything builds on, design included, such as the store and the common language's core and standard library. |
| `system/` | What turns sources into a running host and rebuilds it, whoever invokes it: build vocabulary and engine, packages, images, generations, local stores, local workload runtime, sandboxing. |
| `infrastructure/` | The operational layer above the OS: network, certificates, secrets, backup, observability, orchestration, transfers. |
| `applications/` | What people use directly: development tools (VCS, forge, editor) and personal applications (productivity, media). |

- **Dependency rule**: a project depends only on projects of its own layer or of lower layers, both for
  code and at run time. Imports read while evaluating declarations follow HOMELAB-ADR-0010. A few
  exceptions are expected. Each one is named and justified in the ADR of the project that needs it.
- **Rebuild rule**: being built by a tool is not a dependency on it, but no project outside
  `foundation/` and `system/` is needed to rebuild them. No exception applies to this rule.
- **Third-party packages**: `packages/<name>/` holds the recipes of software from outside the
  repository: a shell, Git, a terminal, a desktop environment or a toolchain. System compositions
  select them for an image or a generation. They are not projects: no layer and no `hlab-` prefix.
  The package manager defines their format.
- **Governance**:
  - The root `README.md` lists the existing projects of each layer, one sentence each.
  - A new layer needs an ADR.
  - Moves are rare, each in its own commit with no other change.

## Rejected alternatives

- `<layer>/<domain>/<project>`: with descriptive names the domain repeats the name
  (`system/build/build-engine`), and a project moves when its domain is renamed.
- Flat `projects/`: dependencies between levels can no longer be checked from the path.
- By artifact type: a project would move when its form changes.
- Unordered "categories": they say nothing about dependencies, and so cannot catch architectural drift.
- A directory per product: depth varies, and a project's name no longer matches its directory.
- The build engine in `applications/` because people run it: that classifies by first consumer, and
  rebuilding `system/` would depend on `applications/`.
- A separate layer for build tools: a layer for a handful of projects, when `system/` already holds
  the build engine.

## Consequences

A layer directory may hold many projects; shared leading words keep related ones adjacent.
Classification stays subjective. A higher layer can never be a prerequisite of a lower one, which
constrains where future products go: an orchestrator that needs the overlay network and the vault
belongs in `infrastructure/`. The build chain works on a workspace of files: it never depends on the
VCS, which sits in `applications/`.

## Verification

The build engine checks that:

- every project sits at depth two, in a listed layer, in a directory named after the project;
- all members of a product share a layer;
- no dependency points to a higher layer, except a declared exception;
- `packages/` holds only package recipes.

Run-time dependencies are reviewed until they are declared. Building `foundation/` and `system/`, after a seed
or in the offline recovery exercise (HOMELAB-ADR-0006), needs no project of `infrastructure/` or
`applications/`.
