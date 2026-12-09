---
id: SEKKEIZU-ADR-0002
title: Vision, scope and non-goals
status: proposed
importance: structural
owner: SEKKEIZU
publication: public
created: 2026-12-09
accepted:
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0006]
---

# SEKKEIZU-ADR-0002 — Vision, scope and non-goals

## Context

The owner is a developer and Cloud/DevOps architect. The homelab is at once their daily infrastructure,
their laboratory for systems programming and distributed systems, and a project built for the pleasure
of building software. Over the years they have rewritten the homelab's services themselves (DNS,
overlay VPN, reverse proxy, observability, forge, storage, backups, certificates) in the Nagaya
monorepo. They now want to go one layer down and own the foundations those services rely on.

Facts at the time of this decision:

- The homelab is powered off. Nothing runs on Nagaya.
- Nagaya gathered the earlier repositories into one monorepo and exercised a toolchain. Its products
  were built and tested, but its overall configuration rework was never validated on the homelab.
- The only machine available is `shosai`, the owner's NixOS laptop, configured by Nagaya.
- Building with NixOS plus Starlark in Nagaya led to two descriptions of every project, glue code
  between them, and imprecise change detection. That experience motivates taking ownership of the build
  and system composition tooling.

## Problem

Settle what Sekkeizu is for, what it reuses and what it will not attempt. Every later decision depends
on that boundary, and a vague one invites either endless reimplementation or silently giving up the
learning goal.

## Options considered

- **Evolve Nagaya in place.** This keeps the running knowledge, but also carries the build architecture
  the owner wants to leave, and forces two generations of the same system to live side by side.
  Rejected.
- **Assemble existing tools** (Nix, Bazel, Nomad, Vault, off-the-shelf applications). This is fastest, but
  "install an existing product" does not answer a goal of mastery. Rejected as a general policy. It stays
  acceptable for a dependency whose reimplementation teaches nothing.
- **Greenfield monorepo, with foundations owned in-house and proven components reused where rewriting
  adds nothing.** Chosen.

## Decision

### Purpose

Sekkeizu is a vertically integrated personal computing platform. Over time it must be able to:

- version its own code natively (Kiseki);
- understand the relations between its projects, then build, cache and distribute its components
  (Kizuna, Kumiki, Kura, Dandori);
- package software and build, install and update its own Linux systems (Tsutsumi, Daichi, Kumitate,
  Ibuki);
- orchestrate workloads and run its CI/CD (forge and CI: Kajiba);
- provide its network, storage, security, secrets and observability services;
- provide the owner's daily applications, both productivity (mail, files, calendar, contacts, tasks,
  notes, personal vault) and media (music, video, reading, photography);
- back up and restore all of the above;
- publish a public projection of its code to GitHub.

These names are working names. Each project's own ADRs settle its boundaries.

The primary user is the owner. A few relatives may use some services later. Code may be public, but no
architectural decision is made only to suit third parties.

### Reuse policy

- Reuse the Linux kernel, libc, init, compilers, codecs, machine-learning models, SQLite and other proven
  components whenever reimplementing them adds no real technical or learning value.
- Never invent cryptographic primitives. Protocols and services may be designed in-house on top of
  recognised primitives.
- Building a component in-house does not mean building its transitive dependencies in-house.
- An application may start on an existing dependency behind an interface, and later switch to the
  in-house alternative.

### Non-goals

- A general-purpose Linux distribution, a reimplementation of Linux, or a reproduction of nixpkgs.
- Compatibility with NixOS, Bazel, Nomad or Kubernetes, or two-way compatibility with Git.
- Abstractions before a demonstrated need, or services split without justification.
- Using a language only to increase its share of the repository.

### Git and GitHub

- Git versions Sekkeizu until Kiseki has shown it can protect and restore the sources. Kiseki then
  imports the Git history.
- The relationship with Git becomes **export only**: no import from Git and no two-way sync. GitHub is a
  public showcase. It is never the origin of the code, never a backup, and never an operational
  dependency.

### Nagaya

Nagaya is a reference and a reservoir of code, tests and experience. Its products are ported one by one
when a Sekkeizu need calls for them: kept, ported, rewritten, split, merged or abandoned, each by an
explicit decision. No production cutover is planned. Nagaya receives no new development.

### Way of working

- Progress is made by **finished milestones** (SEKKEIZU-ADR-0008), not by a broad, partially working
  infrastructure. A milestone does not have to be usable in the homelab right away.
- Design effort is proportional to the cost of a wrong decision. Decisions that do not block the current
  milestone wait for the milestone that needs them.
- Work is done by the owner with one main agent, which may delegate bounded verifications. A platform
  of autonomous agents is a later, optional project.

## Consequences

**Positive**

- A clear criterion for deciding between building and reusing.
- Nothing has to stay running during the redesign, since the homelab is off.

**Negative**

- The owner's daily services stay unavailable until their foundations and ports exist.
- The scope is very large. It is only sustainable if milestones stay small and finished.

## Invariants

- No GitHub, homelab or Sekkeizu service is required to build the first foundations (SEKKEIZU-ADR-0006).
- No in-house cryptographic primitive appears in any component.

## Open questions

- The ordering of milestones beyond the first build, to be settled as each milestone is reached.

## Validation

Human review of each new project's ADR against the reuse policy and the non-goals.
