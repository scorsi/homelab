---
id: SEKKEIZU-ADR-0005
title: Languages, toolchains and cross-language interfaces
status: accepted
importance: structural
owner: SEKKEIZU
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: [SEKKEIZU-ADR-0006]
---

# SEKKEIZU-ADR-0005 — Languages, toolchains and cross-language interfaces

## Context

Sekkeizu is polyglot by responsibility. The owner wants Zig for low-level code, Nim for CLIs and the
upper layer, and a bootstrap that needs as few toolchains as possible. Rust is excluded from that path
because it is slow to build and heavy on disk.

## Decision

- **Roles**:
  - Zig: primitives, storage, execution and system tools (Kura, Kumiki, Kuraban, Ibuki).
  - Nim: CLIs and the upper layer (Dandori; candidate for Tsutsumi and Kumitate).
  - Go, Rust or Elixir: services that justify them, never in the bootstrap path.
  - TypeScript: frontends and their SSR only.
  - Lua: scenarios, simulation and extensions.

  Each project argues its own choice in its ADR.
- **Toolchains**:
  - Pinned official release archives, verified by checksum (and by signature where the project
    publishes one).
  - Nim compiles its C through `zig cc`, so there is a single C toolchain.
  - Upgrades are explicit.
  - A rule declares the toolchain it needs; the configuration provides the implementation. No version
    appears in `BUILD`.
  - The current pins are recorded in the toolchain configuration, not in this ADR.
- **In-process interface**: a C ABI, statically linked first. A hand-maintained C header is the
  contract. Handles are opaque, integer widths explicit, buffers passed as pointer and length, and
  memory freed by whoever allocated it.
- **Between processes**: protobuf over Unix sockets, length-prefixed and size-bounded. A language pair
  is relied on only after an interoperability test passes in both directions, covering unknown fields
  and schema versions N and N+1. Protobuf bytes are never hashed as content identity.

## Rejected alternatives

- A single language for the whole build chain: Nim is wanted for the upper layer.
- Embedding an interpreter written in Go or Rust through a C binding: it brings that toolchain into the
  bootstrap.
- Nim with a separate system C compiler: a third native toolchain to provide.

## Consequences

Upgrading a pre-1.0 toolchain such as Zig costs maintenance at each release.

## Open questions

How native manifests (`Cargo.toml`, `go.mod`, `package.json`) and third-party lockfiles relate to
`BUILD`. To be settled when the first language with third-party dependencies enters the build. Known
precedent: Bazel, Buck2 and Pants let the native tool resolve versions, then import that resolution
one way.

## Verification

- The bootstrap needs only the pinned archives.
- An ABI test suite runs on Linux.
- No `BUILD` file contains a toolchain version.
