---
id: SEKKEIZU-ADR-0002
title: Vision, scope and non-goals
status: accepted
importance: structural
owner: SEKKEIZU
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0008]
---

# SEKKEIZU-ADR-0002 — Vision, scope and non-goals

## Context

Sekkeizu is the owner's personal computing environment. It is also their laboratory for systems
programming and distributed systems, and a project built for the pleasure of building software. The
goal is to own every layer that serves a learning or mastery purpose: storage, build, packaging,
the system itself, orchestration, services, and the applications used every day.

## Decision

- **Purpose**: a vertically integrated personal platform that provides:
  - native version control (Kiseki);
  - build and cache (Kumiki, Kura, Dandori);
  - packages and its own Linux systems (Tsutsumi, Daichi, Kumitate, Ibuki);
  - orchestration, forge and CI (Kajiba);
  - network, storage, data, secrets and observability services;
  - backup and restore;
  - productivity and media applications.

  These names are working names. The users are the owner and possibly a few relatives. Nothing is
  designed for third parties.
- **Reuse**: reuse the kernel, libc, init, compilers, codecs, ML models and the like when rewriting
  them teaches nothing. Never invent cryptographic primitives. A component built in-house does not
  imply building its dependencies in-house. An application may start on an existing dependency, behind
  an interface.
- **Non-goals**:
  - a general-purpose distribution, or a copy of nixpkgs;
  - compatibility with NixOS, Bazel, Nomad or Kubernetes, or two-way compatibility with Git;
  - abstractions or services split before a need is shown.
- **Version control**:
  - Kiseki becomes the source of truth only once it has proven it can protect and restore the
    sources.
  - From then on, Git is **export only**. GitHub is a showcase: never the origin, never the native
    backup, never a dependency.
- **Way of working**:
  - progress through finished milestones (SEKKEIZU-ADR-0008);
  - design effort proportional to the cost of a wrong decision;
  - decisions deferred to the milestone that needs them.

## Rejected alternatives

- Assembling existing tools: that does not meet the goal of mastery.
- Reimplementing everything, cryptography and kernel included: it compromises security and progress
  without teaching enough.

## Consequences

The scope is only sustainable with small, finished milestones.

## Verification

Each new project's ADR is reviewed against the reuse policy and the non-goals.
