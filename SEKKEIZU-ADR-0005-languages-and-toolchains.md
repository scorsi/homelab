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

The monorepo stays polyglot, and each language is chosen for the nature of the problem. The owner wants
Zig for low-level primitives and Nim for CLIs and higher-level tools. They want Rust kept out of the
bootstrap path: iterating on Rust projects is slow to compile and heavy on disk. Nagaya already
bootstraps in Nim (`ab8872b9:platform/scripts/bootstrap.sh` compiles and runs `bootstrap.nim`) and ships
products in Go, Rust, Zig, Nim and TypeScript.

Ecosystem facts checked on 2026-12-09:

- Zig 0.17.1 is the current stable release, dated 2026-11-02
  (`https://ziglang.org/download/index.json`). Zig is still pre-1.0 and changes break between minor
  releases.
- Nim 2.4.2 is the current stable release (2026-11-13).
- No maintained Starlark interpreter exists in Nim, Zig or C. Mature ones exist in Go, Java and Rust.
- Protobuf libraries exist for Zig (zig-protobuf v7.0.0) and, still experimental, for Nim.
- Nim can use `zig cc` as its C compiler, through a wrapper used at both compile and link time. This
  combination has not yet been verified locally.

## Problem

Fix the language responsibilities, the toolchains of the first milestones, and how components in
different languages talk to each other, so that the bootstrap stays small.

## Options considered

- **Dandori in Zig as well.** This removes one compiler and the ABI boundary. Rejected: the owner
  explicitly wants Nim for the upper layer, and Nagaya shows it fits there.
- **Embed starlark-go or starlark-rust through a C binding.** This adds the Go runtime to the Dandori
  process, or Rust to the bootstrap. Rejected. DANDORI-ADR-0001 covers the BUILD evaluator.
- **Nim with the system GCC.** Rejected: it adds a third native toolchain that the bootstrap would have to
  provide. `zig cc` is preferred.

## Decision

### Responsibilities

| Language | Used for |
|---|---|
| Zig | Low-level primitives, storage, execution, system tools (Kura, Kizuna, Kumiki, Kuraban, Ibuki) |
| Nim | CLIs and higher-level tools (Dandori; candidate for Tsutsumi and Kumitate) |
| Go, Rust, Elixir | Services where justified. Ported Nagaya products keep their language unless a rewrite is justified. None of them in the bootstrap path. |
| TypeScript | Frontends and their SSR only |
| Lua | Integration scenarios, simulation, extensions |

Each project argues its language choice in its own ADR.

### Toolchains

- First milestones: **Zig 0.17.1** and **Nim 2.4.2**, from the official release archives, verified by
  SHA-256 (and minisign for Zig).
- Nim compiles its C output with `zig cc`, so there is a single C toolchain. If this proves unworkable,
  the fallback is a new ADR, not a silent switch to another compiler.
- Upgrading a toolchain is an explicit change, never a side effect of a build.
- A build rule declares the toolchain it **needs**. The configuration provides its **implementation**.
  Toolchain versions never appear in `BUILD` files.

### Cross-language interfaces

- **In-process:** a C ABI, statically linked first. The header is written by hand, because Zig's header
  emission is reported broken in 0.17.1. Handles are opaque, integer types have explicit widths, buffers
  are passed as pointer and length, and memory is freed by the side that allocated it. Language-specific
  strings, slices, exceptions and errors never cross the boundary.
- **Between processes:** Protocol Buffers over Unix sockets, with length-prefixed framing and bounded
  message sizes. The first Zig↔Nim pair must pass an interoperability test (both directions, unknown
  fields, schema version N/N+1) before it is relied on.
- Protobuf bytes are not canonical and are never hashed to identify content.

### Deferred

How native manifests (`Cargo.toml`, `go.mod`, `package.json`) and third-party lockfiles relate to
`BUILD` is decided when a second language with third-party dependencies enters the build. For that
decision: Bazel (`crate_universe`, Gazelle), Buck2 (Reindeer) and Pants all let the native tool choose
third-party versions, and import that resolution one way.

## Consequences

**Positive**

- The bootstrap needs two language toolchains and one C toolchain.
- The boundaries are small and testable.

**Negative**

- Zig's breaking releases will cost maintenance time at each minor upgrade.
- The Nim side of protobuf is immature. The interoperability test may force a simpler encoding for the
  first protocol.

## Invariants

- No toolchain version in any `BUILD` file.
- No Rust, Go or Elixir toolchain is required to bootstrap Kura, Kizuna, Kumiki or Dandori.

## Open questions

- Verify `zig cc` as Nim's C compiler on `shosai`. Zig is not installed there yet.
- Native manifests and lockfiles: see Deferred.

## Validation

- The bootstrap (SEKKEIZU-ADR-0006) succeeds with only the pinned Zig and Nim archives.
- An ABI test suite runs on Linux.
