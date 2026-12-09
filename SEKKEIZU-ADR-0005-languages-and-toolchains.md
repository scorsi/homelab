---
id: SEKKEIZU-ADR-0005
title: Languages, toolchains and cross-language interfaces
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

# SEKKEIZU-ADR-0005 — Languages, toolchains and cross-language interfaces

## Context

Sekkeizu is polyglot by responsibility. The owner wants Zig for low-level code and Nim for CLIs, and no
Rust in the bootstrap path, because Rust is slow to build and heavy on disk.

Facts checked on 2026-12-09:

- Zig 0.17.1 is the stable release, dated 2026-11-02. It is pre-1.0, and changes break between minor
  versions.
- Nim 2.4.2 is the stable release.
- No maintained Starlark interpreter exists in Nim, Zig or C.
- Protobuf support is solid in Zig (zig-protobuf v7.0.0) but experimental in Nim.
- Using `zig cc` as Nim's C compiler is reported to work. It has not been verified locally.

## Decision

- **Roles**:
  - Zig for primitives, storage, execution and system tools (Kura, Kizuna, Kumiki, Kuraban, Ibuki).
  - Nim for CLIs and the upper layer (Dandori; candidate for Tsutsumi and Kumitate).
  - Go, Rust or Elixir for services that justify them. Ported products keep their language. None of
    them in the bootstrap path.
  - TypeScript for frontends only, Lua for scenarios and extensions.
  - Each project argues its choice in its own ADR.
- **Toolchains**: Zig 0.17.1 and Nim 2.4.2, from the official archives, verified by SHA-256 (and
  minisign for Zig). Nim compiles its C through `zig cc`. Upgrades are explicit. A rule declares the
  toolchain it needs and the configuration provides it. No version appears in `BUILD`.
- **In-process interface**: a C ABI, static linking first, with a header written by hand (Zig's header
  emission is reported broken). Handles are opaque, widths explicit, buffers passed as pointer and
  length, and memory freed by whoever allocated it.
- **Between processes**: protobuf over Unix sockets, length-prefixed and size-bounded. A Zig↔Nim
  interoperability test (both directions, unknown fields, version N/N+1) is required before relying on
  it. Protobuf bytes are never hashed as content identity.
- **Deferred**: native manifests and third-party lockfiles, until a second language with third-party
  dependencies enters the build. Precedent: Bazel, Buck2 and Pants let the native tool resolve versions,
  then import that resolution one way.

## Rejected alternatives

- Dandori in Zig: the owner wants Nim for the upper layer.
- starlark-go or starlark-rust through a C binding: it brings Go or Rust into the bootstrap.
- Nim with the system GCC: a third native toolchain to provide.

## Consequences

Each Zig minor upgrade costs maintenance. Nim's protobuf support may force a simpler encoding for the
first protocol.

## Verification

- The bootstrap needs only the pinned Zig and Nim archives.
- An ABI test suite runs on Linux.
- No `BUILD` file contains a toolchain version.
