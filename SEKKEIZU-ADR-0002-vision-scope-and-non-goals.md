---
id: SEKKEIZU-ADR-0002
title: Vision, scope and non-goals
status: proposed
importance: structural
owner: SEKKEIZU
created: 2026-12-09
accepted:
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0006, SEKKEIZU-ADR-0008]
---

# SEKKEIZU-ADR-0002 — Vision, scope and non-goals

## Context

The homelab is the owner's daily infrastructure, their systems-programming laboratory and a
project built for pleasure. They have already rewritten its services in the Nagaya monorepo. Now they
want to own the foundations under those services. In Nagaya, the NixOS plus Starlark integration
meant two descriptions of every project and imprecise change detection.

The homelab is powered off. `shosai`, the owner's laptop configured by Nagaya, is the only machine.

## Decision

- **Purpose**: a vertically integrated personal platform. Over time it should provide:
  - a native VCS (Kiseki);
  - build and cache (Kizuna, Kumiki, Kura, Dandori);
  - packages and its own Linux systems (Tsutsumi, Daichi, Kumitate, Ibuki);
  - orchestration, forge and CI (Kajiba);
  - network, storage, secrets and observability services;
  - backup and restore;
  - productivity and media applications for daily use.

  These names are working names. The users are the owner and possibly a few relatives. Nothing is
  designed for third parties.
- **Reuse**: reuse the kernel, libc, init, compilers, codecs, ML models, SQLite and the like when
  rewriting them teaches nothing. Never invent cryptographic primitives. A component built in-house
  does not imply building its dependencies in-house. An application may start on an existing
  dependency, behind an interface.
- **Non-goals**:
  - a general-purpose distribution, or a copy of nixpkgs;
  - compatibility with NixOS, Bazel, Nomad or Kubernetes, or two-way compatibility with Git;
  - abstractions or services split before a need is shown.
- **Git**: Git is the interim VCS until Kiseki can protect the sources and import their history. After
  that, Git is **export only**. GitHub is a showcase: never the origin, never the native backup, never a
  dependency. Until Sekkeizu has its own backups, pushing the `main` and `adr` branches to GitHub
  serves as an extra off-site copy.
- **Nagaya**: a reservoir of code and experience. Each product is ported, rewritten or abandoned by an
  explicit decision, when a need arises. No cutover is planned, and Nagaya gets no new development.
- **Way of working**:
  - progress through finished milestones (SEKKEIZU-ADR-0008);
  - design effort proportional to the cost of a wrong decision, and decisions deferred to the milestone
    that needs them;
  - the owner works with one main agent. A platform of autonomous agents comes later.

## Rejected alternatives

- Evolving Nagaya in place: it keeps the build architecture the owner wants to leave.
- Assembling existing tools: that does not meet the goal of mastery.

## Consequences

Daily services stay unavailable until their foundations exist. The scope is only sustainable with
small, finished milestones.

## Verification

Each new project's ADR is reviewed against the reuse policy and the non-goals.
