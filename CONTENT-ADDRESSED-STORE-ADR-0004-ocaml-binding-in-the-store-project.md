---
id: CONTENT-ADDRESSED-STORE-ADR-0004
title: The store's project holds its OCaml binding
status: accepted
importance: local
owner: CONTENT-ADDRESSED-STORE
created: 2026-12-23
accepted: 2026-12-23
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0003, HOMELAB-ADR-0005, CONTENT-ADDRESSED-STORE-ADR-0003]
---

# CONTENT-ADDRESSED-STORE-ADR-0004 — The store's project holds its OCaml binding

## Context

- A project has one main implementation language (HOMELAB-ADR-0003). The store is written in Rust
  and exports a C ABI for its other consumers (CONTENT-ADDRESSED-STORE-ADR-0003).
- Several OCaml programs of the homelab use the store. Each needs the same binding of that ABI:
  OCaml modules and the C stubs that HOMELAB-ADR-0005 admits as glue.
- A binding that lives in one of its consumers forces the others to depend on that consumer.

## Decision

- `foundation/content-addressed-store` holds the OCaml binding of its own C ABI, in a directory
  apart from its Rust sources, as one library target that any product may link.
- This is an exception to one language per project, allowed for this project only. Rust stays its
  main language; the binding wraps the ABI and holds no store logic.
- The binding changes with the ABI it wraps, in the same project.

## Rejected alternatives

- A project for the binding alone: one more project for a few modules that follow one header.
- The binding inside a consumer: every other consumer would link that consumer.
- A copy of the binding in each consumer: several bindings of one ABI, each to test for ownership.

## Consequences

- The project's build file uses two rule vocabularies, and building its product needs the OCaml
  toolchain as well as the Rust one.
- Another language that needs a binding gets its own decision: this one names OCaml only.

## Verification

- No OCaml module of the binding is listed by another project, and no project other than this one
  holds a stub of the store's ABI.
- The binding's ownership tests run with the store's ABI tests.
