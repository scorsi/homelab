---
id: CONTENT-ADDRESSED-STORE-ADR-0003
title: C ABI for non-Rust consumers
status: accepted
importance: architectural
owner: CONTENT-ADDRESSED-STORE
created: 2026-12-09
accepted: 2026-12-10
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0005, CONTENT-ADDRESSED-STORE-ADR-0001, CONTENT-ADDRESSED-STORE-ADR-0002]
---

# CONTENT-ADDRESSED-STORE-ADR-0003 — C ABI for non-Rust consumers

## Context

- The store is a Rust library (CONTENT-ADDRESSED-STORE-ADR-0001). Its first consumers are written in
  OCaml: the build engine, and later the version control system. They call it in their own process,
  with no service, during the bootstrap included.
- A consumer must receive an error it can report, never a crash, when an operation fails. A garbage
  collected runtime must not be called back from Rust (HOMELAB-ADR-0005).

## Decision

- The store owns a hand-maintained C header, which is the contract. It carries an ABI version that a
  consumer can query; an incompatible change is a new version.
- The library is linked statically into its consumer, as a Rust static library.
- The ABI exposes the operations non-Rust consumers need, not the whole Rust API. Creating an
  instance is a separate operation from opening one, with every configuration value explicit.
- Shape of the interface:
  - handles are opaque; a handle is used by one thread at a time;
  - buffers are pointer and length; paths are absolute bytes without NUL;
  - a reference crosses the boundary as its fixed-size binary layout;
  - every fallible function returns a code and, on request, an error object with a message that names
    the object concerned. Corruption has its own code (CONTENT-ADDRESSED-STORE-ADR-0002);
  - whatever the library allocates is released by the matching release function.
- A Rust panic never crosses the boundary: each entry point catches it and returns an error.
- Calls go one way only: the library never calls into its consumer.
- The store ships no installed executable. Tests that need separate processes use a test executable,
  never installed.

## Rejected alternatives

- A store service over a socket: a local build would need a running daemon, and the bootstrap one more
  component.
- Bindings generated from the Rust code: the contract would follow the implementation, not the reverse.
- A shared library: the consumer would depend on what the host provides at load time.
- Exposing the whole Rust API: every internal change would become an ABI change.
- An administration CLI: a second interface to keep stable, which no consumer needs.

## Consequences

- A static library embeds Rust's standard library in each consumer.
- Allocation failures inside Rust's standard library can still abort the consumer's process.
- Each ABI function needs a binding in every consuming language, tested against the header.

## Verification

- A C caller, compiled with `zig cc` against the header and linked with the static library, exercises
  every function, its error paths and the release of every allocation.
- An injected panic inside an entry point is reported as an error and the process continues.
- Each consumer's binding is tested for ownership and release on error paths.
