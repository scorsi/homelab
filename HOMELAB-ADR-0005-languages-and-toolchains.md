---
id: HOMELAB-ADR-0005
title: Languages, toolchains and cross-language interfaces
status: accepted
importance: structural
owner: HOMELAB
created: 2026-12-09
accepted: 2026-12-09
supersedes: []
superseded-by:
related: [HOMELAB-ADR-0004, HOMELAB-ADR-0006]
---

# HOMELAB-ADR-0005 — Languages, toolchains and cross-language interfaces

## Context

Every language costs a toolchain to pin, build rules, a way to import its third-party packages and
interoperability tests with the others, so the owner wants as few as possible. The bootstrap must need
as few toolchains as possible. Storage code parses untrusted bytes and must be memory-safe; build and
system tooling is mostly interpreters and graphs, and must build quickly into small distributions.
Media clients need rich, streaming web interfaces.

## Decision

- **Admitted languages**:
  - **Rust**: `foundation/` (storage and the libraries that follow), and code that needs memory
    safety without a GC: resident daemons on constrained nodes, parsers of untrusted input, protocol
    and cryptographic libraries. A Rust library with non-Rust consumers owns their C ABI.
  - **OCaml**: build and system tooling: the build engine and its build-language interpreter, the
    package manager, and other tools of `system/` that do not need to be resident. System test
    scenarios are OCaml programs, built and cached as build targets; there is no test language.
  - **TypeScript with SvelteKit**: every web frontend, static sites included (prerendered). Its
    server is the product's interface layer: it holds sessions, calls the backends through clients
    generated from their protobuf schemas, and owns no business state. Each frontend closes its list
    of npm packages in its ADR.
  - **C**, only as glue: OCaml stubs that bind a C ABI, and the tests of a C ABI.
- **Each project argues its language** in its ADR against these criteria. A language outside this
  list needs a new ADR. Each project closes its list of third-party packages in its ADR.
- **Platform-imposed code** (JavaScript in a browser, a device's plugin language) uses the language
  the platform imposes, confined to the code that runs there. It is not a repository language.
- **Toolchains**:
  - Pinned official archives, verified by checksum, and by signature where the project publishes one.
  - `zig cc` is the only C compiler and the only linker driver, for C, Rust and OCaml; `zig ar` is
    the only archiver. Zig itself is not a repository language.
  - Upgrades are explicit. No version appears in a build file: a rule names the toolchain it needs,
    the configuration provides it.
  - Third-party packages from language registries are pinned and verified. A build never resolves
    against a registry.
- **In-process interface**: a C ABI, statically linked, behind a hand-maintained C header owned by the
  provider. Handles are opaque, integer widths explicit, buffers passed as pointer and length, memory
  freed by whoever allocated it. A garbage-collected language calls into Rust; Rust never calls into
  a garbage-collected runtime.
- **Between processes**: protobuf, length-prefixed and size-bounded, over Unix sockets on a host;
  across hosts, the transport is chosen by the product's ADR. A language pair is relied on only after
  an interoperability test passes in both directions, covering unknown fields and schema versions N
  and N+1. Protobuf bytes are never hashed as content identity.

## Rejected alternatives

- Zig as a language: pre-1.0, each release breaks code, and it offers no memory safety.
- OCaml in `foundation/`: every consumer would embed its runtime and GC.
- Rust for build tooling: slow builds and heavy disk use, for code that needs no manual memory control.
- C or C++ for new code: no memory safety.
- A separate language for build files or recipes: one more toolchain, where the build engine
  interprets its own declarations (BUILD-ENGINE-ADR-0001).
- Server-rendered templates or LiveView for interfaces: unsuited to rich clients such as media players.
- Rust compiled to WebAssembly for frontends: media APIs are JavaScript, the code compiles twice.
- Client-side-only frontends: tokens in the browser and one round trip per backend.

## Consequences

- Three toolchains in the bootstrap path: Rust, OCaml and `zig`.
- A Rust static library embeds Rust's standard library; each one is several megabytes.
- The JavaScript toolchain is the hardest to make hermetic: npm packages ship native binaries.
- Protobuf codecs must be chosen and pinned for each language before relying on a pair.

## Open questions

- Go for I/O-bound network services, and Elixir for stateful supervision cores: decided with the
  first project that needs them.
- How native manifests (`Cargo.toml`, `dune`, `package.json`) and third-party lockfiles relate to
  build files: settled when the first third-party package enters the build.

## Verification

- The bootstrap needs only the pinned archives.
- Each C ABI has a test suite on Linux, including a C caller.
- No build file contains a toolchain version.
- Each project's ADR names its language and the criterion it meets; review checks it.
